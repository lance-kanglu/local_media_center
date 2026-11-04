import 'package:flutter/material.dart';

import '../widgets/fade_page_transitions_builder.dart';

/// 深色影院风格主题：近黑底 + 琥珀金强调色，接近主流媒体中心 (Plex / Jellyfin) 的观感。
class AppTheme {
  const AppTheme._();

  /// 双端统一的主字体：HarmonyOS Sans SC，随应用打包 (见 pubspec 的 fonts)。
  ///
  /// 它是可变字体 (wght 40~900)，一个文件同时覆盖拉丁与简体汉字；Flutter 会把
  /// `fontWeight` 映射到 `wght` 轴，所以代码里照旧只写 `fontWeight` 即可。
  /// 文件必须原样分发，不能子集化或改轴 —— 许可见 `assets/fonts`。
  static const String fontFamily = 'HarmonyOS Sans SC';

  /// 汉字字形回退链：简体 (CN / SC) → 繁体 (TC / HK) → 日文 (JP) → 韩文 (KR)。
  ///
  /// Flutter 默认不指定汉字字体，交给引擎按系统字符回退去挑，Windows 上会挑中
  /// 日文字体 (本机实测是 MS Gothic)，于是「海」「画」这类中日字形有别的字都写成
  /// 日文字形。显式给出回退链后，汉字一律先取简体字库；简体字库里没有的字再依次
  /// 退到繁体、日文、韩文字库。字库名不在本机时会被跳过，因此可以把几个常见的都列上。
  ///
  /// 顺序不能乱：日文与韩文字库同样覆盖大量汉字，排在简体 / 繁体前面会把汉字抢成
  /// 日文或韩文字形。每段内部按「Windows 自带 → Noto 单区 (SC / TC / HK / JP / KR)
  /// → Noto CJK」排：自带字库最贴合系统观感，缺字时退到同区的 Noto，最后才退到
  /// pan-CJK 的那几款。
  static const List<String> fontFamilyFallback = <String>[
    // 简体 (CN / SC)
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Noto Sans SC',
    'Noto Sans CJK SC',
    // 繁体 (TC / HK)
    'Microsoft JhengHei UI',
    'Microsoft JhengHei',
    'Noto Sans TC',
    'Noto Sans HK',
    'Noto Sans CJK TC',
    'Noto Sans CJK HK',
    // 日文 (JP)
    'Yu Gothic UI',
    'Yu Gothic',
    'Noto Sans JP',
    'Noto Sans CJK JP',
    // 韩文 (KR)
    'Malgun Gothic',
    'Noto Sans KR',
    'Noto Sans CJK KR',
  ];

  /// 全项目只有这五档字号，写新界面时先看这张表，别再引入第六档：
  ///
  /// | 档位 | 用途 |
  /// | --- | --- |
  /// | **30** | 详情页作品标题 |
  /// | **17** | 页面标题、应用名、对话框标题 |
  /// | **15** | 区块标题 (小节标题、设置面板标题) |
  /// | **13** | 正文、控件标签、列表项主标题、提示与警告文案 |
  /// | **11.5** | 说明文字、辅助数据、角标、标签胶囊 |
  ///
  /// 收敛之前这里有 14 档：10.5 ~ 18 之间挤了 11 / 11.5 / 12 / 12.5 / 13 / 13.5
  /// 六档，0.5 像素的差别读不出层级，只是噪声。守这条规则的用例在
  /// `test/app_theme_test.dart`，它扫 `lib/` 下每一处字号声明，出现表外的值就红。
  ///
  /// 带统一字体与汉字回退链的样式基座，所有「整份替换」默认文本样式的地方都从它派生。
  ///
  /// 普通 [Text] 的 `style` 是**合并**到继承来的 [DefaultTextStyle] 上的，字体族与
  /// 汉字回退链由 `MaterialApp` 那层带下来，写个 `TextStyle(fontSize: 13)` 就够了。
  /// 但有两处是**整份替换**，光靠 `ThemeData.fontFamily` 覆盖不到，必须从这里取字体：
  ///
  /// - **组件主题** (`filledButtonTheme` / `outlinedButtonTheme` / `textButtonTheme` /
  ///   `tooltipTheme` / `snackBarTheme` 的 `textStyle`、`hintStyle`)；
  /// - **自己搭 [DefaultTextStyle] 的控件** —— 例如 [DropdownButton] 把它收到的
  ///   `style` (缺省是 `textTheme.titleMedium`) 整个塞进 `DefaultTextStyle`
  ///   (框架 `dropdown.dart` 的 `_textStyle => widget.style ?? textTheme.titleMedium`)，
  ///   展开后的菜单项用的还是同一份 (`_DropdownRoute` 的 `style` 参数)。
  ///
  /// 漏掉这一步的后果 (v1.24)：设置页「单集名称拆分」的下拉传了一个不带字体族的
  /// `style`，于是下拉里 (含展开后的菜单项) 的汉字掉回引擎自己挑的字体 —— 本机实测
  /// 会挑中日文字体，与旁边走回退链的输入框、标签不是一套字形。
  static TextStyle get fontBase =>
      TextStyle(fontFamily: fontFamily, fontFamilyFallback: fontFamilyFallback);

  /// 页面底色。
  static const Color background = Color(0xFF0A0C10);

  /// 卡片 / 面板底色。
  static const Color surface = Color(0xFF141821);

  /// 抬高一层的面板底色 (悬停、输入框)。
  static const Color surfaceHigh = Color(0xFF1C2230);

  /// 未选中开关轨道悬停时的底色 (`switchTrackOffHighlight` 取它)。
  ///
  /// 取值是 [surfaceHigh] 上再叠一层 8% 白，与图标按钮的悬停高亮 (Material
  /// 给 `colorScheme.onSurfaceVariant` 配的 8% overlay) 强度一致，观感统一。
  static const Color surfaceHover = Color(0xFF2E3441);

  /// 强调色，用于主要按钮、选中态、集数徽标。
  static const Color accent = Color(0xFFE5A00D);

  /// 次级强调色，用于「继续观看」等辅助标记。
  static const Color accentCool = Color(0xFF4EA8DE);

  /// 「成功 / 就绪」的绿：播放器验证通过、引导页里探测到了播放器。
  ///
  /// 标签胶囊里 `TagKind.group` (压制 / 字幕组) 也是这一支绿 —— 同一支色，
  /// 别再各处手写一遍十六进制 (扫源码守着，见 `app_theme_test`)。
  static const Color okColor = Color(0xFF6FCF97);

  /// 「出错」的红：扫描出错的图标、原因文字与首页警示条。
  ///
  /// 这套配色里红色只表「出错」，停用是灰 (见 [textSecondary])。
  static const Color errorColor = Color(0xFFE06C75);

  static const Color textPrimary = Color(0xFFF3F5F8);

  static const Color textSecondary = Color(0xFF9BA6B4);

  /// 海报标题在「没悬停 / 没聚焦」时的颜色：比 [textPrimary] 暗一档，
  /// 于是悬停时提亮的那一下看得出来，又不至于像停用色那样发灰。
  static const Color posterTitleMuted = Color(0xFFDDE3EB);

  /// 标签胶囊里 `TagKind.actor` / `TagKind.language` / `TagKind.spec` 三支色。
  ///
  /// 它们只在标签胶囊上出现，但必须与 `accent` / `accentCool` / `okColor` 一起
  /// 留在调色板里 —— 以前散在 `tag_chip.dart` 里手写十六进制，改主题时漏改一处
  /// 就是一排撞色的胶囊。
  static const Color tagActor = Color(0xFFE08BB0);
  static const Color tagLanguage = Color(0xFFB08BE8);
  static const Color tagSpec = Color(0xFFB9C2CF);

  static const Color divider = Color(0xFF232A36);

  /// 一行里带边框 / 带底色控件的统一高度 (输入框、按钮、排序下拉都用它)。
  ///
  /// 两边的「画出来多高」是两套算法，必须显式对齐：
  ///
  /// - **输入框**正好画到 36：`inputDecorationTheme` 的 `contentPadding` 上下各 12，
  ///   加一行 13 号字 (~20)，再减掉桌面端密度的 8 (`VisualDensity.compact` 的
  ///   `baseSizeAdjustment.dy`)。`InputDecorator` 的 `containerHeight` 只按内容高度
  ///   算，外层给多高它都不填 —— 所以这个数得从内容侧凑出来；
  /// - **Material 按钮**只画到 32：`minimumSize` 的 40 同样被那 8 像素压掉，而
  ///   `padding` 又是从 40 里扣的 (`button_style_button.dart` 里 `padding + dy`)，
  ///   于是并排时比输入框矮 4 像素，带边框的按钮看着像缩在里面。
  ///
  /// 两者要等高，就把按钮放进固定高度的槽里 (`ControlSlot`：紧约束会连
  /// `ConstrainedBox` 与 `Material` 一起撑满)，新增控件行时照做 —— **旁边有没有
  /// 输入框都一样**：按钮的自然高度 (一行文字 + 上下各 8) 本身也够不到 36。
  /// 别改用「加大输入框的 `contentPadding`」来凑：那一份内边距会从插槽高度里扣掉，
  /// 字数一多就会被裁。
  static const double controlHeight = 36;

  /// 输入框文字的行高固定为 20：配合 inputDecorationTheme 的上下各 8 内边距，
  /// 输入框正好是 [controlHeight] (36)，不会随字体自带的行高忽高忽低。
  static const TextStyle inputTextStyle = TextStyle(
    fontSize: 13,
    height: 20 / 13,
  );

  /// 海报圆角。
  static const double posterRadius = 10;

  /// 海报在界面上的逻辑尺寸 (2:3)。
  ///
  /// 详情页主视觉就按这个尺寸画，海报墙的格子 (168 ~ 226 逻辑像素宽) 不会超过它，
  /// 所以「一张封面按多少物理像素解码」可以由它一个人决定，见 [coverCacheWidth]。
  static const double posterWidth = 232;
  static const double posterHeight = 348;

  /// 海报四边各切掉多少逻辑像素，用来干掉封面源图自带的那圈细亮边。
  ///
  /// 扫描 / 抓来的封面常在最外一行压着一条比邻近像素亮两三倍的线 (本机实测
  /// 「全修。」那张 1080 × 1527 的封面，第 0 行均值 (93, 63, 66)、第 1 行
  /// (41, 10, 14))；而 `BoxFit.cover` 只在源图比 2:3 更「窄高」时才裁上下，
  /// 这张更宽，那两行就被原样画在海报的上下边缘，看着像镶了一圈描边。
  /// 裁 1 个逻辑像素 ≈ 源图 2 ~ 5 行，足够切掉它，而整张图只放大千分之几。
  /// 实现见 `EdgeCrop`。
  static const double posterEdgeCrop = 1;

  /// 封面解码宽度 (物理像素)。
  ///
  /// **海报墙与详情页必须用同一个值**：两处画出来的海报几乎一样大，如果各按各的
  /// 宽度去解码，同一张封面会在缓存里存成两份，`Hero` 飞行途中就得为另一个宽度
  /// 重新读盘 + 解码 —— 起飞那一刻海报还是空的，等解码完才补上 (看起来就是「顿一下」)。
  /// 统一成 [posterWidth] × DPR 之后，墙上那张已经解码好的图，进详情页与飞行途中
  /// 都能直接命中。
  ///
  /// 宽度里算上了 [posterEdgeCrop]：`EdgeCrop` 会把封面放大这么多再裁，解码宽度
  /// 不带上的话，放大的那部分就是拉伸出来的 (虽然只有千分之几)。
  static int coverCacheWidth(BuildContext context) =>
      ((posterWidth + posterEdgeCrop * 2) *
              MediaQuery.devicePixelRatioOf(context))
          .round();

  /// 详情页「封面条」里一张缩略图的宽度 (逻辑像素)，高度按 2:3 算。
  ///
  /// 一个入口目录的封面可能有十来张 (真实媒体库是一张封面对一集)，所以条子整体要窄，
  /// 一屏能横着排下七八张。
  static const double coverThumbWidth = 48;

  /// 缩略图的解码宽度 (物理像素)。
  ///
  /// **故意不与 [coverCacheWidth] 共用**：那一份是给海报墙上那张 232 逻辑像素宽的
  /// 大图用的 (DPR 2 时一张 1.3 MB)，封面条里十来张 48 逻辑像素的小图若都按它解码，
  /// 光解码缓存就要十几 MB，而其中九张永远只当缩略图看。代价是当前这一张在缓存里
  /// 会存两份 (大图 + 小图)，用这点重复换十张缩略图的内存是划算的。
  static int coverThumbCacheWidth(BuildContext context) =>
      ((coverThumbWidth + posterEdgeCrop * 2) *
              MediaQuery.devicePixelRatioOf(context))
          .round();

  /// 「继续观看」里那张 38 × 58 逻辑像素小封面的解码宽度 (物理像素)。
  ///
  /// 刻意是常数而不是随 DPR 缩放：横向封面 (光盘包装那类) 在这个小框里是按高度
  /// 撑满再裁右边，需要的解码宽度比 38 逻辑像素宽得多 (58 × 1.45 ≈ 84)，按
  /// 宽度 × DPR 算出来的值反而不够；而它总共只有最近播放条上的几张，多解一点
  /// 换清晰度的内存代价可以忽略。与 [coverThumbCacheWidth] 是两个尺寸的两笔账，
  /// 别顺手合并。
  static const int recentThumbCacheWidth = 120;

  /// 「明显横向」的封面宽高比门槛 (宽 / 高)，见 [coverAlignment]。
  ///
  /// 本机真实媒体库实测 (45 张封面)：竖版海报全在 0.60 ~ 0.75，光盘包装那类横向
  /// 封面在 1.42 ~ 1.49，**0.75 ~ 1.42 之间一张都没有** —— 门槛取 1.2 两边都留足
  /// 余量，不会被渐变式的尺寸差异顶到。
  static const double landscapeCoverRatio = 1.2;

  /// 封面在 2:3 海报框里的裁切位置。
  ///
  /// 竖版封面本来就接近 2:3，居中裁最多切掉一点边；明显横向的 (光盘包装、宽幅剧照)
  /// 按 2:3 裁要切掉一半以上的宽度，居中往往正好切在画面接缝 / 书脊上 —— 这类改成
  /// 右对齐，露出画面右侧 (横幅图的主体通常在这一侧)。
  ///
  /// [aspectRatio] 来自扫描时读出的封面尺寸 (见 `ImageHeader`)，读不出时按居中处理。
  static Alignment coverAlignment(double? aspectRatio) {
    if (aspectRatio == null || aspectRatio < landscapeCoverRatio) {
      return Alignment.center;
    }
    return Alignment.centerRight;
  }

  /// 开关 (Switch) 滑块的颜色 —— 只跟着开关状态走，不跟着悬停 / 聚焦 / 按下变。
  ///
  /// Material 3 的默认值在这套配色下有两处会把「圆」吃掉：
  ///
  /// - **选中时**悬停 / 聚焦 / 按下会把滑块换成 `primaryContainer`，而色板里没指定容器色，
  ///   `ColorScheme.primaryContainer` 的取值是 `_primaryContainer ?? primary`，于是它与
  ///   琥珀金轨道同色，滑块整个看不见 (实测 primaryContainer == primary == #E5A00D)；
  /// - **未选中时**滑块取 `outline` (#232A36)，与轨道 `surfaceContainerHighest` (#1C2230)
  ///   也几乎同色。
  ///
  /// 因此这里把滑块钉死成「选中深色 / 未选中浅灰」，状态改由轨道提亮 + 描边表达。
  static const Color switchThumbOn = Color(0xFF1A1206);

  static const Color switchThumbOff = textSecondary;

  /// 开关轨道的底色：未选中 / 悬停高亮 / 选中 (琥珀金) / 选中且悬停 / 选中且聚焦。
  static const Color switchTrackOff = surfaceHigh;

  static const Color switchTrackOffHighlight = surfaceHover;

  /// 悬停时往底色上叠 `onPrimary` 的比例 —— 与 Material 3 填充按钮的悬停态同值。
  static const double hoverOverlay = 0.08;

  /// 选中且悬停 / 按下时的轨道 —— 比常态的琥珀金**深**一档。
  ///
  /// 深度取的是 Material 给填充按钮的悬停叠加强度 (底色上叠 8% 的 `onPrimary`)：
  /// 本主题里 `onPrimary` 就是 [switchThumbOn] 那个深色，所以这一档与「黄色按钮
  /// 悬停变深」是同一个颜色变化。同一种强调色在两处必须用同一个反馈方向，否则
  /// 一个变深、一个变浅，看着像两套语言。
  static Color get switchTrackOnHighlight =>
      Color.lerp(accent, switchThumbOn, hoverOverlay)!;

  /// 选中且聚焦时的轨道，再深一档 (与悬停区分开)。
  static Color get switchTrackOnFocus =>
      Color.lerp(accent, switchThumbOn, hoverOverlay * 2)!;

  /// 海报投影。
  static List<BoxShadow> posterShadow({
    double opacity = 0.45,
    double blur = 18,
  }) {
    return <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: opacity),
        blurRadius: blur,
        offset: const Offset(0, 8),
      ),
    ];
  }

  static ThemeData dark() {
    const ColorScheme scheme = ColorScheme.dark(
      primary: accent,
      onPrimary: Color(0xFF1A1206),
      secondary: accentCool,
      onSecondary: Color(0xFF06121A),
      surface: surface,
      onSurface: textPrimary,
      surfaceContainerHighest: surfaceHigh,
      outline: divider,
    );

    final ThemeData base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      splashFactory: InkSparkle.splashFactory,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );

    return base.copyWith(
      // 页面转场见 FadePageTransitionsBuilder 的说明：Material 默认的 zoom
      // 转场会把整条路由同步光栅化成快照，是「海报墙 ⇄ 详情页」转场卡顿的根源。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: FadePageTransitionsBuilder(),
          TargetPlatform.iOS: FadePageTransitionsBuilder(),
          TargetPlatform.linux: FadePageTransitionsBuilder(),
          TargetPlatform.macOS: FadePageTransitionsBuilder(),
          TargetPlatform.windows: FadePageTransitionsBuilder(),
          TargetPlatform.fuchsia: FadePageTransitionsBuilder(),
        },
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      dividerTheme: const DividerThemeData(
        color: divider,
        thickness: 1,
        space: 1,
      ),
      iconTheme: const IconThemeData(color: textSecondary, size: 20),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: surfaceHigh,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: divider),
        ),
        textStyle: fontBase.copyWith(color: textPrimary, fontSize: 11.5),
        waitDuration: const Duration(milliseconds: 500),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: const WidgetStatePropertyAll<bool>(false),
        thickness: const WidgetStatePropertyAll<double>(8),
        radius: const Radius.circular(4),
        thumbColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) => states.contains(WidgetState.hovered)
              ? Colors.white.withValues(alpha: 0.32)
              : Colors.white.withValues(alpha: 0.16),
        ),
      ),
      // 实心填充按钮的色块每边内缩 1 像素 (形状见文件末尾的 _InsetRoundedRectangleBorder)：
      // 描边按钮的 1 像素线画在外框内侧最外一圈，实心色块若铺满外框，并排看就比它
      // 「胖」一圈。加一条透明描边没用 (实测加前加后逐像素相同)，得让填充路径本身内收。
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: const Color(0xFF1A1206),
          // 纵向内边距必须留得下 13 号文字：按钮常被 ControlSlot 钉在 36 高，
          // 16 的上下内边距只剩 4 像素，文字会被裁成一条 (Android 上尤其明显)。
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          shape: const _InsetRoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
          textStyle: fontBase.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: const BorderSide(color: divider),
          // 同上：ControlSlot 里只留得下「一行文字 + 上下各 8」。
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: fontBase.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: textSecondary,
          textStyle: fontBase.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHigh,
        isDense: true,
        // HarmonyOS Sans 在 13 号下的行高约 20；纵向内边距留 8 正好凑到 36，
        // 12 会把输入框撑到 44，旁边的按钮 (ControlSlot 36) 就矮一截。
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        // 测试字体行高只有 13，光靠 contentPadding 会得到 29；钉住下限保证
        // 输入框在任何字体下都是 AppTheme.controlHeight。
        constraints: const BoxConstraints(minHeight: controlHeight),
        hintStyle: fontBase.copyWith(color: textSecondary, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: accent, width: 1.4),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: divider),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceHigh,
        contentTextStyle: fontBase.copyWith(color: textPrimary, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: surfaceHigh,
      ),
      // 开关：滑块颜色固定，悬停 / 聚焦 / 按下的反馈改由轨道压深与描边表达
      // (M3 默认会在这些状态下把选中滑块换成与轨道同色的 primaryContainer)。
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>((
          Set<WidgetState> states,
        ) {
          final Color base = states.contains(WidgetState.selected)
              ? switchThumbOn
              : switchThumbOff;
          return states.contains(WidgetState.disabled)
              ? base.withValues(alpha: 0.4)
              : base;
        }),
        trackColor: WidgetStateProperty.resolveWith<Color?>((
          Set<WidgetState> states,
        ) {
          final bool selected = states.contains(WidgetState.selected);
          if (states.contains(WidgetState.disabled)) {
            return selected ? accent.withValues(alpha: 0.35) : switchTrackOff;
          }
          final bool highlighted =
              states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused) ||
              states.contains(WidgetState.pressed);
          if (selected) {
            if (states.contains(WidgetState.focused)) {
              return switchTrackOnFocus;
            }
            return highlighted ? switchTrackOnHighlight : accent;
          }
          return highlighted ? switchTrackOffHighlight : switchTrackOff;
        }),
        // 聚焦与悬停：焦点一律用一圈描边标出 (与卡片焦点环同一套语言)，
        // 悬停则用底色提亮 / 淡描边。选中时轨道本身是琥珀金，琥珀金描边看不出来，
        // 改用与滑块同色的深色环。
        trackOutlineColor: WidgetStateProperty.resolveWith<Color?>((
          Set<WidgetState> states,
        ) {
          final bool selected = states.contains(WidgetState.selected);
          if (states.contains(WidgetState.focused)) {
            return selected ? switchThumbOn.withValues(alpha: 0.75) : accent;
          }
          if (selected) {
            return Colors.transparent;
          }
          if (states.contains(WidgetState.disabled)) {
            return divider;
          }
          return states.contains(WidgetState.hovered)
              ? accent.withValues(alpha: 0.5)
              : divider;
        }),
      ),
    );
  }
}

/// 实心填充按钮专用的圆角矩形：外框与 [RoundedRectangleBorder] 完全一致，但**填充区
/// 每边内缩 [inset] 个逻辑像素**。
///
/// **为什么需要它** (v1.30)：实心色块与 1 像素描边按钮并排时，色块看着总比描边按钮
/// 「胖」一圈。实测两者的**外框完全等高同宽** (画出来的像素行数逐行一致)，差的是可见
/// 边界 —— 描边按钮的线由 [RoundedRectangleBorder.paint] 用 `drawDRRect` 画在外框内侧
/// 最外一圈 (`inner = borderRect.deflate(side.strokeInset)`，1 像素描边就是最外那一圈)，
/// 而 `Material` 的底色由 `PhysicalShape` 按 `shape.getOuterPath()` 裁剪：
/// [RoundedRectangleBorder.getOuterPath] 与 `side` 无关，色块铺满整个外框。
///
/// **所以「给实心按钮加一条全透明的 1 像素描边」是无效的**：实测加前加后逐像素相同
/// (色块由上面的路径裁剪，不因 `side` 收缩；透明描边本身也画不出像素)。有效做法是让
/// 填充路径自己内缩，也就是这里覆写的 [getOuterPath] —— 色块每边收 1 像素后与描边按钮
/// 的**内部区域**齐平，而布局尺寸一点没变 (继承来的 [dimensions] 仍是零)，两个按钮
/// 照旧等高。悬停 / 按下的高亮也跟着走同一条路径 (`InkWell.customBorder`)。
///
/// 继承 [OutlinedBorder] 而不是 [RoundedRectangleBorder] 是有意的：后者会被
/// `RoundedRectangleBorder.lerpFrom` 当成同类插值成一个**普通**圆角矩形，而 `Material`
/// 每帧重建都要拿形状走一遍 `ShapeBorder.lerp` (收尾帧是 t = 1)，内缩会在那一刻丢掉。
/// 这里不参与插值，`ShapeBorder.lerp` 退回 `t < 0.5 ? a : b`，收尾帧拿到的仍是内缩后的
/// 形状。
class _InsetRoundedRectangleBorder extends OutlinedBorder {
  const _InsetRoundedRectangleBorder({
    super.side,
    this.borderRadius = BorderRadius.zero,
    this.inset = 1,
  });

  /// 圆角半径，与描边按钮用同一份 (8)。
  final BorderRadiusGeometry borderRadius;

  /// 填充区每边内缩的逻辑像素数，取描边的 1 像素。
  final double inset;

  /// 内缩之后的圆角矩形：底色裁剪、焦点 / 悬停高亮与描边都按它画。
  RRect _innerRRect(Rect rect, TextDirection? textDirection) =>
      borderRadius.resolve(textDirection).toRRect(rect.deflate(inset));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_innerRRect(rect, textDirection));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()
        ..addRRect(_innerRRect(rect, textDirection).deflate(side.strokeInset));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (rect.isEmpty || side.style == BorderStyle.none) {
      return;
    }
    final RRect borderRect = _innerRRect(rect, textDirection);
    if (side.width == 0.0) {
      canvas.drawRRect(borderRect, side.toPaint());
    } else {
      canvas.drawDRRect(
        borderRect.inflate(side.strokeOutset),
        borderRect.deflate(side.strokeInset),
        Paint()..color = side.color,
      );
    }
  }

  @override
  OutlinedBorder copyWith({BorderSide? side}) => _InsetRoundedRectangleBorder(
    side: side ?? this.side,
    borderRadius: borderRadius,
    inset: inset,
  );

  @override
  ShapeBorder scale(double t) => _InsetRoundedRectangleBorder(
    side: side.scale(t),
    borderRadius: borderRadius * t,
    inset: inset,
  );

  @override
  bool operator ==(Object other) =>
      other is _InsetRoundedRectangleBorder &&
      other.side == side &&
      other.borderRadius == borderRadius &&
      other.inset == inset;

  @override
  int get hashCode => Object.hash(side, borderRadius, inset);

  @override
  String toString() =>
      '_InsetRoundedRectangleBorder($side, $borderRadius, inset: $inset)';
}
