import 'package:flutter/foundation.dart';

/// 目录名标签的归类名单：命中名单的 `[...]` 片段会被识别为制作公司或
/// 压制 / 字幕组，名单之外的 (既不是规格也不是语言的) 片段一律算「未知」，
/// 等用户在设置里归类。
///
/// **不内置任何名单**：程序启动时两张名单都是空的，归类完全由用户维护；
/// 扫描到的候选标签先落在设置页的「未知」栏里，拖到哪一栏就进哪张名单。
@immutable
class TagKnowledge {
  const TagKnowledge({
    this.groups = const <String>[],
    this.studios = const <String>[],
  });

  const TagKnowledge._raw(this.groups, this.studios);

  /// 压制 / 字幕组名单。
  final List<String> groups;

  /// 制作公司名单。
  final List<String> studios;

  /// 比较用的归一化：去首尾空白、转小写。名单里的空串不参与比较。
  static String normalize(String value) => value.trim().toLowerCase();

  /// 归一化后的集合，供解析器做 O(1) 命中判断。
  Set<String> get normalizedGroups => _normalize(groups);

  Set<String> get normalizedStudios => _normalize(studios);

  /// 两张名单都是空的，「未知」栏里的一切都还没归类。
  bool get isEmpty => groups.isEmpty && studios.isEmpty;

  /// 某个标签是否已经在这张名单里 (不分大小写)。
  bool containsGroup(String value) =>
      normalizedGroups.contains(normalize(value));

  bool containsStudio(String value) =>
      normalizedStudios.contains(normalize(value));

  TagKnowledge copyWith({List<String>? groups, List<String>? studios}) {
    return TagKnowledge._raw(groups ?? this.groups, studios ?? this.studios);
  }

  /// 清理后构造：去首尾空白、丢掉空串、按归一化键去重，保持原顺序。
  factory TagKnowledge.sanitized({
    List<String> groups = const <String>[],
    List<String> studios = const <String>[],
  }) {
    return TagKnowledge._raw(_sanitize(groups), _sanitize(studios));
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'groups': <String>[...groups],
    'studios': <String>[...studios],
  };

  /// 某个键缺失或内容非法时该项为空名单 —— 不内置任何标签。
  static TagKnowledge fromJson(Map<String, dynamic> json) {
    final Object? rawGroups = json['groups'];
    final Object? rawStudios = json['studios'];
    return TagKnowledge._raw(
      rawGroups is List
          ? _sanitize(rawGroups.cast<Object?>().whereType<String>())
          : const <String>[],
      rawStudios is List
          ? _sanitize(rawStudios.cast<Object?>().whereType<String>())
          : const <String>[],
    );
  }

  static List<String> _sanitize(Iterable<String> input) {
    final List<String> result = <String>[];
    final Set<String> seen = <String>{};
    for (final String item in input) {
      final String trimmed = item.trim();
      if (trimmed.isEmpty || !seen.add(trimmed.toLowerCase())) {
        continue;
      }
      result.add(trimmed);
    }
    return result;
  }

  static Set<String> _normalize(List<String> input) {
    return <String>{
      for (final String item in input)
        if (normalize(item).isNotEmpty) normalize(item),
    };
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is TagKnowledge &&
      _listEquals(other.groups, groups) &&
      _listEquals(other.studios, studios);

  @override
  int get hashCode => Object.hashAll(<Object>[...groups, ...studios]);

  @override
  String toString() =>
      'TagKnowledge(${groups.length} groups, ${studios.length} studios)';
}
