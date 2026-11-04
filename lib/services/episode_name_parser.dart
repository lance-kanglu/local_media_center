import '../models/media_episode.dart';
import '../models/media_meta.dart';
import '../models/naming_rules.dart';
import '../utils/bracket_tokens.dart';
import '../utils/text_collator.dart';

/// 从视频文件名推断集数、单集名称与附加标记，不做任何刮削。
///
/// 支持的实际形态 (取自真实媒体库)：
/// - `新世纪福音战士 [01].mkv`
/// - `星际牛仔 [02][DTS + FLAC].mkv`
/// - `为美好的世界献上祝福！ [OVA][11].mkv`
/// - `[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人.mp4`
/// - `海贼王 [1000].mkv` (标题之后的裸四位是集数，不是年份)
///
/// 认哪些形态由 [rules] 说了算 (见 [NamingRules])，解析器只做按表比对。
class EpisodeNameParser {
  EpisodeNameParser({NamingRules? rules})
    : rules = rules ?? NamingRules.defaults;

  /// 判据表：首播日期 / 集数 / 噪音 / 兜底写法 / 单集名称拆分策略。
  final NamingRules rules;

  /// 认定的视频扩展名 (小写，不含点)。
  static const Set<String> videoExtensions = <String>{
    'mkv',
    'mp4',
    'm4v',
    'avi',
    'rmvb',
    'rm',
    'wmv',
    'mov',
    'flv',
    'ts',
    'm2ts',
    'mts',
    'webm',
    'mpg',
    'mpeg',
    'vob',
    'ogv',
    'ogm',
    '3gp',
    'asf',
    'divx',
    'f4v',
    'iso',
  };

  /// 方括号里的集数：整段就是编号。
  late final RegExp _pureNumberRe = NamingRules.compile(
    rules.episodeNumberPattern,
    NamingRules.defaultEpisodeNumberPattern,
  );

  /// 首播日期方括号，形如 `[2016.11]`。真实媒体库在文件名最前面又写了一遍
  /// 入口目录名里的日期，它属于整部作品而不是这一集。
  late final RegExp _premiereRe = NamingRules.compile(
    rules.premierePattern,
    NamingRules.defaultPremierePattern,
  );

  /// 没有方括号集数时的兜底写法，按序尝试，第一条命中的生效。
  late final List<RegExp> _fallbackRes = <RegExp>[
    for (int i = 0; i < rules.episodeFallbackPatterns.length; i++)
      NamingRules.compile(
        rules.episodeFallbackPatterns[i],
        i < NamingRules.defaultEpisodeFallbackPatterns.length
            ? NamingRules.defaultEpisodeFallbackPatterns[i]
            : r'(?!)',
      ),
  ];

  /// 单集名称两端要修掉的分隔符。
  static final RegExp _edgeSeparatorRe = RegExp(
    r'^[\s\-–—_.,、:：·]+|[\s\-–—_.,、:：·]+$',
  );

  /// 只剩数字的片段：它多半是漏在方括号外的集数，不是名称。
  static final RegExp _numberOnlyRe = RegExp(r'^[\d.\s]+$');

  /// 方括号里的噪音 (规格、版本号之类)：不算集数也不算标记，直接排掉。
  late final RegExp _specRe = NamingRules.compile(
    rules.episodeNoisePattern,
    NamingRules.defaultEpisodeNoisePattern,
  );

  /// 裸四位：没有月 / 日分隔的年份写法，只能靠位置与集数区分。
  static final RegExp _bareYearRe = RegExp(r'^\d{4}$');

  /// 路径分隔符：正反斜杠都认 (扫描器给的路径来自两个平台)。
  ///
  /// 与 `library_scanner.dart` 文件末尾那三条同一口径：解析是扫描热路径，每个文件
  /// 走一次，逐次 `RegExp(...)` 是全量扫数千文件时上万次白付的编译。
  static final RegExp _pathSeparatorRe = RegExp(r'[\\/]');

  /// 这个方括号能不能当首播日期。
  ///
  /// 判据是「形态 × 位置」两条，不猜哪些数字像分辨率：
  /// - 带月 / 日分隔 (`[2027.10]`、`[2016-11-04]`)：日期，写在哪儿都算；
  /// - 裸四位 (`[2016]`、`[1000]`)：只在文件名开头 (前面没有标题) 时才是首播
  ///   年份，跟在标题后面的四位是集数 (`海贼王 [1000]` → 第 1000 集)。
  ///
  /// 依据是整理习惯：日期一定写在最前面且带月份，清晰度一定带 `p` (`1080p`，
  /// 它命中的是噪音判据而不是日期)，所以 `[1080]` 这种裸四位也算集数。
  ///
  /// [atStart] 判断的是「这个方括号是不是文件名的第一个字符」：`[2016] 某番`
  /// 算开头，`某番 [2016]` 不算 —— 后者按集数处理 (已知取舍，见用例注释)。
  bool _isPremiere(String inner, {required bool atStart}) {
    if (!_premiereRe.hasMatch(inner)) {
      return false;
    }
    if (_bareYearRe.hasMatch(inner)) {
      return atStart;
    }
    return true;
  }

  /// 文件名是否为可播放的视频。
  static bool isVideoFile(String fileName) {
    final int dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) {
      return false;
    }
    return videoExtensions.contains(fileName.substring(dot + 1).toLowerCase());
  }

  /// 解析一个视频文件。返回 null 表示不是视频文件。
  ///
  /// [seriesTitle] 是入口目录解析出来的作品名：去掉方括号后，文件名里与它同名的
  /// 那一段就是作品名本身，剩下的那一段才是单集名称。不传就无从区分两者
  /// (单集名称留空)，集数照常解析。
  MediaEpisode? parse(String path, {String? seriesTitle}) {
    final String fileName = path.split(_pathSeparatorRe).last;
    final int dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return null;
    }
    final String stem = fileName.substring(0, dot);
    if (!isVideoFile(fileName)) {
      return null;
    }

    final _StemParts parts = _splitBrackets(stem);

    // 1. 方括号：日期与集数各自认领，规格排掉，剩下的才是标记。
    String? number;
    double? numberValue;
    final List<String> marks = <String>[];
    for (int i = 0; i < parts.brackets.length; i++) {
      final String inner = parts.brackets[i];
      if (inner.isEmpty) {
        continue;
      }
      // 日期先判：形态与位置都对上时它属于整部作品，不是这一集的集数。
      if (_isPremiere(inner, atStart: parts.bracketsAtStart[i])) {
        continue;
      }
      final Match? numeric = _pureNumberRe.firstMatch(inner);
      if (numeric != null) {
        // 同一文件名里出现多个数字方括号时取第一个 (first-wins)：后到者覆盖前一个
        // 会把 `某番 [01][02].mkv` 静默解析成第 02 集，而方括号从左到右读下来时
        // 第一个编号才是集数 (`[01][02]` 这种形态更像「集数 + 另一组编号」)。
        //
        // number 是认出来的那一段原文；numberValue 是它的数值形式 —— 判据说
        // 「整段就是编号」，`[11.5]` 便是 11.5。整段解不出时 (自定义判据把编号
        // 裹在别的文本里) 退回捕获组 1。
        if (number == null) {
          number = inner;
          numberValue =
              _numericValue(inner) ??
              _numericValue(NamingRules.groupOf(numeric, 1) ?? '');
        }
        continue;
      }
      if (!_specRe.hasMatch(inner)) {
        marks.add(inner);
      }
    }

    // 2. 没有方括号集数时，退回判据表里的兜底写法 (`第01话`、` - 01`、结尾裸数字)，
    // 按表里的顺序试，第一条命中的生效。
    if (number == null) {
      for (final RegExp fallback in _fallbackRes) {
        final Match? hit = fallback.firstMatch(stem);
        if (hit == null) {
          continue;
        }
        // 只认捕获组 1：`group(0)` 是整段匹配 (`第01话`)，拿它当集会写出
        // 「第 第01话 集」这种畸形标签。判据表的校验保证每条兜底写法都有捕获组，
        // 这里再挡一次是防手改配置绕过校验。
        final String? captured = NamingRules.groupOf(hit, 1);
        if (captured == null || captured.isEmpty) {
          continue;
        }
        number = captured.padLeft(2, '0');
        numberValue = _numericValue(captured);
        break;
      }
    }

    return MediaEpisode(
      path: path,
      fileName: fileName,
      displayName: stem.trim(),
      episodeTitle: _episodeTitle(parts.plains, seriesTitle),
      number: number,
      numberValue: numberValue,
      marks: marks,
    );
  }

  /// 单集名称：去掉方括号之后，文件名里除作品名之外剩下的那一段。
  ///
  /// 真实媒体库的形态是 `[首播日期] 作品名 [集数] 单集名`，作品名与海报入口目录
  /// 的标题同名。同名那一段怎么找、找不着怎么办，由 [rules] 的 [TitleSplitPolicy]
  /// 说了算；历来行为是「对不上时按位置认定第一段是作品名」([TitleSplitPolicy.matchThenFirst])。
  /// 少于两段文本就无从区分作品名与单集名，这时不猜。
  String? _episodeTitle(List<String> plains, String? seriesTitle) {
    if (rules.titleSplit == TitleSplitPolicy.off) {
      return null;
    }
    if (plains.length < 2) {
      return null;
    }
    final String title = MediaMeta.normalizedTitle((seriesTitle ?? '').trim());
    if (title.isEmpty) {
      return null;
    }
    int? skip;
    for (int i = 0; i < plains.length; i++) {
      if (MediaMeta.normalizedTitle(plains[i]) == title) {
        skip = i;
        break;
      }
    }
    if (skip == null) {
      // 只按作品名匹配的策略下，对不上就不猜 —— 把作品名当单集名比没有更糟。
      if (rules.titleSplit == TitleSplitPolicy.matchOnly) {
        return null;
      }
      skip = 0;
    }
    return _cleanTitle(
      <String>[
        for (int i = 0; i < plains.length; i++)
          if (i != skip) plains[i],
      ].join(' '),
    );
  }

  /// 修掉两端的 `-`、`_`、`：` 这类分隔符；只剩数字的片段不算名称。
  static String? _cleanTitle(String value) {
    final String text = value.replaceAll(_edgeSeparatorRe, '').trim();
    if (text.isEmpty || _numberOnlyRe.hasMatch(text)) {
      return null;
    }
    return text;
  }

  /// 把文件名主干切成方括号内容与普通文本两串，各自保持原顺序。
  ///
  /// 走共享的 [tokenizeBrackets] (与目录名解析同一份实现)；末尾没闭合的 `[`
  /// 直接放弃剩下的部分：一段切不干净的文本混进单集名称，比丢掉它更糟。
  static _StemParts _splitBrackets(String stem) {
    final List<String> brackets = <String>[];
    final List<bool> bracketsAtStart = <bool>[];
    final List<String> plains = <String>[];
    for (final BracketSegment segment in tokenizeBrackets(stem)) {
      if (segment.isBracket) {
        brackets.add(segment.text.trim());
        bracketsAtStart.add(segment.atStart);
      } else {
        plains.add(segment.text);
      }
    }
    return _StemParts(
      brackets: brackets,
      bracketsAtStart: bracketsAtStart,
      plains: plains,
    );
  }

  /// 集数原文的数值形式：`11.5` → 11.5。解不出、或不是有限值 (自定义判据可能
  /// 匹配到 `NaN` 这种) 时按没取到处理，别让它把排序拖歪。
  static double? _numericValue(String text) {
    final double? value = double.tryParse(text);
    return value != null && value.isFinite ? value : null;
  }

  /// 集数排序：有序号的按序号升序排在前，无序号或特殊标记的排在后面按文件名排。
  static int compare(MediaEpisode a, MediaEpisode b) {
    final double? na = a.numberValue;
    final double? nb = b.numberValue;
    if (na != null && nb != null) {
      final int cmp = na.compareTo(nb);
      if (cmp != 0) {
        return cmp;
      }
      return TextCollator.compare(a.fileName, b.fileName);
    }
    if (na != null) {
      return -1;
    }
    if (nb != null) {
      return 1;
    }
    return TextCollator.compare(a.fileName, b.fileName);
  }
}

/// 文件名主干按方括号切开后的两串内容。
class _StemParts {
  const _StemParts({
    required this.brackets,
    required this.bracketsAtStart,
    required this.plains,
  });

  /// 方括号里的内容，保持原顺序。
  final List<String> brackets;

  /// 与 [brackets] 一一对应：这个方括号是不是文件名的第一个字符。
  /// 裸四位只能靠它区分「首播年份」与「集数」。
  final List<bool> bracketsAtStart;

  /// 方括号之间的普通文本，保持原顺序：`[2016.11] 作品名 [01] 单集名` 切出
  /// `[作品名, 单集名]`。
  final List<String> plains;
}
