import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail/detail_backdrop.dart';
import 'package:local_media_center/screens/detail/detail_covers.dart';
import 'package:local_media_center/screens/detail/detail_episodes.dart';
import 'package:local_media_center/screens/detail/detail_hero.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/media_image.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 「一集一张封面」这条关系在界面上的走法：海报墙上那张跟着续播点，详情页主视觉与
/// 背景跟着悬停 / 聚焦的那一集，封面条把两边串起来，点封面条滚到对应的集。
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
  late List<MpvPlayRequest> playLog;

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
    playLog = <MpvPlayRequest>[];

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

  Future<AppState> bootState(WidgetTester tester, AppSettings value) async {
    final AppState state = AppState(
      store: InMemorySettingsStore(value),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
      playHandler: (MpvPlayRequest request) async {
        playLog.add(request);
        return MpvLaunchResult.success(
          request.executable,
          request.episodes.length,
        );
      },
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

  testWidgets('详情页默认停在续播那一集，悬停哪一集就换成哪一集的封面', (WidgetTester tester) async {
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

    // 悬停第 4 集：主视觉与背景跟着换，封面条上对应那张同时点亮。
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey<String>('episode-3'))),
    );
    await tester.pumpAndSettle();

    expect(heroCover(tester), endsWith(coverName(3)));
    expect(backdropCover(tester), endsWith(coverName(3)));
    expect(activeCover(tester), 3);

    // 光标移到两张卡片之间的空隙：预览停在最后指向的那一张，不回落默认那张 ——
    // 回落的话，光标从一集移到下一集时一路上会闪两下 (默认 → 目标)。
    final Finder hoveredTile = find.byKey(const ValueKey<String>('episode-3'));
    final Finder nextTile = find.byKey(const ValueKey<String>('episode-4'));
    final Rect tileRect = tester.getRect(hoveredTile);
    final Rect nextRect = tester.getRect(nextTile);
    await gesture.moveTo(
      Offset((tileRect.right + nextRect.left) / 2, tileRect.center.dy),
    );
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(3)), reason: '空隙里也不回落');

    // 离开整个选集区也一样留在原处。
    await gesture.moveTo(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(3)));
    expect(activeCover(tester), 3);

    // 再指向下一集：预览跟着走。
    await gesture.moveTo(tester.getCenter(nextTile));
    await tester.pumpAndSettle();
    expect(heroCover(tester), endsWith(coverName(4)));
    expect(activeCover(tester), 4);
  });

  testWidgets('悬停封面条上的某一张，预览的就是那一张', (WidgetTester tester) async {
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

    expect(heroCover(tester), endsWith(coverName(5)));
    expect(backdropCover(tester), endsWith(coverName(5)));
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
    expect(find.byKey(const ValueKey<String>('episode-23')), findsNothing);
    expect(detailScroll().offset, 0);
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('episode-10'));

    // 点第 11 张封面 (一集一张，它对应第 11 集)，网格往下滚。
    await tester.tap(thumb(10));
    await tester.pumpAndSettle();

    expect(detailScroll().offset, greaterThan(0));
    expect(find.byKey(const ValueKey<String>('episode-23')), findsOneWidget);

    // 焦点也落到那一集上：接着按方向键或 Enter 就从这儿走。
    // (鼠标点过之后不画焦点环 —— 那圈琥珀金只认键盘操作，见 AGENTS 的「焦点只有一种表达」。)
    final Finder tile = find.byKey(const ValueKey<String>('episode-10'));
    expect(tester.widget<EpisodeTile>(tile).focusNode?.hasFocus, isTrue);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'episode-10');
  });
}
