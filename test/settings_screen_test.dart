import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

/// 设置页与空状态整屏渲染。
///
/// widget 测试会因为 RenderFlex 溢出直接失败，所以这两个用例同时守住布局不溢出。
void main() {
  late Directory sandbox;
  late Directory configDir;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('lmc_settings_screen_');
    configDir = Directory('${sandbox.path}${Platform.pathSeparator}config')..createSync();
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  /// 注意：`testWidgets` 的函数体跑在 FakeAsync 区里，真实的文件 I/O 必须放进
  /// `tester.runAsync`，否则相关 Future 永远不会完成，测试会一直挂住。
  Future<AppState> makeState(
    WidgetTester tester, {
    List<LibraryConfig> libraries = const <LibraryConfig>[],
  }) async {
    final AppState state = AppState(
      store: SettingsStore(overrideDirectory: configDir),
      detectHandler: (String preferred) async => null,
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await tester.runAsync(() async {
      await SettingsStore(overrideDirectory: configDir).save(
        AppSettings(libraries: libraries, hasCompletedFirstRun: libraries.isNotEmpty),
      );
      await state.bootstrap();
    });
    return state;
  }

  Future<void> pumpAt(
    WidgetTester tester,
    AppState state,
    Widget screen, {
    Size size = const Size(1600, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(state: state, child: MaterialApp(theme: AppTheme.dark(), home: screen)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('设置页正常渲染媒体库、播放器与扫描规则三段', (WidgetTester tester) async {
    final Directory library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path, customName: '番剧库')],
    );

    await pumpAt(tester, state, const SettingsScreen());

    expect(find.text('媒体库'), findsOneWidget);
    expect(find.text('播放器 (mpv)'), findsOneWidget);
    expect(find.text('扫描规则'), findsOneWidget);
    expect(find.text('番剧库'), findsOneWidget);
    // 未找到 mpv 时给出明确提示。
    expect(find.textContaining('未找到 mpv'), findsOneWidget);
    expect(find.text('添加媒体库'), findsOneWidget);
    expect(find.text('重新扫描'), findsOneWidget);
  });

  testWidgets('设置页在窄窗口下也不溢出', (WidgetTester tester) async {
    final Directory library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    );

    await pumpAt(tester, state, const SettingsScreen(), size: const Size(960, 600));
    expect(find.text('扫描规则'), findsOneWidget);
  });

  testWidgets('没有媒体库时设置页给出引导文案', (WidgetTester tester) async {
    final AppState state = await makeState(tester);
    await pumpAt(tester, state, const SettingsScreen());
    expect(find.textContaining('还没有媒体库'), findsOneWidget);
  });

  testWidgets('没有 mpv 时能在设置页手动指定路径', (WidgetTester tester) async {
    final AppState state = await makeState(tester);
    await pumpAt(tester, state, const SettingsScreen());

    await tester.enterText(find.byType(TextField), r'C:\tools\mpv.exe');
    await tester.runAsync(() async {
      await tester.tap(find.text('应用'));
      await tester.pump();
    });

    // 路径已经进内存状态；落盘往返由 settings_store_test.dart 覆盖。
    expect(state.settings.mpvPath, r'C:\tools\mpv.exe');
  });
}
