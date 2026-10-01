import '../models/media_meta.dart';
import '../models/tag_knowledge.dart';

/// 目录名里的一段内容：方括号标签或普通文本。
sealed class _Token {
  const _Token();
}

class _Bracket extends _Token {
  const _Bracket(this.text);
  final String text;
}

class _Plain extends _Token {
  const _Plain(this.text);
  final String text;
}

/// 从海报入口目录名推断元数据，不做任何刮削。
///
/// 支持的实际形态 (取自真实媒体库)：
/// - `[1995.10] 新世纪福音战士 [タツノコプロ & GAINAX][BDRip 1080p HEVC-10bit AAC][zh-Hans & zh-Hant]`
/// - `[2022.10] 假面骑士黑日 [MagicStar][WebRip 1080p AVC-8bit EAC3][zh-Hans]`
/// - `[存目] 败犬女主太多了！` (无首播日期，也不会有 Thumbs 文件夹)
///
/// 片段归到哪一类只看两件事：规格 / 语言由固定规则识别，制作公司与
/// 压制 · 字幕组只认设置里的名单；两者都不是的就是「未知」，等用户在设置页归类。
/// 程序不内置任何名单，也不再用「studio」「raws」这类特征词去猜。
class FolderNameParser {
  /// [groups] / [studios] 是归一化后的已知名单，来自设置里的「标签知识」；
  /// 留空表示两张名单都是空的。
  FolderNameParser({Set<String>? groups, Set<String>? studios})
    : groups = groups ?? const <String>{},
      studios = studios ?? const <String>{};

  final Set<String> groups;

  final Set<String> studios;

  /// 形如 `1995` / `1995.10` / `1995-10-04` / `1995.10.04` 的前导日期。
  static final RegExp _premiereRe = RegExp(
    r'^(\d{4})(?:[.\-/](\d{1,2}))?(?:[.\-/](\d{1,2}))?$',
  );

  /// 语言标签整体形态：`zh-Hans`、`zh-Hant`、`GB`、`BIG5`、`ja` 等。
  static final RegExp _languagePartRe = RegExp(
    r'^(?:zh|en|ja|jp|ko|chi|eng|jpn|chs|cht|sc|tc|gb|big5)'
    r'(?:[-_](?:hans|hant|cn|tw|hk|jp|sc|tc|gb|chs|cht))?$',
    caseSensitive: false,
  );

  /// 规格标签：压制方式、分辨率、编码、位深、音轨。
  static final RegExp _specRe = RegExp(
    r'(?:\b(?:bdrip|webrip|web-dl|webdl|tvrip|dvdrip|hdtv|bluray|blu-ray|remux|bd|uhd|4k|8k)\b)'
    r'|(?:\b\d{3,4}p\b)'
    r'|(?:\b(?:hevc|avc|av1|vp9|x264|x265|h264|h265|h\.264|h\.265)\b)'
    r'|(?:\b(?:hi10p|ma10p|10bit|8bit|yuv420p)\b)'
    r'|(?:\b(?:aac|flac|dts|ac3|eac3|opus|truehd|atmos|mp3|pcm|dts-hd)\b)'
    r'|(?:\b[257]\.[01]\b)',
    caseSensitive: false,
  );

  /// 把目录名解析成元数据。目录名为空时返回以目录名兜底的结果。
  MediaMeta parse(String folderName) {
    final String name = folderName.trim();
    final List<_Token> tokens = _tokenize(name);

    int? year;
    int? month;
    int index = 0;

    // 1. 前导方括号若是日期，取走作为首播时间。
    if (tokens.isNotEmpty && tokens.first is _Bracket) {
      final Match? match = _premiereRe.firstMatch(
        (tokens.first as _Bracket).text,
      );
      if (match != null) {
        year = int.tryParse(match.group(1)!);
        month = match.group(2) == null ? null : int.tryParse(match.group(2)!);
        index = 1;
      }
    }

    // 2. 标题取第一段普通文本。前导的非日期方括号 (如 `[存目]`) 只算标签，不混入标题。
    final List<String> titleParts = <String>[];
    final List<MediaTag> tags = <MediaTag>[];

    int titleIndex = -1;
    for (int i = index; i < tokens.length; i++) {
      if (tokens[i] is _Plain) {
        titleIndex = i;
        break;
      }
    }

    if (titleIndex < 0) {
      // 整个目录名都是方括号：第一个方括号当标题，其余当标签。
      if (index < tokens.length) {
        titleParts.add((tokens[index] as _Bracket).text.trim());
        index++;
      }
    } else {
      // 标题之前残留的方括号是标签。
      for (int i = index; i < titleIndex; i++) {
        final String text = (tokens[i] as _Bracket).text.trim();
        if (text.isNotEmpty) {
          tags.add(MediaTag(text: text, kind: _classify(text)));
        }
      }
      titleParts.add((tokens[titleIndex] as _Plain).text);
      index = titleIndex + 1;
    }

    // 3. 标题之后的方括号都是标签，散落的普通文本继续并入标题。
    while (index < tokens.length) {
      final _Token token = tokens[index];
      if (token is _Bracket) {
        final String text = token.text.trim();
        if (text.isNotEmpty) {
          tags.add(MediaTag(text: text, kind: _classify(text)));
        }
      } else if (token is _Plain) {
        titleParts.add(token.text);
      }
      index++;
    }

    final String title = titleParts.join(' ').trim();
    return MediaMeta(
      folderName: name,
      title: title.isEmpty ? name : title,
      year: year,
      month: month,
      tags: tags,
    );
  }

  /// 把名称切成方括号标签与普通文本交替的序列。
  static List<_Token> _tokenize(String name) {
    final List<_Token> tokens = <_Token>[];
    final int length = name.length;
    int cursor = 0;
    while (cursor < length) {
      if (name[cursor] == '[') {
        final int close = name.indexOf(']', cursor + 1);
        if (close < 0) {
          final String tail = name.substring(cursor).trim();
          if (tail.isNotEmpty) {
            tokens.add(_Plain(tail));
          }
          break;
        }
        tokens.add(_Bracket(name.substring(cursor + 1, close)));
        cursor = close + 1;
      } else {
        final int next = name.indexOf('[', cursor);
        final String text =
            (next < 0 ? name.substring(cursor) : name.substring(cursor, next))
                .trim();
        if (text.isNotEmpty) {
          tokens.add(_Plain(text));
        }
        cursor = next < 0 ? length : next;
      }
    }
    return tokens;
  }

  /// 归类：语言与规格按固定规则识别，其余只认设置里的名单，都不命中就是「未知」。
  TagKind _classify(String text) {
    if (_isLanguage(text)) {
      return TagKind.language;
    }
    if (_specRe.hasMatch(text)) {
      return TagKind.spec;
    }
    final String lower = TagKnowledge.normalize(text);
    if (groups.contains(lower)) {
      return TagKind.group;
    }
    if (studios.contains(lower)) {
      return TagKind.studio;
    }
    return TagKind.unknown;
  }

  /// 语言标签要求 `&`、`,`、`+`、`/` 拆开后每一段都是语言代号，
  /// 否则 `AAC` 之类的规格片段也可能被误判。
  static bool _isLanguage(String text) {
    final List<String> parts = text
        .split(RegExp(r'\s*[&,+/]\s*'))
        .map((String part) => part.trim())
        .where((String part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      return false;
    }
    return parts.every(_languagePartRe.hasMatch);
  }
}
