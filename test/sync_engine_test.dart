import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/sync_snapshot.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/models/watched_mark.dart';
import 'package:local_media_center/services/dav_xml.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/sync_engine.dart';
import 'package:local_media_center/services/sync_store.dart';
import 'package:local_media_center/services/webdav_client.dart';

/// 内存版 WebDAV：比真服务器更严格地实现 `If-Match` 与 ETag，专门用来逼出
/// 「另一个设备刚写过」这条路径。
class _MemoryDav implements DavTransport {
  final Map<String, String> files = <String, String>{};
  final Map<String, String> etags = <String, String>{};
  final Set<String> collections = <String>{'LMC', 'LMC/versions'};

  /// 收到过的动作，形如 `PUT LMC/config.json`。
  final List<String> calls = <String>[];

  int _tick = 0;

  /// 下一次往 config.json 写入时回 412，模拟并发。
  bool conflictOnce = false;

  /// 下一次读文件时抛错，模拟网络断掉。
  bool failNextGet = false;

  void writeRemote(String path, String body) {
    files[path] = body;
    etags[path] = '"${++_tick}"';
  }

  @override
  Future<DavResponse?> get(String path) async {
    calls.add('GET $path');
    if (failNextGet) {
      failNextGet = false;
      throw const DavException('连不上服务器 (测试注入)');
    }
    final String? body = files[path];
    if (body == null) {
      return null;
    }
    return DavResponse(
      status: 200,
      body: body,
      headers: <String, String>{'etag': etags[path]!},
    );
  }

  @override
  Future<DavResponse> put(
    String path,
    String body, {
    String? ifMatch,
    String? ifNoneMatch,
  }) async {
    calls.add('PUT $path');
    if (conflictOnce && path.endsWith('config.json')) {
      conflictOnce = false;
      return const DavResponse(
        status: 412,
        body: '',
        headers: <String, String>{},
      );
    }
    final bool existing = files.containsKey(path);
    if (ifNoneMatch == '*' && existing) {
      return const DavResponse(
        status: 412,
        body: '',
        headers: <String, String>{},
      );
    }
    if (ifMatch != null && ifMatch != (etags[path] ?? '')) {
      return const DavResponse(
        status: 412,
        body: '',
        headers: <String, String>{},
      );
    }
    files[path] = body;
    etags[path] = '"${++_tick}"';
    return DavResponse(
      status: existing ? 204 : 201,
      body: '',
      headers: <String, String>{'etag': etags[path]!},
    );
  }

  @override
  Future<void> delete(String path) async {
    calls.add('DELETE $path');
    files.remove(path);
  }

  @override
  Future<List<DavEntry>> list(String path) async {
    calls.add('LIST $path');
    final String prefix = '$path/';
    return <DavEntry>[
      for (final String entry in files.keys)
        if (entry.startsWith(prefix) &&
            !entry.substring(prefix.length).contains('/'))
          DavEntry(
            href: '/$entry',
            path: '/$entry',
            name: entry.substring(prefix.length),
            isCollection: false,
          ),
    ];
  }

  @override
  Future<void> ensureCollection(String path) async {
    calls.add('MKCOL $path');
    collections.add(path);
  }

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  void close() {}
}

class _MemoryStore extends SyncStore {
  SyncState state = const SyncState();

  @override
  Future<SyncState> loadState() async => state;

  @override
  Future<void> saveState(SyncState value) async {
    state = value;
  }
}

const Set<SyncCategory> _all = <SyncCategory>{
  SyncCategory.watched,
  SyncCategory.favorites,
  SyncCategory.tagKnowledge,
  SyncCategory.namingRules,
};

SyncConfig _config({Set<SyncCategory>? categories}) {
  return SyncConfig(
    deviceId: 'dev001',
    enabled: true,
    baseUrl: 'https://example.com/dav/',
    username: 'u',
    password: 'p',
    folder: 'LMC',
    categories: categories ?? SyncConfig.defaultCategories,
  );
}

AppSettings _settings({
  List<String> watched = const <String>[],
  List<String> favorites = const <String>[],
  TagKnowledge tagKnowledge = const TagKnowledge(),
  NamingRules namingRules = const NamingRules(),
}) {
  return AppSettings(
    watched: <WatchedMark>[
      for (final String hash in watched)
        WatchedMark(
          hash: hash,
          markedAt: DateTime.fromMillisecondsSinceEpoch(1000),
        ),
    ],
    favorites: favorites,
    tagKnowledge: tagKnowledge,
    namingRules: namingRules,
  );
}

SyncSnapshot _remote({
  Set<SyncCategory>? categories,
  List<String> watched = const <String>[],
  List<String> favorites = const <String>[],
  TagKnowledge tagKnowledge = const TagKnowledge(),
  NamingRules namingRules = const NamingRules(),
  int revision = 5,
}) {
  return SyncSnapshot.fromSettings(
    _settings(
      watched: watched,
      favorites: favorites,
      tagKnowledge: tagKnowledge,
      namingRules: namingRules,
    ),
    categories ?? _all,
  ).stamped(revision: revision, at: DateTime.utc(2026, 1, 1), device: 'other');
}

class _Harness {
  _Harness({SyncConfig? config, AppSettings? settings})
    : config = config ?? _config(),
      settings = settings ?? const AppSettings();

  SyncConfig config;
  AppSettings settings;
  final _MemoryDav dav = _MemoryDav();
  final _MemoryStore store = _MemoryStore();
  int applies = 0;

  DateTime now = DateTime.utc(2026, 11, 3, 4, 0, 0);

  Future<SyncOutcome> run() {
    return SyncEngine(
      config: config,
      store: store,
      dav: dav,
      readSettings: () => settings,
      applySettings: (AppSettings next) async {
        settings = next;
        applies++;
      },
      now: () => now,
    ).run();
  }

  SyncSnapshot? get cloud {
    final String? body = dav.files['LMC/config.json'];
    return body == null ? null : SyncSnapshot.decode(body);
  }

  List<String> get cloudHashes => <String>[
    for (final WatchedMark mark in cloud?.watched ?? const <WatchedMark>[])
      mark.hash,
  ];

  List<String> get localHashes => <String>[
    for (final WatchedMark mark in settings.watched) mark.hash,
  ];

  int get versionCount => dav.files.keys
      .where((String path) => path.startsWith('LMC/versions/'))
      .length;
}

void main() {
  test('云端还没有配置时直接把本地传上去', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.uploaded);
    expect(harness.cloudHashes, <String>['h1']);
    expect(harness.versionCount, 1);
    expect(harness.store.state.base?.watched.single.hash, 'h1');
    expect(harness.store.state.revision, 1);
  });

  test('两边都没动时不发 PUT', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();
    final int before = harness.dav.calls.length;

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.noop);
    final List<String> calls = harness.dav.calls.sublist(before);
    expect(calls.any((String call) => call.startsWith('PUT')), isFalse);
    expect(calls.any((String call) => call.startsWith('GET')), isTrue);
  });

  test('非同步字段变动不会触发上传', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();
    harness.settings = harness.settings.copyWith(
      sortMode: SortMode.recent,
      activeLibraryPath: r'D:\Media',
    );
    final int before = harness.dav.calls.length;

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.noop);
    expect(
      harness.dav.calls
          .sublist(before)
          .any((String call) => call.startsWith('PUT')),
      isFalse,
    );
  });

  test('本地没动、云端变了：快进，并报出解析判据变了', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();

    const NamingRules custom = NamingRules(
      titleSplit: TitleSplitPolicy.matchOnly,
    );
    harness.dav.writeRemote(
      'LMC/config.json',
      _remote(watched: <String>['h1', 'h2'], namingRules: custom).encode(),
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.pulled);
    expect(outcome.parsingChanged, isTrue);
    expect(outcome.localDiff.added, 1);
    expect(harness.localHashes, <String>['h1', 'h2']);
    expect(harness.settings.namingRules, custom);
  });

  test('本地变了、云端没动：只上传，本地不被回退', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();
    harness.settings = harness.settings.copyWith(
      watched: _settings(watched: <String>['h1', 'h2']).watched,
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.uploaded);
    expect(outcome.localDiff.isEmpty, isTrue);
    expect(harness.localHashes, <String>['h1', 'h2']);
    expect(harness.cloudHashes, <String>['h1', 'h2']);
  });

  test('两边都变了：合并后本地与云端都拿到两边的改动', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();

    harness.settings = harness.settings.copyWith(
      watched: _settings(watched: <String>['h1', 'h2']).watched,
    );
    harness.dav.writeRemote(
      'LMC/config.json',
      _remote(watched: <String>['h1', 'h3']).encode(),
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.merged);
    expect(harness.localHashes, <String>['h1', 'h2', 'h3']);
    expect(harness.cloudHashes, <String>['h1', 'h2', 'h3']);
  });

  test('412 冲突后整轮重来一次，两边的改动都保住', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();
    harness.settings = harness.settings.copyWith(
      watched: _settings(watched: <String>['h1', 'h2']).watched,
    );
    harness.dav.conflictOnce = true;

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.uploaded);
    expect(harness.cloudHashes, <String>['h1', 'h2']);
  });

  test('上传历史版本并剪枝到 64 个', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    // 预置 65 个更早的版本，名字与本应用生成的同格式。
    for (int i = 0; i < 65; i++) {
      harness.dav.files['LMC/versions/20200101T0000'
              '${(i % 60).toString().padLeft(2, '0')}Z-'
              '${i.toString().padLeft(6, '0')}-dev999.json'] =
          '{}';
    }

    await harness.run();

    expect(harness.versionCount, 64);
  });

  test('连不上服务器时报告失败，且不推进基准', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    await harness.run();
    harness.settings = harness.settings.copyWith(
      watched: _settings(watched: <String>['h1', 'h2']).watched,
    );
    final SyncState before = harness.store.state;
    harness.dav.failNextGet = true;

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.failed);
    expect(outcome.error, contains('连不上服务器'));
    expect(identical(harness.store.state, before), isTrue);
  });

  test('云端快照来自更新的版本时拒绝应用', () async {
    final _Harness harness = _Harness();
    harness.dav.writeRemote(
      'LMC/config.json',
      '{"schema":99,"app":"local_media_center","categories":[]}',
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.failed);
    expect(outcome.error, contains('升级应用'));
  });

  test('本地关掉的分类原样透传云端那份', () async {
    final _Harness harness = _Harness(
      config: _config(categories: const <SyncCategory>{SyncCategory.watched}),
      settings: _settings(watched: <String>['h1']),
    );
    // 云端已经有一份带标签知识的快照，而且与 base 一致。
    final SyncSnapshot remote = _remote(
      categories: const <SyncCategory>{
        SyncCategory.watched,
        SyncCategory.tagKnowledge,
      },
      watched: <String>['h1'],
      tagKnowledge: const TagKnowledge(groups: <String>['ABC']),
    );
    harness.dav.writeRemote('LMC/config.json', remote.encode());
    harness.store.state = SyncState(
      etag: harness.dav.etags['LMC/config.json']!,
      base: remote,
    );

    // 本地改了观看标记，触发上传。
    harness.settings = harness.settings.copyWith(
      watched: _settings(watched: <String>['h1', 'h2']).watched,
    );
    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.uploaded);
    expect(harness.cloud?.has(SyncCategory.tagKnowledge), isTrue);
    expect(harness.cloud?.tagKnowledge.groups, <String>['ABC']);
    expect(harness.cloudHashes, <String>['h1', 'h2']);
  });

  test('本地为空、云端有数据时首次同步就是拉下来', () async {
    final _Harness harness = _Harness();
    harness.dav.writeRemote(
      'LMC/config.json',
      _remote(watched: <String>['h1'], favorites: <String>['2016|标题']).encode(),
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.pulled);
    expect(harness.localHashes, <String>['h1']);
    expect(harness.settings.favorites, <String>['2016|标题']);
    // 云端内容没变，不该再传一份。
    expect(harness.versionCount, 0);
  });

  test('开关没开时什么都不做', () async {
    final _Harness harness = _Harness(
      config: _config().copyWith(enabled: false),
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.disabled);
    expect(harness.dav.calls, isEmpty);
  });

  test('一个分类都没选时按未启用处理', () async {
    final _Harness harness = _Harness(
      config: _config(categories: const <SyncCategory>{}),
    );

    final SyncOutcome outcome = await harness.run();

    expect(outcome.status, SyncStatus.disabled);
    expect(harness.dav.calls, isEmpty);
  });

  test('版本文件名按 UTC 时间 + 版本号 + 设备 id 拼出来', () async {
    final _Harness harness = _Harness(
      settings: _settings(watched: <String>['h1']),
    );
    harness.now = DateTime.utc(2026, 11, 3, 4, 5, 6);

    await harness.run();

    expect(
      harness.dav.files.keys,
      contains('LMC/versions/20261103T040506Z-000001-dev001.json'),
    );
  });

  group('错误说明要能定位', () {
    test('异常带地址与状态时，两者都写进错误行', () {
      expect(
        describeSyncError(
          DavException(
            '账号或应用密码不对',
            status: 401,
            uri: Uri.parse('https://dav.example.com/dav/LMC/config.json'),
          ),
          baseUrl: 'https://dav.example.com/dav/',
        ),
        '账号或应用密码不对 · HTTP 401 · /dav/LMC/config.json',
      );
    });

    test('异常没带地址时退回服务器地址，不只剩一句泛化的失败', () {
      expect(
        describeSyncError(
          const DavException('连不上服务器 (Connection refused)'),
          baseUrl: 'https://dav.example.com/dav/',
        ),
        '连不上服务器 (Connection refused) · https://dav.example.com/dav/',
      );
    });

    test('地址里写了 user:pass@ 时显示前剥掉凭据', () {
      // 有人把凭据直接写在地址栏里 (这样确实能连上)，错误行会被截图外传 —— 显示
      // 用的地址与异常里的 URI 都不许带 userinfo。
      final String text = describeSyncError(
        const DavException('连不上服务器 (Connection refused)'),
        baseUrl: 'https://me@example.com:pw@dav.example.com/dav/',
      );
      expect(
        text,
        '连不上服务器 (Connection refused) · https://dav.example.com/dav/',
      );
      expect(text, isNot(contains('pw')));

      expect(
        describeSyncError(
          DavException(
            '连不上服务器',
            uri: Uri.parse('https://me:pw@dav.example.com'),
          ),
          baseUrl: 'https://me:pw@dav.example.com/',
        ),
        '连不上服务器 · https://dav.example.com',
      );
    });
  });
}
