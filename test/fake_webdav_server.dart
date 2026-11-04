import 'dart:convert';
import 'dart:io';

/// 内存版 WebDAV 服务器，给客户端与同步引擎的测试用。
///
/// 只实现我们真正会发的六个动作 (PROPFIND / MKCOL / PUT / GET / DELETE /
/// OPTIONS)，路径相对于 `baseUrl` 的 `/dav/` 前缀。测试里起在 127.0.0.1 的
/// 随机端口上，不碰外网，也不碰真实文件系统。
class FakeWebDavServer {
  FakeWebDavServer._(this._server);

  final HttpServer _server;

  /// 相对路径 → 文件内容。
  final Map<String, String> files = <String, String>{};

  /// 存在的目录，都是相对路径，空串表示根。
  final Set<String> collections = <String>{''};

  /// 收到过的请求，形如 `PUT LMC/config.json`。
  final List<String> requests = <String>[];

  /// 每个请求带的 `Authorization` 头 (没带时是 null)，与 [requests] 一一对应。
  /// 「跨源跳转会不会把认证头送出去」这类用例靠它断言。
  final List<String?> authorizations = <String?>[];

  bool requireAuth = true;
  String username = 'user';
  String password = 'pass';

  /// 下一次请求强制返回这个状态码 (用完即清)，用来造 301 / 412 之类的分支。
  int? nextStatus;

  /// 配合 [nextStatus] 的 `Location` 头。
  String? nextLocation;

  /// 关掉之后 PUT/GET 都不带 ETag，用来测「服务器不给 ETag」的退化路径。
  bool exposeEtag = true;

  /// 每个文件的写入次数，用来造会变化的 ETag。
  final Map<String, int> _revisions = <String, int>{};

  static Future<FakeWebDavServer> start() async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final FakeWebDavServer fake = FakeWebDavServer._(server);
    server.listen(fake._handle);
    return fake;
  }

  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}/dav/');

  Future<void> close() => _server.close(force: true);

  String get _expectedAuth =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  Future<void> _handle(HttpRequest request) async {
    try {
      await _dispatch(request);
    } on Object {
      try {
        request.response.statusCode = 500;
        await request.response.close();
      } on Object {
        // 连接已经断了，没什么可做的。
      }
    }
  }

  Future<void> _dispatch(HttpRequest request) async {
    final String path = _relative(request.uri.path);
    requests.add('${request.method} $path');
    authorizations.add(request.headers.value('authorization'));

    if (requireAuth &&
        request.headers.value('authorization') != _expectedAuth) {
      request.response.statusCode = 401;
      request.response.headers.set('www-authenticate', 'Basic realm="fake"');
      await request.response.close();
      return;
    }

    final int? forced = nextStatus;
    if (forced != null) {
      final String? location = nextLocation;
      nextStatus = null;
      nextLocation = null;
      request.response.statusCode = forced;
      if (location != null) {
        request.response.headers.set('location', location);
      }
      await request.response.close();
      return;
    }

    switch (request.method) {
      case 'OPTIONS':
        request.response.statusCode = 200;
        request.response.headers.set('dav', '1,2');
        await request.response.close();
      case 'MKCOL':
        await _mkcol(request, path);
      case 'PROPFIND':
        await _propfind(request, path);
      case 'PUT':
        await _put(request, path);
      case 'GET':
        await _get(request, path);
      case 'DELETE':
        await _delete(request, path);
      default:
        request.response.statusCode = 405;
        await request.response.close();
    }
  }

  Future<void> _mkcol(HttpRequest request, String path) async {
    if (path.isEmpty) {
      request.response.statusCode = 405;
      await request.response.close();
      return;
    }
    if (collections.contains(path) || files.containsKey(path)) {
      request.response.statusCode = 405;
      await request.response.close();
      return;
    }
    if (!collections.contains(_parentOf(path))) {
      request.response.statusCode = 409;
      await request.response.close();
      return;
    }
    collections.add(path);
    request.response.statusCode = 201;
    await request.response.close();
  }

  Future<void> _put(HttpRequest request, String path) async {
    final String body = await utf8.decodeStream(request);
    final String? ifMatch = request.headers.value('if-match');
    final String? ifNoneMatch = request.headers.value('if-none-match');
    final bool existing = files.containsKey(path);

    if (ifNoneMatch == '*' && existing) {
      request.response.statusCode = 412;
      await request.response.close();
      return;
    }
    if (ifMatch != null && ifMatch != _etag(path)) {
      request.response.statusCode = 412;
      await request.response.close();
      return;
    }
    if (!collections.contains(_parentOf(path))) {
      request.response.statusCode = 409;
      await request.response.close();
      return;
    }

    files[path] = body;
    _revisions[path] = (_revisions[path] ?? 0) + 1;
    request.response.statusCode = existing ? 204 : 201;
    final String? etag = _etag(path);
    if (etag != null) {
      request.response.headers.set('etag', etag);
    }
    await request.response.close();
  }

  Future<void> _get(HttpRequest request, String path) async {
    final String? body = files[path];
    if (body == null) {
      request.response.statusCode = 404;
      await request.response.close();
      return;
    }
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    final String? etag = _etag(path);
    if (etag != null) {
      request.response.headers.set('etag', etag);
    }
    request.response.write(body);
    await request.response.close();
  }

  Future<void> _delete(HttpRequest request, String path) async {
    final bool removed = files.remove(path) != null || collections.remove(path);
    request.response.statusCode = removed ? 204 : 404;
    await request.response.close();
  }

  Future<void> _propfind(HttpRequest request, String path) async {
    final bool isCollection = collections.contains(path);
    final bool isFile = files.containsKey(path);
    if (!isCollection && !isFile) {
      request.response.statusCode = 404;
      await request.response.close();
      return;
    }

    final String depth = request.headers.value('depth') ?? '1';
    final List<String> targets = <String>[path];
    if (isCollection && depth != '0') {
      targets.addAll(
        <String>[
          for (final String child in collections)
            if (child.isNotEmpty && _parentOf(child) == path) child,
          for (final String child in files.keys)
            if (_parentOf(child) == path) child,
        ]..sort(),
      );
    }

    final StringBuffer xml = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="utf-8"?>')
      ..writeln('<d:multistatus xmlns:d="DAV:">');
    for (final String target in targets) {
      final bool collection = collections.contains(target);
      xml
        ..writeln(' <d:response>')
        ..writeln(
          '  <d:href>${_hrefOf(target, collection: collection)}</d:href>',
        )
        ..writeln('  <d:propstat>')
        ..writeln('   <d:prop>');
      if (collection) {
        xml.writeln('    <d:resourcetype><d:collection/></d:resourcetype>');
      } else {
        xml.writeln('    <d:resourcetype/>');
        xml.writeln(
          '    <d:getcontentlength>${files[target]!.length}</d:getcontentlength>',
        );
        final String? etag = _etag(target);
        if (etag != null) {
          xml.writeln('    <d:getetag>$etag</d:getetag>');
        }
      }
      xml
        ..writeln(
          '    <d:getlastmodified>Mon, 03 Nov 2026 03:50:16 GMT</d:getlastmodified>',
        )
        ..writeln('   </d:prop>')
        ..writeln('   <d:status>HTTP/1.1 200 OK</d:status>')
        ..writeln('  </d:propstat>')
        ..writeln(' </d:response>');
    }
    xml.writeln('</d:multistatus>');

    request.response.statusCode = 207;
    request.response.headers.contentType = ContentType(
      'application',
      'xml',
      charset: 'utf-8',
    );
    request.response.write(xml.toString());
    await request.response.close();
  }

  String _relative(String uriPath) {
    const String prefix = '/dav/';
    if (uriPath == '/dav' || uriPath == '/dav/') {
      return '';
    }
    if (uriPath.startsWith(prefix)) {
      return uriPath.substring(prefix.length);
    }
    return uriPath.startsWith('/') ? uriPath.substring(1) : uriPath;
  }

  String _hrefOf(String path, {required bool collection}) {
    final String encoded = path
        .split('/')
        .where((String segment) => segment.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    if (path.isEmpty) {
      return '/dav/';
    }
    return '/dav/$encoded${collection ? '/' : ''}';
  }

  String? _etag(String path) {
    if (!exposeEtag) {
      return null;
    }
    final int? revision = _revisions[path];
    return revision == null ? null : '"$revision"';
  }

  static String _parentOf(String path) {
    final int slash = path.lastIndexOf('/');
    return slash < 0 ? '' : path.substring(0, slash);
  }
}
