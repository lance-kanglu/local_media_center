import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home/poster_wall.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/media_image.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 「海报墙 ⇄ 详情页」转场不卡顿的几条不变量。
///
/// 背景：Material 的 zoom 转场会把**整条路由同步光栅化成一张快照**
/// (`SnapshotWidget` → `Layer.toImageSync`)，所以在转场开头那一两帧里，路由里
/// **任何**一次离屏渲染 (整屏高斯模糊、`Opacity` 图层、逐帧重画的模糊投影) 都会被
/// 整块算进去。本机 2560 × 1600 @ 165 Hz 实测 (profile 模式 + `addTimingsCallback`)：
///
/// | 场景 | 每轮最差一帧的光栅耗时 (中位) |
/// | --- | --- |
/// | 修之前 (整屏 sigma 46 模糊 + `Opacity(0.5)`) | 进详情页 61.8 ms / 返回 59.2 ms |
/// | 修之后 | 进详情页 48.4 ms / 返回 26.1 ms |
///
/// (平滑帧只要 0.8 ~ 2 ms；165 Hz 下每帧预算是 6.1 ms。)
/// 剩下的部分主要是那次快照本身的固定开销：把两条路由都换成空页面后仍有 ~27 ms。
///
/// 因此下面几条用例守的不是「某个数字」，而是**别再把这些离屏渲染加回来**。
const String _coverPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  late Directory sandbox;
  late Directory library;

  const String folder =
      '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p AVC-8bit AAC][zh-Hans]';

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_transition_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();

    final List<int> cover = base64Decode(_coverPngBase64);
    final Directory entry = Directory(
      '${library.path}${Platform.pathSeparator}$folder',
    );
    Directory('${entry.path}${Platform.pathSeparator}Thumbs')
        .createSync(recursive: true);
    File(
      '${entry.path}${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
    ).writeAsBytesSync(cover);
    for (int i = 1; i <= 3; i++) {
      File('${entry.path}${Platform.pathSeparator}SSSS.古立特 [0$i].mp4')
          .writeAsBytesSync(<int>[0]);
    }
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  Future<AppState> bootState() async {
    final AppState state = AppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
        ),
      ),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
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

  Future<void> openDetail(WidgetTester tester) async {
    await tester.tap(find.byType(PosterCard).first);
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);
  }

  /// 详情页里那一张封面 (主视觉)。背景那张是 64 像素的降采样图，按宽度区分。
  MediaImage heroCover(WidgetTester tester) {
    return tester
        .widgetList<MediaImage>(
          find.descendant(
            of: find.byType(DetailScreen),
            matching: find.byType(MediaImage),
          ),
        )
        .firstWhere((MediaImage image) => (image.cacheWidth ?? 0) > 64);
  }

  testWidgets('详情页背景用降采样的封面顶替整屏模糊，不再有离屏图层', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);
    await openDetail(tester);

    // 整屏高斯模糊 (ImageFiltered) 会随那次「同步光栅化成快照」整块砸在光栅线程上。
    expect(
      find.byType(ImageFiltered),
      findsNothing,
      reason: '详情页背景不许再用整屏 ImageFiltered 模糊',
    );

    // `Opacity` widget 会给整棵子树开一个离屏图层；压暗应当画进图片自己的 alpha 里。
    expect(
      find.descendant(
        of: find.byType(DetailScreen),
        matching: find.byType(Opacity),
      ),
      findsNothing,
      reason: '压暗要用 MediaImage.opacity，不要在外面套 Opacity',
    );

    final MediaImage backdrop = tester
        .widgetList<MediaImage>(
          find.descendant(
            of: find.byType(DetailScreen),
            matching: find.byType(MediaImage),
          ),
        )
        .firstWhere((MediaImage image) => (image.cacheWidth ?? 0) <= 64);
    expect(backdrop.opacity, 0.5, reason: '背景仍然是半透明的，否则比修之前亮一档');
  });

  testWidgets('海报墙与详情页共用同一个封面解码宽度', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    final int wallWidth = AppTheme.coverCacheWidth(
      tester.element(find.byType(PosterCard).first),
    );
    final MediaImage wallCover = tester.widget<MediaImage>(
      find
          .descendant(
            of: find.byType(PosterCard).first,
            matching: find.byType(MediaImage),
          )
          .first,
    );
    expect(wallCover.cacheWidth, wallWidth);

    await openDetail(tester);

    // 同一个宽度 = 同一个图片缓存键：Hero 飞行时用的就是墙上那张已经解好的图，
    // 不会为另一个尺寸再读盘 + 解码一次 (那会让海报先空一下再补上)。
    expect(
      heroCover(tester).cacheWidth,
      AppTheme.coverCacheWidth(tester.element(find.byType(DetailScreen))),
    );
  });

  testWidgets('Hero 飞行途中的穿梭 widget 只有封面与圆角', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    final Hero hero = tester.widget<Hero>(
      find
          .descendant(
            of: find.byType(PosterCard).first,
            matching: find.byType(Hero),
          )
          .first,
    );
    expect(hero.flightShuttleBuilder, isNotNull, reason: '飞行途中要用便宜的穿梭 widget');

    final BuildContext context = tester.element(find.byType(PosterCard).first);
    final Widget shuttle = hero.flightShuttleBuilder!(
      context,
      const AlwaysStoppedAnimation<double>(0.5),
      HeroFlightDirection.push,
      context,
      context,
    );

    // 飞行是逐帧改尺寸的动画：穿梭 widget 里每多一层模糊投影 / 不透明度，
    // 都要逐帧重新离屏渲染一次 (实测这一项占了进详情页那次卡顿的三成)。
    expect(shuttle, isA<ClipRRect>());
    final MediaImage shuttleCover = (shuttle as ClipRRect).child as MediaImage;
    expect(
      shuttleCover.cacheWidth,
      tester
          .widget<MediaImage>(
            find
                .descendant(
                  of: find.byType(PosterCard).first,
                  matching: find.byType(MediaImage),
                )
                .first,
          )
          .cacheWidth,
      reason: '穿梭 widget 必须用墙上那个解码宽度，否则飞行途中要重新解码',
    );
  });

  testWidgets('选集卡片不用 AnimatedOpacity，半透明画进图标颜色里', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);
    await openDetail(tester);

    expect(
      find.descendant(
        of: find.byType(DetailScreen),
        matching: find.byType(AnimatedOpacity),
      ),
      findsNothing,
      reason: '一屏十几张选集卡就是十几个离屏图层，转场开头那次整屏快照要逐个合成',
    );

    final Icon icon = tester.widget<Icon>(
      find.byIcon(Icons.play_circle_fill_rounded).first,
    );
    // 常态下那个播放图标是 25% 不透明的次要色 —— 与修之前 AnimatedOpacity(0.25)
    // 的观感一致，只是不再走图层。
    expect(
      icon.color!.toARGB32(),
      AppTheme.textSecondary.withValues(alpha: 0.25).toARGB32(),
    );
  });

  test('海报墙最宽的格子不超过共用的封面解码宽度', () {
    // 两处共用一个解码宽度的前提：墙上的格子不会比详情页主视觉更宽。
    expect(kPosterMaxTile, lessThanOrEqualTo(AppTheme.posterWidth));

    // 解码宽度按 DPR 折算，任何 DPR 下都要够格子用。
    for (final double dpr in <double>[1, 1.25, 1.5, 2, 2.5, 3]) {
      final double physical = kPosterMaxTile * dpr;
      expect(
        (AppTheme.posterWidth * dpr).round(),
        greaterThanOrEqualTo(physical.ceil()),
        reason: 'DPR $dpr 下墙上的格子会缺像素',
      );
    }
  });
}
