import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/sync_snapshot.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/dav_xml.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/sync_engine.dart';
import 'package:local_media_center/services/sync_store.dart';
import 'package:local_media_center/services/webdav_client.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/state/sync_controller.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 纯内存的 WebDAV 传输。
///
/// **不能**在 widget 测试里用真网络：`testWidgets` 跑在 FakeAsync 区里，真实
/// 异步 I/O 永远不会完成，整个套件都会 `did not complete`。
class _FakeDav implements DavTransport {
  final Map<String, String> files = <String, String>{};
  final List<String> calls = <String>[];

  /// 设了就让每次请求都抛这个异常。
  Object? failure;

  /// 设了就让每个请求先等它 —— 用来把「同步跑完」卡在某个时刻之后。
  Completer<void>? gate;

  @override
  Future<DavResponse?> get(String path) async {
    await gate?.future;
    calls.add('GET $path');
    final Object? error = failure;
    if (error != null) {
      throw error;
    }
    final String? body = files[path];
    return body == null
        ? null
        : DavResponse(
            status: 200,
            body: body,
            headers: const <String, String>{'etag': '"1"'},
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
    final Object? error = failure;
    if (error != null) {
      throw error;
    }
    files[path] = body;
    return const DavResponse(
      status: 201,
      body: '',
      headers: <String, String>{'etag': '"1"'},
    );
  }

  @override
  Future<void> delete(String path) async {
    files.remove(path);
  }

  @override
  Future<List<DavEntry>> list(String path) async {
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
            contentLength: files[entry]!.length,
          ),
    ];
  }

  @override
  Future<void> ensureCollection(String path) async {}

  @override
  Future<bool> exists(String path) async {
    calls.add('EXISTS $path');
    // failure 表示「每个请求都失败」：exists 也要跟着抛，否则「测试连接」
    // 那条路径在它上面永远走不到失败分支。
    final Object? error = failure;
    if (error != null) {
      throw error;
    }
    return files.containsKey(path);
  }

  @override
  void close() {}
}

const SyncConfig _completeConfig = SyncConfig(
  deviceId: 'testdev',
  enabled: true,
  baseUrl: 'https://example.com/dav/',
  username: 'user',
  password: 'pass',
  folder: 'LMC',
);

Future<AppState> _pump(
  WidgetTester tester, {
  AppSettings settings = const AppSettings(),
  SyncStore? syncStore,
  DavTransport Function(SyncConfig config)? clientFactory,
}) async {
  final AppState state = testAppState(
    settings: settings,
    syncStore: syncStore ?? InMemorySyncStore(),
    syncClientFactory: clientFactory,
  );
  // 先读完配置再建界面：面板只在首帧把配置灌进输入框，先建界面会读到默认的
  // 空配置 (真实使用里 bootstrap 在进设置页之前就结束了，这是测试的启动顺序)。
  await state.bootstrap();
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(theme: AppTheme.dark(), home: const SettingsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  testConnectionCases();

  test('同步跑完时控制器已销毁：不再回调 onApplied', () async {
    // onApplied 会去触发一轮重扫，落在应用销毁的窗口里时那次重扫只能对着已销毁
    // 的控制器通知。这里把请求卡住，在同步中途销毁。
    final _FakeDav dav = _FakeDav();
    final Completer<void> gate = Completer<void>();
    dav.gate = gate;
    final AppState state = testAppState(
      settings: const AppSettings(favorites: <String>['2018|片名']),
      syncStore: InMemorySyncStore(config: _completeConfig),
      syncClientFactory: (SyncConfig _) => dav,
    );
    int applied = 0;
    state.sync.onApplied = (SyncOutcome _) => applied++;
    await state.config.load();
    await state.sync.load();

    final Future<void> cycle = state.sync.syncNow();
    state.sync.dispose();
    gate.complete();

    await expectLater(cycle, completes);
    expect(applied, 0, reason: '已销毁的控制器不该再去触发重扫');
    expect(dav.calls, isNotEmpty, reason: '这一轮确实跑到过引擎');
  });

  testWidgets('面板渲染：字段、开关与「尚未配置」状态', (WidgetTester tester) async {
    await _pump(tester);

    expect(find.text('WebDAV 同步'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('sync-url')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('sync-username')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('sync-password')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('sync-folder')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('sync-enabled')), findsOneWidget);
    for (final SyncCategory category in SyncCategory.values) {
      expect(
        find.byKey(ValueKey<String>('sync-category-${category.wireName}')),
        findsOneWidget,
      );
    }
    expect(find.textContaining('尚未配置'), findsOneWidget);
    expect(find.textContaining('填写服务器地址后显示完整路径'), findsOneWidget);
    // 明文密码存哪是实现细节，不摆在面板上 (README 的 FAQ 里有)。
    expect(find.textContaining('明文'), findsNothing);
  });

  testWidgets('四个输入框同款：36 高、都有边框与提示文案', (WidgetTester tester) async {
    await _pump(tester);

    for (final String key in <String>[
      'sync-url',
      'sync-username',
      'sync-password',
      'sync-folder',
    ]) {
      final Finder field = find.byKey(ValueKey<String>(key));
      // 没给 decoration 的 TextField 在当前 Flutter 版本里不建 InputDecorator，
      // 会退化成一条 20 高的裸输入行 (见 ControlTextField 里的注释)。
      expect(
        find.descendant(of: field, matching: find.byType(InputDecorator)),
        findsOneWidget,
        reason: '$key 少了 InputDecorator',
      );
      expect(paintedFieldHeight(tester, field), AppTheme.controlHeight);
    }

    expect(find.text('例如 https://dav.jianguoyun.com/dav/'), findsOneWidget);
    expect(find.text('例如 local_media_center'), findsOneWidget);
    // 用户名与应用密码没有提示文案。
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('sync-username')),
          )
          .decoration
          ?.hintText,
      isNull,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('sync-password')),
          )
          .decoration
          ?.hintText,
      isNull,
    );
    // 子目录不预填默认值。
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey<String>('sync-folder')))
          .controller
          ?.text,
      isEmpty,
    );
  });

  testWidgets('四个字段填齐后才启用「应用」', (WidgetTester tester) async {
    await _pump(tester);

    FilledButton applyButton() => tester.widget<FilledButton>(
      find.byKey(const ValueKey<String>('sync-apply')),
    );
    expect(applyButton().onPressed, isNull);

    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-url')),
      'https://example.com/dav/',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-username')),
      'user',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-password')),
      'pass',
    );
    await tester.pump();
    expect(applyButton().onPressed, isNull, reason: '还差云端子目录');

    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-folder')),
      'LMC',
    );
    await tester.pump();
    expect(applyButton().onPressed, isNotNull);
  });

  testWidgets('已配置时子目录回显保存值，而不是示例文案', (WidgetTester tester) async {
    await _pump(
      tester,
      syncStore: InMemorySyncStore(config: _completeConfig),
      // 配置齐全且开着同步时，启动就会跑一轮：必须给假传输，否则会真的建
      // HttpClient，并在失败后排一个 30 秒的重试定时器。
      clientFactory: (SyncConfig _) => _FakeDav(),
    );

    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey<String>('sync-folder')))
          .controller
          ?.text,
      'LMC',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('sync-apply')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('地址随输入更新「将写入」的完整路径', (WidgetTester tester) async {
    await _pump(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-url')),
      'https://dav.jianguoyun.com/dav/',
    );
    await tester.pump();

    expect(
      find.textContaining(
        '将写入：https://dav.jianguoyun.com/dav/local_media_center/config.json',
      ),
      findsOneWidget,
    );
  });

  testWidgets('http 地址给出明文警告，https 与省略协议时不出现', (WidgetTester tester) async {
    await _pump(tester);

    final Finder warning = find.byKey(
      const ValueKey<String>('sync-cleartext-warning'),
    );
    expect(warning, findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-url')),
      'http://192.168.1.5:5005/dav/',
    );
    await tester.pump();
    expect(warning, findsOneWidget);
    expect(find.textContaining('不加密'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-url')),
      'https://dav.jianguoyun.com/dav/',
    );
    await tester.pump();
    expect(warning, findsNothing);

    // 地址栏不写协议时按 https 处理 (见 SyncConfig.normalizeBaseUrl)，不吓唬人。
    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-url')),
      '192.168.1.5:5005/dav/',
    );
    await tester.pump();
    expect(warning, findsNothing);
  });

  testWidgets('点「应用」把地址与子目录规范化后落盘', (WidgetTester tester) async {
    final InMemorySyncStore store = InMemorySyncStore();
    await _pump(tester, syncStore: store);

    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-url')),
      'dav.jianguoyun.com/dav',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-username')),
      'me@example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-password')),
      '应用密码',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('sync-folder')),
      '/LMC/',
    );
    await tester.pump();

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('sync-apply')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('sync-apply')));
    await tester.pumpAndSettle();

    expect(store.config.baseUrl, 'https://dav.jianguoyun.com/dav/');
    expect(store.config.username, 'me@example.com');
    expect(store.config.password, '应用密码');
    expect(store.config.folder, 'LMC');
  });

  testWidgets('密码框是遮蔽的', (WidgetTester tester) async {
    await _pump(tester);

    final TextField field = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('sync-password')),
    );
    expect(field.obscureText, isTrue);
  });

  testWidgets('开关与分类改动立即写回同步配置', (WidgetTester tester) async {
    final InMemorySyncStore store = InMemorySyncStore();
    await _pump(tester, syncStore: store);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('sync-enabled')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('sync-enabled')));
    await tester.pumpAndSettle();
    expect(store.config.enabled, isTrue);

    final Finder naming = find.byKey(
      const ValueKey<String>('sync-category-namingRules'),
    );
    await tester.ensureVisible(naming);
    await tester.tap(naming);
    await tester.pumpAndSettle();
    expect(store.config.categories.contains(SyncCategory.namingRules), isFalse);
    expect(store.config.categories.contains(SyncCategory.watched), isTrue);
  });

  testWidgets('配置齐全且打开开关时，启动就上传并在状态行汇报', (WidgetTester tester) async {
    final _FakeDav dav = _FakeDav();
    final AppState state = await _pump(
      tester,
      settings: const AppSettings(favorites: <String>['2016|标题']),
      syncStore: InMemorySyncStore(config: _completeConfig),
      clientFactory: (SyncConfig _) => dav,
    );

    expect(
      dav.calls.where((String call) => call.startsWith('PUT')).isNotEmpty,
      isTrue,
    );
    expect(dav.files.containsKey('LMC/config.json'), isTrue);
    expect(find.textContaining('已上传本地改动'), findsOneWidget);
    expect(state.sync.lastOutcome?.failed, isFalse);
  });

  testWidgets('连不上服务器时状态行说明原因与服务器地址', (WidgetTester tester) async {
    final _FakeDav dav = _FakeDav()
      ..failure = const DavException('连不上服务器 (测试注入)');
    final AppState state = await _pump(
      tester,
      syncStore: InMemorySyncStore(config: _completeConfig),
      clientFactory: (SyncConfig _) => dav,
    );

    // 只有一句「同步失败」没法定位：异常自己没带地址时，错误行退回配置里的服务器
    // 地址。
    expect(
      find.textContaining('连不上服务器 (测试注入) · https://example.com/dav/'),
      findsOneWidget,
    );

    // 失败会排一个 30 秒的重试定时器；关掉同步应当把它收掉，否则测试结束时
    // FakeAsync 会报 "A Timer is still pending"。
    await state.sync.setEnabled(false);
    await tester.pumpAndSettle();
  });

  testWidgets('历史版本对话框列出云端版本', (WidgetTester tester) async {
    final _FakeDav dav = _FakeDav();
    await _pump(
      tester,
      settings: const AppSettings(favorites: <String>['A']),
      syncStore: InMemorySyncStore(config: _completeConfig),
      clientFactory: (SyncConfig _) => dav,
    );
    dav.files['LMC/versions/20261231T000000Z-000009-other.json'] =
        _snapshotWithFavorites(<String>['A', 'B']).encode();

    await tester.ensureVisible(find.text('查看历史版本'));
    await tester.tap(find.text('查看历史版本'));
    await tester.pumpAndSettle();

    expect(find.text('历史版本'), findsOneWidget);
    expect(find.text('恢复'), findsWidgets);
    expect(find.textContaining('设备 other'), findsOneWidget);
  });

  testWidgets('恢复历史版本：先给差异预览，确认后应用到本地', (WidgetTester tester) async {
    final _FakeDav dav = _FakeDav();
    final AppState state = await _pump(
      tester,
      settings: const AppSettings(favorites: <String>['A']),
      syncStore: InMemorySyncStore(config: _completeConfig),
      clientFactory: (SyncConfig _) => dav,
    );
    dav.files['LMC/versions/20261231T000000Z-000009-other.json'] =
        _snapshotWithFavorites(<String>['A', 'B']).encode();

    await tester.ensureVisible(find.text('查看历史版本'));
    await tester.tap(find.text('查看历史版本'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('恢复').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('将新增 1 项'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '恢复'));
    await tester.pumpAndSettle();

    expect(state.config.settings.favorites, <String>['A', 'B']);
  });
}

/// 「测试连接」是排障第一入口：它以前零覆盖，用户报「连不上」时作者没有任何用例
/// 能证明这条路本身是对的。这里守四件事 —— 字段不全时先说缺什么 (不碰网络)、
/// 连得上时分开「目录已存在 / 会在首次同步时创建」、连不上时把原因与地址带出来、
/// 以及**测的是界面上现在填的**而不是已保存的配置。
void testConnectionCases() {
  Future<(AppState, _FakeDav)> makeState({SyncConfig? config}) async {
    final _FakeDav dav = _FakeDav();
    final AppState state = testAppState(
      syncStore: InMemorySyncStore(config: config ?? _completeConfig),
      syncClientFactory: (SyncConfig _) => dav,
    );
    await state.sync.load();
    return (state, dav);
  }

  test('字段不全时说缺什么，不碰网络', () async {
    final (AppState state, _FakeDav dav) = await makeState();
    final SyncProbeResult result = await state.sync.testConnection(
      baseUrl: '',
      username: '',
      password: '',
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('请先填写'));
    expect(dav.calls, isEmpty, reason: '字段都没填就不该发请求');
  });

  test('目录已存在时只说「连接成功」', () async {
    final (AppState state, _FakeDav dav) = await makeState();
    dav.files['LMC'] = '';
    final SyncProbeResult result = await state.sync.testConnection();
    expect(result.ok, isTrue);
    expect(result.message, '连接成功');
    expect(result.remoteMissing, isFalse);
  });

  test('目录还没建时说明会在首次同步时创建', () async {
    // 首次使用就是这个状态：报「失败」会让用户以为自己填错了。
    final (AppState state, _FakeDav dav) = await makeState();
    final SyncProbeResult result = await state.sync.testConnection();
    expect(result.ok, isTrue);
    expect(result.message, contains('首次同步时创建'));
    expect(result.remoteMissing, isTrue);
  });

  test('连不上时把原因与服务器地址都带出来', () async {
    final (AppState state, _FakeDav dav) = await makeState();
    dav.failure = const DavException('账号或应用密码不对', status: 401);
    final SyncProbeResult result = await state.sync.testConnection();
    expect(result.ok, isFalse);
    expect(result.message, contains('账号或应用密码不对'));
    expect(result.message, contains('HTTP 401'));
    expect(result.message, contains('example.com'), reason: '要能定位到哪个地址');
  });

  test('测的是界面上现在填的，不是已保存的配置', () async {
    // 否则用户改了地址点「测试」还测上一次的，白折腾。
    SyncConfig? seen;
    final _FakeDav dav = _FakeDav();
    final AppState state = testAppState(
      syncStore: InMemorySyncStore(config: _completeConfig),
      syncClientFactory: (SyncConfig config) {
        seen = config;
        return dav;
      },
    );
    await state.sync.load();

    await state.sync.testConnection(
      baseUrl: 'dav.example.com/dav',
      username: ' me ',
      password: 'new-pw',
      folder: '/LMC/',
    );

    expect(seen?.baseUrl, 'https://dav.example.com/dav/');
    expect(seen?.username, 'me');
    expect(seen?.password, 'new-pw');
    expect(seen?.folder, 'LMC');
    // 已保存的配置一个字都不动。
    expect(state.sync.config.baseUrl, _completeConfig.baseUrl);
    expect(state.sync.config.password, _completeConfig.password);
  });
}

SyncSnapshot _snapshotWithFavorites(List<String> favorites) {
  return SyncSnapshot.fromSettings(
    AppSettings(favorites: favorites),
    SyncConfig.defaultCategories,
  ).stamped(revision: 9, at: DateTime.utc(2026, 12, 31), device: 'other');
}
