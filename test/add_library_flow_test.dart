import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/platform_bridge.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/utils/app_platform.dart';
import 'package:local_media_center/widgets/manual_path_dialog.dart';

import 'test_helpers.dart';

/// 「添加媒体库」的两条 Android 路径。
///
/// 本文件只测对话框本身与「SAF 换算失败 → 改走手动输入」这一步分流：真正的
/// 添加会调 `addLibrary` (先异步 `dir.exists()` 再同步扫描)，那个异步文件 I/O
/// 一旦落在 widget 测试的 FakeAsync 区里就永远不完成 (见 test_helpers.dart 顶部)。
/// 端到端添加在真机上按接受标准验，用例里只喂假的 `submit`。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpDialog(
    WidgetTester tester, {
    required Future<String?> Function(String path) submit,
    String? initialPath,
    String? reason,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () => showManualPathDialog(
                  context,
                  submit: submit,
                  initialPath: initialPath,
                  reason: reason,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  group('手动输入路径', () {
    testWidgets('填好路径点「添加」后关闭对话框并返回路径', (tester) async {
      final List<String> submitted = <String>[];
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async {
                result = await showManualPathDialog(
                  context,
                  submit: (String path) async {
                    submitted.add(path);
                    return null;
                  },
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        '  /storage/emulated/0/Movies ',
      );
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(submitted, <String>[
        '/storage/emulated/0/Movies',
      ], reason: '要去掉首尾空白');
      expect(result, '/storage/emulated/0/Movies');
      expect(find.text('手动输入路径'), findsNothing, reason: '成功后就关掉');
    });

    testWidgets('添加失败时不关对话框，错误就地显示，改完能重试', (tester) async {
      final List<String> submitted = <String>[];
      await pumpDialog(
        tester,
        submit: (String path) async {
          submitted.add(path);
          return path.endsWith('正确的') ? null : '目录不存在';
        },
      );

      await tester.enterText(find.byType(TextField), '/storage/emulated/0/写错的');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(submitted, <String>['/storage/emulated/0/写错的']);
      expect(find.text('目录不存在'), findsOneWidget);
      expect(find.text('手动输入路径'), findsOneWidget, reason: '失败了不能关，否则用户得从头点一遍');

      await tester.enterText(find.byType(TextField), '/storage/emulated/0/正确的');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('手动输入路径'), findsNothing);
    });

    testWidgets('路径为空时不提交，只提示', (tester) async {
      final List<String> submitted = <String>[];
      await pumpDialog(
        tester,
        submit: (String path) async {
          submitted.add(path);
          return null;
        },
      );

      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(submitted, isEmpty);
      expect(find.text('路径不能为空'), findsOneWidget);
    });

    testWidgets('把走手动输入的原因与初始路径带进对话框', (tester) async {
      await pumpDialog(
        tester,
        submit: (String path) async => null,
        initialPath: '/storage/emulated/0/Download/动画',
        reason: '这个位置换算不出文件路径',
      );

      expect(find.text('这个位置换算不出文件路径'), findsOneWidget);
      expect(find.text('/storage/emulated/0/Download/动画'), findsOneWidget);
    });
  });

  group('添加媒体库的 Android 分流', () {
    setUp(() {
      AppPlatform.debugSetAndroid(true);
    });

    tearDown(() {
      AppPlatform.debugSetAndroid(null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PlatformBridge.channel, null);
    });

    testWidgets('SAF 换算失败时不再只弹一句错误，而是打开手动输入', (tester) async {
      // 选「最近」「下载」这类虚拟目录时，壳返回 unmappable_path；系统选择器里
      // 没有「上一级」可退，手打路径是唯一能走通的入口。
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PlatformBridge.channel, (MethodCall call) {
            if (call.method == 'pickFolder') {
              throw PlatformException(code: 'unmappable_path');
            }
            return Future<Object?>.value();
          });

      final AppState state = testAppState(
        store: InMemorySettingsStore(
          const AppSettings(hasCompletedFirstRun: true),
        ),
      );
      await state.bootstrap();

      useLogicalViewSize(tester, const Size(1600, 1400));
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();

      expect(find.text('手动输入路径'), findsOneWidget);
      expect(find.textContaining('换算不出文件路径'), findsWidgets);
      expect(state.library.libraries, isEmpty);
    });

    testWidgets('SAF 只是取消时什么都不弹', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PlatformBridge.channel, (MethodCall call) {
            return Future<Object?>.value();
          });

      final AppState state = testAppState(
        store: InMemorySettingsStore(
          const AppSettings(hasCompletedFirstRun: true),
        ),
      );
      await state.bootstrap();

      useLogicalViewSize(tester, const Size(1600, 1400));
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();

      expect(find.text('手动输入路径'), findsNothing);
      expect(state.library.libraries, isEmpty);
    });
  });
}
