import 'package:flutter/foundation.dart';

/// 单集名称怎么从文件名里拆出来，见 [NamingRules.titleSplit]。
enum TitleSplitPolicy {
  /// 去掉方括号后按作品名匹配，对不上时把第一段当作品名 (历来行为)。
  matchThenFirst,

  /// 只认与作品名同名的那一段；对不上时不猜，宁缺毋滥。
  matchOnly,

  /// 不拆单集名称，按钮主行退回「第 N 集」。
  off;

  /// 设置页里的选项名。
  String get label => switch (this) {
    TitleSplitPolicy.matchThenFirst => '按作品名匹配，对不上时第一段当作品名',
    TitleSplitPolicy.matchOnly => '只按作品名匹配，对不上时不猜',
    TitleSplitPolicy.off => '不拆单集名称',
  };
}

/// 目录名与文件名的判据表：解析引擎认哪些形态，全在这里。
///
/// 解析器只做「按表逐条比对」，认一种新形态是往表里加一条数据 (config.json 的
/// `namingRules`，或改这里的默认值)，而不是在代码里再开一个分支 —— 分支堆出来的
/// 特例表迟早会分叉 (此前目录名与文件名各有一套 `_specRe`，已经漂移)。
/// 默认值就是历来内置的那套规则，不配置时解析结果与从前逐字节一致。
@immutable
class NamingRules {
  const NamingRules({
    this.premierePattern = defaultPremierePattern,
    this.episodeNumberPattern = defaultEpisodeNumberPattern,
    this.episodeFallbackPatterns = defaultEpisodeFallbackPatterns,
    this.episodeNoisePattern = defaultEpisodeNoisePattern,
    this.tagSpecPattern = defaultTagSpecPattern,
    this.tagLanguagePattern = defaultTagLanguagePattern,
    this.titleSplit = TitleSplitPolicy.matchThenFirst,
  });

  /// 前导方括号里的首播日期：捕获组 1 是年、2 是月，形如 `[1995.10]`。
  /// 目录名与文件名共用同一条判据 (此前两处各写一份，是一处分叉)。
  final String premierePattern;

  /// 方括号里的集数：整段就是编号，形如 `[01]`、`[11.5]`。
  final String episodeNumberPattern;

  /// 没有方括号集数时的兜底写法，按序尝试，**第一条命中的生效**；
  /// 每条的捕获组 1 是集数编号。历来顺序是「第 N 话」→「 - N」→ 结尾裸数字。
  final List<String> episodeFallbackPatterns;

  /// 文件名方括号里的噪音 (规格、版本号之类)：不算集数也不算标记，直接排掉。
  final String episodeNoisePattern;

  /// 目录名方括号标签里的规格判据，命中归 [TagKind.spec]。
  final String tagSpecPattern;

  /// 目录名方括号标签里的一段语言代号 (`&` / `,` / `+` / `/` 拆开后逐段比对)。
  final String tagLanguagePattern;

  /// 单集名称的拆分策略。
  final TitleSplitPolicy titleSplit;

  static const String defaultPremierePattern =
      r'^(\d{4})(?:[.\-/](\d{1,2}))?(?:[.\-/](\d{1,2}))?$';

  static const String defaultEpisodeNumberPattern = r'^(\d{1,4})(?:\.(\d))?$';

  static const List<String> defaultEpisodeFallbackPatterns = <String>[
    r'第\s*(\d{1,4})\s*[话話集]',
    r'[-–—]\s*(\d{1,4})(?:\s|$)',
    r'(?:^|[\s_.])(\d{1,4})$',
  ];

  /// 文件名方括号里的噪音 (规格、版本号之类)，不算集数也不算标记、直接排掉。
  ///
  /// **已知问题，只报备不动默认值**：里头的短词 (`bd` / `sc` / `tc` / `gb` /
  /// `v2` / `v3` 之类) 没写边界，而解析器拿它做**子串匹配** (`hasMatch`)，于是
  /// 一个正常标记只要含这几个字母就会被当噪音吞掉 —— 例如 `[Scans]` 命中 `sc`、
  /// `[Escape]` 同样命中 `sc`。默认值的语义**不许动**：它必须与 v1.19 及以前的
  /// 解析结果逐字一致，改了就是静默改所有人的墙 (对账见 `naming_rules_test`)。
  /// 新增判据时短词一律补 `\b` (对照 [defaultTagSpecPattern] 的写法)，且改动要过
  /// `naming_rules_test` 的逐字节对照。
  static const String defaultEpisodeNoisePattern =
      r'(?:aac|flac|dts|ac3|eac3|opus|truehd|atmos|mp3|pcm|hevc|avc|av1|'
      r'\d{3,4}p|\d{1,2}bit|ma\d{2}p|hi10p|x26[45]|h\.?26[45]|web-?dl|bd|'
      r'[257]\.[01]|chs|cht|sc|tc|gb|big5|v2|v3|repack)';

  static const String defaultTagSpecPattern =
      r'(?:\b(?:bdrip|webrip|web-dl|webdl|tvrip|dvdrip|hdtv|bluray|blu-ray|remux|bd|uhd|4k|8k)\b)'
      r'|(?:\b\d{3,4}p\b)'
      r'|(?:\b(?:hevc|avc|av1|vp9|x264|x265|h264|h265|h\.264|h\.265)\b)'
      r'|(?:\b(?:hi10p|ma10p|10bit|8bit|yuv420p)\b)'
      r'|(?:\b(?:aac|flac|dts|ac3|eac3|opus|truehd|atmos|mp3|pcm|dts-hd)\b)'
      r'|(?:\b[257]\.[01]\b)';

  static const String defaultTagLanguagePattern =
      r'^(?:zh|en|ja|jp|ko|chi|eng|jpn|chs|cht|sc|tc|gb|big5)'
      r'(?:[-_](?:hans|hant|cn|tw|hk|jp|sc|tc|gb|chs|cht))?$';

  /// 整份默认规则；[isDefault] 与设置页的「恢复默认」都以它为准。
  static const NamingRules defaults = NamingRules();

  /// 是否与默认规则逐项相同。
  bool get isDefault => this == defaults;

  NamingRules copyWith({
    String? premierePattern,
    String? episodeNumberPattern,
    List<String>? episodeFallbackPatterns,
    String? episodeNoisePattern,
    String? tagSpecPattern,
    String? tagLanguagePattern,
    TitleSplitPolicy? titleSplit,
  }) {
    return NamingRules(
      premierePattern: premierePattern ?? this.premierePattern,
      episodeNumberPattern: episodeNumberPattern ?? this.episodeNumberPattern,
      episodeFallbackPatterns:
          episodeFallbackPatterns ?? this.episodeFallbackPatterns,
      episodeNoisePattern: episodeNoisePattern ?? this.episodeNoisePattern,
      tagSpecPattern: tagSpecPattern ?? this.tagSpecPattern,
      tagLanguagePattern: tagLanguagePattern ?? this.tagLanguagePattern,
      titleSplit: titleSplit ?? this.titleSplit,
    );
  }

  /// 编译一条判据 (一律不区分大小写，与历来内置的那几条正则一致)；
  /// 写坏了 (手改 config.json 改出非法正则) 时退回 [fallback]，
  /// 扫描不能因为一条判据写坏就整个崩掉。
  static RegExp compile(String pattern, String fallback) {
    try {
      return RegExp(pattern, caseSensitive: false);
    } on FormatException {
      return RegExp(fallback, caseSensitive: false);
    }
  }

  /// 取捕获组；判据没写够捕获组 (手改 config.json 可能只写一个) 时返回 null，
  /// 调用方按「没取到」处理，不能让 RangeError 把扫描拖崩。
  static String? groupOf(Match match, int index) {
    if (match.groupCount < index) {
      return null;
    }
    return match.group(index);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'premiere': premierePattern,
    'episodeNumber': episodeNumberPattern,
    'episodeFallbacks': List<String>.from(episodeFallbackPatterns),
    'episodeNoise': episodeNoisePattern,
    'tagSpec': tagSpecPattern,
    'tagLanguage': tagLanguagePattern,
    'titleSplit': titleSplit.name,
  };

  static NamingRules fromJson(Map<String, dynamic> json) {
    // 「键不存在」与「用户清空」是两回事：旧配置里没有这个键 (或值类型写坏了)
    // 才回落默认兜底判据；键在、值是空列表时是用户**故意**关掉了全部兜底写法 ——
    // 以前两者都按默认处理，用户在设置页清空后重启又全回来了。
    final Object? rawFallbacks = json['episodeFallbacks'];
    final List<String>? fallbacks = rawFallbacks is List
        ? <String>[
            for (final Object? item in rawFallbacks)
              if (item is String && item.trim().isNotEmpty) item,
          ]
        : null;
    TitleSplitPolicy split = TitleSplitPolicy.matchThenFirst;
    final Object? rawSplit = json['titleSplit'];
    if (rawSplit is String) {
      for (final TitleSplitPolicy policy in TitleSplitPolicy.values) {
        if (policy.name == rawSplit) {
          split = policy;
          break;
        }
      }
    }
    return NamingRules(
      premierePattern: _readPattern(json, 'premiere', defaultPremierePattern),
      episodeNumberPattern: _readPattern(
        json,
        'episodeNumber',
        defaultEpisodeNumberPattern,
      ),
      episodeFallbackPatterns: fallbacks == null
          ? defaultEpisodeFallbackPatterns
          : List<String>.unmodifiable(fallbacks),
      episodeNoisePattern: _readPattern(
        json,
        'episodeNoise',
        defaultEpisodeNoisePattern,
      ),
      tagSpecPattern: _readPattern(json, 'tagSpec', defaultTagSpecPattern),
      tagLanguagePattern: _readPattern(
        json,
        'tagLanguage',
        defaultTagLanguagePattern,
      ),
      titleSplit: split,
    );
  }

  /// 单条判据的容错读取：类型不对或写成空白就回落默认。
  ///
  /// 每个字段独立回落 —— 一个判据写坏只废它自己，不拖垮整份规则、更不拖垮
  /// 整份配置 (此前的裸 `as` 强转会把 TypeError 一路抛到「配置损坏」)。
  static String _readPattern(
    Map<String, dynamic> json,
    String key,
    String fallback,
  ) {
    final Object? value = json[key];
    return value is String && value.trim().isNotEmpty ? value : fallback;
  }

  @override
  bool operator ==(Object other) =>
      other is NamingRules &&
      other.premierePattern == premierePattern &&
      other.episodeNumberPattern == episodeNumberPattern &&
      listEquals(other.episodeFallbackPatterns, episodeFallbackPatterns) &&
      other.episodeNoisePattern == episodeNoisePattern &&
      other.tagSpecPattern == tagSpecPattern &&
      other.tagLanguagePattern == tagLanguagePattern &&
      other.titleSplit == titleSplit;

  @override
  int get hashCode => Object.hash(
    premierePattern,
    episodeNumberPattern,
    Object.hashAll(episodeFallbackPatterns),
    episodeNoisePattern,
    tagSpecPattern,
    tagLanguagePattern,
    titleSplit,
  );

  @override
  String toString() => 'NamingRules(titleSplit: ${titleSplit.name})';
}
