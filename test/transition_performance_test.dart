import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail/detail_backdrop.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home/poster_wall.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/fade_page_transitions_builder.dart';
import 'package:local_media_center/widgets/media_image.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 「海报墙 ⇄ 详情页」转场不卡顿的不变量。
///
/// 背景：Material 默认的 zoom 转场把进入 / 退出的两条路由**同步光栅化成一张
/// 快照** (`SnapshotWidget` → `Layer.toImageSync`) 再缩放，路由里任何离屏渲染
/// 都在这一刻一次性付清，还外加快照本身的固定开销。本机 (2278 × 1369 物理像素
/// / DPR 2.0 / 165 Hz，profile 模式 + `addTimingsCallback`，8 轮取「每轮最差
/// 一帧」的中位) 对照过三种方案：
///
/// | 转场方案 | 进详情页 | 返回海报墙 |
/// | --- | --- | --- |
/// | zoom 转场 (整条路由快照) | 42.5 ms | 30.5 ms |
/// | zoom 转场但关掉快照 | 84.1 ms | (同量级，直接否决) |
/// | **纯淡入转场 (现在)** | **10.0 ms** | **9.9 ms** |
///
/// (165 Hz 每帧预算 6.1 ms；平滑帧 0.8 ~ 2 ms。zoom 关掉快照反而更慢，是因为
/// 每帧都要按新的缩放比例把整条路由重光栅一遍 —— 快照恰恰是 zoom 唯一付得起的
/// 做法，所以根治只能换转场几何，见 [FadePageTransitionsBuilder]。)
///
/// 因此下面的用例守两类东西：
///   1. **根因**：转场不许再出现整条路由的快照 —— 那是所有离屏渲染被一次付清
///      的地方，也是本页一切历史教训的源头；
///   2. **成本卫生**：首帧光栅与逐帧动画里别放整屏 / 逐卡片的离屏图层。这几条
///      与转场机制无关，在任何转场设计下都要付全价。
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
      cacheStore: const NullScanCacheStore(),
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

  testWidgets('转场不再把整条路由光栅化成快照', (WidgetTester tester) async {
    // 根因守卫：只要有人把 zoom 快照转场加回来，SnapshotWidget 就会回到树上。
    expect(
      AppTheme.dark().pageTransitionsTheme.builders[TargetPlatform.windows],
      isA<FadePageTransitionsBuilder>(),
      reason: '页面转场必须走不快照的淡入转场',
    );

    final AppState state = await bootState();
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard).first);

    // 转场中途看一次 (快照是转场一开始就要付清的)，落定后再看一次。
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      find.byType(SnapshotWidget),
      findsNothing,
      reason: '转场不许把整条路由同步光栅化成快照',
    );
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);
    expect(find.byType(SnapshotWidget), findsNothing);
  });

  testWidgets('详情页背景的模糊在 widget 树外烘焙，页面里不留离屏图层', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);
    await openDetail(tester);

    // 整屏高斯模糊在详情页首帧光栅与淡入期间都要付全价 (165 Hz 每帧预算 6.1 ms)。
    // 背景现在走 Mica 管线 (对比度 / 遮罩 / 染色 + 大半径模糊)，但那一步是在
    // CoverBackdropLoader 里对一张 192 × 288 的小图烘焙一次，与 widget 树无关 ——
    // 树上只该留下一次纹理绘制，所以这里一条 ImageFiltered 都不许有。
    expect(
      find.byType(ImageFiltered),
      findsNothing,
      reason: '背景的模糊要在树外烘焙，不许在页面上挂 ImageFiltered',
    );

    // `Opacity` widget 会给整棵子树开一个全屏离屏图层；遮罩与压暗都算进背景图的
    // 像素里了，页面上不需要它。
    expect(
      find.descendant(
        of: find.byType(DetailScreen),
        matching: find.byType(Opacity),
      ),
      findsNothing,
      reason: '遮罩 / 压暗要算进像素，不要在外面套 Opacity',
    );
    expect(
      find.descendant(
        of: find.byType(DetailScreen),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );

    // 背景层仍然是详情页的固定组件 (它自己负责把烘焙好的图铺满)。
    expect(find.byType(DetailBackdrop), findsOneWidget);

    // 测试里图片解码是关掉的，所以此时只画页面底色：这条同时说明背景缺失时页面
    // 不会报错。真正烘焙出来的背景图 (尺寸、不透明、遮罩方向、染色) 由
    // test/cover_backdrop_test.dart 断言。
    expect(
      find.descendant(
        of: find.byType(DetailBackdrop),
        matching: find.byType(RawImage),
      ),
      findsNothing,
    );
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
    // 都要逐帧重新离屏渲染一次，所以它只保留封面与圆角。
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
      reason: '一屏十几张选集卡就是十几个离屏图层，悬停动画期间要逐帧逐个合成',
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
