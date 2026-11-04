import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/screens/settings/settings_naming.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/dropdown_indicator.dart';

import 'test_helpers.dart';

/// 命名规则面板：判据改完要落盘并重扫，写坏了要拦住，恢复默认要真的回到默认。
void main() {
  setUp(disableRealImageLoading);
  tearDown(enableRealImageLoading);

  /// 配置走内存替身、扫描走同步通道，时序完全由测试掌握 (见 test_helpers 顶部)。
  /// [scanLog] 每被扫描一次追加一条，用来断言「改判据确实触发了重扫」。
  Future<AppState> makeState({
    AppSettings? settings,
    InMemorySettingsStore? store,
    List<String>? scanLog,
  }) async {
    final AppState state = testAppState(
      store: store ?? InMemorySettingsStore(settings ?? const AppSettings()),
      mpvExecutable: null,
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            scanLog?.add(rules?.titleSplit.name ?? '');
            return ScanReport(
              libraries: const <LibraryScanResult>[],
              elapsed: Duration.zero,
            );
          },
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpPanel(
    WidgetTester tester,
    AppState state, {
    ThemeData? theme,
  }) async {
    useLogicalViewSize(tester, const Size(1600, 1400));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark(),
          home: const Scaffold(body: NamingRulesSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> apply(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, String key) => tester
      .widget<TextField>(find.byKey(ValueKey<String>(key)))
      .controller!
      .text;

  testWidgets('面板把当前判据填进输入框', (WidgetTester tester) async {
    final AppState state = await makeState();
    await pumpPanel(tester, state);

    expect(
      textOf(tester, 'naming-premiere'),
      NamingRules.defaultPremierePattern,
    );
    expect(
      textOf(tester, 'naming-episode-number'),
      NamingRules.defaultEpisodeNumberPattern,
    );
    expect(textOf(tester, 'naming-episode-fallbacks'), contains('第\\s*'));
    expect(
      textOf(tester, 'naming-episode-noise'),
      NamingRules.defaultEpisodeNoisePattern,
    );
  });

  testWidgets('下拉与同一张面板里的输入框同款：字体、高度、外观', (WidgetTester tester) async {
    final AppState state = await makeState();
    // 桌面端主题的 VisualDensity 是 compact，测试环境默认按 android 解析成 standard ——
    // 「高度对不对」这类断言不还原真机密度就是假通过 (见 AGENTS.md 的同名约定)。
    await pumpPanel(
      tester,
      state,
      theme: AppTheme.dark().copyWith(visualDensity: VisualDensity.compact),
    );

    // 取一段文字**真正画出来**时用的那份样式 (RenderParagraph 里已经解析完的)：
    // 只看 widget 上的 style 看不出问题，`Text` 是合并、`DropdownButton` 是替换。
    TextStyle renderedStyle(Finder text) =>
        tester.renderObject<RenderParagraph>(text).text.style!;

    // 取控件真正**画出来**的高度：`InputDecorator` 内部画底色与边框的那个 CustomPaint
    // (量 `InputDecorator` 自己的盒子看不出问题，见 settings_screen_test)。
    double paintedHeight(Finder target) => tester
        .getSize(
          find.descendant(of: target, matching: find.byType(CustomPaint)),
        )
        .height;

    // 下拉本体是 `DropdownButtonFormField` 里那个 `DropdownButton`：按它定位，
    // 「换了控件」与「只是样子不对」两种回归都能落在同一组断言上。
    final Finder dropdown = find.byType(DropdownButton<TitleSplitPolicy>);
    final Finder field = find.byKey(const ValueKey<String>('naming-premiere'));

    // 1) 字体：框架 dropdown.dart 的 `_textStyle => widget.style ?? textTheme.titleMedium`
    //    被整份塞进 DefaultTextStyle，不像普通 Text 那样与继承来的样式合并 —— 于是只写
    //    fontSize / color 的 style 会把字体族与汉字回退链弄丢，汉字掉回引擎挑的字体。
    final TextStyle selected = renderedStyle(
      find.descendant(
        of: dropdown,
        matching: find.text(TitleSplitPolicy.matchThenFirst.label),
      ),
    );
    expect(selected.fontFamily, AppTheme.fontFamily);
    expect(selected.fontFamilyFallback, AppTheme.fontFamilyFallback);
    expect(
      selected.fontFamily,
      renderedStyle(find.text('前导日期方括号')).fontFamily,
      reason: '要与旁边那行的标签同一套字体',
    );

    // 展开后的菜单项走的是同一份样式 (下拉路由把这个 style 一起带过去了)。
    final Rect control = tester.getRect(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    final Finder menuItem = find.descendant(
      of: find.byType(Scrollable),
      matching: find.text(TitleSplitPolicy.off.label),
    );
    expect(renderedStyle(menuItem).fontFamily, AppTheme.fontFamily);
    expect(
      renderedStyle(menuItem).fontFamilyFallback,
      AppTheme.fontFamilyFallback,
    );

    // 菜单与控件等宽、左右边界对齐：框架默认按 `_kUnalignedMenuMargin` (start 16 /
    // end 24) 把菜单撑得比控件宽 40 像素、还往左探出去 16，靠
    // `ButtonTheme(alignedDropdown: true)` 才让菜单取按钮自己的宽度。
    // 面板里唯一的 ListView 就是菜单自己 (6 个输入框用的是 EditableText 内部的
    // Scrollable，不是 ListView)。
    final Rect menu = tester.getRect(find.byType(ListView));
    expect(menu.width, control.width, reason: '菜单不该比控件宽');
    expect(menu.left, control.left);
    expect(menu.right, control.right);

    // 收尾：菜单压在路由上，选回原来那一项并等它收干净。
    await tester.tap(menuItem);
    await tester.pumpAndSettle();

    // 2) 外观：控件由 `InputDecorator` 画出来 (surfaceHigh 底 + divider 描边 + 8 圆角 +
    //    上下各 8 的内边距)，与上面六行的输入框同高。裸 `DropdownButton` 会长到 48
    //    (DropdownMenuItem 自带 48 的最小高度)，底下还压着一条 1 像素的 #BDBDBD
    //    浅灰下划线 —— 那条线正是靠 DropdownButtonHideUnderline 关掉的。
    expect(
      find.descendant(of: dropdown, matching: find.byType(InputDecorator)),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: dropdown,
        matching: find.byType(DropdownButtonHideUnderline),
      ),
      findsOneWidget,
      reason: '下拉自带的浅灰下划线要关掉，外观交给输入框那套',
    );
    expect(paintedHeight(dropdown), AppTheme.controlHeight);
    expect(
      paintedHeight(dropdown),
      paintedHeight(field),
      reason: '与同一行的输入框画出来一样高',
    );

    // 3) 右侧的下拉符号：与首页顶部工具条「排序方式」那颗是同一个图形与尺寸
    //    (共用 kDropdownIndicator)。框架缺省给 DropdownButton 画的是实心三角
    //    Icons.arrow_drop_down，两处并排看不是一套；设置页两个下拉都走
    //    ControlDropdown，所以这一条同时守住了播放器面板那个。
    final Icon arrow = tester.widget<Icon>(
      find.descendant(of: dropdown, matching: find.byType(Icon)),
    );
    expect(arrow.icon, kDropdownIndicator.icon);
    expect(arrow.size, kDropdownIndicator.size);
  });

  testWidgets('「应用」不覆盖主题形状，与全应用其它实心按钮同款', (WidgetTester tester) async {
    // 主题的 `_InsetRoundedRectangleBorder` 让实心色块每边内缩 1 像素；这一颗曾经
    // 单独换成普通圆角矩形，于是与播放器面板里那两个同名「应用」差一圈 1 像素。
    // 当初的理由「和描边按钮外框一样高」不成立 —— 内缩不改布局尺寸。
    final AppState state = await makeState();
    await pumpPanel(tester, state);

    final FilledButton apply = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '应用'),
    );
    expect(apply.style?.shape, isNull, reason: '形状交给主题，别在按钮上覆盖');
  });

  testWidgets('改判据后点应用，落盘并用新判据重新扫描', (WidgetTester tester) async {
    final List<String> scanLog = <String>[];
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: r'D:\media')],
      ),
    );
    final AppState state = await makeState(store: store, scanLog: scanLog);

    await pumpPanel(tester, state);
    await tester.enterText(
      find.byKey(const ValueKey<String>('naming-episode-number')),
      r'^EP(\d+)$',
    );
    await tester.tap(find.byType(DropdownButton<TitleSplitPolicy>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(TitleSplitPolicy.matchOnly.label));
    await tester.pumpAndSettle();
    await apply(tester);

    final NamingRules saved = state.config.settings.namingRules;
    expect(saved.episodeNumberPattern, r'^EP(\d+)$');
    expect(saved.titleSplit, TitleSplitPolicy.matchOnly);
    expect(store.saveCount, 1);
    // 启动扫一次 (默认判据)，应用后再扫一次 (新判据)。
    expect(scanLog, <String>['matchThenFirst', 'matchOnly']);
  });

  testWidgets('外部 (同步) 换掉判据时，表单跟着换，点应用不会写回旧文本', (WidgetTester tester) async {
    // 后台同步把命名规则整份写进来时，表单以前只在首帧填一次：用户点「应用」
    // 就把屏幕上那份旧判据写回去，顶掉另一台设备刚同步来的规则，还触发重扫 + 上传。
    final AppState state = await makeState();
    await pumpPanel(tester, state);
    expect(
      textOf(tester, 'naming-episode-number'),
      NamingRules.defaultEpisodeNumberPattern,
    );

    const NamingRules synced = NamingRules(
      premierePattern: r'^\[(\d{4})\.(\d{1,2})\]',
      episodeNumberPattern: r'^EP(\d+)$',
      episodeFallbackPatterns: <String>[r'第\s*(\d+)\s*[话集]'],
      episodeNoisePattern: NamingRules.defaultEpisodeNoisePattern,
      tagSpecPattern: NamingRules.defaultTagSpecPattern,
      tagLanguagePattern: NamingRules.defaultTagLanguagePattern,
      titleSplit: TitleSplitPolicy.matchOnly,
    );
    await state.config.update(
      (AppSettings current) => current.copyWith(namingRules: synced),
    );
    await tester.pumpAndSettle();

    expect(textOf(tester, 'naming-episode-number'), r'^EP(\d+)$');
    expect(state.config.settings.namingRules, synced);
  });

  testWidgets('判据写坏时拦住，既不落盘也不重扫', (WidgetTester tester) async {
    final List<String> scanLog = <String>[];
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: r'D:\media')],
      ),
    );
    final AppState state = await makeState(store: store, scanLog: scanLog);

    await pumpPanel(tester, state);
    await tester.enterText(
      find.byKey(const ValueKey<String>('naming-tag-spec')),
      r'(?:1080p',
    );
    await apply(tester);

    expect(find.textContaining('不是合法的正则表达式'), findsOneWidget);
    expect(
      state.config.settings.namingRules.tagSpecPattern,
      NamingRules.defaultTagSpecPattern,
    );
    expect(store.saveCount, 0);
    // 只有启动那一次扫描。
    expect(scanLog, <String>['matchThenFirst']);
  });

  testWidgets('恢复默认把改过的判据与策略一并回到默认', (WidgetTester tester) async {
    final AppState state = await makeState(
      settings: const AppSettings(
        namingRules: NamingRules(
          episodeNumberPattern: r'^EP(\d+)$',
          titleSplit: TitleSplitPolicy.off,
        ),
      ),
    );
    await pumpPanel(tester, state);

    expect(textOf(tester, 'naming-episode-number'), r'^EP(\d+)$');
    // 下拉当前显示的是「不拆单集名称」。
    expect(
      find.descendant(
        of: find.byType(DropdownButton<TitleSplitPolicy>),
        matching: find.text(TitleSplitPolicy.off.label),
      ),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(TextButton, '恢复默认'));
    await tester.pumpAndSettle();

    expect(state.config.settings.namingRules, NamingRules.defaults);
    expect(
      textOf(tester, 'naming-episode-number'),
      NamingRules.defaultEpisodeNumberPattern,
    );
    // 下拉跟着回到默认策略 —— 它的值由 DropdownButtonFormField 自己存
    // (`initialValue` 变了才同步)，这条守着「恢复默认」没漏掉它。
    expect(
      find.descendant(
        of: find.byType(DropdownButton<TitleSplitPolicy>),
        matching: find.text(TitleSplitPolicy.matchThenFirst.label),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('不是合法的正则表达式'), findsNothing);
  });
}
