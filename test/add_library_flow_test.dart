import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/platform_bridge.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/widgets/add_library_dialog.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/utils/app_platform.dart';
import 'package:local_media_center/widgets/manual_path_dialog.dart';

import 'test_helpers.dart';

/// 「添加媒体库」的两条 Android 路径。
///
/// 手动输入对话框的用例只喂假的 `submit`：真添加会走 `addLibrary` (一次
/// `existsSync`，扫描在后台跑)，对话框的校验语义与它无关，假的更省事。
///
/// 「点快捷入口 → 真的加进媒体库」那一条用的是真 `addLibrary`：路径校验是一次
/// 同步 `existsSync` (见 `ScanReport.validateLibraryPath` 的注释)，扫描在测试里
/// 走 `scanWithoutIsolate`，因此 FakeAsync 区里没有悬挂的异步文件 I/O。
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

  group('添加媒体库的第一步对话框', () {
    /// 打开对话框，返回「读当前结果」的闭包 —— 结果要等测试点了某一行之后才有。
    Future<AddLibraryRequest? Function()> open(
      WidgetTester tester, {
      List<String> roots = const <String>[],
      List<String> existingPaths = const <String>[],
    }) async {
      AddLibraryRequest? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async {
                result = await showAddLibraryDialog(
                  context,
                  roots: roots,
                  existingPaths: existingPaths,
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      return () => result;
    }

    testWidgets('点快捷入口直接返回那个目录', (tester) async {
      final AddLibraryRequest? Function() result = await open(
        tester,
        roots: const <String>['/storage/emulated/0', '/storage/1234-ABCD'],
      );
      expect(find.text('/storage/emulated/0'), findsOneWidget);

      await tester.tap(find.text('/storage/1234-ABCD'));
      await tester.pumpAndSettle();

      expect(result()!.source, AddLibrarySource.directory);
      expect(result()!.path, '/storage/1234-ABCD');
    });

    testWidgets('系统选择器与手动输入各返回自己的种类', (tester) async {
      AddLibraryRequest? Function() result = await open(tester);
      await tester.tap(find.text('用系统选择器选择'));
      await tester.pumpAndSettle();
      expect(result()?.source, AddLibrarySource.systemPicker);

      result = await open(tester);
      await tester.tap(find.text('手动输入路径'));
      await tester.pumpAndSettle();
      expect(result()?.source, AddLibrarySource.manualInput);
    });

    testWidgets('已经在列表里的根目录画成「已添加」且点不动', (tester) async {
      final AddLibraryRequest? Function() result = await open(
        tester,
        roots: const <String>['/storage/emulated/0', '/storage/1234-ABCD'],
        existingPaths: const <String>['/storage/emulated/0'],
      );

      expect(find.text('已添加'), findsOneWidget);
      await tester.tap(find.text('/storage/emulated/0'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(result(), isNull, reason: '已添加的入口不该能点');

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result(), isNull);
    });

    testWidgets('没有快捷入口时不显示那一段', (tester) async {
      await open(tester);
      expect(find.text('快捷入口'), findsNothing);
      expect(find.text('其它方式'), findsOneWidget);
      expect(find.text('用系统选择器选择'), findsOneWidget);
    });
  });

  group('添加媒体库的 Android 分流', () {
    late Directory sandbox;

    setUp(() {
      AppPlatform.debugSetAndroid(true);
      sandbox = Directory.systemTemp.createTempSync('lmc_add_library_');
    });

    tearDown(() {
      AppPlatform.debugSetAndroid(null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PlatformBridge.channel, null);
      if (sandbox.existsSync()) {
        sandbox.deleteSync(recursive: true);
      }
    });

    /// 一部作品的海报入口：`[2021.04] 测试作品` 下有 Thumbs 与一集视频。
    String makeLibrary() {
      final Directory entry = Directory(
        '${sandbox.path}${Platform.pathSeparator}[2021.04] 测试作品',
      );
      Directory('${entry.path}${Platform.pathSeparator}Thumbs')
          .createSync(recursive: true);
      File(
        '${entry.path}${Platform.pathSeparator}Thumbs'
        '${Platform.pathSeparator}Cover.jpg',
      ).writeAsBytesSync(<int>[0]);
      File('${entry.path}${Platform.pathSeparator}测试作品 [01].mp4')
          .writeAsBytesSync(<int>[0]);
      return sandbox.path;
    }

    Future<AppState> pumpSettings(
      WidgetTester tester, {
      required Future<Object?>? Function(MethodCall call) handler,
    }) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PlatformBridge.channel, handler);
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
      return state;
    }

    testWidgets('点存储根目录快捷入口，直接加进媒体库并扫描', (tester) async {
      // 这是这条流程存在的理由：整块存储当库时不必在 SAF 里从根目录逐层点。
      final String root = makeLibrary();
      final AppState state = await pumpSettings(
        tester,
        handler: (MethodCall call) async {
          if (call.method == 'getStorageRoots') {
            return <String>[root, '/storage/emulated/0'];
          }
          return null;
        },
      );

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();

      expect(find.text('快捷入口'), findsOneWidget);
      await tester.tap(find.text(root));
      await tester.pumpAndSettle();

      expect(state.library.libraries.single.path, root);
      expect(find.text('已添加媒体库：$root'), findsOneWidget);
      expect(state.library.totalEntryCount, 1);
    });

    testWidgets('手动输入 /storage/<卷 id> 时按卷 id 换成真实挂载点', (tester) async {
      // 用户按 Android 文档习惯填 /storage/<卷 id>，而这台 ROM 上外置卷只在
      // /mnt/media_rw/<卷 id>。壳负责换算，界面把换算结果当库路径保存。
      final String root = makeLibrary();
      final AppState state = await pumpSettings(
        tester,
        handler: (MethodCall call) async {
          if (call.method == 'resolveStoragePath') {
            expect(call.arguments['path'], '/storage/1234-ABCD');
            return root;
          }
          return null;
        },
      );

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动输入路径'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(ManualPathDialog),
          matching: find.byType(TextField),
        ),
        '/storage/1234-ABCD',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(ManualPathDialog),
          matching: find.text('添加'),
        ),
      );
      await tester.pumpAndSettle();

      expect(state.library.libraries.single.path, root);
      expect(find.text('已添加媒体库：$root'), findsOneWidget);
      expect(state.library.totalEntryCount, 1);
    });

    testWidgets('SAF 换算失败时不再只弹一句错误，而是打开手动输入', (tester) async {
      // 选「同文输入法」这类 DocumentsProvider 的根目录时，壳返回
      // unmappable_path；系统选择器里没有「上一级」可退，手打路径是唯一的出路。
      final AppState state = await pumpSettings(
        tester,
        handler: (MethodCall call) async {
          if (call.method == 'pickFolder') {
            throw PlatformException(code: 'unmappable_path');
          }
          return null;
        },
      );

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('用系统选择器选择'));
      await tester.pumpAndSettle();

      expect(find.text('手动输入路径'), findsOneWidget);
      expect(find.textContaining('换算不出文件路径'), findsWidgets);
      expect(state.library.libraries, isEmpty);
    });

    testWidgets('手动输入路径这一档打开的是输入框', (tester) async {
      final AppState state = await pumpSettings(
        tester,
        handler: (MethodCall call) async => null,
      );

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动输入路径'));
      await tester.pumpAndSettle();

      expect(find.text('手动输入路径'), findsOneWidget);
      // 设置页背后本来就有若干输入框 (标签知识 / 命名规则)，只看对话框里的那个。
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
      expect(state.library.libraries, isEmpty);
    });

    testWidgets('SAF 只是取消时什么都不加', (tester) async {
      final AppState state = await pumpSettings(
        tester,
        handler: (MethodCall call) async => null,
      );

      await tester.tap(find.text('添加媒体库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('用系统选择器选择'));
      await tester.pumpAndSettle();

      expect(find.text('手动输入路径'), findsNothing);
      expect(state.library.libraries, isEmpty);
    });
  });
}
