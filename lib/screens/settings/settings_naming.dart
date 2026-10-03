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
/// 改完点「应用并重新扫描」才会生效 —— 判据只影响扫描时的解析结果。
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '目录名与文件名认哪些形态，全靠下面这张判据表；写法是正则表达式 '
            '(不区分大小写，捕获组 1 是编号 / 年份)。认错了新形态时改这里就行，'
            '不用等新版本 —— 改完点「应用并重新扫描」。',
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
                child: DropdownButton<TitleSplitPolicy>(
                  value: _titleSplit,
                  isExpanded: true,
                  style: const TextStyle(
                    fontSize: 13,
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
            ],
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            WarningText(text: _error!),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              ControlSlot(
                width: 150,
                child: FilledButton(
                  onPressed: () => _apply(state),
                  child: const Text(
                    '应用并重新扫描',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ControlSlot(
                width: 88,
                child: OutlinedButton(
                  onPressed: () => _restoreDefaults(state),
                  child: const Text(
                    '恢复默认',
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
