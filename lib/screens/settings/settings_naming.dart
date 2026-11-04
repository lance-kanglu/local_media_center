import 'package:flutter/material.dart';

import '../../models/naming_rules.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/control_dropdown.dart';
import '../../widgets/control_slot.dart';
import '../../widgets/control_text_field.dart';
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

  TitleSplitPolicy _titleSplit = TitleSplitPolicy.matchThenFirst;
  String? _error;

  /// 上次把哪一份判据填进了输入框。
  ///
  /// 用来识别「外部把判据换掉了」：`namingRules` 属于同步类别，另一台设备的改动
  /// 会经后台同步整份写进来。表单若只在首帧填一次，用户随后点「应用」就把旧文本
  /// 写回去，顶掉刚同步来的规则，还顺手触发一次重扫 + 上传 —— 双源互相覆盖。
  /// 现在每次 build 比对一次，外部变了就重新填 (用户没提交的草稿让位给云端，
  /// 否则下一次应用仍是错的)。
  NamingRules? _filled;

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

  /// 外部把判据换了：等这一帧结束再写进输入框。
  ///
  /// 不能就在 build 里改 —— 这时的 controller 已经有监听者 (EditableText)，
  /// 改 `.text` 会让它在 build 阶段 markNeedsBuild，直接触发断言。推到帧后做，
  /// 顺带用 [_filled] 挡住同一帧里的多次调度。
  void _refillAfterFrame(NamingRules rules) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || rules == _filled) {
        return;
      }
      setState(() {
        _fill(rules);
        _filled = rules;
      });
    });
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
    final NamingRules external = state.config.settings.namingRules;
    if (_filled == null) {
      // 首帧直接把判据灌进输入框：此刻 controller 上还没有监听者
      // (TextField 是这次 build 之后才建的)，改 .text 不会触发 markNeedsBuild。
      _fill(external);
      _filled = external;
    } else if (external != _filled) {
      _refillAfterFrame(external);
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
                child: ControlDropdown<TitleSplitPolicy>(
                  value: _titleSplit,
                  items: TitleSplitPolicy.values,
                  labelOf: (TitleSplitPolicy policy) => policy.label,
                  onChanged: (TitleSplitPolicy value) =>
                      setState(() => _titleSplit = value),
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
                // 形状不在这里覆盖：全应用的实心按钮都走主题的
                // `_InsetRoundedRectangleBorder` (色块每边内缩 1 像素)，这一颗
                // 曾经单独换成普通圆角矩形，于是与旁边的实心按钮差一圈 1 像素 ——
                // 而当初的理由「和描边按钮外框一样高」并不成立：内缩不动布局尺寸。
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
          child: ControlTextField(
            fieldKey: key,
            controller: controller,
            maxLines: maxLines,
            decoration: InputDecoration(hintText: hint),
          ),
        ),
      ],
    );
  }
}
