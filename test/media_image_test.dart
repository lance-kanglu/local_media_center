import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/widgets/media_image.dart';

/// 占位图 (封面缺失或无法解码) 的尺寸适配。
///
/// 首页「继续观看」卡片上的封面只有 38 × 58，占位图那 14 像素内边距加一行
/// 15 像素的标题根本放不下 —— 硬画就是 RenderFlex 溢出，调试构建里表现为
/// 那圈黄色警告条。下面的用例量的是「会不会溢出」，溢出会让用例直接失败。
void main() {
  Future<void> pumpPlaceholder(
    WidgetTester tester, {
    required Size size,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: const MediaImage(path: null, label: 'SSSS.古立特'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('小格子里的占位图只留底色，不放标题也不溢出', (WidgetTester tester) async {
    await pumpPlaceholder(tester, size: const Size(38, 58));

    expect(tester.takeException(), isNull, reason: '小格子里的占位图不应溢出');
    expect(find.text('SSSS.古立特'), findsNothing);
  });

  testWidgets('海报尺寸的占位图照常画标题', (WidgetTester tester) async {
    await pumpPlaceholder(tester, size: const Size(232, 348));

    expect(tester.takeException(), isNull);
    expect(find.text('SSSS.古立特'), findsOneWidget);
  });
}
