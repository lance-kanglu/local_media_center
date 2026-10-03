import '../models/media_episode.dart';
import '../models/media_meta.dart';
import '../utils/text_collator.dart';

/// 从视频文件名推断集数、单集名称与附加标记，不做任何刮削。
///
/// 支持的实际形态 (取自真实媒体库)：
/// - `新世纪福音战士 [01].mkv`
/// - `星际牛仔 [02][DTS + FLAC].mkv`
/// - `为美好的世界献上祝福！ [OVA][11].mkv`
/// - `[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人.mp4`
class EpisodeNameParser {
  const EpisodeNameParser();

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

  static final RegExp _pureNumberRe = RegExp(r'^(\d{1,4})(?:\.(\d))?$');

  /// 首播日期方括号，形如 `[2016.11]`。真实媒体库在文件名最前面又写了一遍
  /// 入口目录名里的日期，它属于整部作品而不是这一集。
  static final RegExp _premiereRe = RegExp(
    r'^(\d{4})(?:[.\-/](\d{1,2}))?(?:[.\-/](\d{1,2}))?$',
  );

  /// 单集名称两端要修掉的分隔符。
  static final RegExp _edgeSeparatorRe = RegExp(
    r'^[\s\-–—_.,、:：·]+|[\s\-–—_.,、:：·]+$',
  );

  /// 只剩数字的片段：它多半是漏在方括号外的集数，不是名称。
  static final RegExp _numberOnlyRe = RegExp(r'^[\d.\s]+$');

  static final RegExp _specRe = RegExp(
    r'(?:aac|flac|dts|ac3|eac3|opus|truehd|atmos|mp3|pcm|hevc|avc|av1|'
    r'\d{3,4}p|\d{1,2}bit|ma\d{2}p|hi10p|x26[45]|h\.?26[45]|web-?dl|bd|'
    r'[257]\.[01]|chs|cht|sc|tc|gb|big5|v2|v3|repack)',
    caseSensitive: false,
  );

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
    final String fileName = path.split(RegExp(r'[\\/]')).last;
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
    int? numberValue;
    final List<String> marks = <String>[];
    for (final String inner in parts.brackets) {
      if (inner.isEmpty) {
        continue;
      }
      // 日期先判：`[1080]` 这类四位数方括号是分辨率或年份，不是集数。
      if (_premiereRe.hasMatch(inner)) {
        continue;
      }
      final Match? numeric = _pureNumberRe.firstMatch(inner);
      if (numeric != null) {
        number = inner;
        numberValue = int.tryParse(numeric.group(1)!);
        continue;
      }
      if (!_specRe.hasMatch(inner)) {
        marks.add(inner);
      }
    }

    // 2. 没有方括号集数时，退回常见的 ` - 01`、`第01话`、结尾裸数字等写法。
    if (number == null) {
      final Match? dashed = RegExp(r'[-–—]\s*(\d{1,4})(?:\s|$)')
          .firstMatch(stem);
      final Match? japanese = RegExp(r'第\s*(\d{1,4})\s*[话話集]').firstMatch(stem);
      final Match? trailing = RegExp(r'(?:^|[\s_.])(\d{1,4})$')
          .firstMatch(stem);
      final Match? hit = japanese ?? dashed ?? trailing;
      if (hit != null) {
        number = hit.group(1)!.padLeft(2, '0');
        numberValue = int.tryParse(hit.group(1)!);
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
  /// 的标题同名。同名那一段没找着时 (简繁用字、标点差异) 按位置认定第一段是作品名。
  /// 少于两段文本就无从区分作品名与单集名，这时不猜。
  static String? _episodeTitle(List<String> plains, String? seriesTitle) {
    if (plains.length < 2) {
      return null;
    }
    final String title = MediaMeta.normalizedTitle((seriesTitle ?? '').trim());
    if (title.isEmpty) {
      return null;
    }
    int skip = 0;
    for (int i = 0; i < plains.length; i++) {
      if (MediaMeta.normalizedTitle(plains[i]) == title) {
        skip = i;
        break;
      }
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
  /// 末尾有没闭合的 `[` 时直接放弃剩下的部分：一段切不干净的文本混进单集名称，
  /// 比丢掉它更糟。
  static _StemParts _splitBrackets(String stem) {
    final List<String> brackets = <String>[];
    final List<String> plains = <String>[];
    final int length = stem.length;
    int cursor = 0;
    while (cursor < length) {
      if (stem[cursor] == '[') {
        final int close = stem.indexOf(']', cursor + 1);
        if (close < 0) {
          break;
        }
        brackets.add(stem.substring(cursor + 1, close).trim());
        cursor = close + 1;
      } else {
        final int next = stem.indexOf('[', cursor);
        final String text =
            (next < 0 ? stem.substring(cursor) : stem.substring(cursor, next))
                .trim();
        if (text.isNotEmpty) {
          plains.add(text);
        }
        cursor = next < 0 ? length : next;
      }
    }
    return _StemParts(brackets: brackets, plains: plains);
  }

  /// 集数排序：有序号的按序号升序排在前，无序号或特殊标记的排在后面按文件名排。
  static int compare(MediaEpisode a, MediaEpisode b) {
    final int? na = a.numberValue;
    final int? nb = b.numberValue;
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
  const _StemParts({required this.brackets, required this.plains});

  /// 方括号里的内容，保持原顺序。
  final List<String> brackets;

  /// 方括号之间的普通文本，保持原顺序：`[2016.11] 作品名 [01] 单集名` 切出
  /// `[作品名, 单集名]`。
  final List<String> plains;
}
