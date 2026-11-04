import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/dav_xml.dart';
import 'package:local_media_center/services/webdav_client.dart';

import 'fake_webdav_server.dart';

void main() {
  late FakeWebDavServer server;
  late WebDavClient client;

  setUp(() async {
    server = await FakeWebDavServer.start();
    server.collections.add('LMC');
    client = WebDavClient(
      baseUri: server.baseUri,
      username: 'user',
      password: 'pass',
    );
  });

  tearDown(() async {
    client.close();
    await server.close();
  });

  test('PUT 之后能读回来，ETag 原样带回', () async {
    final DavResponse put = await client.put('LMC/config.json', '{"a":1}');
    expect(put.ok, isTrue);
    expect(put.etag, '"1"');

    final DavResponse? got = await client.get('LMC/config.json');
    expect(got?.body, '{"a":1}');
    expect(got?.etag, '"1"');
  });

  test('文件不存在时 GET 返回 null', () async {
    expect(await client.get('LMC/missing.json'), isNull);
  });

  test('409 也当「还没有」：首次同步前整条路径都不存在', () async {
    // 坚果云实测：不存在的路径 (不管父目录在不在) 一律回 409，不是 404。
    server.nextStatus = 409;
    expect(await client.get('LMC/config.json'), isNull);

    server.nextStatus = 409;
    expect(await client.exists('LMC'), isFalse);

    server.nextStatus = 409;
    expect(await client.list('LMC/versions'), isEmpty);
  });

  test('认证失败给出中文原因', () async {
    final WebDavClient wrong = WebDavClient(
      baseUri: server.baseUri,
      username: 'user',
      password: 'wrong',
    );
    await expectLater(
      wrong.get('LMC/config.json'),
      throwsA(
        isA<DavException>()
            .having(
              (DavException error) => error.message,
              'message',
              contains('账号或应用密码不对'),
            )
            // 错误行要能指到具体地址：异常把这次请求的 URL 一并带出来。
            .having(
              (DavException error) => error.uri?.path ?? '',
              'uri.path',
              endsWith('/LMC/config.json'),
            ),
      ),
    );
    wrong.close();
  });

  test('列目录时去掉目录自身，子项按服务器顺序返回', () async {
    await client.put('LMC/a.json', '1');
    await client.put('LMC/b.json', '2');

    final List<DavEntry> entries = await client.list('LMC');
    expect(entries.map((DavEntry entry) => entry.name), <String>[
      'a.json',
      'b.json',
    ]);
  });

  test('目录不存在时列目录返回空表', () async {
    expect(await client.list('Nope'), isEmpty);
  });

  test('ensureCollection 逐段创建，重复调用不报错', () async {
    await client.ensureCollection('LMC/versions');
    expect(server.collections, containsAll(<String>['LMC', 'LMC/versions']));

    await client.ensureCollection('LMC/versions');
    expect(server.collections, contains('LMC/versions'));
  });

  test('If-Match 对不上时返回 412 而不是抛异常', () async {
    await client.put('LMC/config.json', 'v1');

    final DavResponse stale = await client.put(
      'LMC/config.json',
      'v2',
      ifMatch: '"999"',
    );
    expect(stale.conflict, isTrue);
    expect(server.files['LMC/config.json'], 'v1');
  });

  test('If-None-Match: * 在文件已存在时回 412', () async {
    final DavResponse created = await client.put(
      'LMC/config.json',
      'v1',
      ifNoneMatch: '*',
    );
    expect(created.ok, isTrue);

    final DavResponse again = await client.put(
      'LMC/config.json',
      'v2',
      ifNoneMatch: '*',
    );
    expect(again.conflict, isTrue);
  });

  test('301 重定向保留方法与请求体', () async {
    server.nextStatus = 301;
    server.nextLocation = '/dav/LMC/moved.json';

    final DavResponse response = await client.put(
      'LMC/original.json',
      'payload',
    );
    expect(response.ok, isTrue);
    expect(server.files['LMC/moved.json'], 'payload');
    expect(
      server.requests,
      containsAll(<String>['PUT LMC/original.json', 'PUT LMC/moved.json']),
    );
    // 同源跳转照常带认证头：只是路径变了，服务器还是那一个。
    expect(server.authorizations, everyElement(isNotNull));
  });

  test('跨源跳转不再带认证头，请求照常完成', () async {
    // 另一个端口的服务器 = 另一个源：它是另一个服务，不该收到账号密码。
    final FakeWebDavServer other = await FakeWebDavServer.start();
    other.requireAuth = false;
    other.collections.add('LMC');
    other.files['LMC/x.json'] = 'from-other';
    addTearDown(other.close);

    server.nextStatus = 302;
    server.nextLocation = other.baseUri.resolve('LMC/x.json').toString();

    final DavResponse? got = await client.get('LMC/x.json');
    expect(got?.body, 'from-other');
    expect(other.authorizations.single, isNull, reason: '跨源那一跳不许带认证头');
    expect(server.authorizations.single, isNotNull, reason: '第一跳仍是同源，照常带');
  });

  test('跨源跳转后被拒时，错误说明这是跳转造成的', () async {
    final FakeWebDavServer other = await FakeWebDavServer.start();
    addTearDown(other.close);

    server.nextStatus = 301;
    server.nextLocation = other.baseUri.toString();

    await expectLater(
      client.exists('LMC'),
      throwsA(
        isA<DavException>()
            .having(
              (DavException error) => error.message,
              'message',
              contains('跳转'),
            )
            .having((DavException error) => error.status, 'status', 401),
      ),
    );
    expect(other.authorizations.single, isNull);
  });

  test('服务器不给 ETag 时也能正常读写', () async {
    server.exposeEtag = false;

    final DavResponse put = await client.put('LMC/config.json', 'x');
    expect(put.etag, isNull);
    final DavResponse? got = await client.get('LMC/config.json');
    expect(got?.etag, isNull);
    expect(got?.body, 'x');
  });

  test('删除不存在的文件不报错', () async {
    await client.delete('LMC/missing.json');
  });

  test('baseUrl 末尾没有斜杠时自动补上', () {
    final WebDavClient noSlash = WebDavClient(
      baseUri: Uri.parse('http://127.0.0.1:${server.baseUri.port}/dav'),
    );
    expect(
      noSlash.resolve('LMC/config.json').toString(),
      endsWith('/dav/LMC/config.json'),
    );
    noSlash.close();
  });

  test('状态码翻译成人话', () {
    expect(describeDavStatus(401), '账号或应用密码不对');
    expect(describeDavStatus(405), contains('不支持 WebDAV'));
    expect(describeDavStatus(500), contains('HTTP 500'));
    expect(describeDavStatus(403, action: '上传'), startsWith('上传失败：'));
  });
}
