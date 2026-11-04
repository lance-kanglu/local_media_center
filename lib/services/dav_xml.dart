import 'dart:io';

import 'package:flutter/foundation.dart';

/// PROPFIND 应答里的一个资源 (文件或目录)。
@immutable
class DavEntry {
  const DavEntry({
    required this.href,
    required this.path,
    required this.name,
    required this.isCollection,
    this.lastModified,
    this.contentLength,
    this.etag,
  });

  /// 服务器原样返回的 href，可能带百分号编码，也可能是绝对 URL。
  final String href;

  /// 解码后的路径部分 (去掉查询串与片段)。
  final String path;

  /// 路径的最后一段，已解码。目录的 href 通常以 `/` 结尾。
  final String name;

  final bool isCollection;
  final DateTime? lastModified;
  final int? contentLength;

  /// 原样保留引号，`If-Match` 要把它原样送回去。
  final String? etag;

  @override
  String toString() => 'DavEntry($path, collection: $isCollection)';
}

/// 应答不是 WebDAV 的多状态 XML 时抛出。
class DavFormatException implements Exception {
  const DavFormatException(this.message, {this.uri});

  final String message;

  /// 出问题的那个地址，由 `WebDavClient` 在抛出时补上 —— 错误行据此给用户指路。
  final Uri? uri;

  @override
  String toString() => message;
}

/// 解析 PROPFIND (`Depth: 0` / `1`) 的 multistatus 应答。
///
/// 只认四个字段：`href` / `getlastmodified` / `getcontentlength` / `getetag`，
/// 外加 `resourcetype` 里的 `collection`。**按本地名匹配**，前缀是什么都行 ——
/// Nextcloud 用 `d:`、群晖用 `D:`、坚果云用 `lp1:`，按前缀抠标签在第三台服务器
/// 上就会碎。
///
/// 没有 `<...multistatus>` 的应答 (典型是一张 HTML 错误页) 直接抛
/// [DavFormatException]：把它当成「空目录」会让首次同步拿 `If-None-Match: *`
/// 去撞一个其实存在的文件，然后卡在 412 里。
///
/// 解析成功到底同样要能分辨「目录里只有这么多」与「只解析到这么多」：报文在
/// `</multistatus>` 之前截断、有一个 `response` 没闭合、或者某条 `response` 没有
/// `href` (漏掉它等于静默丢一个文件)，一律抛 [DavFormatException]，而不是把已经
/// 攒下的半份列表交出去。
List<DavEntry> parseMultiStatus(String xml) {
  if (!xml.contains('multistatus')) {
    throw const DavFormatException('服务器返回的不是 WebDAV 的多状态应答');
  }

  final List<DavEntry> entries = <DavEntry>[];
  _EntryBuilder? current;
  final List<_Element> stack = <_Element>[];

  /// 见过 `</multistatus>` 或自闭合的 `<multistatus/>`：报文是完整的。
  bool closed = false;

  int index = 0;
  while (index < xml.length) {
    final int open = xml.indexOf('<', index);
    if (open < 0) {
      break;
    }
    if (open > index && stack.isNotEmpty) {
      stack.last.text.write(xml.substring(index, open));
    }

    if (xml.startsWith('<!--', open)) {
      final int end = xml.indexOf('-->', open);
      if (end < 0) {
        break;
      }
      index = end + 3;
      continue;
    }
    if (xml.startsWith('<![CDATA[', open)) {
      final int end = xml.indexOf(']]>', open);
      if (end < 0) {
        break;
      }
      if (stack.isNotEmpty) {
        stack.last.text.write(xml.substring(open + 9, end));
      }
      index = end + 3;
      continue;
    }
    if (xml.startsWith('<?', open) || xml.startsWith('<!', open)) {
      final int end = xml.indexOf('>', open);
      if (end < 0) {
        break;
      }
      index = end + 1;
      continue;
    }

    final int close = _tagEnd(xml, open);
    if (close < 0) {
      break;
    }
    final String raw = xml.substring(open + 1, close).trim();
    index = close + 1;

    if (raw.startsWith('/')) {
      final String name = _localName(raw.substring(1).trim());
      if (name.isEmpty) {
        continue;
      }
      // 容错：跳过没有闭合的空元素之后的多余闭合标签。
      final _Element? element = _pop(stack, name);
      if (element == null) {
        continue;
      }
      _applyElement(element, current);
      if (name == 'multistatus') {
        closed = true;
      }
      if (name == 'response') {
        if (current != null) {
          entries.add(current.build());
          current = null;
        }
      }
      continue;
    }

    final bool selfClosing = raw.endsWith('/');
    final String body = selfClosing ? raw.substring(0, raw.length - 1) : raw;
    final String name = _localName(body);
    if (name.isEmpty) {
      continue;
    }
    if (name == 'response') {
      current = _EntryBuilder();
    } else if (name == 'collection' && current != null) {
      current.isCollection = true;
    }

    if (selfClosing) {
      final _Element element = _Element(name);
      _applyElement(element, current);
      if (name == 'multistatus') {
        // `<d:multistatus/>` 是合法的空应答，与 `<d:multistatus></d:multistatus>`
        // 一样算完整。
        closed = true;
      }
      if (name == 'response' && current != null) {
        entries.add(current.build());
        current = null;
      }
    } else {
      stack.add(_Element(name));
    }
  }

  if (!closed) {
    throw _incomplete('应答在 </multistatus> 之前就结束了', entries.length, xml);
  }
  if (current != null) {
    throw _incomplete('最后一条 response 没有闭合', entries.length, xml);
  }
  final int missingHref = entries
      .where((DavEntry entry) => entry.href.trim().isEmpty)
      .length;
  if (missingHref > 0) {
    throw _incomplete('有 $missingHref 条 response 没有 href', entries.length, xml);
  }

  return List<DavEntry>.unmodifiable(entries);
}

/// 半份应答的异常：带「已解析几条」与报文开头，出错时不用再向用户要现场。
DavFormatException _incomplete(String reason, int parsed, String xml) {
  // 报文按空白压成一行再截 200 个「字符」(按码点取，不会把代理对劈成半个)。
  final String flat = xml.replaceAll(RegExp(r'\s+'), ' ').trim();
  final String head = flat.length <= 200
      ? flat
      : '${String.fromCharCodes(flat.runes.take(200))}...';
  return DavFormatException(
    'PROPFIND 应答不完整：$reason (已解析 $parsed 条；报文前 200 字符：$head)',
  );
}

void _applyElement(_Element element, _EntryBuilder? current) {
  if (current == null) {
    return;
  }
  final String text = _unescape(element.text.toString()).trim();
  switch (element.name) {
    case 'href':
      current.href = text;
    case 'getlastmodified':
      current.lastModified = _parseHttpDate(text);
    case 'getcontentlength':
      current.contentLength = int.tryParse(text);
    case 'getetag':
      current.etag = text.isEmpty ? null : text;
    case 'collection':
      current.isCollection = true;
  }
}

class _Element {
  _Element(this.name);

  final String name;
  final StringBuffer text = StringBuffer();
}

/// 弹出到同名的节点，返回它；找不到时返回 null (容忍错配的闭合标签)。
_Element? _pop(List<_Element> stack, String name) {
  for (int i = stack.length - 1; i >= 0; i--) {
    if (stack[i].name == name) {
      final _Element element = stack[i];
      stack.removeRange(i, stack.length);
      return element;
    }
  }
  return null;
}

class _EntryBuilder {
  String href = '';
  bool isCollection = false;
  DateTime? lastModified;
  int? contentLength;
  String? etag;

  DavEntry build() {
    final String path = _hrefPath(href);
    final List<String> segments = path
        .split('/')
        .where((String segment) => segment.isNotEmpty)
        .toList(growable: false);
    return DavEntry(
      href: href,
      path: path,
      name: segments.isEmpty ? '' : segments.last,
      isCollection: isCollection || path.endsWith('/'),
      lastModified: lastModified,
      contentLength: contentLength,
      etag: etag,
    );
  }
}

/// 找到标签的 `>`，跳过属性值里的尖括号。
int _tagEnd(String xml, int open) {
  int i = open + 1;
  String? quote;
  while (i < xml.length) {
    final String char = xml[i];
    if (quote != null) {
      if (char == quote) {
        quote = null;
      }
    } else if (char == '"' || char == "'") {
      quote = char;
    } else if (char == '>') {
      return i;
    }
    i++;
  }
  return -1;
}

/// 取 `prefix:name` 里的 `name`；带属性时先截到第一个空白。
String _localName(String tag) {
  int end = tag.length;
  for (int i = 0; i < tag.length; i++) {
    if (tag[i].trim().isEmpty) {
      end = i;
      break;
    }
  }
  final String head = tag.substring(0, end);
  final int colon = head.lastIndexOf(':');
  return colon < 0 ? head : head.substring(colon + 1);
}

String _hrefPath(String href) {
  if (href.isEmpty) {
    return '';
  }
  String value = href;
  final int fragment = value.indexOf('#');
  if (fragment >= 0) {
    value = value.substring(0, fragment);
  }
  final int query = value.indexOf('?');
  if (query >= 0) {
    value = value.substring(0, query);
  }
  try {
    final Uri uri = Uri.parse(value);
    if (uri.hasScheme) {
      value = uri.path;
    }
  } on FormatException {
    // 解析不了就按原串处理，反正最后只用它的末段。
  }
  try {
    return Uri.decodeComponent(value);
  } on Object {
    return value;
  }
}

DateTime? _parseHttpDate(String value) {
  if (value.isEmpty) {
    return null;
  }
  try {
    return HttpDate.parse(value);
  } on Object {
    return null;
  }
}

String _unescape(String value) {
  if (!value.contains('&')) {
    return value;
  }
  return value.replaceAllMapped(RegExp(r'&(#[xX]?[0-9a-fA-F]+|[a-zA-Z]+);'), (
    Match match,
  ) {
    final String entity = match.group(1)!;
    switch (entity) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
    }
    if (entity.startsWith('#x') || entity.startsWith('#X')) {
      final int? code = int.tryParse(entity.substring(2), radix: 16);
      return _codePointToString(code) ?? match.group(0)!;
    }
    if (entity.startsWith('#')) {
      final int? code = int.tryParse(entity.substring(1));
      return _codePointToString(code) ?? match.group(0)!;
    }
    return match.group(0)!;
  });
}

/// 数字字符引用 → 字符；不是一个能编码的码点时返回 null (调用方保留原样)。
///
/// 走 `String.fromCharCodes` 而不是 `String.fromCharCode`：后者只收 16 位，非 BMP
/// 的码点 (`&#x1F600;` 这类表情) 会被截成半个代理对，文件名里出现几个方块或乱码。
/// 代理区单独出现的码点与超过 U+10FFFF 的值都不是合法字符，留给调用方原样返回 ——
/// 服务器写坏了不该让整条应答解析失败，但也不该拼出一个非法字符串。
String? _codePointToString(int? code) {
  if (code == null || code < 0 || code > 0x10FFFF) {
    return null;
  }
  if (code >= 0xD800 && code <= 0xDFFF) {
    return null;
  }
  return String.fromCharCodes(<int>[code]);
}
