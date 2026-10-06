import 'package:flutter/material.dart';

import '../../models/naming_rules.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/control_slot.dart';
import 'settings_panel.dart';

/// 设置页的「命名规则」面板：目录名与文件名认哪些形态，全靠这张判据表。
///
/// 表里的每条都是正则表达式 (不区分大小写)；捕获组的约定写在各输入框的提示里。
/// 改完点右下角的「应用」才会生效，应用后会用新判据重新扫描；「恢复默认」在面板
/// 标题行右侧，点了立即回到出厂判据并重扫。
class NamingRulesSection extends StatefulWidget {
  const NamingRulesSection({super.key});

  @override
  State<NamingRulesSection> createState() => _NamingRulesSectionState();
}

class _NamingRulesSectionState extends State<NamingRulesSection> {
  final TextEditingController _premiere = TextEditingController();
  final TextEditingController _episodeNumber = TextEditingController();
  final TextEditingController _fallbacks = TextEditingController();
  final TextEditingController _episodeNoise = TextEditingController();
  final TextEditingController _tagSpec = TextEditingController();
  final TextEditingController _tagLanguage = TextEditingController();

  bool _initialized = false;
  TitleSplitPolicy _titleSplit = TitleSplitPolicy.matchThenFirst;
  String? _error;

  @override
  void dispose() {
    _premiere.dispose();
    _episodeNumber.dispose();
    _fallbacks.dispose();
    _episodeNoise.dispose();
    _tagSpec.dispose();
    _tagLanguage.dispose();
    super.dispose();
  }

  void _fill(NamingRules rules) {
    _premiere.text = rules.premierePattern;
    _episodeNumber.text = rules.episodeNumberPattern;
    _fallbacks.text = rules.episodeFallbackPatterns.join('\n');
    _episodeNoise.text = rules.episodeNoisePattern;
    _tagSpec.text = rules.tagSpecPattern;
    _tagLanguage.text = rules.tagLanguagePattern;
    _titleSplit = rules.titleSplit;
  }

  NamingRules _draft() {
    final List<String> fallbacks = <String>[
      for (final String line in _fallbacks.text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    return NamingRules(
      premierePattern: _premiere.text.trim(),
      episodeNumberPattern: _episodeNumber.text.trim(),
      episodeFallbackPatterns: fallbacks,
      episodeNoisePattern: _episodeNoise.text.trim(),
      tagSpecPattern: _tagSpec.text.trim(),
      tagLanguagePattern: _tagLanguage.text.trim(),
      titleSplit: _titleSplit,
    );
  }

  /// 校验草稿里每一条判据；返回写坏了的判据名，全合法时返回空。
  List<String> _invalidOf(NamingRules draft) {
    final List<String> bad = <String>[];
    void check(String name, String pattern) {
      try {
        RegExp(pattern, caseSensitive: false);
      } on FormatException {
        bad.add(name);
      }
    }

    check('前导日期方括号', draft.premierePattern);
    check('方括号集数', draft.episodeNumberPattern);
    for (int i = 0; i < draft.episodeFallbackPatterns.length; i++) {
      check('无括号集数写法第 ${i + 1} 条', draft.episodeFallbackPatterns[i]);
    }
    check('方括号噪音', draft.episodeNoisePattern);
    check('标签规格', draft.tagSpecPattern);
    check('标签语言', draft.tagLanguagePattern);
    return bad;
  }

  Future<void> _apply(AppState state) async {
    final NamingRules draft = _draft();
    final List<String> bad = _invalidOf(draft);
    if (bad.isNotEmpty) {
      setState(() => _error = '这些判据不是合法的正则表达式：${bad.join('、')}');
      return;
    }
    setState(() => _error = null);
    await state.library.updateNamingRules(draft);
  }

  Future<void> _restoreDefaults(AppState state) async {
    setState(() {
      _error = null;
      _fill(NamingRules.defaults);
    });
    await state.library.updateNamingRules(NamingRules.defaults);
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    if (!_initialized) {
      _fill(state.config.settings.namingRules);
      _initialized = true;
    }

    return SettingsPanel(
      title: '命名规则',
      icon: Icons.tune_rounded,
      // 「恢复默认」进标题行右侧，与播放器面板的「验证」同一样式。
      trailing: TextButton.icon(
        onPressed: () => _restoreDefaults(state),
        icon: const Icon(Icons.settings_backup_restore_rounded, size: 15),
        label: const Text('恢复默认'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '目录名与文件名认哪些形态，全靠下面这张判据表；写法是正则表达式 '
            '(不区分大小写，捕获组 1 是编号 / 年份)。认错了新形态时改这里就行，'
            '不用等新版本 —— 改完点「应用」，会用新判据重新扫描。',
            style: TextStyle(
              fontSize: 13,
              height: 1.7,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          _patternRow(
            key: const ValueKey<String>('naming-premiere'),
            label: '前导日期方括号',
            hint: r'例如 ^(\d{4})(?:[.\-/](\d{1,2}))?$，命中 [1995.10] 这类前缀',
            controller: _premiere,
          ),
          const SizedBox(height: 10),
          _patternRow(
            key: const ValueKey<String>('naming-episode-number'),
            label: '方括号集数',
            hint: r'例如 ^(\d{1,4})(?:\.(\d))?$，命中 [01] 这类方括号',
            controller: _episodeNumber,
          ),
          const SizedBox(height: 10),
          _patternRow(
            key: const ValueKey<String>('naming-episode-fallbacks'),
            label: '无括号集数写法',
            hint: '每行一条，按行序尝试，第一条命中的生效；例如 第\\s*(\\d{1,4})\\s*[话話集]',
            controller: _fallbacks,
            maxLines: 3,
          ),
          const SizedBox(height: 10),
          _patternRow(
            key: const ValueKey<String>('naming-episode-noise'),
            label: '方括号噪音',
            hint: '命中就排掉，既不算集数也不算标记 (规格、版本号之类)',
            controller: _episodeNoise,
          ),
          const SizedBox(height: 10),
          _patternRow(
            key: const ValueKey<String>('naming-tag-spec'),
            label: '标签规格',
            hint: '目录名方括号标签命中它就归入「规格」',
            controller: _tagSpec,
          ),
          const SizedBox(height: 10),
          _patternRow(
            key: const ValueKey<String>('naming-tag-language'),
            label: '标签语言',
            hint: '标签整体是一段语言代号 (zh-Hans、GB、ja 之类) 时归入「语言」',
            controller: _tagLanguage,
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              const SizedBox(
                width: 108,
                child: Text(
                  '单集名称拆分',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                // 用 `DropdownButtonFormField` 而不是裸 `DropdownButton`：它把按钮包进
                // `InputDecorator` (内部就是 `DropdownButtonHideUnderline` + 带
                // `inputDecoration` 的 DropdownButton)，于是这个下拉直接吃主题里的
                // `inputDecorationTheme` —— surfaceHigh 底、divider 描边、8 圆角、
                // 上下各 12 的内边距，画出来与上面六行的输入框同为 AppTheme.controlHeight
                // (36)，焦点态也一样是琥珀金描边。裸 DropdownButton 会长到 48
                // (DropdownMenuItem 自带 48 的最小高度) 并在底下画一条 1 像素的
                // #BDBDBD 浅灰下划线，在这套深色界面里与谁都不像。
                //
                // 外面这层 `ButtonTheme(alignedDropdown: true)` 管的是**展开后的菜单**：
                // 框架默认按 `_kUnalignedMenuMargin` (start 16 / end 24) 把菜单撑得比控件
                // 宽 40 像素、还往左探出去 16 —— 与「下拉就是这一行的输入框」对不上。
                // 打开这个开关后菜单宽度取按钮自己的宽度、左右边界与控件对齐；它只影响
                // 菜单边距与「没有 inputDecoration 的按钮」的内边距，本控件走的是
                // inputDecoration 那条路，内边距不受影响。
                child: ButtonTheme(
                  alignedDropdown: true,
                  child: DropdownButtonFormField<TitleSplitPolicy>(
                    initialValue: _titleSplit,
                    isExpanded: true,
                    // 关掉 isDense 并把 itemHeight 设为 null，按钮高度才只由这行 13 号字
                    // 决定 (~20)：isDense 的按钮有 24 的硬下限 (框架 `_kDenseButtonHeight`)，
                    // 落进 InputDecorator 就是 24 + 24 - 8 = 40，比旁边的输入框高 4 像素。
                    // 菜单项不受影响，仍按 kMinInteractiveDimension (48) 排。
                    isDense: false,
                    itemHeight: null,
                    // 关掉 isDense 后按钮内容由 selectedItemBuilder 决定 —— 缺省那条路
                    // 用的是 DropdownMenuItem，而它自带 48 的最小高度 (框架
                    // `_DropdownMenuItemContainer` 的 minHeight)。
                    selectedItemBuilder: (BuildContext context) => <Widget>[
                      for (final TitleSplitPolicy policy
                          in TitleSplitPolicy.values)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            policy.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    iconSize: 18,
                    iconEnabledColor: AppTheme.textSecondary,
                    // 这份 style 必须带上 AppTheme.fontBase：`DropdownButton` 会把它
                    // **整份**塞进自己的 `DefaultTextStyle` (框架 dropdown.dart 的
                    // `_textStyle => widget.style ?? textTheme.titleMedium`)，展开后的
                    // 菜单项用的也是它 —— 不像普通 Text 那样与继承来的样式合并。只写
                    // fontSize / color 的话，字体族与汉字回退链就丢了，下拉里 (含菜单项)
                    // 的汉字会掉回引擎自己挑的字体，与旁边几行不是一套字形。
                    //
                    // `height: 1.5` 也是同一回事：输入框里的文字走的是 bodyLarge，行高
                    // 1.5，这里不带上的话这行字只有 13 高，整个控件比输入框矮 7 像素。
                    style: AppTheme.fontBase.copyWith(
                      fontSize: 13,
                      height: 1.5,
                      color: AppTheme.textPrimary,
                    ),
                    dropdownColor: AppTheme.surfaceHigh,
                    items: <DropdownMenuItem<TitleSplitPolicy>>[
                      for (final TitleSplitPolicy policy
                          in TitleSplitPolicy.values)
                        DropdownMenuItem<TitleSplitPolicy>(
                          value: policy,
                          child: Text(
                            policy.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (TitleSplitPolicy? value) {
                      if (value == null) {
                        return;
                      }
                      setState(() => _titleSplit = value);
                    },
                  ),
                ),
              ),
            ],
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            WarningText(text: _error!),
          ],
          const SizedBox(height: 14),
          // 主按钮靠右下收尾。套 ControlSlot 与旁边有没有输入框无关：设置页里几个
          // 「应用」按钮 (播放器面板的两处) 都套了槽，这个不套就比它们矮 —— Material
          // 按钮的自然高度是「一行文字 + 上下各 8 的桌面端内边距」 (真实字体下约 34、
          // 测试字体下 32)，而槽把它钉在 AppTheme.controlHeight (36)。
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ControlSlot(
                child: FilledButton(
                  onPressed: () => _apply(state),
                  child: const Text(
                    '应用',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _patternRow({
    required Key key,
    required String label,
    required String hint,
    required TextEditingController controller,
    int maxLines = 1,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(
          width: 108,
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            key: key,
            controller: controller,
            maxLines: maxLines,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(hintText: hint),
          ),
        ),
      ],
    );
  }
}
