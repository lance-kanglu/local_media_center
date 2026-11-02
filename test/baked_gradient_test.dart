import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/widgets/baked_gradient.dart';

/// 渐变烘焙的缓存键：按结构相等取图，**不是**按 hashCode。
///
/// 海报卡片与占位封面每帧重画，渐变靠这张小图省掉光栅线程上的现算
/// (见 `lib/widgets/baked_gradient.dart` 的类注释)；键若只拿 `Object.hash` 当
/// Map 键，两组不同渐变撞上就互相串图 —— 画错且取决于调用顺序，不可复现。
void main() {
  /// 所有实例共用一个 hashCode 的渐变：模拟两条不同渐变散列撞在一起。
  ///
  /// `LinearGradient` 的 `==` 认 colors / stops / begin / end / tileMode，
  /// 两个实例只有颜色不同时并不相等，但 hashCode 在这里故意相同。
  LinearGradient collide(List<Color> colors) => _CollidingGradient(
    colors: colors,
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  /// 读这张小图第 [y] 行中间那个像素的颜色。
  Future<Color> pixelAt(WidgetTester tester, ui.Image image, int y) async {
    late ByteData raw;
    await tester.runAsync(() async {
      raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    });
    final Uint8List bytes = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    final int index = (y * image.width + image.width ~/ 2) * 4;
    return Color.fromARGB(
      bytes[index + 3],
      bytes[index],
      bytes[index + 1],
      bytes[index + 2],
    );
  }

  testWidgets('hash 相撞的两条渐变各拿各的图', (WidgetTester tester) async {
    final LinearGradient red = collide(<Color>[
      Color(0xFFFF0000),
      Color(0x00FF0000),
    ]);
    final LinearGradient blue = collide(<Color>[
      Color(0xFF0000FF),
      Color(0x000000FF),
    ]);
    expect(red.hashCode, blue.hashCode, reason: '这组样例就是为了撞 hash');

    final ui.Image redImage = bakedGradient(red, width: 1, height: 8);
    final ui.Image blueImage = bakedGradient(blue, width: 1, height: 8);
    expect(identical(redImage, blueImage), isFalse, reason: '不同的渐变不能共用同一张烘焙图');

    final Color redTop = await pixelAt(tester, redImage, 0);
    final Color blueTop = await pixelAt(tester, blueImage, 0);
    expect(redTop.r, greaterThan(redTop.b), reason: '红色那条烘焙出来该是红色');
    expect(blueTop.b, greaterThan(blueTop.r), reason: '蓝色那条烘焙出来该是蓝色');
  });

  testWidgets('结构相等的渐变仍然只烘一次', (WidgetTester tester) async {
    final LinearGradient first = collide(<Color>[
      Color(0xFF102030),
      Color(0x00102030),
    ]);
    final LinearGradient second = collide(<Color>[
      Color(0xFF102030),
      Color(0x00102030),
    ]);
    expect(
      identical(
        bakedGradient(first, width: 1, height: 8),
        bakedGradient(second, width: 1, height: 8),
      ),
      isTrue,
      reason: '键改成结构相等之后，相同渐变照样命中缓存',
    );
  });
}

/// 见 [main] 里的 `collide`。
class _CollidingGradient extends LinearGradient {
  const _CollidingGradient({
    required super.colors,
    required super.begin,
    required super.end,
  });

  /// 故意与颜色无关，用来撞另一个实例的 hash；等值判定仍走父类。
  @override
  int get hashCode => 7;

  @override
  bool operator ==(Object other) =>
      other is _CollidingGradient && super == other;
}
