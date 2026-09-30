import '../models/media_meta.dart';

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
class FolderNameParser {
  const FolderNameParser();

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

  /// 日文假名：出现假名基本可以认定是动画制作公司名。
  static final RegExp _kanaRe = RegExp(r'[\u3040-\u309f\u30a0-\u30ff]');

  /// 已知的压制 / 字幕组名，先于通用规则判定，避免 `VCB-Studio` 被当成制作公司。
  static const Set<String> _knownGroups = <String>{
    'vcb-studio',
    'snow-raws',
    'nc-raws',
    'saio-raws',
    'uha-wings',
    'sakurato',
    'magicstar',
    'lolihouse',
    'nekome kissaten',
    'moozzi2',
    'beatrice-raws',
    'littlebakas',
    'airota',
    'kitauji',
    'jsum',
    'seed-raws',
    'ohys-raws',
    'judas',
    'anime4k',
    'skymoon-raws',
    'philosophy-raws',
    'sergey-raws',
    'kosi-raws',
  };

  /// 已知的动画制作公司名，命中即归入「制作」。
  static const Set<String> _knownStudios = <String>{
    'trigger',
    'gainax',
    'mappa',
    'madhouse',
    'j.c.staff',
    'jcstaff',
    'a-1 pictures',
    'a1 pictures',
    'wit studio',
    'cloverworks',
    'bones',
    'ufotable',
    'kyoto animation',
    'studio ghibli',
    'sunrise',
    'production i.g',
    'shaft',
    'p.a. works',
    'paworks',
    'doga kobo',
    'silver link',
    'white fox',
    'kinema citrus',
    'lerche',
    'brain\'s base',
    'brains base',
    'zexcs',
    'feel.',
    '8bit',
    'diomedéa',
    'g.cmay',
    'go hands',
    'bandai namco pictures',
    'toei animation',
    'tatsunoko',
    'pierrot',
    'satelight',
    'xebec',
    'gonzo',
    'manglobe',
    'artland',
    'asread',
    'nomad',
    'hal film maker',
  };

  /// 通用压制 / 字幕组特征词。
  /// `sub` 不要求词边界，否则 `XKsub`、`KissSub` 这种连写形式会漏判。
  static final RegExp _groupHintRe = RegExp(
    r'(?:raws|fansub|sub|house|字幕组|压制)',
    caseSensitive: false,
  );

  /// 通用制作公司特征词。
  static final RegExp _studioHintRe = RegExp(
    r'(?:studio|pictures|animation|animations|staff|works|production|アニメ|プロダクション|スタジオ)',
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
      final Match? match = _premiereRe.firstMatch((tokens.first as _Bracket).text);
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
            (next < 0 ? name.substring(cursor) : name.substring(cursor, next)).trim();
        if (text.isNotEmpty) {
          tokens.add(_Plain(text));
        }
        cursor = next < 0 ? length : next;
      }
    }
    return tokens;
  }

  TagKind _classify(String text) {
    if (_isLanguage(text)) {
      return TagKind.language;
    }
    if (_specRe.hasMatch(text)) {
      return TagKind.spec;
    }
    final String lower = text.toLowerCase().trim();
    if (_knownGroups.contains(lower)) {
      return TagKind.group;
    }
    if (_knownStudios.contains(lower)) {
      return TagKind.studio;
    }
    if (_kanaRe.hasMatch(text)) {
      return TagKind.studio;
    }
    if (_groupHintRe.hasMatch(text)) {
      return TagKind.group;
    }
    if (_studioHintRe.hasMatch(text)) {
      return TagKind.studio;
    }
    return TagKind.other;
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
