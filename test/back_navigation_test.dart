import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/back_navigation.dart';

/// 全局返回键：Esc 与 Backspace 都返回上一页，输入框里的 Backspace 仍然是删字符。
///
/// 这一层照 `main.dart` 的真实接线搭：`navigatorKey` + [BackNavigation] 包住
/// `MaterialApp.builder` 的 child。旧实现把 `Navigator.maybeOf(context)` 写在 builder 里，
/// 而那个 context 在 Navigator **之上** (`WidgetsApp.build` 用 Builder 包住路由)，
/// 于是处理器永远拿到 null、Esc 从未生效 —— 第二条用例守的就是它。
void main() {
  Widget app() {
    final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
    return MaterialApp(
      navigatorKey: navigatorKey,
      theme: AppTheme.dark(),
      home: const _WallPage(),
      builder: (BuildContext context, Widget? child) => BackNavigation(
        navigatorKey: navigatorKey,
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }

  Future<void> openDetail(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('进详情页'));
    await tester.pumpAndSettle();
    expect(find.text('详情页'), findsOneWidget);
  }

  testWidgets('Backspace 返回上一页', (WidgetTester tester) async {
    await openDetail(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(find.text('详情页'), findsNothing);
    expect(find.text('海报墙'), findsOneWidget);
  });

  testWidgets('Esc 同样能返回上一页', (WidgetTester tester) async {
    await openDetail(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('详情页'), findsNothing);
    expect(find.text('海报墙'), findsOneWidget);
  });

  testWidgets('输入框里的 Backspace 只删字符，不会顺手返回上一页', (WidgetTester tester) async {
    await openDetail(tester);

    await tester.enterText(find.byType(TextField), 'vcb');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'vcb',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'vc',
      reason: '退格落在输入框上时是「删一个字」，要被输入框自己吃掉',
    );
    expect(find.text('详情页'), findsOneWidget, reason: '删字符不该被当成返回上一页');
  });

  testWidgets('海报墙上没有可返回的页面时按 Backspace 不做任何事', (WidgetTester tester) async {
    await tester.pumpWidget(app());

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(find.text('海报墙'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// 假的「海报墙」：只有一个进详情页的按钮。
class _WallPage extends StatelessWidget {
  const _WallPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('海报墙'),
            FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const _DetailPage()),
              ),
              child: const Text('进详情页'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 假的详情页：一个标题加一个输入框，用来分辨「Backspace 是返回还是删字符」。
class _DetailPage extends StatefulWidget {
  const _DetailPage();

  @override
  State<_DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<_DetailPage> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('详情页'),
            SizedBox(width: 240, child: TextField(controller: _controller)),
          ],
        ),
      ),
    );
  }
}
