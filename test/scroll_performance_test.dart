import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/widgets/baked_gradient.dart';
import 'package:local_media_center/widgets/bottom_fade.dart';
import 'package:local_media_center/widgets/media_image.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 滚动帧成本的不变量：**海报墙上不许逐帧现算渐变**。
///
/// 背景：Windows 上跑的是 Impeller 的 OpenGLES 后端，`BoxDecoration` 里的一条
/// `LinearGradient` 是每一帧在光栅线程上现算的，本机实测一条 1.2 ms —— 海报墙一屏
/// 15 张海报，滚动时每帧 19.5 ms，165 Hz 的屏幕上只跑出 32 fps (一次滚轮格子要等
/// 十几毫秒才画完，看着就是「一顿一顿」)。把这条渐变换成烘焙好的小图之后，同样滚动的
/// 每帧只要 1.5 ms、117 fps。
///
/// 前后对照 (profile 模式，`tool/scroll_profile.dart`，条件：2278 × 1369 物理像素 /
/// DPR 2 / 165 Hz，逐帧推进滚动位姿，取「移动帧光栅耗时」的中位)：
///
/// | 海报墙 | 每帧光栅 | 帧率 |
/// | --- | --- | --- |
/// | 逐帧现算渐变；真实封面 | 19.5 ~ 20.8 ms | 32 fps |
/// | 逐帧现算渐变；占位封面 | 17.7 ms | 31 fps |
/// | **烘焙成小图；真实封面** | **1.4 ms** | **109 fps** |
/// | **烘焙成小图；占位封面** | **1.5 ms** | **106 fps** |
///
/// (同一台机器上「把整张海报换成纯色块」的对照是 1.1 ms，也就是说滚动这一帧的成本
/// 几乎只剩这条渐变。渐变本身是死的，没必要每帧算一遍。)
///
/// 于是这里守三类东西：
///   1. **根因**：海报卡片与占位封面里不许再出现 `gradient` 的 `BoxDecoration`；
///   2. **观感**：烘焙图必须与原来那条 `LinearGradient` 逐像素相符 (否则「不卡了」
///      是用画面换来的)；
///   3. **只烘焙一次**：同一组参数必须复用同一张 `ui.Image`，不能每帧重新出图。
void main() {
  setUp(disableRealImageLoading);
  tearDown(enableRealImageLoading);

  /// 取某一行像素的三通道均值。
  double rowMean(ByteData data, int imageWidth, Rect rect, int y, {int? dpr}) {
    final int left = rect.left.round();
    final int right = rect.right.round() - 1;
    int sum = 0;
    int count = 0;
    for (int x = left; x <= right; x++) {
      final int offset = (y * imageWidth + x) * 4;
      sum +=
          data.getUint8(offset) +
          data.getUint8(offset + 1) +
          data.getUint8(offset + 2);
      count += 3;
    }
    return sum / count;
  }

  testWidgets('底部渐隐的烘焙图与原 LinearGradient 逐行相符', (WidgetTester tester) async {
    // 白底之上画这一层，透明与压暗都能从合成结果里读出来。
    Widget tile(Widget child) => Container(
      width: 120,
      height: 240,
      color: const Color(0xFFFFFFFF),
      child: child,
    );

    final GlobalKey boundaryKey = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundaryKey,
          child: Row(
            children: <Widget>[
              // 对照组：修之前那条逐帧现算的渐变。
              tile(
                const DecoratedBox(
                  key: ValueKey<String>('gradient'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.center,
                      end: Alignment.bottomCenter,
                      colors: <Color>[Color(0x00000000), Color(0xCC000000)],
                    ),
                  ),
                ),
              ),
              // 修之后：烘焙好的小图。
              tile(const BottomFade(key: ValueKey<String>('baked'))),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    late ByteData data;
    late int width;
    await tester.runAsync(() async {
      final RenderRepaintBoundary boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      // toImage 默认 1 像素 / 逻辑像素，坐标可以直接用 tester.getRect。
      final ui.Image shot = await boundary.toImage();
      width = shot.width;
      data = (await shot.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      shot.dispose();
    });

    final Rect gradient = tester.getRect(
      find.byKey(const ValueKey<String>('gradient')),
    );
    final Rect baked = tester.getRect(
      find.byKey(const ValueKey<String>('baked')),
    );

    // 先确认对照组里这条渐隐真的画出来了：顶端接近白底，底端明显压暗。
    final double top = rowMean(data, width, gradient, gradient.top.round() + 2);
    final double bottom = rowMean(
      data,
      width,
      gradient,
      gradient.bottom.round() - 2,
    );
    expect(top - bottom, greaterThan(60), reason: '对照组里渐隐必须看得出来，否则这条用例是恒真的');

    // 逐行比对 (每 4 行取一次)：烘焙图是把 128 行的渐变拉伸出来的，线性渐变在
    // 双线性插值下应当逐像素还原，实测逐行最大差 1.25。
    double worst = 0;
    for (int y = gradient.top.round(); y < gradient.bottom.round(); y += 4) {
      final double expected = rowMean(data, width, gradient, y);
      final double actual = rowMean(data, width, baked, y);
      worst = worst > (expected - actual).abs()
          ? worst
          : (expected - actual).abs();
    }
    expect(worst, lessThan(3), reason: '烘焙图与原来的渐变必须逐行相符 (实测逐行最大差 1.25)');
  });

  testWidgets('斜向的底色渐变 (占位封面那一条) 烘焙后同样逐行相符', (WidgetTester tester) async {
    // 占位封面用的是 topLeft → bottomRight 的斜向渐变，按 2:3 (海报的比例) 烘焙、
    // 再拉进 2:3 的框里 —— 方向与台阶都要与原渐变一致。
    // 用一对明暗差别够大的颜色 (占位封面的调色板本身偏暗，逐行均值差不够撑起
    // 下面那条「对照组看得见」的断言)；要验的是烘焙这件事，颜色取哪一对无关。
    const List<Color> colors = <Color>[Color(0xFF88AACC), Color(0xFF102030)];
    const LinearGradient gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: colors,
    );

    Widget tile(Widget child, String key) => SizedBox(
      key: ValueKey<String>(key),
      width: 120,
      height: 180,
      child: child,
    );

    final GlobalKey boundaryKey = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundaryKey,
          child: Row(
            children: <Widget>[
              tile(
                const DecoratedBox(
                  decoration: BoxDecoration(gradient: gradient),
                ),
                'gradient',
              ),
              tile(
                RawImage(
                  image: bakedGradient(gradient, width: 32, height: 48),
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.low,
                ),
                'baked',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    late ByteData data;
    late int width;
    await tester.runAsync(() async {
      final RenderRepaintBoundary boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ui.Image shot = await boundary.toImage();
      width = shot.width;
      data = (await shot.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      shot.dispose();
    });

    final Rect plain = tester.getRect(
      find.byKey(const ValueKey<String>('gradient')),
    );
    final Rect baked = tester.getRect(
      find.byKey(const ValueKey<String>('baked')),
    );

    // 对照组确实是一条斜向渐变：左上比右下亮。
    final double topLeft = rowMean(data, width, plain, plain.top.round() + 2);
    final double bottomRight = rowMean(
      data,
      width,
      plain,
      plain.bottom.round() - 2,
    );
    expect(
      topLeft - bottomRight,
      greaterThan(20),
      reason: '对照组里渐变必须看得出来，否则这条用例是恒真的',
    );

    double worst = 0;
    for (int y = plain.top.round(); y < plain.bottom.round(); y += 3) {
      final double expected = rowMean(data, width, plain, y);
      final double actual = rowMean(data, width, baked, y);
      worst = worst > (expected - actual).abs()
          ? worst
          : (expected - actual).abs();
    }
    expect(
      worst,
      lessThan(3),
      reason: '斜向渐变烘焙后也要逐行相符 (32 x 48 拉伸到 2:3 的框，实测逐行最大差 0.7)',
    );
  });

  testWidgets('海报卡片里不再逐帧现算渐变', (WidgetTester tester) async {
    final MediaSeries series = MediaSeries(
      key: '2018|演示',
      versions: <MediaEntry>[
        MediaEntry(
          dirPath: r'C:\演示',
          meta: MediaMeta(folderName: '演示', title: '演示'),
          episodes: <MediaEpisode>[],
        ),
      ],
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 232,
            height: 348,
            child: PosterCard(series: series, onTap: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final DecoratedBox box in tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(PosterCard),
        matching: find.byType(DecoratedBox),
      ),
    )) {
      final Decoration decoration = box.decoration;
      expect(
        decoration is BoxDecoration && decoration.gradient != null,
        isFalse,
        reason:
            '海报卡片上的一条 LinearGradient 每帧要花 1.2 ms，'
            '一屏 15 张就是 19.5 ms —— 用 BottomFade (烘焙成小图) 代替',
      );
    }

    // 渐隐仍然在，只是换了画法。
    expect(find.byType(BottomFade), findsOneWidget);
  });

  testWidgets('占位封面也不再逐帧现算渐变', (WidgetTester tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 232,
            height: 348,
            child: MediaImage(path: null, label: '没有封面的作品'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final DecoratedBox box in tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(MediaImage),
        matching: find.byType(DecoratedBox),
      ),
    )) {
      final Decoration decoration = box.decoration;
      expect(
        decoration is BoxDecoration && decoration.gradient != null,
        isFalse,
        reason: '没有封面的媒体库同样要滚得动：底色渐变也要烘焙成小图',
      );
    }
    expect(find.byType(RawImage), findsOneWidget);
  });

  testWidgets('同一组参数只烘焙一次', (WidgetTester tester) async {
    const LinearGradient gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[Color(0xFF2B3A55), Color(0xFF16202F)],
    );
    final ui.Image first = bakedGradient(gradient, width: 32, height: 48);
    final ui.Image second = bakedGradient(gradient, width: 32, height: 48);
    expect(
      identical(first, second),
      isTrue,
      reason: '每帧重新出图比现算渐变还贵 —— 烘焙结果必须缓存',
    );
    expect(first.width, 32);
    expect(first.height, 48);

    // 别的尺寸 / 别的渐变是另一份，不能串味。
    expect(
      identical(first, bakedGradient(gradient, width: 1, height: 128)),
      isFalse,
    );
    expect(
      identical(
        first,
        bakedGradient(
          const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFF23453F), Color(0xFF122220)],
          ),
          width: 32,
          height: 48,
        ),
      ),
      isFalse,
    );
  });
}
