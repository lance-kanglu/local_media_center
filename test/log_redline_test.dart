import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/dav_xml.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/sync_engine.dart';
import 'package:local_media_center/services/sync_store.dart';
import 'package:local_media_center/services/webdav_client.dart';
import 'package:local_media_center/utils/app_log.dart';
import 'package:local_media_center/utils/app_paths.dart';

import 'fake_webdav_server.dart';

/// 让「写历史版本失败」那条日志真的跑一次：这一轮若一行都没写，「日志里没有
/// 凭据」就成了空断言。真实客户端 (含 Authorization 头) 由 [inner] 负责。
class _FailVersionWriteDav implements DavTransport {
  _FailVersionWriteDav(this.inner);

  final DavTransport inner;

  @override
  Future<DavResponse?> get(String path) => inner.get(path);

  @override
  Future<DavResponse> put(
    String path,
    String body, {
    String? ifMatch,
    String? ifNoneMatch,
  }) {
    if (path.contains('/versions/')) {
      throw const DavException('历史版本写入被拒绝 (测试注入)');
    }
    return inner.put(path, body, ifMatch: ifMatch, ifNoneMatch: ifNoneMatch);
  }

  @override
  Future<void> delete(String path) => inner.delete(path);

  @override
  Future<List<DavEntry>> list(String path) => inner.list(path);

  @override
  Future<void> ensureCollection(String path) => inner.ensureCollection(path);

  @override
  Future<bool> exists(String path) => inner.exists(path);

  @override
  void close() => inner.close();
}

/// 凭据红线：日志里不许出现 `sync.json` 的内容、账号密码与 `Authorization` 头。
///
/// 前端到真 HTTP 服务器跑一轮同步 (凭据真的在内存与请求头里)，再检查整份日志。
void main() {
  late Directory directory;
  late FakeWebDavServer server;
  late WebDavClient client;
  late SyncStore store;

  const String username = 'redline-user';
  const String password = 'redline-secret';
  const String deviceId = 'redline-device';

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('lmc_redline_');
    AppPaths.debugSetDataDirectory(directory);
    AppLog.debugSetEnabled(true);
    server = await FakeWebDavServer.start();
    server.username = username;
    server.password = password;
    client = WebDavClient(
      baseUri: server.baseUri,
      username: username,
      password: password,
    );
    store = SyncStore(overrideDirectory: directory);
  });

  tearDown(() async {
    client.close();
    await server.close();
    AppLog.debugSetEnabled(false);
    AppPaths.debugSetDataDirectory(null);
    directory.deleteSync(recursive: true);
  });

  test('跑一轮同步后，日志里没有账号、密码、Authorization 与 sync.json 内容', () async {
    final SyncConfig config = SyncConfig(
      deviceId: deviceId,
      enabled: true,
      baseUrl: server.baseUri.toString(),
      username: username,
      password: password,
      folder: 'LMC',
    );
    // 凭据确实在盘上 (sync.json 是明文设计)，否则这条红线只是空断言。
    await store.saveConfig(config);
    final String syncJson = store.resolveConfigFile().readAsStringSync();
    expect(syncJson, contains(password));

    final SyncEngine engine = SyncEngine(
      config: config,
      store: store,
      dav: _FailVersionWriteDav(client),
      readSettings: () => const AppSettings(),
      applySettings: (AppSettings _) async {},
    );
    final SyncOutcome outcome = await engine.run();
    expect(outcome.failed, isFalse);

    final String log = AppLog.resolveFile().readAsStringSync();
    // 这条日志证明上面那一轮确实走到了会写日志的分支。
    expect(log, contains('写历史版本失败'));

    expect(log, isNot(contains(username)));
    expect(log, isNot(contains(password)));
    expect(
      log,
      isNot(contains(base64Encode(utf8.encode('$username:$password')))),
      reason: 'Authorization 头是 Basic + base64，那一串同样不许出现',
    );
    expect(log.toLowerCase(), isNot(contains('authorization')));
    // sync.json 的整份内容 (含明文密码与设备 id) 也不许漏进日志。
    expect(log, isNot(contains(syncJson)));
    expect(log, isNot(contains(deviceId)));
  });
}
