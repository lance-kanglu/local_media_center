import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/watched_mark.dart';
import 'package:local_media_center/screens/detail/detail_episodes.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 1×1 的合法 PNG，作为 Thumbs 里的封面。
const String _coverPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

/// 「已看完」标记在界面上的走法：右键或 E 键切换、已看完的分集常态压暗且序号换
/// 对勾、悬停照常提亮。
///
/// 三条边界必须有测试守着：
/// - **身份是文件指纹**：标记落盘的是 `VideoFingerprint` 的散列值 (这里注入替身，
///   不读盘)，见 `watched_controller_test.dart` 的路径无关用例；
/// - **与续播无交集**：标记一集不改变「续播 第 N 集」，也不动播放记录 ——
///   这是这个功能的定义，不是副作用；
/// - **压暗不能用 Opacity**：颜色里画 alpha，卡片不做离屏图层 (详情页的性能不变量)。
void main() {
  late Directory sandbox;
  late Directory library;
  late InMemorySettingsStore store;

  const String folder = '[2026.01] 标记作品 [Tag]';

  String episodeName(int index) =>
      '标记作品 [${(index + 1).toString().padLeft(2, '0')}].mp4';

  String episodePath(int index) =>
      '${library.path}${Platform.pathSeparator}$folder'
      '${Platform.pathSeparator}${episodeName(index)}';

  void writeFile(String relativePath, List<int> bytes) {
    final File file = File(
      '${library.path}${Platform.pathSeparator}$relativePath',
    );
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  /// 测试用的假指纹：由路径派生，不读盘。
  ///
  /// widget 测试里任何真实的异步文件 I/O 都会让测试 isolate 静默退出
  /// (见 `test/test_helpers.dart` 顶部的硬约束)，所以指纹动作必须注入。
  Future<String> fakeFingerprint(String path) async => 'fp:$path';

  setUp(() {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_watched_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();

    final List<int> cover = base64Decode(_coverPngBase64);
    for (int i = 0; i < 3; i++) {
      writeFile('$folder${Platform.pathSeparator}${episodeName(i)}', <int>[0]);
    }
    writeFile(
      '$folder${Platform.pathSeparator}Thumbs${Platform.pathSeparator}'
      'Cover.png',
      cover,
    );

    store = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
      ),
    );
  });

  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  Future<AppState> bootState(
    WidgetTester tester, {
    AppSettings? settings,
  }) async {
    final AppState state = AppState(
      store: settings == null ? store : InMemorySettingsStore(settings),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
      fingerprintHandler: fakeFingerprint,
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpApp(WidgetTester tester, AppState state) async {
    useLogicalViewSize(tester, const Size(1600, 1400));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 进详情页。
  Future<void> openDetail(WidgetTester tester, AppState state) async {
    final String seriesId = state.catalog.visibleSeries.single.id;
    await tester.tap(find.byKey(ValueKey<String>('poster-$seriesId')));
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);
  }

  EpisodeTile tileOf(WidgetTester tester, int index) => tester
      .widget<EpisodeTile>(find.byKey(ValueKey<String>('episode-$index')));

  Color? containerColorOf(WidgetTester tester, int index) {
    final AnimatedContainer container = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byKey(ValueKey<String>('episode-$index')),
        matching: find.byType(AnimatedContainer),
      ),
    );
    return (container.decoration! as BoxDecoration).color;
  }

  testWidgets('右键一集标为已看完：落盘指纹、卡片压暗、序号换对勾', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);
    await openDetail(tester, state);

    // 没标记过时：正常底色，没有对勾。
    expect(containerColorOf(tester, 0), AppTheme.surface);
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('episode-0')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    // 落盘的是这一集文件的取样指纹，不是路径。
    expect(store.settings.watched, hasLength(1));
    expect(store.settings.watched.single.hash, 'fp:${episodePath(0)}');
    expect(store.settings.watched.single.label, '标记作品 · 第 01 集');

    // 只有这一集变暗、换对勾。
    expect(tileOf(tester, 0).watched, isTrue);
    expect(tileOf(tester, 1).watched, isFalse);
    expect(containerColorOf(tester, 0), AppTheme.background);
    expect(containerColorOf(tester, 1), AppTheme.surface);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('01'), findsNothing);

    // 悬停照常提亮：已看完不是「不可用」。
    final TestGesture pointer = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await pointer.addPointer();
    addTearDown(pointer.removePointer);
    await pointer.moveTo(
      tester.getCenter(find.byKey(const ValueKey<String>('episode-0'))),
    );
    await tester.pumpAndSettle();
    expect(containerColorOf(tester, 0), AppTheme.surfaceHigh);

    // 再右键一次取消：标记清空、对勾消失、底色回到常态。
    await tester.tap(
      find.byKey(const ValueKey<String>('episode-0')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(store.settings.watched, isEmpty);
    expect(tileOf(tester, 0).watched, isFalse);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(containerColorOf(tester, 0), AppTheme.surfaceHigh);
  });

  testWidgets('进详情页时把已标记的分集画成已看完', (WidgetTester tester) async {
    // 配置里已经有一条标记 (指纹按假指纹的规则算出来)。
    final AppState state = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
        watched: <WatchedMark>[
          WatchedMark(hash: 'fp:${episodePath(2)}', markedAt: DateTime(2026)),
        ],
      ),
    );
    await pumpApp(tester, state);
    await openDetail(tester, state);
    // 指纹是后台算的：进页面后一拍才算出来，界面跟着重画。
    await tester.pumpAndSettle();

    expect(tileOf(tester, 2).watched, isTrue);
    expect(tileOf(tester, 0).watched, isFalse);
  });

  testWidgets('标记已看完不动续播：续播按钮与播放记录原样', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    final MediaSeries series = state.catalog.visibleSeries.single;
    // 上次看到第 3 集 (应用内的播放记录，mpv 的 watch_later 不在测试范围内)。
    await state.config.update(
      (AppSettings current) => current.copyWith(
        recent: <RecentPlay>[
          RecentPlay(
            episodePath: episodePath(2),
            episodeLabel: '第 03 集',
            title: series.title,
            seriesKey: series.id,
            playedAt: DateTime(2026),
          ),
        ],
      ),
    );
    await pumpApp(tester, state);
    await openDetail(tester, state);

    expect(find.text('续播 第 03 集'), findsOneWidget);
    expect(state.player.resumePointFor(series)!.episode.number, '03');

    await tester.tap(
      find.byKey(const ValueKey<String>('episode-0')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    // 标记落盘了，续播点一动不动。
    expect(store.settings.watched, hasLength(1));
    expect(find.text('续播 第 03 集'), findsOneWidget);
    expect(state.player.resumePointFor(series)!.episode.number, '03');
    expect(store.settings.recent.single.episodePath, episodePath(2));
  });

  testWidgets('E 键切换焦点所在的那一集', (WidgetTester tester) async {
    int toggles = 0;
    bool watched = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: Center(
            child: SizedBox(
              width: 268,
              child: StatefulBuilder(
                builder: (BuildContext context, StateSetter setState) =>
                    EpisodeTile(
                      episode: const MediaEpisode(
                        path: r'E:\作品\ep [01].mp4',
                        fileName: 'ep [01].mp4',
                        displayName: 'ep',
                        number: '01',
                        numberValue: 1,
                      ),
                      watched: watched,
                      onTap: () {},
                      onToggleWatched: () {
                        toggles++;
                        setState(() => watched = !watched);
                      },
                    ),
              ),
            ),
          ),
        ),
      ),
    );

    // 键盘把焦点移上来，E 键才有着落 (右键不产生键盘焦点)。
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pumpAndSettle();
    expect(toggles, 1);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pumpAndSettle();
    expect(toggles, 2);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
  });

  testWidgets('没有标记时不读任何文件就画出选集', (WidgetTester tester) async {
    // 注入的假指纹被调用过就会记一笔；一条标记都没有时它一次都不该被调用 ——
    // 这条同时保护「没用这个功能的用户零成本」与「测试里不出现真实文件 I/O」。
    final List<String> readPaths = <String>[];
    final AppState state = AppState(
      store: store,
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
      fingerprintHandler: (String path) async {
        readPaths.add(path);
        return 'fp:$path';
      },
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    await pumpApp(tester, state);
    await openDetail(tester, state);
    await tester.pumpAndSettle();

    expect(find.byType(EpisodeTile), findsNWidgets(3));
    expect(readPaths, isEmpty);
  });
}
