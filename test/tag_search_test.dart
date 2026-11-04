import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/utils/tag_search.dart';

import 'test_helpers.dart';

/// 点标签 = 把 `[标签]` 写进搜索框并退回海报墙。
///
/// 退栈用的是 `popUntil(isFirst)` 而不是 `pop()`：标签胶囊同时出现在设置页与详情页，
/// 从「海报墙 → 设置 → 详情页」这条路上点标签，pop 一次只会退到设置页，
/// 搜索结果还是看不见。
void main() {
  testWidgets('从深层路由点标签，一步退回海报墙并带上搜索词', (WidgetTester tester) async {
    final AppState state = testAppState();
    await state.config.load();

    final List<String> log = <String>[];
    final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('海报墙')),
        ),
      ),
    );

    // 模拟「海报墙 → 设置 → 详情页」两层压在栈上的样子。
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () {
                log.add('设置');
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (BuildContext inner) => Scaffold(
                      body: Center(
                        child: TextButton(
                          onPressed: () {
                            log.add('详情页');
                            searchTagInWall(inner, 'GAINAX');
                          },
                          child: const Text('标签'),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('进设置'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('进设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签'));
    await tester.pumpAndSettle();

    expect(log, <String>['设置', '详情页']);
    // 搜索词按目录名里的形态走：方括号包起来才能只命中这个标签。
    expect(state.catalog.query, '[GAINAX]');
    // 一步回到最底层：再按一次返回就该退出应用了。
    expect(find.text('海报墙'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isFalse);
  });
}
