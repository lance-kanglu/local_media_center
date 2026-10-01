import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 设置页与空状态整屏渲染。
///
/// widget 测试会因为 RenderFlex 溢出直接失败，所以这两个用例同时守住布局不溢出。
void main() {
  late Directory sandbox;

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_settings_screen_');
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  /// 注意：`testWidgets` 的函数体跑在 FakeAsync 区里，真实的异步文件 I/O
  /// 必须放进 `tester.runAsync`，而「不被等待」的异步文件写入更会让测试 isolate
  /// 静默退出。因此配置一律用内存替身，这里不出现任何异步文件操作。
  Future<AppState> makeState(
    WidgetTester tester, {
    List<LibraryConfig> libraries = const <LibraryConfig>[],
  }) async {
    final AppState state = AppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: libraries,
          hasCompletedFirstRun: libraries.isNotEmpty,
        ),
      ),
      detectHandler: (String preferred) async => null,
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpAt(
    WidgetTester tester,
    AppState state,
    Widget screen, {
    Size size = const Size(1600, 1400),
  }) async {
    useLogicalViewSize(tester, size);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('设置页正常渲染媒体库、播放器、标签知识与扫描规则四段', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[
        LibraryConfig(path: library.path, customName: '番剧库'),
      ],
    );

    await pumpAt(tester, state, const SettingsScreen());

    expect(find.text('媒体库'), findsOneWidget);
    expect(find.text('播放器 (mpv)'), findsOneWidget);
    expect(find.text('标签知识'), findsOneWidget);
    expect(find.text('扫描规则'), findsOneWidget);
    expect(find.text('番剧库'), findsOneWidget);
    // 未找到 mpv 时给出明确提示。
    expect(find.textContaining('未找到 mpv'), findsOneWidget);
    expect(find.text('添加媒体库'), findsOneWidget);
    expect(find.text('重新扫描'), findsOneWidget);
  });

  testWidgets('设置页在窄窗口下也不溢出', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    );

    await pumpAt(
      tester,
      state,
      const SettingsScreen(),
      size: const Size(960, 600),
    );
    expect(find.text('扫描规则'), findsOneWidget);
  });

  testWidgets('没有媒体库时设置页给出引导文案', (WidgetTester tester) async {
    final AppState state = await makeState(tester);
    await pumpAt(tester, state, const SettingsScreen());
    expect(find.textContaining('还没有媒体库'), findsOneWidget);
  });

  testWidgets('没有 mpv 时能在设置页手动指定路径并落盘', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = AppState(
      store: store,
      detectHandler: (String preferred) async => null,
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    await tester.enterText(
      find.byKey(const ValueKey<String>('mpv-path-input')),
      r'C:\tools\mpv.exe',
    );
    // 「应用」在播放器面板里出现两次 (mpv 路径与字幕文件夹名)，按控件类型定位。
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();

    expect(state.settings.mpvPath, r'C:\tools\mpv.exe');
    expect(store.settings.mpvPath, r'C:\tools\mpv.exe');
    expect(store.saveCount, greaterThan(0));
  });

  testWidgets('mpv 的全屏与字幕开关立即落盘，字幕文件夹名会被清理', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = AppState(
      store: store,
      detectHandler: (String preferred) async => null,
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    // 默认值：不让 mpv 全屏、自动读取字幕子目录，文件夹名是 Subs。
    expect(state.settings.mpvFullscreen, isFalse);
    expect(state.settings.autoLoadSubtitles, isTrue);
    expect(state.settings.subtitleFolderName, 'Subs');

    await tester.tap(
      find.byKey(const ValueKey<String>('mpv-fullscreen-switch')),
    );
    await tester.pumpAndSettle();
    expect(state.settings.mpvFullscreen, isTrue);
    expect(store.settings.mpvFullscreen, isTrue);

    await tester.enterText(
      find.byKey(const ValueKey<String>('subtitle-folder-input')),
      'Subtitles',
    );
    await tester.tap(find.widgetWithText(OutlinedButton, '应用'));
    await tester.pumpAndSettle();
    expect(state.settings.subtitleFolderName, 'Subtitles');
    expect(store.settings.subtitleFolderName, 'Subtitles');

    // 关掉开关：输入框随之禁用，播放时一个字幕目录都不会交给 mpv。
    await tester.tap(
      find.byKey(const ValueKey<String>('subtitle-auto-switch')),
    );
    await tester.pumpAndSettle();
    expect(state.settings.autoLoadSubtitles, isFalse);
    expect(store.settings.autoLoadSubtitles, isFalse);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('subtitle-folder-input')),
          )
          .enabled,
      isFalse,
      reason: '关掉自动读取后文件夹名没有意义，输入框应当禁用',
    );

    // 打开开关，输入带路径分隔符与 mpv 列表分隔符的名字：非法字符被清掉。
    await tester.tap(
      find.byKey(const ValueKey<String>('subtitle-auto-switch')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('subtitle-folder-input')),
      r'Sub/s:*?',
    );
    await tester.tap(find.widgetWithText(OutlinedButton, '应用'));
    await tester.pumpAndSettle();
    expect(state.settings.subtitleFolderName, 'Subs');
    expect(store.settings.subtitleFolderName, 'Subs');
  });

  testWidgets('标签知识名单可以添加、删除并落盘', (WidgetTester tester) async {
    // 名单给短一点，保证词条与输入行都落在视口内。
    const TagKnowledge shortKnowledge = TagKnowledge(
      groups: <String>['Default-G'],
      studios: <String>['Default-S'],
    );
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(tagKnowledge: shortKnowledge),
    );
    final AppState state = AppState(
      store: store,
      detectHandler: (String preferred) async => null,
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    // 添加一个压制组，立即落盘。
    await tester.enterText(
      find.byKey(const ValueKey<String>('tag-group-input')),
      'Mabors-Raws',
    );
    await tester.tap(find.byKey(const ValueKey<String>('tag-group-add')));
    await tester.pumpAndSettle();

    expect(state.settings.tagKnowledge.groups, contains('Mabors-Raws'));
    expect(store.settings.tagKnowledge.groups, contains('Mabors-Raws'));
    expect(store.saveCount, greaterThan(0));

    // 重复添加给出提示而不是写进名单。
    await tester.enterText(
      find.byKey(const ValueKey<String>('tag-group-input')),
      'mabors-raws',
    );
    await tester.tap(find.byKey(const ValueKey<String>('tag-group-add')));
    await tester.pumpAndSettle();
    expect(
      state.settings.tagKnowledge.groups.where(
        (String g) => g == 'mabors-raws',
      ),
      isEmpty,
    );

    // 删除词条同样立即生效。
    final Finder chip = find.ancestor(
      of: find.text('Mabors-Raws'),
      matching: find.byType(InputChip),
    );
    await tester.tap(
      find.descendant(of: chip, matching: find.byIcon(Icons.close_rounded)),
    );
    await tester.pumpAndSettle();

    expect(state.settings.tagKnowledge.groups, isNot(contains('Mabors-Raws')));
    expect(store.settings.tagKnowledge.groups, isNot(contains('Mabors-Raws')));
    expect(state.settings.tagKnowledge.isDefault, isFalse);

    // 「恢复默认名单」回到内置名单。
    await tester.tap(find.text('恢复默认名单'));
    await tester.pumpAndSettle();

    expect(state.settings.tagKnowledge.isDefault, isTrue);
    expect(store.settings.tagKnowledge.groups, TagKnowledge.defaultGroups);

    // 重复添加时弹出的 SnackBar 留有自动消失计时器，测试结束前排干它。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
