import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/app_info.dart';
import 'package:local_media_center/models/home_stat.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/screens/settings/settings_libraries.dart';
import 'package:local_media_center/screens/settings/settings_naming.dart';
import 'package:local_media_center/screens/settings/settings_panel.dart';
import 'package:local_media_center/screens/settings/settings_player.dart';
import 'package:local_media_center/screens/settings/settings_tag_knowledge.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/dandanplay_launcher.dart';
import 'package:local_media_center/services/explorer.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/utils/app_log.dart';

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
    AppSettings settings = const AppSettings(),
    DandanplayProbe probe = const DandanplayProbe(),
    List<String>? probeLog,
    String? mpvExecutable,
    InMemorySettingsStore? store,
    LibraryScanHandler? scanHandler,
    MpvVersionHandler? versionHandler,
  }) async {
    final AppState state = testAppState(
      store:
          store ??
          InMemorySettingsStore(
            settings.copyWith(
              libraries: libraries,
              hasCompletedFirstRun: libraries.isNotEmpty,
            ),
          ),
      mpvExecutable: mpvExecutable,
      // 弹弹 play 的探测替身：真实实现跑 reg.exe，FakeAsync 区里等不到它。
      onDandanplayProbe: probeLog?.add,
      dandanplayProbe: probe,
      scanHandler: scanHandler,
      versionHandler: versionHandler,
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpAt(
    WidgetTester tester,
    AppState state,
    Widget screen, {
    Size size = const Size(1600, 1400),
    ThemeData? theme,
  }) async {
    useLogicalViewSize(tester, size);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: theme ?? AppTheme.dark(), home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('设置页正常渲染媒体库、首页统计、播放器、标签知识、命名规则与扫描规则六段', (
    WidgetTester tester,
  ) async {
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
    expect(find.text('首页统计'), findsOneWidget);
    expect(find.text('播放器'), findsOneWidget);
    // 同步面板的分类开关也叫「标签知识」，按那块面板 (图标 + 标题) 定位。
    expect(
      find.descendant(
        of: find.widgetWithIcon(SettingsPanel, Icons.label_outline_rounded),
        matching: find.text('标签知识'),
      ),
      findsOneWidget,
    );
    expect(find.text('命名规则'), findsOneWidget);
    expect(find.text('扫描规则'), findsOneWidget);
    expect(find.text('番剧库'), findsOneWidget);
    // 未找到 mpv 时给出明确提示。
    expect(find.textContaining('未找到 mpv'), findsOneWidget);
    expect(find.text('添加媒体库'), findsOneWidget);
    expect(find.text('重新扫描'), findsOneWidget);
  });

  testWidgets('首页统计卡片在媒体库与播放器之间，四颗开关可全关全开并落盘', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final InMemorySettingsStore store = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
      ),
    );
    final AppState state = await makeState(tester, store: store);
    await pumpAt(tester, state, const SettingsScreen());

    // 位置：媒体库之后、播放器之前。
    final double librariesTop = tester.getTopLeft(find.text('媒体库')).dy;
    final double statsTop = tester.getTopLeft(find.text('首页统计')).dy;
    final double playerTop = tester.getTopLeft(find.text('播放器')).dy;
    expect(statsTop, greaterThan(librariesTop));
    expect(statsTop, lessThan(playerTop));

    Switch switchOf(HomeStat stat) => tester.widget<Switch>(
      find.byKey(ValueKey<String>('home-stat-${stat.name}')),
    );

    // 默认四项全显示 (hiddenHomeStats 为空)。
    for (final HomeStat stat in HomeStat.values) {
      expect(switchOf(stat).value, isTrue, reason: '${stat.label} 默认显示');
    }

    // 逐项关掉：四项可以全部隐藏，每改一项都立即落盘。
    for (final HomeStat stat in HomeStat.values) {
      await tester.tap(find.byKey(ValueKey<String>('home-stat-${stat.name}')));
      await tester.pumpAndSettle();
    }
    expect(
      state.config.settings.hiddenHomeStats,
      unorderedEquals(HomeStat.values),
    );
    expect(store.saveCount, HomeStat.values.length, reason: '每颗开关各落盘一次');

    // 再逐项打开：又能回到全部显示。
    for (final HomeStat stat in HomeStat.values) {
      await tester.tap(find.byKey(ValueKey<String>('home-stat-${stat.name}')));
      await tester.pumpAndSettle();
    }
    expect(state.config.settings.hiddenHomeStats, isEmpty);
    for (final HomeStat stat in HomeStat.values) {
      expect(switchOf(stat).value, isTrue, reason: '${stat.label} 已重新显示');
    }
  });

  testWidgets('「重新扫描」与面板标题行的动作按钮同属一档样式', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    );
    await pumpAt(tester, state, const SettingsScreen());

    // 设置页里带底色 / 带框的只有主按钮 (「应用」「移除」那类)；标题行的动作按钮统一
    // 是「裸文字 + 前置图标」的 TextButton —— 顶栏的「重新扫描」原本是 OutlinedButton，
    // 是这几行里唯一一个带框的。
    for (final String label in <String>[
      '重新扫描',
      '关于',
      '添加媒体库',
      '验证',
      '恢复默认',
      '导出',
      '导入',
    ]) {
      expect(
        find.widgetWithText(TextButton, label),
        findsOneWidget,
        reason: '$label 应当是 TextButton.icon',
      );
      expect(
        find.widgetWithText(OutlinedButton, label),
        findsNothing,
        reason: '$label 不该带描边',
      );
    }
  });

  testWidgets('顶栏右上角的「关于」弹出软件名称与版本信息', (WidgetTester tester) async {
    final AppState state = await makeState(tester);
    await pumpAt(tester, state, const SettingsScreen());

    // 按钮在顶栏最右 (「重新扫描」的右边)，点之前不该有对话框。
    final Finder about = find.widgetWithText(TextButton, '关于');
    expect(about, findsOneWidget);
    expect(
      tester.getCenter(about).dx,
      greaterThan(tester.getCenter(find.widgetWithText(TextButton, '重新扫描')).dx),
      reason: '「关于」收在整行最右，也就是页面的右上角',
    );
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(about);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('关于')),
      findsOneWidget,
      reason: '对话框标题就是按钮名',
    );
    // 正文里要有软件名与完整的版本信息 (版本号 + 构建号)。这里不写死版本号的字面量：
    // 值由 AppInfo 与 pubspec.yaml 的对账用例 (app_info_test.dart) 守，这里只守
    // 「对话框确实把它显示出来了」。
    final SelectableText content = tester.widget<SelectableText>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SelectableText),
      ),
    );
    final String text = content.data!;
    expect(text, contains(AppInfo.name));
    expect(text, contains(AppInfo.version));
    expect(text, contains('${AppInfo.buildNumber}'));
    // 字体许可是分发义务：正文要写明字体与许可文件名 (许可文件本身由
    // app_theme_test 守着)。
    expect(text, contains('HarmonyOS Sans'));
    expect(text, contains('LICENSE-HarmonyOS-Sans.txt'));

    // 日志目录的入口在同一个对话框里：点它复用「打开目录」那条 explorer.exe 路径，
    // 打开的是 AppLog 派生的目录 (release 版没有控制台，这份文件就是现场)。
    final Finder logsButton = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('打开日志目录'),
    );
    expect(logsButton, findsOneWidget);
    final List<String> launched = <String>[];
    final Future<ProcessResult> Function(String, List<String>) original =
        debugExplorerRunner;
    debugExplorerRunner = (String executable, List<String> arguments) async {
      launched.add('$executable|${arguments.join('|')}');
      return ProcessResult(0, 0, '', '');
    };
    addTearDown(() => debugExplorerRunner = original);
    await tester.tap(logsButton);
    await tester.pumpAndSettle();
    expect(launched.single, startsWith('explorer.exe|'));
    expect(launched.single, contains(AppLog.resolveDirectory().path));

    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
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

  testWidgets('设置页里输入框与旁边的按钮等高', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    );

    // 桌面端主题的 VisualDensity 是 compact，测试环境默认按 android 解析成 standard，
    // 而「按钮比输入框矮 4 像素」正是 compact 的 baseSizeAdjustment.dy 造成的 ——
    // 这里显式还原桌面端的密度，别让用例在测试环境里假通过。
    await pumpAt(
      tester,
      state,
      const SettingsScreen(),
      theme: AppTheme.dark().copyWith(visualDensity: VisualDensity.compact),
    );

    for (final String key in <String>[
      'mpv-path-input',
      'subtitle-folder-input',
      'tag-studio-input',
      'tag-group-input',
      'tag-director-input',
      'tag-actor-input',
      'tag-other-input',
    ]) {
      expect(
        paintedFieldHeight(tester, find.byKey(ValueKey<String>(key))),
        AppTheme.controlHeight,
        reason: '$key 画出来的高度应当与控制高度一致',
      );
    }

    for (final Finder button in <Finder>[
      find.widgetWithText(OutlinedButton, '自动'),
      find.widgetWithText(OutlinedButton, '浏览'),
      // 「应用」在整个设置页不止一个 (命名规则的也是 FilledButton)，要圈在面板内找。
      _playerApplyButton(),
      // 字幕文件夹名那一行的「应用」是描边按钮。
      find.widgetWithText(OutlinedButton, '应用'),
      // 命名规则面板右下角的「应用」：与上面几处同名按钮必须一样高。
      _namingApplyButton(),
    ]) {
      expect(paintedButtonHeight(tester, button), AppTheme.controlHeight);
    }

    // 导演 / 主演 / 制作公司 / 压制 / 字幕组 / 其他五栏各有一个「添加」按钮，
    // 与各自的输入框并排。
    final Finder addButtons = find.widgetWithText(OutlinedButton, '添加');
    expect(addButtons, findsNWidgets(5), reason: '五个归类栏各一个添加按钮');
    for (int i = 0; i < 5; i++) {
      expect(
        paintedButtonHeight(tester, addButtons.at(i)),
        AppTheme.controlHeight,
      );
    }
  });

  testWidgets('「浏览」选出来的 exe 立即写进输入框并落盘', (WidgetTester tester) async {
    // 这条链路以前零覆盖：选完不落盘 / 落的是上一次的值，用户会以为「浏览」坏了。
    const MethodChannel picker = MethodChannel('local_media_center/picker');
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(picker, (MethodCall call) async {
          seen = call;
          return r'C:	ools\mpv.exe';
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(picker, null);
    });

    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = testAppState(store: store, mpvExecutable: null);
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    await tester.tap(find.widgetWithText(OutlinedButton, '浏览'));
    await tester.pumpAndSettle();

    expect(seen?.method, 'pickFile');
    expect(
      (seen?.arguments as Map<Object?, Object?>)['filterSpec'],
      '*.exe',
      reason: '选择器要按可执行文件过滤，别让用户在一堆视频里找',
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('mpv-path-input')),
          )
          .controller
          ?.text,
      r'C:	ools\mpv.exe',
      reason: '选完要回填输入框',
    );
    expect(state.config.settings.mpvPath, r'C:	ools\mpv.exe');
    expect(store.saveCount, greaterThanOrEqualTo(1), reason: '选中即落盘');
  });

  testWidgets('mpv 路径行的三个按钮按「自动 / 浏览 / 应用」从左到右排，样式分两档', (
    WidgetTester tester,
  ) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    );
    await pumpAt(tester, state, const SettingsScreen());

    // 「自动」与「浏览」都是描边按钮 (同一档样式)，只有「应用」是填充的主按钮，
    // 靠这一行的右边收尾。
    final Finder auto = find.widgetWithText(OutlinedButton, '自动');
    final Finder browse = find.widgetWithText(OutlinedButton, '浏览');
    final Finder apply = _playerApplyButton();
    expect(auto, findsOneWidget);
    expect(browse, findsOneWidget);
    expect(apply, findsOneWidget);
    // 旧的「自动探测」是裸文字按钮 (TextButton)，不该再有。
    expect(find.widgetWithText(TextButton, '自动探测'), findsNothing);

    final double autoX = tester.getCenter(auto).dx;
    final double browseX = tester.getCenter(browse).dx;
    final double applyX = tester.getCenter(apply).dx;
    expect(autoX, lessThan(browseX), reason: '「自动」在「浏览」左边');
    expect(browseX, lessThan(applyX), reason: '「浏览」在「应用」左边');

    // 宽度不再被钉成同一个值 (v1.25 撤掉了 `_kPathActionWidth`)，各按自己的文案与
    // 内边距撑开：测试字体下「自动」与「浏览」同为两个字、同为描边按钮，宽度相同；
    // 「应用」是填充按钮 (主题里左右内边距各多 2 像素)，于是比它们宽 —— 旧实现把
    // 「浏览」与「应用」一起钉在 88，那时这个断言是红的。
    final double autoWidth = paintedButtonWidth(tester, auto);
    final double browseWidth = paintedButtonWidth(tester, browse);
    final double applyWidth = paintedButtonWidth(tester, apply);
    expect(autoWidth, browseWidth, reason: '同样两个字、同为描边按钮，宽度由内容决定');
    expect(
      browseWidth,
      isNot(applyWidth),
      reason: '宽度不再钉成同一个值 (填充按钮的内边距与描边按钮不同)',
    );
  });

  testWidgets('播放器下拉切换三档：面板换块、配置落盘、探测跟着换', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final InMemorySettingsStore store = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
      ),
    );
    final List<String> probed = <String>[];
    final AppState state = await makeState(
      tester,
      store: store,
      mpvExecutable: r'C:\fake\mpv.exe',
      probe: const DandanplayProbe(
        executable: r'C:\dandanplay-x64\dandanplay.exe',
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
      probeLog: probed,
    );
    await pumpAt(tester, state, const SettingsScreen());

    // 起步是 mpv：只有 mpv 那一块，弹弹 play 的状态行不该在树上。
    expect(
      find.byKey(const ValueKey<String>('mpv-path-input')),
      findsOneWidget,
    );
    expect(find.text('续播位置由 mpv 的续播记录给出。'), findsOneWidget);
    expect(_playerVerifyButton(), findsOneWidget);

    await _choosePlayer(tester, '弹弹 play');

    // 换成弹弹 play：mpv 那一块整个撤走 (含全屏 / 字幕开关)，也没有任何要填的路径。
    expect(state.config.settings.playerKind, PlayerKind.dandanplay);
    expect(store.settings.playerKind, PlayerKind.dandanplay);
    expect(find.byKey(const ValueKey<String>('mpv-path-input')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('mpv-fullscreen-switch')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('dandanplay-path-input')),
      findsOneWidget,
      reason: '与 mpv 那一行同款：可以手动指定另一个版本，留空即自动识别',
    );
    // 状态行按「自动识别」的措辞点出这个程序 (输入框的提示语里也有同一条路径，
    // 所以按整句定位)。
    expect(
      find.text(r'已识别 (来自 ddplay: 注册项)：C:\dandanplay-x64\dandanplay.exe'),
      findsOneWidget,
    );
    // 换播放器要重新探测 (mpv 的探测结果不再挂着)。
    expect(probed, isNotEmpty);

    await _choosePlayer(tester, '系统默认');

    // 系统默认那一档没有任何旋钮，也没有可验证的东西。
    expect(state.config.settings.playerKind, PlayerKind.system);
    expect(store.settings.playerKind, PlayerKind.system);
    expect(find.byKey(const ValueKey<String>('mpv-path-input')), findsNothing);
    expect(find.textContaining('交给系统'), findsOneWidget);
    expect(find.textContaining('本程序的播放记录'), findsOneWidget);
    expect(_playerVerifyButton(), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PlayerSection),
        matching: find.byType(FilledButton),
      ),
      findsNothing,
      reason: '这一档没有任何要「应用」的东西',
    );
  });

  testWidgets('弹弹 play 路径行：「应用」落盘，「自动」清空并改回自动识别', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(playerKind: PlayerKind.dandanplay),
    );
    final AppState state = await makeState(tester, store: store);
    await pumpAt(tester, state, const SettingsScreen());

    await tester.enterText(
      find.byKey(const ValueKey<String>('dandanplay-path-input')),
      r'D:\另一个版本\dandanplay.exe',
    );
    await tester.tap(_playerApplyButton());
    await tester.pumpAndSettle();
    expect(state.config.settings.dandanplayPath, r'D:\另一个版本\dandanplay.exe');
    expect(store.settings.dandanplayPath, r'D:\另一个版本\dandanplay.exe');

    // 「自动」= 留空改回按注册项自动识别，输入框跟着清掉。
    await tester.tap(find.widgetWithText(OutlinedButton, '自动'));
    await tester.pumpAndSettle();
    expect(state.config.settings.dandanplayPath, isEmpty);
    expect(store.settings.dandanplayPath, isEmpty);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('dandanplay-path-input')),
          )
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('手动指定的路径不存在时状态行点名它，并提示点「自动」', (WidgetTester tester) async {
    const String typo = r'D:\写错了\dandanplay.exe';
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(
        playerKind: PlayerKind.dandanplay,
        dandanplayPath: typo,
      ),
    );
    final AppState state = await makeState(
      tester,
      store: store,
      probe: const DandanplayProbe(
        preferredPath: typo,
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
    );
    await pumpAt(tester, state, const SettingsScreen());

    expect(find.text('指定的路径不存在：$typo (点「自动」回到注册项里的程序)'), findsOneWidget);
    expect(state.player.ready, isFalse);
  });

  testWidgets('只注册了专用链、解析不出程序时，照样算可用并说明会按专用链拉起', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(playerKind: PlayerKind.dandanplay),
    );
    final AppState state = await makeState(
      tester,
      store: store,
      probe: const DandanplayProbe(
        protocolCommand: r'rundll32.exe some.dll,DdPlay "%1"',
      ),
    );
    await pumpAt(tester, state, const SettingsScreen());

    expect(state.player.ready, isTrue, reason: '专用链在，播放就能用');
    expect(find.textContaining('解析不出程序路径'), findsOneWidget);
    expect(find.textContaining('本程序的播放记录'), findsOneWidget);
  });

  testWidgets('mpv 的「验证」走控制器的注入通道，起进程那一步不落在界面上', (WidgetTester tester) async {
    // 真实现要跑 `mpv --version`；widget 测试里换成替身，顺便钉住
    // 「界面只负责展示、起进程归控制器」这条分工 (与弹弹 play 的「验证」对称)。
    String? verified;
    final AppState state = await makeState(
      tester,
      mpvExecutable: r'C:\tools\mpv.exe',
      versionHandler: (String path) async {
        verified = path;
        return 'mpv v0.41.0 Copyright © 2000-2025 mpv/MPlayer/mplayer2 projects';
      },
    );
    await pumpAt(tester, state, const SettingsScreen());

    await tester.tap(_playerVerifyButton());
    await tester.pumpAndSettle();

    expect(verified, r'C:\tools\mpv.exe');
    expect(find.text('mpv 检测结果'), findsOneWidget);
    final SelectableText content = tester.widget<SelectableText>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SelectableText),
      ),
    );
    expect(content.data, contains('mpv v0.41.0'));
    expect(content.data, contains('©'), reason: '版本行按 UTF-8 解码，版权符号不许变形');
  });

  testWidgets('弹弹 play 的「验证」把专用链注册项与解析出来的程序都说出来', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(playerKind: PlayerKind.dandanplay),
    );
    final AppState state = await makeState(
      tester,
      store: store,
      probe: const DandanplayProbe(
        executable: r'C:\dandanplay-x64\dandanplay.exe',
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
    );
    await pumpAt(tester, state, const SettingsScreen());

    await tester.tap(_playerVerifyButton());
    await tester.pumpAndSettle();

    expect(find.text('弹弹 play 检测结果'), findsOneWidget);
    final SelectableText content = tester.widget<SelectableText>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SelectableText),
      ),
    );
    // 真实现里这一步会重新跑一次探测 (测试里是替身)，两样都要有说法。
    expect(content.data, contains('专用链 (ddplay:)：'));
    expect(content.data, contains('程序路径：'));
    expect(content.data, contains(r'C:\dandanplay-x64\dandanplay.exe'));
    expect(content.data, contains('来源：自动识别'));

    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('播放器下拉与同一面板里的输入框同款：等高', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = await makeState(tester, store: store);
    // 桌面端主题的 VisualDensity 是 compact，测试环境默认按 android 解析成 standard，
    // 不还原真机密度这条断言就是假通过 (见 AGENTS.md 的同名约定)。
    await pumpAt(
      tester,
      state,
      const SettingsScreen(),
      theme: AppTheme.dark().copyWith(visualDensity: VisualDensity.compact),
    );

    final Finder dropdown = find.byType(DropdownButton<PlayerKind>);
    expect(dropdown, findsOneWidget, reason: '设置页的播放器下拉只有这一个');
    expect(paintedFieldHeight(tester, dropdown), AppTheme.controlHeight);
    expect(
      paintedFieldHeight(tester, dropdown),
      paintedFieldHeight(
        tester,
        find.byKey(const ValueKey<String>('mpv-path-input')),
      ),
      reason: '下拉与下面那一行的输入框画出来一样高',
    );
  });

  testWidgets('字幕文件夹名那行：说明在标题下面，输入框拉长到「应用」之前，右缘与上面齐平', (
    WidgetTester tester,
  ) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync();
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
    );
    await pumpAt(tester, state, const SettingsScreen());

    // 说明与上面两行开关同一个排法：标题下面紧跟一行 11.5 的说明，左缘对齐。
    final Rect label = tester.getRect(find.text('字幕文件夹名'));
    final Rect hint = tester.getRect(find.text('相对视频目录，默认 Subs。'));
    expect(
      hint.top,
      greaterThanOrEqualTo(label.bottom - 1),
      reason: '说明写在标题下面',
    );
    expect(hint.left, closeTo(label.left, 0.5), reason: '与标题左对齐');

    // 输入框吃掉剩下的宽度，右缘留给「应用」；这一行的「应用」右缘与上面那行的
    // 「应用」右缘齐平 (两行都铺满面板内容区)。
    final Rect field = tester.getRect(
      find.byKey(const ValueKey<String>('subtitle-folder-input')),
    );
    final Rect subtitleApply = tester.getRect(
      find.widgetWithText(OutlinedButton, '应用'),
    );
    expect(field.width, greaterThan(400), reason: '输入框要明显宽于原来的 180');
    expect(field.right, lessThanOrEqualTo(subtitleApply.left));
    expect(
      subtitleApply.right,
      tester.getRect(_playerApplyButton()).right,
      reason: '这一行的「应用」右缘要与上面那行的对齐',
    );
  });

  testWidgets('停用的媒体库前面的文件夹图标变灰，重新启用后恢复强调色', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[
        LibraryConfig(path: library.path, customName: '番剧库', enabled: false),
      ],
    );
    await pumpAt(tester, state, const SettingsScreen());

    // 停用 = 灰色 (与标签知识里「当前扫描里没有」的灰是同一个意思)。
    expect(_folderIconColor(tester), AppTheme.textSecondary);

    await tester.tap(
      find.descendant(
        of: find.byType(LibrariesSection),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(_folderIconColor(tester), AppTheme.accent);
  });

  testWidgets('扫描出错的媒体库标红 + folder_off 图标，出错优先于停用', (
    WidgetTester tester,
  ) async {
    final Directory good = Directory(
      '${sandbox.path}${Platform.pathSeparator}好库',
    )..createSync();
    final String badPath = '${sandbox.path}${Platform.pathSeparator}坏库';
    final AppState state = await makeState(
      tester,
      libraries: <LibraryConfig>[
        LibraryConfig(path: good.path, customName: '好库'),
        LibraryConfig(path: badPath, customName: '坏库', enabled: false),
      ],
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            return ScanReport(
              libraries: <LibraryScanResult>[
                for (final LibraryConfig library in libraries)
                  LibraryScanResult(
                    library: library,
                    entries: const <MediaEntry>[],
                    error: library.path == badPath ? '目录不存在或不可访问' : null,
                  ),
              ],
              elapsed: Duration.zero,
            );
          },
    );
    await pumpAt(tester, state, const SettingsScreen());

    // 出错 = 红 + folder_off：这一行同时是停用状态，出错的颜色必须赢。
    // 换个说法就是「只有扫描出错才用红色 + folder_off_rounded」。
    final Finder offIcons = find.descendant(
      of: find.byType(LibrariesSection),
      matching: find.byIcon(Icons.folder_off_rounded),
    );
    expect(offIcons, findsOneWidget);
    expect(
      tester.widget<Icon>(offIcons).color,
      AppTheme.errorColor,
      reason: '出错 = 红，且优先于停用的灰',
    );

    // 好库仍然走「在用」的琥珀金 + 普通文件夹图标。
    expect(find.byIcon(Icons.folder_rounded), findsOneWidget);
    expect(_folderIconColor(tester), AppTheme.accent);

    // 原因文字与图标同一个红，文案是扫描给的那句而不是「N 个海报入口」。
    final Text reason = tester.widget<Text>(find.text('目录不存在或不可访问'));
    expect(reason.style?.color, AppTheme.errorColor);
  });

  testWidgets('没有 mpv 时能在设置页手动指定路径并落盘', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = testAppState(store: store, mpvExecutable: null);
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    await tester.enterText(
      find.byKey(const ValueKey<String>('mpv-path-input')),
      r'C:\tools\mpv.exe',
    );
    // 「应用」在整个设置页不止一个，按「播放器面板内 + 类型 + 文案」定位。
    await tester.tap(_playerApplyButton());
    await tester.pumpAndSettle();

    expect(state.config.settings.mpvPath, r'C:\tools\mpv.exe');
    expect(store.settings.mpvPath, r'C:\tools\mpv.exe');
    expect(store.saveCount, greaterThan(0));
  });

  testWidgets('mpv 的全屏与字幕开关立即落盘，字幕文件夹名会被清理', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = testAppState(store: store, mpvExecutable: null);
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    // 默认值：不让 mpv 全屏、自动读取字幕子目录，文件夹名是 Subs。
    expect(state.config.settings.mpvFullscreen, isFalse);
    expect(state.config.settings.autoLoadSubtitles, isTrue);
    expect(state.config.settings.subtitleFolderName, 'Subs');

    await tester.tap(
      find.byKey(const ValueKey<String>('mpv-fullscreen-switch')),
    );
    await tester.pumpAndSettle();
    expect(state.config.settings.mpvFullscreen, isTrue);
    expect(store.settings.mpvFullscreen, isTrue);

    await tester.enterText(
      find.byKey(const ValueKey<String>('subtitle-folder-input')),
      'Subtitles',
    );
    await tester.tap(find.widgetWithText(OutlinedButton, '应用'));
    await tester.pumpAndSettle();
    expect(state.config.settings.subtitleFolderName, 'Subtitles');
    expect(store.settings.subtitleFolderName, 'Subtitles');

    // 关掉开关：输入框随之禁用，播放时一个字幕目录都不会交给 mpv。
    await tester.tap(
      find.byKey(const ValueKey<String>('subtitle-auto-switch')),
    );
    await tester.pumpAndSettle();
    expect(state.config.settings.autoLoadSubtitles, isFalse);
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
    expect(state.config.settings.subtitleFolderName, 'Subs');
    expect(store.settings.subtitleFolderName, 'Subs');
  });

  testWidgets('标签知识：手动添加、重复提示、删除并落盘', (WidgetTester tester) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final AppState state = testAppState(store: store, mpvExecutable: null);
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    // 不内置任何标签：两张名单一开始都是空的。
    expect(state.config.settings.tagKnowledge.groups, isEmpty);
    expect(state.config.settings.tagKnowledge.studios, isEmpty);
    expect(find.text('未知'), findsOneWidget);
    expect(find.text('制作公司'), findsOneWidget);
    expect(find.text('压制 / 字幕组'), findsOneWidget);
    expect(find.text('导演'), findsOneWidget);
    expect(find.text('主演'), findsOneWidget);
    expect(find.text('其他'), findsOneWidget);

    // 添加一个压制组，立即落盘。设置页现在有六段，标签知识被推到滚动区下方，
    // 先把输入框与「添加」滚进视口再点，别让用例依赖整页高度。
    final Finder groupInput = find.byKey(
      const ValueKey<String>('tag-group-input'),
    );
    final Finder groupAdd = find.byKey(const ValueKey<String>('tag-group-add'));
    await tester.ensureVisible(groupInput);
    await tester.pumpAndSettle();
    await tester.enterText(groupInput, 'Mabors-Raws');
    await tester.ensureVisible(groupAdd);
    await tester.pumpAndSettle();
    await tester.tap(groupAdd);
    await tester.pumpAndSettle();

    expect(state.config.settings.tagKnowledge.groups, contains('Mabors-Raws'));
    expect(store.settings.tagKnowledge.groups, contains('Mabors-Raws'));
    expect(store.saveCount, greaterThan(0));

    // 重复添加给出提示而不是写进名单。
    await tester.enterText(groupInput, 'mabors-raws');
    await tester.ensureVisible(groupAdd);
    await tester.pumpAndSettle();
    await tester.tap(groupAdd);
    await tester.pumpAndSettle();
    expect(
      state.config.settings.tagKnowledge.groups.where(
        (String g) => g == 'mabors-raws',
      ),
      isEmpty,
    );

    // 删掉词条同样立即生效。
    final Finder groupTagClose = find.descendant(
      of: find.byKey(const ValueKey<String>('tag-pool-group')),
      matching: find.byIcon(Icons.close_rounded),
    );
    await tester.ensureVisible(groupTagClose);
    await tester.pumpAndSettle();
    await tester.tap(groupTagClose);
    await tester.pumpAndSettle();

    expect(
      state.config.settings.tagKnowledge.groups,
      isNot(contains('Mabors-Raws')),
    );
    expect(store.settings.tagKnowledge.groups, isNot(contains('Mabors-Raws')));

    // 重复添加时弹出的 SnackBar 留有自动消失计时器，测试结束前排干它。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('标签知识：扫描到的标签进「未知」栏，拖到其它栏即归类', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    _writeEntry(library, '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio]');
    _writeEntry(library, '[2022.10] 假面骑士黑日 [MagicStar]');

    final InMemorySettingsStore store = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
      ),
    );
    final AppState state = testAppState(store: store, mpvExecutable: null);
    await state.bootstrap();

    // 扫描之后，制作公司与压制组的候选标签全都落在「未知」里。
    expect(
      state.library.unknownTags,
      containsAll(<String>['TRIGGER', 'VCB-Studio', 'MagicStar']),
    );

    await pumpAt(tester, state, const SettingsScreen());

    await _dragChip(tester, from: 'unknown', tag: 'TRIGGER', to: 'studio');
    expect(state.config.settings.tagKnowledge.studios, <String>['TRIGGER']);
    expect(store.settings.tagKnowledge.studios, <String>['TRIGGER']);
    // 归类后重新扫描，它不再需要用户操心。
    expect(state.library.unknownTags, isNot(contains('TRIGGER')));

    await _dragChip(tester, from: 'unknown', tag: 'VCB-Studio', to: 'group');
    expect(state.config.settings.tagKnowledge.groups, <String>['VCB-Studio']);
    // 一个标签只归一栏。
    expect(state.config.settings.tagKnowledge.studios, <String>['TRIGGER']);

    // 新增的三栏也能接：未知 → 导演 → 主演 → 其他，每一步都从原栏摘掉。
    await _dragChip(tester, from: 'unknown', tag: 'MagicStar', to: 'director');
    expect(state.config.settings.tagKnowledge.directors, <String>['MagicStar']);
    expect(state.library.unknownTags, isNot(contains('MagicStar')));

    await _dragChip(tester, from: 'director', tag: 'MagicStar', to: 'actor');
    expect(state.config.settings.tagKnowledge.directors, isEmpty);
    expect(state.config.settings.tagKnowledge.actors, <String>['MagicStar']);

    await _dragChip(tester, from: 'actor', tag: 'MagicStar', to: 'other');
    expect(state.config.settings.tagKnowledge.actors, isEmpty);
    expect(state.config.settings.tagKnowledge.others, <String>['MagicStar']);

    // 拖回「未知」即撤销归类。
    await _dragChip(tester, from: 'studio', tag: 'TRIGGER', to: 'unknown');
    expect(state.config.settings.tagKnowledge.studios, isEmpty);
    expect(state.library.unknownTags, contains('TRIGGER'));
  });

  testWidgets('标签知识：点标签等于在海报墙搜索它', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    _writeEntry(library, '[2018.10] SSSS.古立特 [TRIGGER]');

    final AppState state = testAppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    expect(state.catalog.query, isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey<String>('tag-pool-unknown')),
        matching: find.text('TRIGGER'),
      ),
    );
    await tester.pumpAndSettle();

    expect(state.catalog.query, '[TRIGGER]');
  });

  testWidgets('标签知识：当前扫描里没有的标签渲染成灰色', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    _writeEntry(library, '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio]');

    final AppState state = testAppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
          // 每张名单里各有一条库里已经没有的标签 (媒体库变动后留下的僵尸条目)。
          tagKnowledge: const TagKnowledge(
            groups: <String>['VCB-Studio', '沸羊羊'],
            studios: <String>['TRIGGER', 'WIT STUDIO'],
          ),
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    // 库里还有的照旧用强调色。
    expect(_chipColor(tester, 'studio', 'TRIGGER'), AppTheme.accent);
    expect(_chipColor(tester, 'group', 'VCB-Studio'), AppTheme.accent);
    // 库里已经没有的用次级文字色 (灰)。
    expect(_chipColor(tester, 'studio', 'WIT STUDIO'), AppTheme.textSecondary);
    expect(_chipColor(tester, 'group', '沸羊羊'), AppTheme.textSecondary);
  });

  testWidgets('标签知识：还没有扫描结果时不把整份名单判成「库里没有」', (WidgetTester tester) async {
    // 一个媒体库都没有时 report 为 null，无从判断，因此一条都不画灰。
    final AppState state = testAppState(
      store: InMemorySettingsStore(
        const AppSettings(
          tagKnowledge: TagKnowledge(studios: <String>['WIT STUDIO']),
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    expect(state.library.scannedTagTexts, isNull);

    await pumpAt(tester, state, const SettingsScreen());
    expect(_chipColor(tester, 'studio', 'WIT STUDIO'), AppTheme.accent);
  });

  testWidgets('停用的媒体库不参与扫描，它独有的标签在停用期间是灰的', (WidgetTester tester) async {
    final Directory enabled = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    _writeEntry(enabled, '[2018.10] SSSS.古立特 [TRIGGER]');
    final Directory disabled = Directory(
      '${sandbox.path}${Platform.pathSeparator}影视',
    )..createSync(recursive: true);
    _writeEntry(disabled, '[2000.10] 某作 [WIT STUDIO]');

    final AppState state = testAppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[
            LibraryConfig(path: enabled.path),
            LibraryConfig(path: disabled.path, enabled: false),
          ],
          hasCompletedFirstRun: true,
          tagKnowledge: const TagKnowledge(
            studios: <String>['TRIGGER', 'WIT STUDIO'],
          ),
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    expect(_chipColor(tester, 'studio', 'TRIGGER'), AppTheme.accent);
    // 停用的库不参与扫描，于是它独有的标签在停用期间显灰；重新启用后就恢复强调色。
    expect(_chipColor(tester, 'studio', 'WIT STUDIO'), AppTheme.textSecondary);
  });
  testWidgets('标签知识：六栏标签区固定等高，不随栏里标签多少浮动', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    // 「未知」栏塞满十条，其它栏一多一少 —— 高度一旦浮动，这几块底色就会参差不齐。
    for (int i = 0; i < 10; i++) {
      _writeEntry(library, '[2018.10] 作品$i [Tag-$i]');
    }

    final AppState state = testAppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
          tagKnowledge: const TagKnowledge(
            groups: <String>['VCB-Studio'],
            studios: <String>[],
          ),
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    expect(state.library.unknownTags.length, 10);

    double poolHeight(String pool) =>
        tester.getSize(find.byKey(ValueKey<String>('tag-pool-$pool'))).height;

    for (final String pool in <String>[
      'unknown',
      'group',
      'studio',
      'director',
      'actor',
      'other',
    ]) {
      expect(poolHeight(pool), kTagPoolHeight, reason: '$pool 栏高度不对齐');
    }
  });

  testWidgets('标签知识：拖动归类后，挪进空位的那枚标签不会接着亮着', (WidgetTester tester) async {
    final Directory library = Directory(
      '${sandbox.path}${Platform.pathSeparator}动画',
    )..createSync(recursive: true);
    // 三枚都在「未知」栏。拖走第一枚后，后面两枚会往左挪一个槽位 —— 没有 key 时
    // Element 按序号复用，第二枚会白穿着第一枚「正在悬停」的状态接着亮 (v1.31 用户报的)。
    _writeEntry(library, '[2018.10] 作品甲 [CheeseAni]');
    _writeEntry(library, '[2018.10] 作品乙 [DMG]');
    _writeEntry(library, '[2018.10] 作品丙 [NUT]');

    final AppState state = testAppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    await pumpAt(tester, state, const SettingsScreen());

    await _dragChip(tester, from: 'unknown', tag: 'CheeseAni', to: 'studio');
    expect(
      state.config.settings.tagKnowledge.studios,
      contains('CheeseAni'),
      reason: '先确认这一拖真的归类成功了',
    );

    // 指针已经抬起，三栏里不该有任何一枚标签还挂着悬停 / 拖动的高亮。
    expect(_highlightedChips(tester), isEmpty);
  });
}

/// 找出仍然画着高亮的标签胶囊 (底色与描边的 alpha 抬到悬停那一档)。
///
/// 标签胶囊的常态是底色 0.12 / 描边 0.3，悬停与拖动时抬到 0.22 / 0.75
/// (见 `settings_tag_knowledge.dart` 里的 `_TagPill`)。
List<String> _highlightedChips(WidgetTester tester) {
  final List<String> stuck = <String>[];
  for (final String pool in <String>[
    'unknown',
    'studio',
    'group',
    'director',
    'actor',
    'other',
  ]) {
    final Finder poolFinder = find.byKey(ValueKey<String>('tag-pool-$pool'));
    for (final Element element
        in tester
            .elementList(
              find.descendant(
                of: poolFinder,
                matching: find.byType(AnimatedContainer),
              ),
            )
            .where(_isTagPill)) {
      final BoxDecoration decoration =
          (element.widget as AnimatedContainer).decoration! as BoxDecoration;
      final double colorAlpha = decoration.color!.a;
      final double borderAlpha = ((decoration.border! as Border).top.color).a;
      if (colorAlpha > 0.13 || borderAlpha > 0.35) {
        stuck.add('$pool/${_chipText(element)}');
      }
    }
  }
  return stuck;
}

/// 标签胶囊：`Wrap` 里那个画底色与 1 像素描边的 `AnimatedContainer`。
bool _isTagPill(Element element) {
  final Widget widget = element.widget;
  if (widget is! AnimatedContainer) {
    return false;
  }
  final Decoration? decoration = widget.decoration;
  if (decoration is! BoxDecoration) {
    return false;
  }
  final BoxBorder? border = decoration.border;
  return border is Border && border.top.width == 1;
}

/// 从 Element 子树里读这枚胶囊的标签名。
String _chipText(Element pill) {
  String found = '';
  void walk(Element element) {
    if (found.isNotEmpty) {
      return;
    }
    final Widget widget = element.widget;
    if (widget is Text && widget.data != null) {
      found = widget.data!;
      return;
    }
    element.visitChildren(walk);
  }

  walk(pill);
  return found;
}

/// 取某一栏里某个标签的字色 —— 「当前扫描里没有」的灰度标记就落在它身上。
Color _chipColor(WidgetTester tester, String pool, String tag) {
  final Text text = tester.widget<Text>(
    find.descendant(
      of: find.byKey(ValueKey<String>('tag-pool-$pool')),
      matching: find.text(tag),
    ),
  );
  return text.style!.color!;
}

/// 播放器面板里的 mpv「应用」按钮。
///
/// 整个设置页有多个「应用」：播放器面板的 mpv 行 (FilledButton) 与字幕文件夹行
/// (OutlinedButton)，命名规则的「应用」也是 FilledButton —— 裸用 `widgetWithText`
/// 会命中多个候选，一律按「面板内 + 类型 + 文案」定位。
Finder _playerApplyButton() => find.descendant(
  of: find.byType(PlayerSection),
  matching: find.widgetWithText(FilledButton, '应用'),
);

/// 播放器面板标题行右侧的「验证」(系统默认那一档没有这个按钮)。
Finder _playerVerifyButton() => find.descendant(
  of: find.byType(PlayerSection),
  matching: find.widgetWithText(TextButton, '验证'),
);

/// 在播放器下拉里选一档。
///
/// 展开后的菜单项也是一个 `Text`，与页面上别处的同名文字 (例如描述文字里的
/// 「弹弹 play」) 分不开，所以按「菜单那个 ListView 里 + 文案」定位 —— 设置页
/// 整页用的是 SingleChildScrollView，树上的 ListView 只有菜单自己。
Future<void> _choosePlayer(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButton<PlayerKind>));
  await tester.pumpAndSettle();
  expect(find.byType(ListView), findsOneWidget, reason: '菜单是树上唯一的 ListView');
  await tester.tap(
    find.descendant(of: find.byType(ListView), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// 命名规则面板右下角的「应用」按钮。
Finder _namingApplyButton() => find.descendant(
  of: find.byType(NamingRulesSection),
  matching: find.widgetWithText(FilledButton, '应用'),
);

/// 取媒体库行前面那个文件夹图标的颜色。
Color _folderIconColor(WidgetTester tester) {
  final Icon icon = tester.widget<Icon>(
    find.descendant(
      of: find.byType(LibrariesSection),
      matching: find.byIcon(Icons.folder_rounded),
    ),
  );
  return icon.color!;
}

/// 造一个海报入口目录：直接含有 `Thumbs` 文件夹，目录名就是带标签的作品名。
void _writeEntry(Directory library, String folderName) {
  final File cover = File(
    '${library.path}${Platform.pathSeparator}$folderName'
    '${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
  );
  cover.parent.createSync(recursive: true);
  cover.writeAsBytesSync(<int>[0]);
}

/// 把某一栏里的标签拖到另一栏。鼠标是精确指针，拖动超过 1 像素即成立，
/// 这里先横向挪一段让拖拽识别器赢下手势竞争，再落到目标栏的中心。
///
/// 指针必须是**鼠标** (`PointerDeviceKind.mouse`)：标签胶囊的悬停态挂在
/// `MouseRegion` 上，触摸指针根本不进鼠标跟踪，用触摸拖就测不出「拖完还亮着」。
Future<void> _dragChip(
  WidgetTester tester, {
  required String from,
  required String tag,
  required String to,
}) async {
  final Finder source = find.descendant(
    of: find.byKey(ValueKey<String>('tag-pool-$from')),
    matching: find.text(tag),
  );
  final Finder target = find.byKey(ValueKey<String>('tag-pool-$to'));
  await tester.ensureVisible(source);
  await tester.pumpAndSettle();

  final TestGesture gesture = await tester.startGesture(
    tester.getCenter(source),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 60));
  await gesture.moveBy(const Offset(30, 0));
  await tester.pump();
  await gesture.moveTo(tester.getCenter(target));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}
