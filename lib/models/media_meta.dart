import 'package:flutter/foundation.dart';

import '../utils/json_read.dart';

/// 标签分类：把目录名里各个 `[...]` 片段归入可展示的分组。
///
/// 规格与语言由固定规则识别，导演 / 主演 / 制作公司 / 压制 / 字幕组 / 其他
/// 只认设置里的「标签知识」名单；两者都不是的一律算 [unknown]，等用户在设置页里
/// 归类。分类只影响展示 (配色与分组) 与设置页的归类栏，分错也不影响功能。
enum TagKind {
  director('导演'),
  actor('主演'),
  studio('制作公司'),
  group('压制 / 字幕组'),
  other('其他'),
  spec('规格'),
  language('语言'),
  unknown('未知');

  const TagKind(this.label);

  /// 中文分组名，用于详情页与设置页展示。
  final String label;
}

/// 从目录名里解析出来的单个方括号标签。
@immutable
class MediaTag {
  const MediaTag({required this.text, required this.kind});

  /// 标签原文，例如 `VCB-Studio`。
  final String text;

  final TagKind kind;

  @override
  bool operator ==(Object other) =>
      other is MediaTag && other.text == text && other.kind == kind;

  @override
  int get hashCode => Object.hash(text, kind);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'text': text,
    'kind': kind.name,
  };

  static MediaTag? fromJson(Map<String, dynamic> json) {
    final String? text = readStringOrNull(json, 'text');
    if (text == null || text.isEmpty) {
      return null;
    }
    final String? kindName = readStringOrNull(json, 'kind');
    return MediaTag(
      text: text,
      kind: TagKind.values.firstWhere(
        (TagKind kind) => kind.name == kindName,
        orElse: () => TagKind.unknown,
      ),
    );
  }

  @override
  String toString() => 'MediaTag($text, ${kind.name})';
}

/// 由入口目录名推断出的元数据，不做任何刮削。
@immutable
class MediaMeta {
  const MediaMeta({
    required this.folderName,
    required this.title,
    this.year,
    this.month,
    this.tags = const <MediaTag>[],
  });

  /// 海报入口目录的原始名称。
  final String folderName;

  /// 从目录名推断出的标题，例如 `新世纪福音战士`。
  final String title;

  /// 首播年份，目录名形如 `[1995.10]` 时可得。
  final int? year;

  /// 首播月份，目录名形如 `[1995.10]` 时可得。
  final int? month;

  /// 标题之后的全部方括号标签。
  final List<MediaTag> tags;

  /// 形如 `1995.10` 的首播日期文本，缺年份时为 null。
  String? get premiereText {
    if (year == null) {
      return null;
    }
    if (month == null) {
      return '$year';
    }
    return '$year.${month.toString().padLeft(2, '0')}';
  }

  /// 按分类取出标签原文。
  List<String> textsOf(TagKind kind) => <String>[
    for (final MediaTag tag in tags)
      if (tag.kind == kind) tag.text,
  ];

  /// 规格标签拼成的单行文本，用作同一系列不同版本的区分名。
  /// 没有规格标签时退回全部标签。
  String get versionLabel {
    final List<String> spec = textsOf(TagKind.spec);
    if (spec.isNotEmpty) {
      return spec.join(' / ');
    }
    final List<String> rest = <String>[
      for (final MediaTag tag in tags)
        if (tag.kind != TagKind.language) tag.text,
    ];
    return rest.isEmpty ? folderName : rest.join(' / ');
  }

  /// 用于把同一年同一标题的多个版本归并到一起的键。
  String get seriesKey => '${year ?? 0}|${normalizedTitle(title)}';

  /// 标题归一化：去掉空白与结尾标点，仅用于比较。
  ///
  /// 两条正则提成 static final：`seriesKey` 在扫描时对每个入口都要求一次，
  /// 逐次编译是白付的开销。
  static String normalizedTitle(String value) {
    var result = value.toLowerCase();
    result = result.replaceAll(_whitespaceRe, '');
    result = result.replaceAll(_trailingPunctuationRe, '');
    return result;
  }

  static final RegExp _whitespaceRe = RegExp(r'[\s\u3000]+');

  static final RegExp _trailingPunctuationRe = RegExp(r'[!！?？.。,，、~～\-—_]+$');

  Map<String, dynamic> toJson() => <String, dynamic>{
    'folderName': folderName,
    'title': title,
    'year': year,
    'month': month,
    'tags': <Map<String, dynamic>>[
      for (final MediaTag tag in tags) tag.toJson(),
    ],
  };

  static MediaMeta fromJson(Map<String, dynamic> json) {
    final String folderName = readString(json, 'folderName', '');
    final String title = readString(json, 'title', '');
    final List<MediaTag> tags = <MediaTag>[];
    for (final Object? item in readList(json, 'tags')) {
      if (item is! Map) {
        continue;
      }
      final MediaTag? tag = MediaTag.fromJson(Map<String, dynamic>.from(item));
      if (tag != null) {
        tags.add(tag);
      }
    }
    return MediaMeta(
      folderName: folderName,
      title: title.isEmpty ? folderName : title,
      year: readIntOrNull(json, 'year'),
      month: readIntOrNull(json, 'month'),
      tags: tags,
    );
  }

  @override
  String toString() => 'MediaMeta($title, $premiereText, ${tags.length} tags)';
}
