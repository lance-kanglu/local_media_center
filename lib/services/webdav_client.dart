import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/sha256.dart';
import 'dav_xml.dart';

/// 一次 WebDAV 应答。HTTP 状态码**不**在这里翻译成异常 —— 412 之类的分支由
/// 调用方判断，异常只留给「根本没拿到应答」(连不上、超时、证书) 这种情况。
@immutable
class DavResponse {
  const DavResponse({
    required this.status,
    required this.body,
    required this.headers,
  });

  final int status;
  final String body;

  /// 只收我们关心的几个头，键一律小写。
  final Map<String, String> headers;

  bool get ok => status >= 200 && status < 300;

  /// 云端被别的设备抢先写过 (`If-Match` 没对上)。
  bool get conflict => status == 412;

  /// 原样带回的 ETag，含引号，下次 `If-Match` 直接送回去。
  String? get etag => headers['etag'];
}

/// 拿不到应答，或应答表明这次操作没法继续。
class DavException implements Exception {
  const DavException(this.message, {this.status, this.uri});

  /// 面向用户的说明，可以直接显示在设置页的状态行上。
  final String message;

  final int? status;

  /// 出错的那条请求地址；`WebDavClient` 抛出时补上，错误行拿它说明「哪个地址、
  /// 哪条路径」出了问题 —— 只报一句「同步失败」，用户与作者都没法定位。
  final Uri? uri;

  @override
  String toString() => message;
}

/// WebDAV 的六个动作，抽成接口是为了让同步引擎能在测试里注入内存实现。
abstract interface class DavTransport {
  Future<DavResponse?> get(String path);

  Future<DavResponse> put(
    String path,
    String body, {
    String? ifMatch,
    String? ifNoneMatch,
  });

  Future<void> delete(String path);

  Future<List<DavEntry>> list(String path);

  Future<void> ensureCollection(String path);

  Future<bool> exists(String path);

  void close();
}

/// 只依赖 `dart:io` 的 WebDAV 客户端。
///
/// 支持 Basic 认证 (应用密码)、自签名证书的首见信任 (TOFU)、手动跟随重定向。
/// 不支持 Digest 认证 —— 现在的 NAS 与网盘都给应用密码，碰上 Digest 就让用户
/// 换一种方式，别去啃这套协议。
class WebDavClient implements DavTransport {
  WebDavClient({
    required Uri baseUri,
    this.username = '',
    String password = '',
    this.pinnedCertificateSha256 = '',
    this.connectTimeout = const Duration(seconds: 5),
    this.totalTimeout = const Duration(seconds: 15),
  }) : baseUri = _withTrailingSlash(baseUri) {
    _http = HttpClient()..connectionTimeout = connectTimeout;
    _http.badCertificateCallback = _acceptCertificate;
    if (username.isNotEmpty || password.isNotEmpty) {
      _authorization =
          'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    }
  }

  /// 服务器根地址，一定以 `/` 结尾。
  final Uri baseUri;

  final String username;

  // 应用密码**不留字段**：认证头在构造时就算好了，留着它只会随调试打印漏出去。

  /// 上次信任的证书指纹 (SHA-256，小写十六进制)。空串表示还没信任过。
  final String pinnedCertificateSha256;

  final Duration connectTimeout;
  final Duration totalTimeout;

  late final HttpClient _http;
  String? _authorization;

  /// 这次连接里服务器出示的证书指纹 (只在证书校验失败时才拿得到)。
  String? _presentedCertificate;

  /// 首见信任时记下的指纹，交给控制器写回 `sync.json`。
  String? _acceptedCertificate;

  String? get acceptedCertificateSha256 => _acceptedCertificate;

  String? get presentedCertificateSha256 => _presentedCertificate;

  static const String _propfindBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:resourcetype/><d:getlastmodified/>'
      '<d:getcontentlength/><d:getetag/>'
      '</d:prop></d:propfind>';

  /// 发一次请求，手动跟随最多 3 跳重定向。
  ///
  /// `HttpClient` 自带的自动跟随对非 GET 请求会丢请求体甚至改方法，这里一律
  /// 关掉自己跟 —— 用户少打一个结尾斜杠就会吃一次 301，那是常态。
  ///
  /// 认证头只发给**源** (协议 + 主机 + 端口) 与基址相同的那一跳：一条 302 不该
  /// 把账号密码交给第三方主机，协议从 https 降到 http 更不该。真正发生跨源跳转
  /// 时后续请求不带认证，若因此被拒 (401 / 403)，错误信息会说明是跳转造成的，
  /// 让用户把服务器地址直接填成跳转后的地址 —— 而不是笼统地报「密码不对」。
  Future<DavResponse> send(
    String method,
    String path, {
    String? body,
    Map<String, String>? headers,
  }) async {
    Uri uri = resolve(path);
    bool credentialsDropped = false;
    for (int hop = 0; hop <= 3; hop++) {
      final bool withCredentials = _sameOrigin(uri);
      if (!withCredentials && _authorization != null) {
        credentialsDropped = true;
      }
      final DavResponse response;
      try {
        response = await _once(
          method,
          uri,
          body: body,
          headers: headers,
          withCredentials: withCredentials,
        );
      } on DavException catch (error) {
        // 异常诞生在 _once 里时还不知道是哪一跳，统一在这里补上地址。
        throw DavException(
          error.message,
          status: error.status,
          uri: error.uri ?? uri,
        );
      }
      if (credentialsDropped &&
          (response.status == 401 || response.status == 403)) {
        throw DavException(
          '服务器把请求跳转到了 $uri，为避免把账号密码发给另一个地址，'
          '这次没有带认证；请把服务器地址直接填成跳转后的地址',
          status: response.status,
          uri: uri,
        );
      }
      final String? location = response.headers['location'];
      if (_isRedirect(response.status) && location != null) {
        uri = uri.resolve(location);
        continue;
      }
      return response;
    }
    throw DavException('服务器重定向次数过多', uri: uri);
  }

  /// 这个地址与基址是不是同一个源 (协议、主机、端口都相同)。
  ///
  /// 端口也算进「源」：同一台主机的另一个端口是另一个服务，账号密码不该顺手
  /// 送过去。`:80` / `:443` 与省略端口等价 ([Uri.port] 会补上默认值)。
  bool _sameOrigin(Uri uri) =>
      uri.scheme.toLowerCase() == baseUri.scheme.toLowerCase() &&
      uri.host.toLowerCase() == baseUri.host.toLowerCase() &&
      uri.port == baseUri.port;

  @override
  Future<DavResponse?> get(String path) async {
    final DavResponse response = await send('GET', path);
    // 404 = 文件不存在；409 = 这条路径整段都没有 (坚果云实测：不存在的路径，
    // 不管父目录在不在，一律回 409 而不是 404)。两者都按「还没有」处理 ——
    // 首次同步正是这种情况，把它当失败就会在第一次上传前报「下载失败」。
    if (response.status == 404 || response.status == 409) {
      return null;
    }
    if (!response.ok) {
      throw DavException(
        describeDavStatus(response.status, action: '下载'),
        status: response.status,
        uri: resolve(path),
      );
    }
    return response;
  }

  /// 写一个文件。
  ///
  /// `If-Match` 用 GET 拿到的 ETag 原样回传 —— 不同服务器给的形式不一样：坚果云
  /// 实测 GET 返回的 ETag **不带引号**，`If-Match` 送回这个无引号值也照样生效，
  /// 所以这里不做任何加引号 / 去引号的处理，一律当不透明字符串。
  ///
  /// `If-None-Match: *` 只当锦上添花：同样在坚果云上实测**被忽略** (文件已存在
  /// 时仍回 204 并覆盖)。真正防覆盖靠「先 GET 再比内容」与 `If-Match`，别指望它。
  @override
  Future<DavResponse> put(
    String path,
    String body, {
    String? ifMatch,
    String? ifNoneMatch,
  }) {
    return send(
      'PUT',
      path,
      body: body,
      headers: <String, String>{
        'content-type': 'application/json; charset=utf-8',
        if (ifMatch != null && ifMatch.isNotEmpty) 'if-match': ifMatch,
        if (ifNoneMatch != null && ifNoneMatch.isNotEmpty)
          'if-none-match': ifNoneMatch,
      },
    );
  }

  @override
  Future<void> delete(String path) async {
    final DavResponse response = await send('DELETE', path);
    if (response.ok || response.status == 404) {
      return;
    }
    throw DavException(
      describeDavStatus(response.status, action: '删除云端文件'),
      status: response.status,
      uri: resolve(path),
    );
  }

  /// 列目录；目录不存在时返回空表 (首次同步还没建目录是正常状态)。
  @override
  Future<List<DavEntry>> list(String path) async {
    final DavResponse response = await send(
      'PROPFIND',
      path,
      body: _propfindBody,
      headers: const <String, String>{
        'depth': '1',
        'content-type': 'application/xml; charset=utf-8',
      },
    );
    if (response.status == 404 || response.status == 409) {
      return const <DavEntry>[];
    }
    if (!response.ok) {
      throw DavException(
        describeDavStatus(response.status, action: '列出云端目录'),
        status: response.status,
        uri: resolve(path),
      );
    }
    final List<DavEntry> entries;
    try {
      entries = parseMultiStatus(response.body);
    } on DavFormatException catch (error) {
      // 解析异常诞生在纯函数里，没有地址；在这里补上这次 PROPFIND 的地址。
      throw DavFormatException(error.message, uri: error.uri ?? resolve(path));
    }
    return <DavEntry>[
      for (final DavEntry entry in entries)
        if (!_sameResource(entry.path, path)) entry,
    ];
  }

  @override
  Future<bool> exists(String path) async {
    final DavResponse response = await send(
      'PROPFIND',
      path,
      body: _propfindBody,
      headers: const <String, String>{
        'depth': '0',
        'content-type': 'application/xml; charset=utf-8',
      },
    );
    if (response.status == 404 || response.status == 409) {
      return false;
    }
    if (!response.ok) {
      throw DavException(
        describeDavStatus(response.status, action: '访问'),
        status: response.status,
        uri: resolve(path),
      );
    }
    return true;
  }

  /// 逐段建目录。
  ///
  /// 已经存在时的答复各服务器不同：多数回 405，坚果云回 201，一律当成功。
  @override
  Future<void> ensureCollection(String path) async {
    final StringBuffer current = StringBuffer();
    for (final String segment in path.split('/')) {
      if (segment.isEmpty) {
        continue;
      }
      current.write(current.isEmpty ? segment : '/$segment');
      final DavResponse response = await send('MKCOL', current.toString());
      if (response.status == 201 ||
          response.status == 200 ||
          response.status == 204 ||
          response.status == 405) {
        continue;
      }
      throw DavException(
        describeDavStatus(response.status, action: '创建云端目录'),
        status: response.status,
        uri: resolve(current.toString()),
      );
    }
  }

  Uri resolve(String path) {
    final String trimmed = path.replaceAll(RegExp(r'^/+'), '');
    if (trimmed.isEmpty) {
      return baseUri;
    }
    final bool directory = trimmed.endsWith('/');
    final List<String> segments = trimmed
        .split('/')
        .where((String segment) => segment.isNotEmpty)
        .map(Uri.encodeComponent)
        .toList(growable: false);
    return baseUri.resolve('${segments.join('/')}${directory ? '/' : ''}');
  }

  @override
  void close() {
    _http.close(force: true);
  }

  Future<DavResponse> _once(
    String method,
    Uri uri, {
    String? body,
    Map<String, String>? headers,
    bool withCredentials = true,
  }) async {
    final HttpClientRequest request;
    try {
      request = await _http.openUrl(method, uri).timeout(totalTimeout);
    } on TimeoutException {
      throw const DavException('连不上服务器 (连接超时)');
    } on SocketException catch (error) {
      throw DavException(_socketMessage(error));
    } on HandshakeException {
      throw DavException(_certificateMessage());
    } on TlsException {
      throw DavException(_certificateMessage());
    }

    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'local_media_center');
    // 跨源跳转后 [withCredentials] 是 false：认证头只发给基址那个源。
    final String? authorization = withCredentials ? _authorization : null;
    if (authorization != null) {
      request.headers.set(HttpHeaders.authorizationHeader, authorization);
    }
    headers?.forEach((String key, String value) {
      request.headers.set(key, value);
    });

    if (body != null) {
      final List<int> bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
    } else if (method == 'PUT' || method == 'MKCOL') {
      request.contentLength = 0;
    }

    final HttpClientResponse response;
    try {
      response = await request.close().timeout(totalTimeout);
    } on TimeoutException {
      throw const DavException('服务器迟迟没有响应');
    } on SocketException catch (error) {
      throw DavException(_socketMessage(error));
    } on HandshakeException {
      throw DavException(_certificateMessage());
    } on TlsException {
      throw DavException(_certificateMessage());
    }

    final String text;
    try {
      text = await const Utf8Decoder(allowMalformed: true)
          .bind(response)
          .join()
          .timeout(totalTimeout);
    } on TimeoutException {
      throw const DavException('读取服务器应答超时');
    } on SocketException catch (error) {
      throw DavException(_socketMessage(error));
    }

    final Map<String, String> collected = <String, String>{};
    for (final String name in const <String>[
      'etag',
      'last-modified',
      'location',
    ]) {
      final String? value = response.headers.value(name);
      if (value != null) {
        collected[name] = value;
      }
    }
    return DavResponse(
      status: response.statusCode,
      body: text,
      headers: collected,
    );
  }

  /// 证书校验失败时的回调。
  ///
  /// 首见信任：还没固定过指纹就收下并记下来 (提示用户核对)；固定过就只认那一个。
  /// 只在证书**本来就不合法** (自签名、过期、域名不符) 时才会被调用 —— 这是
  /// TOFU 的固有边界，NAS 场景够用。
  bool _acceptCertificate(X509Certificate certificate, String host, int port) {
    if (host != baseUri.host) {
      return false;
    }
    final String presented = sha256Hex(certificate.der);
    _presentedCertificate = presented;
    if (pinnedCertificateSha256.isEmpty) {
      _acceptedCertificate = presented;
      return true;
    }
    return pinnedCertificateSha256.toLowerCase() == presented;
  }

  String _certificateMessage() {
    final String? presented = _presentedCertificate;
    if (presented == null) {
      return '证书校验失败，无法确认服务器身份';
    }
    if (pinnedCertificateSha256.isNotEmpty &&
        pinnedCertificateSha256.toLowerCase() != presented) {
      return '证书指纹已变化 (当前 $presented)，'
          '确认是本人的服务器后再信任新证书';
    }
    return '证书校验失败 (当前指纹 $presented)';
  }

  String _socketMessage(SocketException error) {
    final String detail = error.osError?.message ?? error.message;
    return '连不上服务器 ($detail)';
  }

  static Uri _withTrailingSlash(Uri uri) {
    if (uri.path.endsWith('/')) {
      return uri;
    }
    return uri.replace(path: '${uri.path}/');
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  /// 服务器给的 href 可能是绝对 URL、绝对路径或相对路径，统一按「路径末尾
  /// 相同就是同一个资源」比对。
  bool _sameResource(String entryPath, String requestPath) {
    String normalize(String value) => value.replaceAll(RegExp(r'/+$'), '');
    final String entry = normalize(entryPath);
    final String request = normalize(requestPath);
    if (request.isEmpty) {
      return entry == normalize(baseUri.path);
    }
    return entry == request || entry.endsWith('/$request');
  }
}

/// 把 HTTP 状态码翻译成能给用户看的一句话。
String describeDavStatus(int status, {String? action}) {
  final String prefix = action == null ? '' : '$action失败：';
  return switch (status) {
    401 => '$prefix账号或应用密码不对',
    403 => '$prefix服务器拒绝访问，可能该路径只读或没有权限',
    404 => '$prefix地址下找不到这个目录',
    405 || 501 => '$prefix这个地址不支持 WebDAV (可能少了 /dav/ 之类的前缀)',
    409 => '$prefix云端目录还没建好',
    412 => '$prefix云端刚被别的设备改过',
    423 => '$prefix云端文件被锁定',
    507 => '$prefix云端空间不足',
    >= 500 => '$prefix服务器出错了 (HTTP $status)',
    _ => '$prefix服务器返回 HTTP $status',
  };
}
