import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/theme/app_theme.dart';

/// 取一段文字最终交给引擎的样式。
///
/// `RenderParagraph` 拿到的 `InlineSpan` 已经把 `DefaultTextStyle` 合并进去了，
/// 也就是引擎真正用来选字体的那份样式 —— 只看 `Text.style` 会漏掉被组件主题
/// 整份替换掉的那种情况。
TextStyle resolvedStyle(WidgetTester tester, String text) {
  final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
    find.text(text),
  );
  return paragraph.text.style!;
}

/// 样式里是否带上了「简体 → 繁体 → 日文」这条汉字回退链。
bool hasCjkChain(TextStyle? style) {
  return style?.fontFamily == AppTheme.fontFamily &&
      (style?.fontFamilyFallback?.contains(AppTheme.fontFamilyFallback.first) ??
          false);
}

void main() {
  test('汉字回退链按「简体 → 繁体 → 日文」排列', () {
    const List<String> chain = AppTheme.fontFamilyFallback;

    // 简体字库必须排在繁体、日文字库前面，否则「海」「画」这类中日字形有别的字
    // 会优先写成日文字形。
    expect(chain.first, 'Microsoft YaHei UI');
    expect(
      chain.indexOf('Microsoft YaHei UI'),
      lessThan(chain.indexOf('Microsoft JhengHei UI')),
    );
    expect(
      chain.indexOf('Microsoft YaHei UI'),
      lessThan(chain.indexOf('SimHei')),
    );
    expect(
      chain.indexOf('Microsoft JhengHei UI'),
      lessThan(chain.indexOf('Yu Gothic UI')),
    );
    expect(chain.indexOf('SimHei'), lessThan(chain.indexOf('Yu Gothic UI')));
  });

  testWidgets('普通文字、按钮、输入框提示、提示气泡与浮动提示都用同一套字体', (WidgetTester tester) async {
    final GlobalKey<ScaffoldMessengerState> messengerKey =
        GlobalKey<ScaffoldMessengerState>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        scaffoldMessengerKey: messengerKey,
        home: Scaffold(
          body: Column(
            children: <Widget>[
              const Text('普通文字'),
              FilledButton(onPressed: () {}, child: const Text('按钮文字')),
              const TextField(decoration: InputDecoration(hintText: '输入框提示')),
              const Tooltip(message: '提示气泡文字', child: Text('悬停目标')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(hasCjkChain(resolvedStyle(tester, '普通文字')), isTrue);
    expect(hasCjkChain(resolvedStyle(tester, '按钮文字')), isTrue);
    expect(hasCjkChain(resolvedStyle(tester, '输入框提示')), isTrue);

    // 提示气泡的文字在浮层里，长按才会出现。
    await tester.longPress(find.text('悬停目标'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(hasCjkChain(resolvedStyle(tester, '提示气泡文字')), isTrue);

    // 浮动提示 (SnackBar) 的内容样式也是组件主题给的。
    messengerKey.currentState!.showSnackBar(
      const SnackBar(content: Text('浮动提示文字')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(hasCjkChain(resolvedStyle(tester, '浮动提示文字')), isTrue);

    // 让 SnackBar 的自动消失计时器走完，别把它留到测试结束。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
