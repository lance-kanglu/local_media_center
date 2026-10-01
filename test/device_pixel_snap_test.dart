import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/widgets/device_pixel_snap.dart';

/// 卡片底色的替身：纯色块画在纯色底上，边缘一旦被抗锯齿混过就会读出中间色。
const Color _background = Color(0xFF000000);
const Color _box = Color(0xFFFF0000);
const double _dpr = 2;

/// 造一个「尺寸与位置都落在半个设备像素上」的小方块 (真实海报是 188.5 × 282.75)。
Widget _scene({required bool snap}) {
  Widget box = const SizedBox(
    width: 20.25,
    height: 20.75,
    child: ColoredBox(color: _box),
  );
  if (snap) {
    box = DevicePixelSnap(devicePixelRatio: _dpr, child: box);
  }
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: RepaintBoundary(
        key: const ValueKey<String>('shot'),
        child: SizedBox(
          width: 60,
          height: 60,
          child: ColoredBox(
            color: _background,
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 10.3, top: 10.4),
                child: box,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<Set<int>> _paintedColors(WidgetTester tester) async {
  final RenderRepaintBoundary boundary = tester
      .renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey<String>('shot')),
      );
  late ByteData data;
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: _dpr);
    data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
  });
  final Set<int> colors = <int>{};
  for (int i = 0; i < data.lengthInBytes; i += 4) {
    colors.add(
      (data.getUint8(i) << 16) |
          (data.getUint8(i + 1) << 8) |
          data.getUint8(i + 2),
    );
  }
  return colors;
}

void main() {
  testWidgets('不对齐时方块边缘会被抗锯齿混出中间色 (对照)', (WidgetTester tester) async {
    await tester.pumpWidget(_scene(snap: false));
    await tester.pumpAndSettle();

    final Set<int> colors = await _paintedColors(tester);
    expect(
      colors.difference(<int>{_background.toARGB32() & 0xFFFFFF, 0xFF0000}),
      isNotEmpty,
      reason: '半覆盖的边缘像素本来就该混出中间色，这条对照用例说明下面那条断言测的是什么',
    );
  });

  testWidgets('DevicePixelSnap 把方块画在整数设备像素上，边缘只留下纯色', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_scene(snap: true));
    await tester.pumpAndSettle();

    final Set<int> colors = await _paintedColors(tester);
    expect(colors, <int>{_background.toARGB32() & 0xFFFFFF, 0xFF0000});
  });

  testWidgets('DevicePixelSnap 放大时同样对齐到设备像素', (WidgetTester tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: const ValueKey<String>('shot'),
            child: SizedBox(
              width: 60,
              height: 60,
              child: ColoredBox(
                color: _background,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10.3, top: 10.4),
                    child: DevicePixelSnap(
                      scale: 1.035,
                      devicePixelRatio: _dpr,
                      child: const SizedBox(
                        width: 20.25,
                        height: 20.75,
                        child: ColoredBox(color: _box),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Set<int> colors = await _paintedColors(tester);
    expect(colors, <int>{_background.toARGB32() & 0xFFFFFF, 0xFF0000});
  });
}
