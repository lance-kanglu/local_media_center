import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/sync_snapshot.dart';
import 'package:local_media_center/models/watched_mark.dart';
import 'package:local_media_center/services/sync_store.dart';

void main() {
  late Directory directory;
  late SyncStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('lmc_sync_store_');
    store = SyncStore(overrideDirectory: directory);
  });

  tearDown(() async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  group('配置读写', () {
    test('首次读取拿到默认值，设备 id 已经生成', () async {
      final SyncConfig config = await store.loadConfig();

      expect(config.enabled, isFalse);
      expect(config.baseUrl, isEmpty);
      expect(config.folder, SyncConfig.defaultFolder);
      expect(config.categories, SyncConfig.defaultCategories);
      expect(config.deviceId, hasLength(6));
      expect(config.active, isFalse);
    });

    test('保存后原样读回来', () async {
      await store.saveConfig(
        const SyncConfig(
          deviceId: 'abc123',
          enabled: true,
          baseUrl: 'https://dav.jianguoyun.com/dav/',
          username: 'me@example.com',
          password: '应用密码',
          folder: 'LMC',
          categories: <SyncCategory>{
            SyncCategory.watched,
            SyncCategory.favorites,
          },
          certificateSha256: 'ab12',
        ),
      );

      final SyncConfig loaded = await store.loadConfig();
      expect(loaded.deviceId, 'abc123');
      expect(loaded.enabled, isTrue);
      expect(loaded.baseUrl, 'https://dav.jianguoyun.com/dav/');
      expect(loaded.username, 'me@example.com');
      expect(loaded.password, '应用密码');
      expect(loaded.folder, 'LMC');
      expect(loaded.categories, <SyncCategory>{
        SyncCategory.watched,
        SyncCategory.favorites,
      });
      expect(loaded.certificateSha256, 'ab12');
      expect(loaded.active, isTrue);
    });

    test('保存空设备 id 时自动生成并落盘', () async {
      await store.saveConfig(const SyncConfig(enabled: true));

      final SyncConfig loaded = await store.loadConfig();
      expect(loaded.deviceId, hasLength(6));
      expect(loaded.deviceId, isNotEmpty);
    });

    test('主文件损坏时从备份读回上一份', () async {
      await store.saveConfig(
        const SyncConfig(baseUrl: 'https://a.example/dav/', username: 'old'),
      );
      await store.saveConfig(
        const SyncConfig(baseUrl: 'https://b.example/dav/', username: 'new'),
      );
      // 现在主文件是 new、备份是 old：写坏主文件，应当从备份恢复。
      await store.resolveConfigFile().writeAsString('{ 这不是 JSON');

      final SyncConfig loaded = await store.loadConfig();
      expect(loaded.username, 'old');
    });

    test('主文件与备份都坏掉时按默认值继续，不抛异常', () async {
      await store.resolveConfigFile().writeAsString('坏');
      await File('${store.resolveConfigFile().path}.bak').writeAsString('也坏');

      final SyncConfig loaded = await store.loadConfig();
      expect(loaded.enabled, isFalse);
      expect(loaded.baseUrl, isEmpty);
    });

    test('主文件与备份都坏掉时，从临时文件读回最后一次保存', () async {
      // 写盘走到一半被打断的形态：主文件与备份都坏了，新内容还在 .tmp 里。
      await store.resolveConfigFile().writeAsString('坏');
      await File('${store.resolveConfigFile().path}.bak').writeAsString('也坏');
      await File('${store.resolveConfigFile().path}.tmp').writeAsString(
        jsonEncode(
          const SyncConfig(username: 'rescued', password: 'pw').toJson(),
        ),
      );

      final SyncConfig loaded = await store.loadConfig();
      expect(loaded.username, 'rescued');
      expect(loaded.password, 'pw');
    });

    test('分类全关与「没选过」是两回事', () async {
      await store.saveConfig(const SyncConfig(categories: <SyncCategory>{}));
      expect((await store.loadConfig()).categories, isEmpty);
      expect((await store.loadConfig()).active, isFalse);
    });
  });

  group('同步状态', () {
    test('基准快照与原样往返', () async {
      final SyncState state = SyncState(
        etag: 'abcdef',
        revision: 3,
        lastSyncedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        base: SyncSnapshot(
          categories: const <SyncCategory>{SyncCategory.watched},
          watched: <WatchedMark>[
            WatchedMark(
              hash: 'h1',
              markedAt: DateTime.fromMillisecondsSinceEpoch(1000),
              label: '作品 · 第 1 集',
            ),
          ],
        ),
      );
      await store.saveState(state);

      final SyncState loaded = await store.loadState();
      expect(loaded.etag, 'abcdef');
      expect(loaded.revision, 3);
      expect(loaded.lastSyncedAt?.millisecondsSinceEpoch, 1700000000000);
      expect(loaded.base?.watched.single.hash, 'h1');
    });

    test('没有状态文件时是空状态', () async {
      final SyncState state = await store.loadState();
      expect(state.base, isNull);
      expect(state.etag, isEmpty);
      expect(state.revision, 0);
    });

    test('基准读不出来时按「从未同步」处理，时间戳还留着', () async {
      await store.resolveStateFile().writeAsString(
        '{"version":1,"revision":4,"lastSyncedAt":1700000000000,'
        '"base":{"schema":99,"app":"local_media_center"}}',
      );

      final SyncState state = await store.loadState();
      expect(state.base, isNull);
      expect(state.revision, 4);
      expect(state.lastSyncedAt?.millisecondsSinceEpoch, 1700000000000);
    });

    test('clearState 之后没有基准', () async {
      await store.saveState(
        SyncState(
          base: SyncSnapshot(
            categories: const <SyncCategory>{SyncCategory.favorites},
            favorites: const <String>['A'],
          ),
        ),
      );
      await store.clearState();
      expect((await store.loadState()).base, isNull);
    });
  });

  test('toString 不把密码打出来，但 toJson 仍要写全', () {
    // 调试打印、异常信息里出现的是 toString；持久化靠 toJson。前者遮住，
    // 后者一个字都不能少，否则重启后密码就没了。
    const SyncConfig config = SyncConfig(
      baseUrl: 'https://dav.example.com/dav/',
      username: 'me',
      password: 's3cret',
      folder: 'LMC',
    );
    expect(config.toString(), isNot(contains('s3cret')));
    expect(config.toString(), contains('***'));
    expect(config.toString(), contains('https://dav.example.com/dav/'));
    expect(config.toJson()['password'], 's3cret');

    expect(
      const SyncConfig(username: 'me').toString(),
      contains('password: empty'),
      reason: '没设密码时也要在打印里看得见「这一项是空的」',
    );
  });

  group('规范化', () {
    test('地址：补协议、补结尾斜杠', () {
      expect(
        SyncConfig.normalizeBaseUrl('dav.jianguoyun.com/dav'),
        'https://dav.jianguoyun.com/dav/',
      );
      expect(
        SyncConfig.normalizeBaseUrl('https://nas.local:5006/dav'),
        'https://nas.local:5006/dav/',
      );
      expect(SyncConfig.normalizeBaseUrl('  '), '');
    });

    test('子目录：去首尾斜杠、统一分隔符、剔除 ..', () {
      expect(SyncConfig.normalizeFolder('/LMC/'), 'LMC');
      expect(SyncConfig.normalizeFolder(r'LMC\versions'), 'LMC/versions');
      expect(SyncConfig.normalizeFolder('./LMC//versions/'), 'LMC/versions');
      expect(SyncConfig.normalizeFolder(''), SyncConfig.defaultFolder);
      expect(SyncConfig.normalizeFolder('..'), SyncConfig.defaultFolder);
    });

    test('地址、子目录或账号变了就是另一个云端位置', () {
      const SyncConfig base = SyncConfig(
        baseUrl: 'https://dav.jianguoyun.com/dav/',
        username: 'me@example.com',
        folder: 'LMC',
      );
      expect(base.sameTarget(base.copyWith(enabled: true)), isTrue);
      expect(base.sameTarget(base.copyWith(folder: 'other')), isFalse);
      expect(
        base.sameTarget(base.copyWith(username: 'other@example.com')),
        isFalse,
      );
      expect(
        base.sameTarget(base.copyWith(baseUrl: 'https://nas.local/dav/')),
        isFalse,
      );
    });
  });
}
