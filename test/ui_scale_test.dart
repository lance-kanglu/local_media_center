import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/app_platform.dart';
import 'package:local_media_center/widgets/app_ui_scale.dart';

void main() {
  setUp(() => AppPlatform.debugSetAndroid(true));
  tearDown(() => AppPlatform.debugSetAndroid(null));

  test('Android 平板按 1280 基准放大，Windows 与窄屏保持 1', () {
    expect(
      uiScaleFor(const Size(1385, 866), isAndroid: true),
      closeTo(1385 / 1280, 0.0001),
    );
    expect(uiScaleFor(const Size(1280, 800), isAndroid: true), 1);
    expect(uiScaleFor(const Size(800, 600), isAndroid: true), 1);
    expect(uiScaleFor(const Size(2000, 1200), isAndroid: true), 1.3);
    expect(uiScaleFor(const Size(1385, 866), isAndroid: false), 1);
  });

  testWidgets('缩放层给子树的逻辑视口正好是 1280 × 800', (WidgetTester tester) async {
    late Size childSize;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(1385, 866), devicePixelRatio: 2),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AppUiScale(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                childSize = constraints.biggest;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );

    expect(childSize.width, closeTo(1280, 0.1));
    expect(childSize.height, closeTo(866 / (1385 / 1280), 0.01));
  });
}
