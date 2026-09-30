import '../models/media_episode.dart';
import '../utils/text_collator.dart';

/// 从视频文件名推断集数与附加标记，不做任何刮削。
///
/// 支持的实际形态 (取自真实媒体库)：
/// - `新世纪福音战士 [01].mkv`
/// - `星际牛仔 [02][DTS + FLAC].mkv`
/// - `为美好的世界献上祝福！ [OVA][11].mkv`
/// - `假面骑士黑日 [01].mkv`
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

  static final RegExp _bracketRe = RegExp(r'\[([^\]]*)\]');
  static final RegExp _pureNumberRe = RegExp(r'^(\d{1,4})(?:\.(\d))?$');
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
  MediaEpisode? parse(String path) {
    final String fileName = path.split(RegExp(r'[\\/]')).last;
    final int dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return null;
    }
    final String stem = fileName.substring(0, dot);
    if (!isVideoFile(fileName)) {
      return null;
    }

    // 1. 方括号里的纯数字优先当集数，取最后一段 (形如 [OVA][11] 取 11)。
    String? number;
    int? numberValue;
    final List<String> marks = <String>[];
    for (final RegExpMatch match in _bracketRe.allMatches(stem)) {
      final String inner = match.group(1)!.trim();
      if (inner.isEmpty) {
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
      number: number,
      numberValue: numberValue,
      marks: marks,
    );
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
