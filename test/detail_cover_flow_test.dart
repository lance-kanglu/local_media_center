import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail/detail_backdrop.dart';
import 'package:local_media_center/screens/detail/detail_covers.dart';
import 'package:local_media_center/screens/detail/detail_episodes.dart';
import 'package:local_media_center/screens/detail/detail_hero.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/services/cover_backdrop.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/focus_ring.dart';
import 'package:local_media_center/widgets/focusable_card.dart';
import 'package:local_media_center/widgets/media_image.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 「一集一张封面」这条关系在界面上的走法：海报墙上那张跟着续播点，详情页主视觉与
/// 背景跟着点击的缩略图 / 键盘聚焦的那一集 (悬停不参与)，封面条把两边串起来，
/// 点封面条滚到对应的集并落焦点。
///
/// 素材取自真实媒体库的形态：入口目录里 `Thumbs\Cover 01.jpg` … `Cover 24.jpg`
/// 与 24 个视频文件一一对应。
void main() {
  /// 1×1 的合法 PNG。
  const String coverPngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

  const int episodeCount = 24;
  const String folder = '[2026.01] 多封面作品 [Tag]';

  late Directory sandbox;
  late Directory library;
  late List<PlayRequest> playLog;

  String episodeName(int index) =>
      '多封面作品 [${(index + 1).toString().padLeft(2, '0')}].mp4';

  String coverName(int index) =>
      'Cover ${(index + 1).toString().padLeft(2, '0')}.jpg';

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

  setUp(() {
    // 悬停高亮被 `FocusManager.highlightMode` 门控：桌面端 (Windows) 初始是
    // traditional，鼠标一停上去就亮；测试环境按 android 解析、初始是 touch，
    // 而且一旦有过指针按下就更是 touch (本应用只有 Windows 一个目标)。
    // 这里显式钉成桌面那一档，不然「悬停换封面」这条路在测试里根本走不到。
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_covers_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    playLog = <PlayRequest>[];

    final List<int> cover = base64Decode(coverPngBase64);
    for (int i = 0; i < episodeCount; i++) {
      writeFile('$folder${Platform.pathSeparator}${episodeName(i)}', <int>[0]);
      writeFile(
        '$folder${Platform.pathSeparator}Thumbs${Platform.pathSeparator}'
        '${coverName(i)}',
        cover,
      );
    }
  });

  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  /// [played] 是「上次看到第几集」(0 起)，为空表示没有播放记录。
  AppSettings settings({int? played}) => AppSettings(
    libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    hasCompletedFirstRun: true,
    recent: played == null
        ? const <RecentPlay>[]
        : <RecentPlay>[
            RecentPlay(
              episodePath: episodePath(played),
              episodeLabel: '第 ${played + 1} 集',
              title: '多封面作品',
              seriesKey: '2026|多封面作品',
              playedAt: DateTime(2026, 1, 2),
            ),
          ],
  );

  Future<AppState> bootState(
    WidgetTester tester,
    AppSettings value, {
    WatchLaterStore? watchLaterStore,
  }) async {
    final AppState state = testAppState(
      store: InMemorySettingsStore(value),
      playLog: playLog,
      watchLaterStore: watchLaterStore,
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpApp(
    WidgetTester tester,
    AppState state, {
    Size size = const Size(1600, 1400),
  }) async {
    useLogicalViewSize(tester, size);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 详情页主视觉上那张封面的文件名。
  String? heroCover(WidgetTester tester) => tester
      .widget<MediaImage>(
        find.descendant(
          of: find.byType(DetailHero),
          matching: find.byType(MediaImage),
        ),
      )
      .path;

  String? backdropCover(WidgetTester tester) =>
      tester.widget<DetailBackdrop>(find.byType(DetailBackdrop)).coverPath;

  int activeCover(WidgetTester tester) =>
      tester.widget<CoverStrip>(find.byType(CoverStrip)).activeIndex;

  /// 封面条上某一张缩略图。
  Finder thumb(int index) => find.descendant(
    of: find.byType(CoverStrip),
    matching: find.byWidgetPredicate(
      (Widget widget) =>
          widget is MediaImage &&
          widget.path?.endsWith(coverName(index)) == true,
    ),
  );

  Future<void> openDetail(WidgetTester tester) async {
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();
  }

  testWidgets('海报墙上那张海报就是续播那一集的封面', (WidgetTester tester) async {
    // 看到第 3 集：墙上那张应当是第 3 集的封面，而不是 `Cover 01`。
    final AppState state = await bootState(tester, settings(played: 2));
    await pumpApp(tester, state);

    expect(
      tester.widget<PosterCard>(find.byType(PosterCard)).cover?.path,
      endsWith(coverName(2)),
    );

    // 没有播放记录时退回第一张。
    final AppState fresh = await bootState(tester, settings());
    await pumpApp(tester, fresh);
    expect(
      tester.widget<PosterCard>(find.byType(PosterCard)).cover?.path,
      endsWith(coverName(0)),
    );
  });

  testWidgets('封面预热推迟 400 ms、整版一次、同一版不重复', (WidgetTester tester) async {
    final List<List<String>> calls = <List<String>>[];
    CoverBackdropLoader.debugPrefetchOverride = (Iterable<String> paths) async {
      calls.add(List<String>.of(paths));
    };
    addTearDown(() {
      CoverBackdropLoader.debugPrefetchOverride = null;
    });

    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pump(); // 详情页第一帧：预热从这一帧起排队

    expect(calls, isEmpty, reason: '转场那几帧不许烤图');
    await tester.pump(const Duration(milliseconds: 399));
    expect(calls, isEmpty, reason: '头 399 ms 都不许动 —— 延时被删掉这里会红');
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, hasLength(1), reason: '整版交给预热一次，而不是逐张并发烤');
    expect(calls.single, hasLength(episodeCount));

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1), reason: '同一版只预热一次');
  });

  testWidgets('400 ms 里退出详情页就不再预热 (页面都没了)', (WidgetTester tester) async {
    final List<List<String>> calls = <List<String>>[];
    CoverBackdropLoader.debugPrefetchOverride = (Iterable<String> paths) async {
      calls.add(List<String>.of(paths));
    };
    addTearDown(() {
      CoverBackdropLoader.debugPrefetchOverride = null;
    });

    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pump(); // 预热从这一帧起排队

    // 延时到期之前就把整棵界面拆掉：详情页 State 随之销毁。
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(calls, isEmpty, reason: '页面都关了，别再为它烤图');
  });

  testWidgets('继续观看的封面与集名跟续播点走，不是起播那一集', (WidgetTester tester) async {
    // 播放记录记得是起播的第 1 集，watch_later 已推进到第 3 集 —— 三处
    // (海报墙 / 继续观看 / 详情页) 必须是同一张，卡片上那行集名也跟着换。
    final WatchLaterEntry entry = WatchLaterEntry(
      path: episodePath(2),
      updatedAt: DateTime(2026, 1, 3),
    );
    final AppState state = await bootState(
      tester,
      settings(played: 0),
      watchLaterStore: FakeWatchLaterStore(
        WatchLaterSnapshot(
          entries: <String, WatchLaterEntry>{entry.key: entry},
        ),
      ),
    );
    await pumpApp(tester, state);

    // 集名：续播点那一集 (按文件名里的写法显示「第 03 集」)，不是起播集。
    expect(find.text('第 03 集'), findsOneWidget);
    expect(find.text('第 1 集'), findsNothing, reason: '起播集不该出现在卡片上');

    // 封面：续播点那一集的封面 (一集一张)。旧代码按起播集取，会拿到 Cover 01。
    final Finder cardImage = find.descendant(
      of: find.ancestor(
        of: find.text('第 03 集'),
        matching: find.byType(AnimatedContainer),
      ),
      matching: find.byType(MediaImage),
    );
    expect(tester.widget<MediaImage>(cardImage).path, endsWith(coverName(2)));
  });

  testWidgets('封面条缩略图按自己的小宽度解码，不与海报墙共用', (WidgetTester tester) async {
    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await openDetail(tester);

    final BuildContext context = tester.element(find.byType(CoverStrip));
    final int thumbWidth = AppTheme.coverThumbCacheWidth(context);
    final int posterWidth = AppTheme.coverCacheWidth(context);
    expect(
      thumbWidth,
      isNot(posterWidth),
      reason: '缩略图与海报各是各的解码宽度，共用会让十来张缩略图多占十几 MB',
    );

    final List<MediaImage> thumbs = tester
        .widgetList<MediaImage>(
          find.descendant(
            of: find.byType(CoverStrip),
            matching: find.byType(MediaImage),
          ),
        )
        .toList();
    expect(thumbs, isNotEmpty, reason: '封面条上至少要画出几张缩略图');
    for (final MediaImage image in thumbs) {
      expect(image.cacheWidth, thumbWidth);
    }
  });

  testWidgets('详情页默认停在续播那一集，键盘聚焦哪一集就换成哪一集的封面', (WidgetTester tester) async {
    final AppState state = await bootState(tester, settings(played: 2));
    await pumpApp(tester, state);
    await openDetail(tester);

    // 进来先停在续播点那一集 (第 3 集)：主视觉、背景与封面条上的选中项三者一致。
    expect(heroCover(tester), endsWith(coverName(2)));
    expect(backdropCover(tester), endsWith(coverName(2)));
    expect(activeCover(tester), 2);

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // 悬停第 4 集：预览不动 (v1.21 起悬停不再参与切换)，只有卡片自己点亮。
    await gesture.moveTo(tester.getCenter(episodeTileNamed(episodeName(3))));
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(2)), reason: '悬停不再切换预览');
    expect(backdropCover(tester), endsWith(coverName(2)));
    expect(activeCover(tester), 2);

    // 键盘焦点落到第 4 集：主视觉与背景跟着换，封面条上对应那张同时点亮。
    // (走的正是方向键移动焦点时会触发的 onFocusChanged 上报。)
    tester
        .widget<EpisodeTile>(episodeTileNamed(episodeName(3)))
        .focusNode!
        .requestFocus();
    await tester.pumpAndSettle();

    expect(heroCover(tester), endsWith(coverName(3)));
    expect(backdropCover(tester), endsWith(coverName(3)));
    expect(activeCover(tester), 3);

    // 焦点移走：预览停在最后指向的那张，不回落默认那张 —— 回落的话，焦点在选集区
    // 里来回走时预览会闪 (默认 → 目标)。
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(3)), reason: '焦点离开也不回落');
    expect(activeCover(tester), 3);

    // 焦点再到下一集：预览跟着走。
    tester
        .widget<EpisodeTile>(episodeTileNamed(episodeName(4)))
        .focusNode!
        .requestFocus();
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(4)));
    expect(activeCover(tester), 4);
  });

  testWidgets('切版本后选集卡片的焦点节点跟着集身份走，不按下标接盘', (WidgetTester tester) async {
    // 第二个版本同样两集：切过去之后第 2 格是另一集。按下标持有焦点节点与
    // Element，上一版第 2 格的焦点会原样留在这一格上 (焦点环与预览一起错位)。
    const String second = '[2026.01] 多封面作品 [Tag][HEVC]';
    // 入口的判据是「直接含有 Thumbs」，封面可以一张都没有。
    Directory(
      '${library.path}${Platform.pathSeparator}$second'
      '${Platform.pathSeparator}Thumbs',
    ).createSync(recursive: true);
    writeFile('$second${Platform.pathSeparator}多封面作品 [01] (HEVC).mp4', <int>[
      0,
    ]);
    writeFile('$second${Platform.pathSeparator}多封面作品 [02] (HEVC).mp4', <int>[
      0,
    ]);

    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await openDetail(tester);

    // 两个版本各两集；先明确停在 24 集那一版上 (默认那一版由版本名排序决定)。
    final MediaSeries series = state.catalog.visibleSeries.single;
    int versionIndex(String suffix) => series.versions.indexWhere(
      (MediaEntry version) => version.dirPath.endsWith(suffix),
    );
    final int avcIndex = versionIndex(folder);
    final int secondIndex = versionIndex(second);
    expect(avcIndex, isNot(-1));
    expect(secondIndex, isNot(-1));
    await tester.tap(find.byKey(ValueKey<String>('version-$avcIndex')));
    await tester.pumpAndSettle();

    // 第一版第 2 集拿到焦点。
    final FocusNode before = tester
        .widget<EpisodeTile>(episodeTileNamed(episodeName(1)))
        .focusNode!;
    before.requestFocus();
    await tester.pumpAndSettle();

    // 切到另一个版本 (同样是两集，第 2 格换成了它的第 2 集)。
    await tester.tap(find.byKey(ValueKey<String>('version-$secondIndex')));
    await tester.pumpAndSettle();

    final EpisodeTile after = tester.widget<EpisodeTile>(
      episodeTileNamed('多封面作品 [02] (HEVC).mp4'),
    );
    expect(
      after.focusNode,
      isNot(same(before)),
      reason: '第 2 格已经是另一集，不能沿用上一版第 2 集的焦点节点',
    );
    expect(
      after.focusNode?.debugLabel,
      endsWith('多封面作品 [02] (HEVC).mp4'),
      reason: '焦点节点按集身份 (文件路径) 持有，不是按集序号',
    );
  });

  testWidgets('封面条缩略图不进焦点系统 (键盘换预览走选集卡片)', (WidgetTester tester) async {
    // 产品决定：一版十来张缩略图不各占一个焦点停靠点 (与「标签知识」的标签胶囊
    // 同一口径)。键盘用户换预览走选集卡片，见上面那条焦点用例。
    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await openDetail(tester);

    expect(
      find.descendant(
        of: find.byType(CoverStrip),
        matching: find.byType(FocusableCard),
      ),
      findsNothing,
      reason: '缩略图不该带焦点节点，否则 Tab 要先横穿整条封面条',
    );
  });

  testWidgets('悬停封面条不再切换预览，点击才切换', (WidgetTester tester) async {
    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await openDetail(tester);

    expect(heroCover(tester), endsWith(coverName(0)));

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(thumb(5)));
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(0)), reason: '悬停不再预览');
    expect(backdropCover(tester), endsWith(coverName(0)));

    // 点第 6 张：预览立刻换成它，并滚到它覆盖的第一集、把焦点落上去。
    await tester.tap(thumb(5));
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(5)));
    expect(backdropCover(tester), endsWith(coverName(5)));
    expect(activeCover(tester), 5);
  });

  testWidgets('触摸端点封面条也给对应集画选中环', (WidgetTester tester) async {
    // Android 触摸端没有 traditional 高亮模式：requestFocus 之后没有焦点环，
    // 用户点封面条只看到预览换了、看不到「对应哪一集」。选中态让双端都有反馈。
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await openDetail(tester);

    await tester.tap(thumb(5));
    await tester.pumpAndSettle();

    final Finder tile = episodeTileNamed(episodeName(5));
    expect(tester.widget<EpisodeTile>(tile).selected, isTrue);
    expect(
      tester.widget<EpisodeTile>(tile).focusNode?.hasFocus,
      isTrue,
      reason: '选中态不改变真实焦点落点，键盘/遥控器仍从这一集继续',
    );
    expect(
      find.descendant(of: tile, matching: find.byType(FocusRing)),
      findsOneWidget,
    );

    final Finder neighbor = episodeTileNamed(episodeName(6));
    if (neighbor.evaluate().isNotEmpty) {
      expect(
        tester.widget<EpisodeTile>(neighbor).selected,
        isFalse,
        reason: '只选中这张封面覆盖的第一集，别把相邻的集一起点亮',
      );
    }
  });

  testWidgets('点封面条上的一张，选集网格滚到它覆盖的那一集并落焦点', (WidgetTester tester) async {
    final AppState state = await bootState(tester, settings());
    // 默认视口 800×600：24 集加主视觉、封面条之后一屏放不下。
    await pumpApp(tester, state, size: const Size(800, 600));
    await openDetail(tester);

    ScrollController detailScroll() => tester
        .widget<CustomScrollView>(
          find.descendant(
            of: find.byType(DetailScreen),
            matching: find.byType(CustomScrollView),
          ),
        )
        .controller!;

    // 最后几集这时还没上树。
    expect(episodeTileNamed(episodeName(23)), findsNothing);
    expect(detailScroll().offset, 0);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('episode:${episodePath(10)}'),
    );

    // 点第 11 张封面 (一集一张，它对应第 11 集)，网格往下滚。
    // (窄视口下主视觉与封面条早已滚出缓存范围被回收，预览断言放在上一条宽视口用例里。)
    await tester.tap(thumb(10));
    await tester.pumpAndSettle();

    expect(detailScroll().offset, greaterThan(0));
    expect(episodeTileNamed(episodeName(23)), findsOneWidget);

    // 焦点也落到那一集上：接着按方向键或 Enter 就从这儿走。
    // (鼠标点过之后不画焦点环 —— 那圈琥珀金只认键盘操作，见 AGENTS 的「焦点只有一种表达」。)
    final Finder tile = episodeTileNamed(episodeName(10));
    expect(tester.widget<EpisodeTile>(tile).focusNode?.hasFocus, isTrue);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'episode:${episodePath(10)}',
    );
  });

  testWidgets('当前版本没有封面时，Hero 海报与背景一起退回主版本那张', (WidgetTester tester) async {
    // 第二个入口：同名作品的另一个压制版本，Thumbs 是空目录 —— 一个封面都没有。
    const String bare = '[2026.01] 多封面作品 [Tag][HEVC]';
    Directory(
      '${library.path}${Platform.pathSeparator}$bare'
      '${Platform.pathSeparator}Thumbs',
    ).createSync(recursive: true);
    writeFile('$bare${Platform.pathSeparator}多封面作品 [01].mkv', <int>[0]);

    final AppState state = await bootState(tester, settings());
    await pumpApp(tester, state);
    await openDetail(tester);

    // 同年同标题归并成一部作品，无封面的那版按序号找 (排序由版本名决定)。
    final MediaSeries series = state.catalog.visibleSeries.single;
    final int bareIndex = series.versions.indexWhere(
      (MediaEntry version) => version.covers.isEmpty,
    );
    expect(bareIndex, isNot(-1));
    await tester.tap(find.byKey(ValueKey<String>('version-$bareIndex')));
    await tester.pumpAndSettle();

    // 海报与背景必须是同一张图：两边各自回退就会画出「海报有图、背景空着」。
    expect(heroCover(tester), endsWith(coverName(0)));
    expect(backdropCover(tester), endsWith(coverName(0)));
  });
}
