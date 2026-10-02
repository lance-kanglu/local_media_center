import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/cover_palette.dart';

/// 主色调提取与 Mica 管线 (参考 `ImageHelper.cs` 的移植) 的单元测试。
///
/// 这里断言的是**移植后的具体数值**：量化步长、过黑过白阈值、权重公式、遮罩 alpha
/// 都要与参考一致，改了参数就得同时改这里的期望值，不会悄悄漂走。
void main() {
  /// 造一张 RGBA 图，[at] 返回 `0xRRGGBB`，alpha 恒为不透明。
  Uint8List pixels(int width, int height, int Function(int x, int y) at) {
    final Uint8List out = Uint8List(width * height * 4);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final int rgb = at(x, y);
        final int index = (y * width + x) * 4;
        out[index] = (rgb >> 16) & 0xFF;
        out[index + 1] = (rgb >> 8) & 0xFF;
        out[index + 2] = rgb & 0xFF;
        out[index + 3] = 255;
      }
    }
    return out;
  }

  int channel(Uint8List rgba, int width, int x, int y, int shift) =>
      rgba[(y * width + x) * 4 + shift];

  double rowMean(Uint8List rgba, int width, int height, int y) {
    int sum = 0;
    for (int x = 0; x < width; x++) {
      final int index = (y * width + x) * 4;
      sum += rgba[index] + rgba[index + 1] + rgba[index + 2];
    }
    return sum / (width * 3);
  }

  group('dominantColorOf', () {
    test('全是过黑或过白的像素时退回灰', () {
      final Uint8List black = pixels(20, 20, (int x, int y) => 0x000000);
      final Uint8List white = pixels(20, 20, (int x, int y) => 0xFFFFFF);
      final Uint8List mixed = pixels(
        20,
        20,
        (int x, int y) => x.isEven ? 0xFFFFFF : 0x000000,
      );
      for (final Uint8List image in <Uint8List>[black, white, mixed]) {
        expect(dominantColorOf(image, 20, 20), const Color(0xFF808080));
      }
      expect(dominantColorOf(Uint8List(0), 0, 0), const Color(0xFF808080));
    });

    test('饱和的红胜过面积更大的灰底', () {
      // 四分之三是中灰 (饱和度 0，权重 0)，四分之一是饱和红。
      final Uint8List image = pixels(
        20,
        20,
        (int x, int y) => x < 15 ? 0x808080 : 0xC81E1E,
      );
      final Color color = dominantColorOf(image, 20, 20);
      expect((color.r * 255).round(), closeTo(0xC8, 2));
      expect((color.g * 255).round(), closeTo(0x1E, 2));
      expect((color.b * 255).round(), closeTo(0x1E, 2));
    });

    test('同样面积时，亮度更接近 0.6 的颜色权重更大', () {
      // 纯蓝 l = 0.5，权重 = 数量 × 1 × (1 − 0.1 × 1.8) = 0.82 × 数量；
      // (51, 51, 255) 的 l = 0.6，权重 = 数量 × 1 × 1 = 数量。
      final Uint8List image = pixels(
        20,
        20,
        (int x, int y) => x < 10 ? 0x0000FF : 0x3333FF,
      );
      final Color color = dominantColorOf(image, 20, 20);
      expect((color.r * 255).round(), closeTo(0x33, 2));
      expect((color.b * 255).round(), closeTo(0xFF, 2));
    });

    test('落在同一个量化桶里的颜色取均值', () {
      // (100,20,20) 与 (108,28,28) 都量化到 (96,16,16) 这个桶。
      final Uint8List image = pixels(
        20,
        20,
        (int x, int y) => x < 10 ? 0x641414 : 0x6C1C1C,
      );
      final Color color = dominantColorOf(image, 20, 20);
      expect((color.r * 255).round(), closeTo(104, 1));
      expect((color.g * 255).round(), closeTo(24, 1));
    });

    test('过亮的像素被过滤：只剩它时就退回灰', () {
      // 均值 (255 + 240 + 200) / 3 = 231.7 > 230。
      final Uint8List image = pixels(10, 10, (int x, int y) => 0xFFF0C8);
      expect(dominantColorOf(image, 10, 10), const Color(0xFF808080));
    });
  });

  group('adjustForUi', () {
    test('暗色模式下过暗的近灰颜色被提到 0.4 以上', () {
      // l = 64/255 = 0.251 → 0.3 + 0.251 × 0.5 = 0.4255 → 灰度 ≈ 109。
      // (0x808080 试不出来：它的 l = 0.502 已经不低了，第一步就不触发。)
      final Color color = adjustForUi(const Color(0xFF404040), darkMode: true);
      for (final double value in <double>[color.r, color.g, color.b]) {
        expect((value * 255).round(), closeTo(109, 2));
      }
    });

    test('暗色模式下纯蓝被提亮、提饱和 (蓝色区间的差异化处理)', () {
      final Color color = adjustForUi(const Color(0xFF0000FF), darkMode: true);
      final (double h, double s, double l) = rgbToHsl(
        color.r,
        color.g,
        color.b,
      );
      expect(h, closeTo(240 / 360, 0.01), reason: '色相不该变');
      expect(l, closeTo(0.625, 0.01), reason: '亮度 0.5 → min(0.7, ×1.25)');
      expect(s, closeTo(0.768, 0.01), reason: '饱和度先降到 0.64，再 ×1.2');
    });

    test('亮色模式下近灰的颜色被压到 0.6 以内', () {
      final Color color = adjustForUi(const Color(0xFFC8C8C8), darkMode: false);
      for (final double value in <double>[color.r, color.g, color.b]) {
        expect((value * 255).round(), closeTo(153, 2));
      }
    });
  });

  group('micaWashPixels', () {
    test('遮罩自上而下加深，且输出不透明', () {
      final Uint8List image = pixels(8, 8, (int x, int y) => 0x808080);
      // tintStrength 取 0：这一条只看遮罩与对比度，染色会把它往主色调上拉回来。
      final Uint8List out = micaWashPixels(
        image,
        8,
        8,
        darkMode: true,
        tint: const Color(0xFF808080),
        tintStrength: 0,
      );

      // 对比度以 l = 0.5 为轴，中灰不变；遮罩从 alpha 150/255 涨到 180/255。
      expect(rowMean(out, 8, 8, 0), closeTo(128 * (1 - 150 / 255), 1.5));
      expect(rowMean(out, 8, 8, 7), closeTo(128 * (1 - 180 / 255), 1.5));
      expect(
        rowMean(out, 8, 8, 0),
        greaterThan(rowMean(out, 8, 8, 7)),
        reason: '遮罩是自上而下的线性加深',
      );
      for (int i = 3; i < out.length; i += 4) {
        expect(out[i], 255, reason: '背景必须是画好的不透明像素');
      }
    });

    test('染色把背景往主色调上拉', () {
      final Uint8List image = pixels(4, 4, (int x, int y) => 0x808080);
      final Uint8List plain = micaWashPixels(
        image,
        4,
        4,
        darkMode: true,
        tint: const Color(0xFF808080),
      );
      final Uint8List tinted = micaWashPixels(
        image,
        4,
        4,
        darkMode: true,
        tint: const Color(0xFFFF0000),
      );
      expect(
        channel(tinted, 4, 0, 0, 0) - channel(tinted, 4, 0, 0, 1),
        greaterThan(30),
        reason: '染红之后红通道要明显高于绿通道',
      );
      expect(
        channel(tinted, 4, 0, 0, 0),
        greaterThan(channel(plain, 4, 0, 0, 0)),
      );
    });

    test('高对比度的像素被往中灰拉 (对比度 -1)', () {
      final Uint8List image = pixels(4, 4, (int x, int y) => 0xF0F0F0);
      final Uint8List out = micaWashPixels(
        image,
        4,
        4,
        darkMode: true,
        tint: const Color(0xFF808080),
      );
      // 亮部只会更暗 (往 0.5 收)，不可能更亮。
      expect(channel(out, 4, 0, 0, 0), lessThan(0xF0));
    });
  });
}
