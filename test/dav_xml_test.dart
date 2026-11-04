import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/dav_xml.dart';

void main() {
  group('三种服务器前缀', () {
    test('Nextcloud 的 d: 前缀', () {
      const String xml =
          '<?xml version="1.0"?>'
          '<d:multistatus xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns">'
          '<d:response>'
          '<d:href>/remote.php/dav/files/user/local_media_center/config.json</d:href>'
          '<d:propstat><d:prop>'
          '<d:getlastmodified>Mon, 03 Nov 2026 03:50:16 GMT</d:getlastmodified>'
          '<d:getetag>&quot;5f2c&quot;</d:getetag>'
          '<d:getcontentlength>1024</d:getcontentlength>'
          '<d:resourcetype/>'
          '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
          '</d:response>'
          '</d:multistatus>';

      final List<DavEntry> entries = parseMultiStatus(xml);
      expect(entries, hasLength(1));
      final DavEntry entry = entries.single;
      expect(
        entry.path,
        '/remote.php/dav/files/user/local_media_center/config.json',
      );
      expect(entry.name, 'config.json');
      expect(entry.isCollection, isFalse);
      expect(entry.contentLength, 1024);
      // 实体解码：`&quot;` 要还原成引号，If-Match 要原样送回去。
      expect(entry.etag, '"5f2c"');
      expect(entry.lastModified?.toUtc().year, 2026);
    });

    test('群晖的 D: 前缀与自闭合 collection', () {
      const String xml =
          '<D:multistatus xmlns:D="DAV:">'
          '<D:response>'
          '<D:href>/LMC/versions/</D:href>'
          '<D:propstat><D:prop>'
          '<D:resourcetype><D:collection/></D:resourcetype>'
          '</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>'
          '</D:response>'
          '</D:multistatus>';

      final DavEntry entry = parseMultiStatus(xml).single;
      expect(entry.path, '/LMC/versions/');
      expect(entry.name, 'versions');
      expect(entry.isCollection, isTrue);
    });

    test('坚果云的 lp1: 前缀与百分号编码的中文名', () {
      const String xml =
          '<lp1:multistatus xmlns:lp1="DAV:">'
          '<lp1:response>'
          '<lp1:href>/dav/LMC/%E4%B8%AD%E6%96%87.json</lp1:href>'
          '<lp1:propstat><lp1:prop>'
          '<lp1:getcontentlength>7</lp1:getcontentlength>'
          '<lp1:getetag>"abc"</lp1:getetag>'
          '</lp1:prop><lp1:status>HTTP/1.1 200 OK</lp1:status></lp1:propstat>'
          '</lp1:response>'
          '</lp1:multistatus>';

      final DavEntry entry = parseMultiStatus(xml).single;
      expect(entry.name, '中文.json');
      expect(entry.etag, '"abc"');
    });
  });

  group('href 的三种形态', () {
    test('绝对 URL 只取路径', () {
      const String xml =
          '<d:multistatus xmlns:d="DAV:"><d:response>'
          '<d:href>https://dav.jianguoyun.com/dav/LMC/config.json?x=1</d:href>'
          '</d:response></d:multistatus>';

      final DavEntry entry = parseMultiStatus(xml).single;
      expect(entry.path, '/dav/LMC/config.json');
      expect(entry.name, 'config.json');
    });

    test('href 里的 &amp; 会被还原', () {
      const String xml =
          '<d:multistatus xmlns:d="DAV:"><d:response>'
          '<d:href>/dav/LMC/a&amp;b.json</d:href>'
          '</d:response></d:multistatus>';

      expect(parseMultiStatus(xml).single.name, 'a&b.json');
    });
  });

  group('边界', () {
    test('空的 multistatus 返回空表', () {
      expect(parseMultiStatus('<d:multistatus xmlns:d="DAV:"/>'), isEmpty);
    });

    test('HTML 错误页直接抛异常，不当成空目录', () {
      expect(
        () => parseMultiStatus('<html><body>404 Not Found</body></html>'),
        throwsA(isA<DavFormatException>()),
      );
    });

    test('数字字符引用能解出非 BMP 码点，不被截成半个代理对', () {
      // 只看 16 位的 String.fromCharCode 会把 &#x1F600; 截坏，文件名成乱码。
      const String xml =
          '<d:multistatus xmlns:d="DAV:"><d:response>'
          '<d:href>/LMC/%F0%9F%98%80.json</d:href>'
          '<d:propstat><d:prop>'
          '<d:getetag>&#x1F600;&#128512;</d:getetag>'
          '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
          '</d:response></d:multistatus>';

      final DavEntry entry = parseMultiStatus(xml).single;
      expect(entry.name, '😀.json');
      // 十六进制与十进制两种写法都要还原成同一个码点，实际是两个字素。
      expect(entry.etag!.runes.toList(), <int>[0x1F600, 0x1F600]);
    });

    test('写坏的字符引用原样保留，不拼出非法字符串', () {
      // 超出 U+10FFFF 与裸代理区都不是合法码点：保留原文，别让整条应答解析失败。
      const String xml =
          '<d:multistatus xmlns:d="DAV:"><d:response>'
          '<d:href>/LMC/a.json</d:href>'
          '<d:propstat><d:prop>'
          '<d:getetag>&#x110000;&#xD800;</d:getetag>'
          '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
          '</d:response></d:multistatus>';

      expect(parseMultiStatus(xml).single.etag, '&#x110000;&#xD800;');
    });

    test('没有命名空间前缀的裸标签也能解析', () {
      const String xml =
          '<multistatus xmlns="DAV:"><response><href>/LMC/</href>'
          '<resourcetype><collection/></resourcetype>'
          '</response></multistatus>';

      final DavEntry entry = parseMultiStatus(xml).single;
      expect(entry.name, 'LMC');
      expect(entry.isCollection, isTrue);
    });

    // 半份应答必须当失败：静默返回「解析到的那几条」会让同步以为云端只剩这些，
    // 然后拿它做三路合并 —— 用户看到的是云端文件凭空消失。
    test('报文在 </multistatus> 之前截断时抛异常，带已解析条数与报文开头', () {
      const String xml =
          '<d:multistatus xmlns:d="DAV:">'
          '<d:response><d:href>/LMC/a.json</d:href></d:response>'
          '<d:response><d:href>/LMC/b.json</d:href></d:respo';

      expect(
        () => parseMultiStatus(xml),
        throwsA(
          isA<DavFormatException>().having(
            (DavFormatException error) => error.message,
            'message',
            allOf(
              contains('已解析 1 条'),
              contains('报文前 200 字符'),
              contains('/LMC/a.json'),
            ),
          ),
        ),
      );
    });

    test('只有半个 response (multistatus 已闭合) 时抛异常', () {
      const String xml =
          '<d:multistatus xmlns:d="DAV:">'
          '<d:response><d:href>/LMC/a.json</d:href>'
          '</d:multistatus>';

      expect(
        () => parseMultiStatus(xml),
        throwsA(
          isA<DavFormatException>().having(
            (DavFormatException error) => error.message,
            'message',
            contains('没有闭合'),
          ),
        ),
      );
    });

    test('response 缺 href 时抛异常，不静默丢一条', () {
      const String xml =
          '<d:multistatus xmlns:d="DAV:">'
          '<d:response><d:propstat><d:prop/></d:propstat></d:response>'
          '</d:multistatus>';

      expect(
        () => parseMultiStatus(xml),
        throwsA(
          isA<DavFormatException>().having(
            (DavFormatException error) => error.message,
            'message',
            allOf(contains('1 条 response 没有 href'), contains('已解析 1 条')),
          ),
        ),
      );
    });
  });
}
