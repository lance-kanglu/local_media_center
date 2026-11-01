import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/control_slot.dart';

/// 守住「ControlSlot 里的按钮文字不被压成一条」与「输入框 / 按钮等高」。
///
/// v1.38 之前按钮主题给了上下各 16 的内边距，而 `ControlSlot` 把按钮钉在 36 高，
/// 文字只剩 `36 - 32 = 4` 像素：Android 上 `Text` 会裁成一条横线，Noto 字体在那一
/// 条里几乎没有笔画，所以症状是「只看得见 + 图标」；换成 HarmonyOS 后那一小条里
/// 露出多条横笔，才看起来像乱码。这里量文字的实际高度，4 像素会被拦住。
void main() {
  testWidgets('ControlSlot 里的按钮文字保持完整行高', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Row(
            children: <Widget>[
              ControlSlot(
                child: FilledButton(onPressed: () {}, child: const Text('应用')),
              ),
              const SizedBox(width: 12),
              ControlSlot(
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('添加'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(tester.getSize(find.text('应用')).height, greaterThan(10));
    expect(tester.getSize(find.text('添加')).height, greaterThan(10));
  });

  testWidgets('输入框与 ControlSlot 里的按钮等高', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(hintText: '输入名称'),
                ),
              ),
              const SizedBox(width: 8),
              ControlSlot(
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('添加'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byType(TextField)).height,
      AppTheme.controlHeight,
    );
    expect(
      tester.getSize(find.byType(OutlinedButton)).height,
      AppTheme.controlHeight,
    );
  });
}
