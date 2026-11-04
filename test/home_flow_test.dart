import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/home_stat.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail/detail_hero.dart'
    show DetailHero;
import 'package:local_media_center/services/explorer.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home/home_bars.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/screens/settings/settings_panel.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/device_pixel_snap.dart';
import 'package:local_media_center/widgets/dropdown_indicator.dart';
import 'package:local_media_center/widgets/poster_card.dart';
import 'package:local_media_center/widgets/tag_chip.dart';

import 'test_helpers.dart';

/// 1×1 的合法 PNG，作为 Thumbs 里的封面，让 Image.file 走真实解码路径。
const String _coverPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

/// 走通「海报墙 → 详情页 → 选集播放」这条主链路。
///
/// 播放动作被替换成替身，因此测试不会真的拉起 mpv，只断言传给 mpv 的请求。
void main() {
  late Directory sandbox;
  late Directory library;
  late InMemorySettingsStore store;
  late List<PlayRequest> playLog;

  const String avc =
      '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p AVC-8bit AAC][zh-Hans]';
  const String hevc =
      '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p HEVC-10bit FLAC][zh-Hans]';

  void writeFile(String relativePath, List<int> bytes) {
    final File file = File(
      '${library.path}${Platform.pathSeparator}$relativePath',
    );
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_flow_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    playLog = <PlayRequest>[];

    final List<int> cover = base64Decode(_coverPngBase64);
    writeFile(
      '$avc${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
      cover,
    );
    writeFile('$avc${Platform.pathSeparator}SSSS.古立特 [01].mp4', <int>[0]);
    writeFile('$avc${Platform.pathSeparator}SSSS.古立特 [02].mp4', <int>[0]);
    writeFile(
      '$hevc${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
      cover,
    );
    writeFile('$hevc${Platform.pathSeparator}SSSS.古立特 [01].mkv', <int>[0]);
    writeFile(
      '$hevc${Platform.pathSeparator}Subs${Platform.pathSeparator}'
      'SSSS.古立特 [01].zh-Hans.srt',
      <int>[0],
    );

    // 配置放内存，widget 测试里不出现任何异步文件写入。
    store = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
      ),
    );
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  Future<AppState> bootState(
    WidgetTester tester, {
    AppSettings? settings,
    WatchLaterStore? watchLaterStore,
  }) async {
    final AppState state = testAppState(
      // 传入自定义配置时另起一个内存仓库，别影响同套件里别的用例。
      store: settings == null ? store : InMemorySettingsStore(settings),
      watchLaterStore: watchLaterStore,
      playLog: playLog,
    );
    // 配置走内存、扫描走同步通道，整个引导过程只有微任务，可以直接 await。
    await state.bootstrap();
    return state;
  }

  /// 进入带 `Subs\` 字幕目录的那个版本，并播第一集。
  Future<void> playHevcFirstEpisode(WidgetTester tester) async {
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('version-1')));
    await tester.pumpAndSettle();
    await tester.tap(episodeTileNamed('SSSS.古立特 [01].mkv'));
    await tester.pump();
  }

  Future<void> pumpApp(
    WidgetTester tester,
    AppState state, {
    ThemeData? theme,
  }) async {
    // 默认测试视口只有 800×600，详情页的选集网格会落在视口之外而不会被构建。
    useLogicalViewSize(tester, const Size(1600, 1400));

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 取搜索输入框真正画出来的高度。
  ///
  /// `InputDecorator` 自己的盒子会被外层 `SizedBox` 撑到 36，但画底色与边框的
  /// 是它内部一个 `CustomPaint`，高度只按「内容高度」算 —— 量 `InputDecorator`
  /// 的尺寸看不出问题，必须量这个 `CustomPaint`。顶部工具条上现在有两个
  /// `InputDecorator` (搜索框与排序下拉)，按 `TextField` 收窄到搜索框那一个。
  double paintedFieldHeight(WidgetTester tester) {
    final Finder decorator = find.descendant(
      of: find.byType(TextField),
      matching: find.byType(InputDecorator),
    );
    final Finder paint = find.descendant(
      of: decorator,
      matching: find.byType(CustomPaint),
    );
    expect(paint, findsOneWidget, reason: '常态下输入框里只应有一个画底色与边框的 CustomPaint');
    return tester.getSize(paint).height;
  }

  testWidgets('顶部工具条的搜索框与排序下拉等高，框内内容垂直居中', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    // 桌面端主题的 VisualDensity 是 compact，测试环境默认按 android 解析成 standard，
    // 而 compact 的 baseSizeAdjustment.dy = -8 正是「输入框比旁边矮一截」的触发条件，
    // 这里显式还原桌面端的密度，别让用例在测试环境里假通过。
    await pumpApp(
      tester,
      state,
      theme: AppTheme.dark().copyWith(visualDensity: VisualDensity.compact),
    );

    final Finder dropdown = find.byType(DropdownButton<SortMode>);
    final double sortHeight = tester.getSize(dropdown).height;
    expect(sortHeight, AppTheme.controlHeight);
    expect(paintedFieldHeight(tester), sortHeight);

    // 提示文字与放大镜图标要和整个输入框同心中，不能贴在 36 里的上 28。
    final double fieldCenter = tester.getCenter(find.byType(TextField)).dy;
    expect(tester.getCenter(find.byIcon(Icons.search_rounded)).dy, fieldCenter);
    expect(tester.getCenter(find.text('搜索标题 / 标签 / 文件名')).dy, fieldCenter);

    // 下拉左侧保留排序图标，右侧与设置页共用 kDropdownIndicator，两者都与字段同心中。
    final Finder sortIcon = find.descendant(
      of: dropdown,
      matching: find.byIcon(Icons.sort_rounded),
    );
    expect(sortIcon, findsOneWidget);
    expect(tester.getCenter(sortIcon).dy, tester.getCenter(dropdown).dy);

    final Icon arrow = tester.widget<Icon>(
      find.descendant(
        of: dropdown,
        matching: find.byIcon(Icons.expand_more_rounded),
      ),
    );
    expect(arrow.icon, kDropdownIndicator.icon);
    expect(arrow.size, kDropdownIndicator.size);

    // 收起时显示当前档位的名称 (默认是标题升序)。
    expect(find.text(SortMode.titleAsc.label), findsOneWidget);
  });

  testWidgets('排序下拉展开后的菜单与控件同宽、左右对齐，选项用新名称', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    final Finder dropdown = find.byType(DropdownButton<SortMode>);
    final Rect control = tester.getRect(dropdown);

    await tester.tap(dropdown);
    await tester.pumpAndSettle();

    // 当前档位是「标题拼音」，所以「最近修改」只可能出现在展开的菜单里。
    // 从它往上找 ListView，就是菜单自己 (海报墙是 GridView，继续观看此时为空)。
    final Finder menu = find.ancestor(
      of: find.text(SortMode.recent.label),
      matching: find.byType(ListView),
    );
    expect(menu, findsOneWidget);

    // 菜单宽度取按钮自己的宽度 (ButtonTheme.alignedDropdown)：展开前后不能错位。
    final Rect menuRect = tester.getRect(menu);
    expect(menuRect.width, control.width, reason: '菜单该与控件同宽');
    expect(menuRect.left, control.left);
    expect(menuRect.right, control.right);

    // 四个选项按 SortMode.values 的顺序排列，名称是产品定的那四个。
    for (final SortMode mode in SortMode.values) {
      expect(
        find.descendant(of: menu, matching: find.text(mode.label)),
        findsOneWidget,
        reason: '菜单里应有「${mode.label}」',
      );
    }

    await tester.tap(
      find.descendant(of: menu, matching: find.text(SortMode.recent.label)),
    );
    await tester.pumpAndSettle();
    expect(state.catalog.sortMode, SortMode.recent);
    expect(
      find.text(SortMode.recent.label),
      findsOneWidget,
      reason: '收起后显示新档位',
    );
  });

  testWidgets('海报卡片不画描边，悬停放大时海报边缘不会渗出细线', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.byType(PosterCard)));
    await tester.pumpAndSettle();

    // 海报框 (带投影的那层 DecoratedBox) 一旦画上 1 像素描边，它就在封面图之下：
    // 常态下正好被盖住，可悬停时整张海报被放大到非整数尺寸，最外一圈像素只有两三成
    // 覆盖度，边框就从封面边缘渗出来变成一条脏描边。悬停强调只用放大、投影与播放按钮。
    final DecoratedBox frame = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(PosterCard),
            matching: find.byType(DecoratedBox),
          ),
        )
        .firstWhere(
          (DecoratedBox box) =>
              box.decoration is BoxDecoration &&
              (box.decoration as BoxDecoration).boxShadow != null,
        );
    expect((frame.decoration as BoxDecoration).border, isNull);
  });

  testWidgets('触摸端没有悬停：长按海报直接播这一部', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    // 播放按钮只在悬停 / 键盘聚焦时出现，触摸端两条都不成立 —— 长按是墙上直达
    // 播放的唯一入口。`tester.longPress` 用的是触摸指针，正好是真机那一档。
    await tester.longPress(find.byType(PosterCard));
    await tester.pumpAndSettle();

    expect(playLog, hasLength(1));
    expect(playLog.single.episodes, isNotEmpty);
    expect(find.byType(DetailScreen), findsNothing, reason: '长按是播放这一部，不是进详情页');
  });

  testWidgets('详情页那张大海报不画描边，免得圆角缝里透出一圈细线', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    // 详情页里唯一带投影的那层 DecoratedBox 就是海报外框。描边一旦加上，它画在封面
    // 图**之下**，而封面那层 ClipRRect 的圆角比外框小 1 像素 —— 这 1 像素的缝正好把
    // 描边色透出来，整张海报像镶了一圈细线。与背景分开靠投影就够了。
    final DecoratedBox frame = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(DetailHero),
            matching: find.byType(DecoratedBox),
          ),
        )
        .firstWhere(
          (DecoratedBox box) =>
              box.decoration is BoxDecoration &&
              (box.decoration as BoxDecoration).boxShadow != null,
        );
    final BoxDecoration decoration = frame.decoration as BoxDecoration;
    expect(decoration.border, isNull, reason: '详情页海报不该有描边');
    expect(decoration.boxShadow, isNotEmpty, reason: '去掉描边后仍要留投影');
  });

  testWidgets('海报卡的缩放与对齐交给 DevicePixelSnap，边缘不会落在半个设备像素上', (
    WidgetTester tester,
  ) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    // 海报尺寸由网格算出来常常是 .5 逻辑像素，缩放又是 1.035，边缘很容易落在半个
    // 设备像素上；这层 widget 负责把绘制对齐到整数设备像素 (细节见它的文档注释)。
    expect(
      find.descendant(
        of: find.byType(PosterCard),
        matching: find.byType(DevicePixelSnap),
      ),
      findsOneWidget,
    );
  });

  /// 取按钮真正**画出来**的高度。
  ///
  /// 与输入框那条教训同理：`FilledButton` / `OutlinedButton` 最外层是 `_InputPadding`
  /// 撑出来的点击热区 (桌面端至少 40 高)，三个按钮都会被它夹成同一个数，量最外层看不出
  /// 高矮不齐 —— 必须量里面那层真正画底色与边框的 `Material`。
  double paintedButtonHeight(WidgetTester tester, Finder button) {
    final Finder material = find.descendant(
      of: button,
      matching: find.byType(Material),
    );
    expect(material, findsOneWidget, reason: '一个按钮里只应有一层画底色与边框的 Material');
    return tester.getSize(material).height;
  }

  testWidgets('详情页操作按钮等高，不随各自的图标尺寸变化', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    // 桌面端主题的 VisualDensity 是 compact，测试环境默认按 android 解析成 standard，
    // 这里显式还原桌面端的密度，别让用例在测试环境里假通过。
    await pumpApp(
      tester,
      state,
      theme: AppTheme.dark().copyWith(visualDensity: VisualDensity.compact),
    );
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    // 按类型与顺序定位，不依赖按钮文案：详情页顶部就是一个填充按钮加三个描边按钮
    // (打开目录 / 复制路径 / 收藏)。
    final Finder play = find.byType(FilledButton);
    final Finder outlined = find.byType(OutlinedButton);
    expect(play, findsOneWidget);
    expect(outlined, findsNWidgets(3));

    // 高度 = 「图标与文字里更高的那个」+ 同一份上下内边距，按钮的图标原本是
    // 20 / 17 / 15、文字行高 18，于是画出来是 36 / 34 / 34。
    final double playHeight = paintedButtonHeight(tester, play);
    for (int i = 0; i < 3; i++) {
      expect(
        paintedButtonHeight(tester, outlined.at(i)),
        playHeight,
        reason: '第 $i 个描边按钮必须与「播放全部」等高',
      );
    }
  });

  testWidgets('引导页的两个按钮等高，不随各自的图标尺寸变化', (WidgetTester tester) async {
    // 还没有媒体库时才画引导页，这也是「初次启动没有配置文件」看到的那一屏。
    final AppState state = await bootState(
      tester,
      settings: const AppSettings(),
    );
    await pumpApp(
      tester,
      state,
      theme: AppTheme.dark().copyWith(visualDensity: VisualDensity.compact),
    );

    expect(find.text('添加你的第一个媒体库'), findsOneWidget);
    // 「已找到播放器」那颗对勾用的是成功绿，不是随手写的字面颜色。
    expect(
      tester.widget<Icon>(find.byIcon(Icons.check_circle_rounded)).color,
      AppTheme.okColor,
    );
    // 高度 = 「图标与文字里更高的那个」+ 同一份上下内边距：两个图标原本是 18 / 17，
    // 于是画出来是 34 / 33，并排看就是一高一矮。
    expect(
      paintedButtonHeight(tester, find.byType(OutlinedButton)),
      paintedButtonHeight(tester, find.byType(FilledButton)),
      reason: '引导页并列的两个按钮必须等高',
    );
  });

  testWidgets('「打开目录」把目录本身交给 explorer，不带 /select 前缀', (
    WidgetTester tester,
  ) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    expect(find.text('打开目录'), findsOneWidget);
    expect(find.text('打开所在文件夹'), findsNothing);

    // `/select,<路径>` 只有路径不含空格时才生效：路径一含空格，Dart 给参数加引号后
    // explorer 就认不出这个开关，退回去打开默认位置 (实测落在「文档」)。媒体库目录名里
    // 空格是常态，所以这里必须只传目录本身。
    const String path = r'D:\资源\[03] 兴趣\动画\[1995.10] 新世纪福音战士 [BDRip 1080p]';
    expect(explorerOpenArguments(path), <String>[path]);
  });

  test('打开目录启动失败时不抛给调用方，也不留未处理异常', () async {
    final List<String> calls = <String>[];
    debugExplorerRunner = (String executable, List<String> arguments) async {
      calls.add(executable);
      throw const ProcessException('explorer.exe', <String>[], '启动失败');
    };
    addTearDown(() => debugExplorerRunner = Process.run);

    openInExplorer(r'D:\动画');
    // unawaited 的那条链要跑完：失败被吞掉，不能漏到 zone 里变成未处理异常。
    await Future<void>.delayed(Duration.zero);

    expect(calls, <String>['explorer.exe']);
  });

  testWidgets('海报墙把同年同标题的多个入口归并成一张海报', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    expect(state.catalog.visibleSeries.length, 1);
    expect(state.catalog.visibleSeries.single.title, 'SSSS.古立特');
    expect(find.byType(PosterCard), findsOneWidget);
    // 图片解码在测试里被关掉，占位图也会渲染标题，所以标题文本出现两次。
    expect(find.text('SSSS.古立特'), findsNWidgets(2));
    expect(find.text('2 版'), findsOneWidget);
    // 两个入口归并成一部作品，但统计里仍算两个海报入口；首次扫描都没复用，
    // 于是两项都算新增。
    expect(find.textContaining('1 部作品'), findsOneWidget);
    expect(find.textContaining('2 个海报入口'), findsOneWidget);
    expect(find.textContaining('2 个新增入口'), findsOneWidget);
  });

  testWidgets('首页统计按设置项显隐，四项允许全部关掉', (WidgetTester tester) async {
    // 只留「作品数」：其余三项都不该出现在顶栏那一行里。
    final AppState partial = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
        hiddenHomeStats: <HomeStat>{
          HomeStat.entries,
          HomeStat.scanElapsed,
          HomeStat.newEntries,
        },
      ),
    );
    await pumpApp(tester, partial);

    expect(find.textContaining('部作品'), findsOneWidget);
    expect(find.textContaining('个海报入口'), findsNothing);
    expect(find.textContaining('扫描用时'), findsNothing);
    expect(find.textContaining('个新增入口'), findsNothing);

    // 全部隐藏：整行不画任何统计，顶栏其余控件原地不动。
    final AppState allHidden = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
        hiddenHomeStats: HomeStat.values.toSet(),
      ),
    );
    await pumpApp(tester, allHidden);

    expect(find.textContaining('部作品'), findsNothing);
    expect(find.textContaining('个海报入口'), findsNothing);
    expect(find.textContaining('扫描用时'), findsNothing);
    expect(find.textContaining('个新增入口'), findsNothing);
    expect(find.text('本地媒体中心'), findsOneWidget);
  });

  testWidgets('点击海报进入详情页，能看到两个版本与各自的集数', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    expect(find.byType(DetailScreen), findsOneWidget);
    expect(find.text('选集'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('version-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('version-1')), findsOneWidget);
    expect(find.text('第 01 集'), findsOneWidget);
    expect(find.text('第 02 集'), findsOneWidget);
  });

  testWidgets('点某一集只把这一集交给 mpv', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    await tester.tap(episodeTileNamed('SSSS.古立特 [02].mp4'));
    await tester.pump();

    expect(playLog.length, 1);
    final PlayRequest request = playLog.single;
    expect(request.episodes.length, 1);
    expect(request.episodes.single.fileName, 'SSSS.古立特 [02].mp4');
    expect(request.title, 'SSSS.古立特');
    expect(request.episodeTitle, '第 02 集');
    expect(playLog.single.executable, r'C:\fake\mpv.exe');
  });

  testWidgets('播放全部按集数顺序把整个版本交给 mpv', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    await tester.tap(find.text('播放全部'));
    await tester.pump();

    expect(playLog.length, 1);
    expect(
      playLog.single.episodes.map((dynamic e) => e.fileName).toList(),
      <String>['SSSS.古立特 [01].mp4', 'SSSS.古立特 [02].mp4'],
    );
    // 连播也写播放记录，记的是起点那一集 —— 否则「继续观看」里永远不出现连播过的作品。
    expect(state.player.recentPlays.single.title, contains('SSSS.古立特'));
    expect(state.player.recentPlays.single.episodeLabel, contains('01'));
  });

  testWidgets('切换版本后选集列表与播放请求都改用该版本，并带上外挂字幕目录', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('version-1')));
    await tester.pumpAndSettle();

    // HEVC 版本只有一集，第 02 集应当消失。
    expect(find.text('第 01 集'), findsOneWidget);
    expect(find.text('第 02 集'), findsNothing);

    await tester.tap(episodeTileNamed('SSSS.古立特 [01].mkv'));
    await tester.pump();

    expect(playLog.single.episodes.single.fileName, 'SSSS.古立特 [01].mkv');
    expect(playLog.single.subtitleDirs, <String>['Subs']);
    // 默认不让 mpv 全屏。
    expect(playLog.single.fullscreen, isFalse);
  });

  testWidgets('设置里的 mpv 全屏开关与字幕文件夹名都会传进播放请求', (WidgetTester tester) async {
    final AppState state = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
        mpvFullscreen: true,
        subtitleFolderName: 'Subtitles',
      ),
    );
    await pumpApp(tester, state);
    await playHevcFirstEpisode(tester);

    expect(playLog.single.fullscreen, isTrue);
    // 用户配置的目录名在前，扫描到的 Subs 在后，去重后仍是两个不同的名字。
    expect(playLog.single.subtitleDirs, <String>['Subtitles', 'Subs']);
  });

  testWidgets('关掉「自动读取子目录里的外挂字幕」后一个字幕目录都不传', (WidgetTester tester) async {
    final AppState state = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
        autoLoadSubtitles: false,
      ),
    );
    await pumpApp(tester, state);
    await playHevcFirstEpisode(tester);

    expect(playLog.single.subtitleDirs, isEmpty);
  });

  testWidgets('搜索能过滤海报墙', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    state.catalog.setQuery('不存在的关键字');
    await tester.pumpAndSettle();
    expect(find.byType(PosterCard), findsNothing);
    expect(find.textContaining('没有匹配'), findsOneWidget);

    state.catalog.setQuery('VCB-Studio');
    await tester.pumpAndSettle();
    expect(find.byType(PosterCard), findsOneWidget);
  });

  testWidgets('点搜索框外面、或按键盘上的完成，都会收起输入法', (WidgetTester tester) async {
    // 移动端 Flutter 默认「点外面不收键盘」：键盘一弹海报墙只剩一行，点空白处
    // 没反应就只能去按返回键。搜索框自己接了 onTapOutside / onSubmitted。
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    EditableText field(WidgetTester tester) =>
        tester.widget<EditableText>(find.byType(EditableText));

    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(field(tester).focusNode.hasFocus, isTrue);

    // 点在视口空白处 (不是任何卡片)。
    await tester.tapAt(const Offset(1580, 1380));
    await tester.pumpAndSettle();
    expect(field(tester).focusNode.hasFocus, isFalse, reason: '点外面要收键盘');

    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(field(tester).focusNode.hasFocus, isTrue);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field(tester).focusNode.hasFocus, isFalse, reason: '按「完成」也要收键盘');
  });

  testWidgets('详情页点标签即在海报墙搜索它，搜索框里看得见 [标签]', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);

    await tester.tap(find.widgetWithText(TagChip, 'XKsub'));
    await tester.pumpAndSettle();

    // 退回海报墙，并把标签包成 [标签] 写进搜索框 (搜索框不是发起搜索的一方，
    // 要跟到状态后面)。
    expect(find.byType(DetailScreen), findsNothing);
    expect(state.catalog.query, '[XKsub]');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '[XKsub]',
    );
    // 两个入口的目录名里都含 [XKsub]，所以两张版本仍在墙上。
    expect(find.byType(PosterCard), findsOneWidget);

    // 清空按钮把标签清掉，海报墙恢复。
    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    expect(state.catalog.query, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('设置页里点标签同样回到海报墙并搜索', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    // 同步面板的分类开关也叫「标签知识」，按那块面板 (图标 + 标题) 定位。
    expect(
      find.descendant(
        of: find.widgetWithIcon(SettingsPanel, Icons.label_outline_rounded),
        matching: find.text('标签知识'),
      ),
      findsOneWidget,
    );

    final Finder chip = find.descendant(
      of: find.byKey(const ValueKey<String>('tag-pool-unknown')),
      matching: find.text('TRIGGER'),
    );
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(find.text('标签知识'), findsNothing, reason: '点标签应当退回海报墙');
    expect(state.catalog.query, '[TRIGGER]');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '[TRIGGER]',
    );
  });

  testWidgets('配置文件损坏的提示出现在海报墙上', (WidgetTester tester) async {
    final AppSettings liveSettings = AppSettings(
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
      hasCompletedFirstRun: true,
    );
    final AppState state = testAppState(
      store: InMemorySettingsStore(
        liveSettings,
        loadResult: SettingsLoadResult(
          settings: liveSettings,
          recoveredFromBackup: true,
          detail: '配置文件损坏',
        ),
      ),
      mpvExecutable: null,
    );
    await state.bootstrap();
    await pumpApp(tester, state);

    expect(find.textContaining('已从备份'), findsOneWidget);
    expect(state.config.configNotice, isNotNull);
  });

  testWidgets('扫描出错时首页挂红色警示条并写明原因', (WidgetTester tester) async {
    // 库路径指向不存在的目录，真实扫描器会给出「目录不存在」。
    final AppState state = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[
          LibraryConfig(path: '${sandbox.path}${Platform.pathSeparator}不存在的库'),
        ],
        hasCompletedFirstRun: true,
      ),
    );
    await pumpApp(tester, state);

    final NoticeBar bar = tester.widget<NoticeBar>(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is NoticeBar && widget.icon == Icons.error_outline_rounded,
      ),
    );
    expect(bar.color, AppTheme.errorColor, reason: '出错 = 红');
    expect(bar.message, contains('目录不存在'));
    // 空墙文案不能写成「没有找到海报入口」——那像是在说库里真没东西，
    // 实际是这一轮没读成 (U 盘拔了 / 目录被删 / 权限被撤)。
    expect(find.text('媒体库现在读不了'), findsOneWidget);
    expect(find.textContaining('重新扫描'), findsOneWidget);
  });

  testWidgets('旧配置里的标签名单被清空时给出提示，并把迁移结果落盘', (WidgetTester tester) async {
    final AppSettings live = AppSettings(
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
      hasCompletedFirstRun: true,
    );
    final InMemorySettingsStore store = InMemorySettingsStore(
      live,
      loadResult: SettingsLoadResult(settings: live, tagKnowledgeReset: true),
    );
    final AppState state = testAppState(store: store, mpvExecutable: null);
    await state.bootstrap();
    await pumpApp(tester, state);

    // 不内置标签是这次的行为变化，用户得知道名单为什么空了。
    expect(find.textContaining('不再内置标签名单'), findsOneWidget);
    // 迁移只做一次：丢掉名单的结果立刻按版本 4 落盘，下次启动读到的就是干净配置。
    expect(store.saveCount, greaterThan(0));
    expect(store.settings.tagKnowledge.isEmpty, isTrue);
  });

  testWidgets('未找到 mpv 时播放给出明确提示而不是崩溃', (WidgetTester tester) async {
    final AppState state = testAppState(
      store: store,
      mpvExecutable: null,
      playLog: playLog,
    );
    await state.bootstrap();
    await pumpApp(tester, state);
    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();

    await tester.tap(episodeTileNamed('SSSS.古立特 [01].mp4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(playLog, isEmpty, reason: '没有 mpv 时不应调用播放');
    expect(find.textContaining('未找到 mpv'), findsOneWidget);

    // 让 SnackBar 的自动消失计时器走完，别把它留到测试结束。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('媒体库选择与排序方式会落盘，下次启动接着用', (WidgetTester tester) async {
    // 第二个媒体库：另建一个目录，放一部标题不同的作品。
    final Directory second = Directory(
      '${sandbox.path}${Platform.pathSeparator}影视',
    )..createSync();
    const String other =
        '[2003.10] 银河英雄传说 [Studio][BDRip 1080p AVC-8bit AAC][zh-Hans]';
    final Directory entry = Directory(
      '${second.path}${Platform.pathSeparator}$other',
    )..createSync(recursive: true);
    Directory('${entry.path}${Platform.pathSeparator}Thumbs')
        .createSync(recursive: true);
    File(
      '${entry.path}${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
    ).writeAsBytesSync(base64Decode(_coverPngBase64));
    File('${entry.path}${Platform.pathSeparator}银河英雄传说 [01].mkv')
        .writeAsBytesSync(<int>[0]);

    final InMemorySettingsStore live = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[
          LibraryConfig(path: library.path),
          LibraryConfig(path: second.path),
        ],
        hasCompletedFirstRun: true,
      ),
    );
    final AppState state = testAppState(store: live);
    await state.bootstrap();
    await pumpApp(tester, state);

    // 两个库各一部作品，媒体库栏这时才出现。
    expect(find.byType(PosterCard), findsNWidgets(2));
    await tester.tap(find.text('影视'));
    await tester.pumpAndSettle();
    expect(find.byType(PosterCard), findsOneWidget);
    expect(find.text('银河英雄传说'), findsWidgets);
    expect(live.settings.activeLibraryPath, second.path, reason: '选中要落盘');

    // 排序方式同样落盘 (这两项都是「下次打开还在这儿」的会话状态)。
    await tester.tap(find.byType(DropdownButton<SortMode>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(SortMode.recent.label).last);
    await tester.pumpAndSettle();
    expect(live.settings.sortMode, SortMode.recent);

    // 「重启」：同一份配置再起一个 AppState，选择与排序都该接回来。
    final AppState restarted = testAppState(store: live);
    await restarted.bootstrap();
    expect(restarted.catalog.activeLibraryPath, second.path);
    expect(restarted.catalog.sortMode, SortMode.recent);
    expect(
      restarted.catalog.visibleSeries.map((dynamic s) => s.title).toList(),
      <String>['银河英雄传说'],
    );
  });

  testWidgets('存下来的媒体库已经被停用或删掉时，回到「全部媒体库」而不是空墙', (WidgetTester tester) async {
    final Directory second = Directory(
      '${sandbox.path}${Platform.pathSeparator}影视',
    )..createSync();
    final InMemorySettingsStore live = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[
          LibraryConfig(path: library.path),
          // 这个库被停用了：不参与扫描，选中它只会得到一面空墙。
          LibraryConfig(path: second.path, enabled: false),
        ],
        activeLibraryPath: second.path,
        hasCompletedFirstRun: true,
      ),
    );
    final AppState state = testAppState(store: live);
    await state.bootstrap();
    await pumpApp(tester, state);

    expect(state.catalog.activeLibraryPath, isNull, reason: '过期的选择要退回全部媒体库');
    expect(find.byType(PosterCard), findsOneWidget);
    // 过期选择就地清掉，免得每次启动都白试一遍。
    expect(live.settings.activeLibraryPath, isEmpty);
  });

  testWidgets('停用的媒体库胶囊不可点选，压暗改走次级灰而不是 Opacity', (WidgetTester tester) async {
    final Directory second = Directory(
      '${sandbox.path}${Platform.pathSeparator}影视',
    )..createSync();
    final AppState state = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[
          LibraryConfig(path: library.path),
          LibraryConfig(path: second.path, enabled: false),
        ],
        hasCompletedFirstRun: true,
      ),
    );
    await pumpApp(tester, state);

    // 点停用库不该造出 catalog_controller 下次启动就会清掉的「过期选择」。
    await tester.tap(find.text('影视'));
    await tester.pumpAndSettle();
    expect(state.catalog.activeLibraryPath, isNull);

    // 停用 = 灰 (与标签知识里「当前扫描看不到」同一个灰)；也不再拿 Opacity
    // 整体压暗 —— 那会连焦点环一起压暗。
    final Text label = tester.widget<Text>(find.text('影视'));
    expect(label.style?.color, AppTheme.textSecondary);
    expect(
      find.ancestor(of: find.text('影视'), matching: find.byType(Opacity)),
      findsNothing,
    );
  });

  testWidgets('停用的媒体库即便还挂着选中也不上琥珀金', (WidgetTester tester) async {
    final Directory second = Directory(
      '${sandbox.path}${Platform.pathSeparator}影视',
    )..createSync();
    final AppState state = await bootState(
      tester,
      settings: AppSettings(
        libraries: <LibraryConfig>[
          LibraryConfig(path: library.path),
          LibraryConfig(path: second.path, enabled: false),
        ],
        hasCompletedFirstRun: true,
      ),
    );
    // 造出「过期选择」：库已停用，选中项却还挂在它身上 (在设置里停用一个
    // 正在选中的库就会这样)。琥珀金专表「在用」，不能出现在停用的东西上。
    state.catalog.setActiveLibrary(second.path);
    await pumpApp(tester, state);

    final Text label = tester.widget<Text>(find.text('影视'));
    expect(label.style?.color, AppTheme.textSecondary);
  });

  testWidgets('续播点一轮 build 只对一次目录指纹，不是每张卡各算一轮', (WidgetTester tester) async {
    // resumePointFor 每调一次就给 watch_later 目录做一轮指纹 (listSync + 每条目
    // 一次 statSync，同步 I/O 全在 UI 线程上)。逐卡调用 = 一屏十几张海报翻十几遍。
    final _CountingWatchLater counter = _CountingWatchLater();
    // 再补 5 部单版本作品，凑 6 面墙卡。
    for (int i = 1; i <= 5; i++) {
      writeFile(
        '作品$i${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
        <int>[0],
      );
      writeFile('作品$i${Platform.pathSeparator}作品$i [01].mp4', <int>[0]);
    }
    final AppState state = await bootState(tester, watchLaterStore: counter);
    await pumpApp(tester, state);

    // 改一次查询强制整墙重画，恰好泵一帧 —— 只量这一遍里指纹算了几次。
    counter.signatureCalls = 0;
    state.catalog.setQuery('作品');
    await tester.pump();

    expect(
      counter.signatureCalls,
      1,
      reason:
          '一轮 build 里指纹只算一次 (通知时作废、首次读取对一次指纹，'
          '之后续播提示 / 整墙 / 继续观看共用)，不是每张卡或每个读者各算一轮',
    );
  });

  testWidgets('续播条目读不出来时首页挂降级提示并写明个数', (WidgetTester tester) async {
    // 真实现读 %APPDATA% 下的 watch_later 目录；这里换读不出来的替身，
    // 断言界面把「降级发生过」说出来 (静默跳过的改法会让这条变红)。
    final AppState state = await bootState(
      tester,
      watchLaterStore: _FakeWatchLater(
        const WatchLaterSnapshot(unreadableCount: 2),
      ),
    );
    await pumpApp(tester, state);

    final NoticeBar bar = tester.widget<NoticeBar>(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is NoticeBar && widget.icon == Icons.watch_later_outlined,
      ),
    );
    expect(bar.message, contains('2 个'));
    expect(bar.message, contains('解读不了'));
  });
}

/// 数一数目录指纹被算了几次的替身。
class _CountingWatchLater extends FakeWatchLaterStore {
  int signatureCalls = 0;

  @override
  String signatureSync() {
    signatureCalls++;
    return super.signatureSync();
  }
}

/// 只出一份固定快照的 watch_later 替身：真实现要碰磁盘目录。
class _FakeWatchLater extends WatchLaterStore {
  _FakeWatchLater(this.snapshot);

  final WatchLaterSnapshot snapshot;

  @override
  String signatureSync() => 'fake:${snapshot.unreadableCount}';

  @override
  WatchLaterSnapshot readSnapshotSync() => snapshot;
}
