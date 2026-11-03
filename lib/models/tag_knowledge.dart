import 'package:flutter/foundation.dart';

/// 目录名标签的归类名单：命中名单的 `[...]` 片段会被识别为导演 / 主演 /
/// 制作公司 / 压制 / 字幕组 / 其他，名单之外的 (既不是规格也不是语言的) 片段
/// 一律算「未知」，等用户在设置里归类。
///
/// **不内置任何名单**：程序启动时各名单都是空的，归类完全由用户维护；
/// 扫描到的候选标签先落在设置页的「未知」栏里，拖到哪一栏就进哪张名单。
@immutable
class TagKnowledge {
  const TagKnowledge({
    this.groups = const <String>[],
    this.studios = const <String>[],
    this.directors = const <String>[],
    this.actors = const <String>[],
    this.others = const <String>[],
  });

  const TagKnowledge._raw(
    this.groups,
    this.studios,
    this.directors,
    this.actors,
    this.others,
  );

  /// 压制 / 字幕组名单。
  final List<String> groups;

  /// 制作公司名单。
  final List<String> studios;

  /// 导演名单。
  final List<String> directors;

  /// 主演名单。
  final List<String> actors;

  /// 其他名单。
  final List<String> others;

  /// 比较用的归一化：去首尾空白、转小写。名单里的空串不参与比较。
  static String normalize(String value) => value.trim().toLowerCase();

  /// 归一化后的集合，供解析器做 O(1) 命中判断。
  Set<String> get normalizedGroups => _normalize(groups);

  Set<String> get normalizedStudios => _normalize(studios);

  Set<String> get normalizedDirectors => _normalize(directors);

  Set<String> get normalizedActors => _normalize(actors);

  Set<String> get normalizedOthers => _normalize(others);

  /// 各名单都是空的，「未知」栏里的一切都还没归类。
  bool get isEmpty =>
      groups.isEmpty &&
      studios.isEmpty &&
      directors.isEmpty &&
      actors.isEmpty &&
      others.isEmpty;

  /// 某个标签是否已经在这张名单里 (不分大小写)。
  bool containsGroup(String value) =>
      normalizedGroups.contains(normalize(value));

  bool containsStudio(String value) =>
      normalizedStudios.contains(normalize(value));

  bool containsDirector(String value) =>
      normalizedDirectors.contains(normalize(value));

  bool containsActor(String value) =>
      normalizedActors.contains(normalize(value));

  bool containsOther(String value) =>
      normalizedOthers.contains(normalize(value));

  TagKnowledge copyWith({
    List<String>? groups,
    List<String>? studios,
    List<String>? directors,
    List<String>? actors,
    List<String>? others,
  }) {
    return TagKnowledge._raw(
      groups ?? this.groups,
      studios ?? this.studios,
      directors ?? this.directors,
      actors ?? this.actors,
      others ?? this.others,
    );
  }

  /// 清理后构造：去首尾空白、丢掉空串、按归一化键去重，保持原顺序。
  factory TagKnowledge.sanitized({
    List<String> groups = const <String>[],
    List<String> studios = const <String>[],
    List<String> directors = const <String>[],
    List<String> actors = const <String>[],
    List<String> others = const <String>[],
  }) {
    return TagKnowledge._raw(
      _sanitize(groups),
      _sanitize(studios),
      _sanitize(directors),
      _sanitize(actors),
      _sanitize(others),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'groups': <String>[...groups],
    'studios': <String>[...studios],
    'directors': <String>[...directors],
    'actors': <String>[...actors],
    'others': <String>[...others],
  };

  /// 某个键缺失或内容非法时该项为空名单 —— 不内置任何标签。
  ///
  /// 新增的导演 / 主演 / 其他三个键在旧配置与旧导出文件里不存在，读到缺键就是
  /// 空名单，不需要升配置版本。
  static TagKnowledge fromJson(Map<String, dynamic> json) {
    return TagKnowledge._raw(
      _readList(json, 'groups'),
      _readList(json, 'studios'),
      _readList(json, 'directors'),
      _readList(json, 'actors'),
      _readList(json, 'others'),
    );
  }

  static List<String> _readList(Map<String, dynamic> json, String key) {
    final Object? raw = json[key];
    return raw is List
        ? _sanitize(raw.cast<Object?>().whereType<String>())
        : const <String>[];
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
      _listEquals(other.studios, studios) &&
      _listEquals(other.directors, directors) &&
      _listEquals(other.actors, actors) &&
      _listEquals(other.others, others);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(groups),
    Object.hashAll(studios),
    Object.hashAll(directors),
    Object.hashAll(actors),
    Object.hashAll(others),
  );

  @override
  String toString() =>
      'TagKnowledge(${groups.length} groups, ${studios.length} studios, '
      '${directors.length} directors, ${actors.length} actors, '
      '${others.length} others)';
}
