import 'package:flutter/foundation.dart';

/// 目录名标签的归类名单：命中名单的 `[...]` 片段会被识别为
/// 压制 / 字幕组或制作公司，名单之外的仍按常见关键词推断。
///
/// 名单可在设置里增删；配置文件里保存的是完整生效名单 (含增删结果)，
/// 因此应用升级带来的内置名单变化不会覆盖用户的修改，
/// 「恢复默认」可随时回到内置名单。
@immutable
class TagKnowledge {
  const TagKnowledge({
    this.groups = defaultGroups,
    this.studios = defaultStudios,
  });

  /// 内置的压制 / 字幕组名单，展示用原始大小写，比较时归一化。
  static const List<String> defaultGroups = <String>[
    'VCB-Studio',
    'Snow-Raws',
    'NC-Raws',
    'Saio-Raws',
    'UHa-Wings',
    'Sakurato',
    'MagicStar',
    'LoliHouse',
    'Nekomoe Kissaten',
    'Moozzi2',
    'Beatrice-Raws',
    'LittleBakas',
    'Airota',
    'Kitauji',
    'JSUM',
    'Seed-Raws',
    'Ohys-Raws',
    'Judas',
    'Anime4K',
    'Skymoon-Raws',
    'Philosophy-Raws',
    'Sergey-Raws',
    'Kosi-Raws',
  ];

  /// 内置的制作公司名单。
  static const List<String> defaultStudios = <String>[
    'TRIGGER',
    'GAINAX',
    'MAPPA',
    'MADHOUSE',
    'J.C.Staff',
    'JCStaff',
    'A-1 Pictures',
    'A1 Pictures',
    'WIT Studio',
    'CloverWorks',
    'Bones',
    'ufotable',
    'Kyoto Animation',
    'Studio Ghibli',
    'SUNRISE',
    'Production I.G',
    'SHAFT',
    'P.A. Works',
    'PAWorks',
    'Doga Kobo',
    'Silver Link',
    'White Fox',
    'Kinema Citrus',
    'Lerche',
    "Brain's Base",
    'Brains Base',
    'Zexcs',
    'feel.',
    '8bit',
    'Diomedéa',
    'G.CMay',
    'GoHands',
    'Bandai Namco Pictures',
    'Toei Animation',
    'Tatsunoko',
    'Pierrot',
    'Satelight',
    'XEBEC',
    'GONZO',
    'Manglobe',
    'Artland',
    'Asread',
    'NOMAD',
    'Hal Film Maker',
  ];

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

  /// 名单是否与内置默认完全一致，用于决定「恢复默认」按钮的可用状态。
  bool get isDefault =>
      _listEquals(groups, defaultGroups) &&
      _listEquals(studios, defaultStudios);

  TagKnowledge copyWith({List<String>? groups, List<String>? studios}) {
    return TagKnowledge._raw(groups ?? this.groups, studios ?? this.studios);
  }

  /// 清理后构造：去首尾空白、丢掉空串、按归一化键去重，保持原顺序。
  factory TagKnowledge.sanitized({
    List<String> groups = defaultGroups,
    List<String> studios = defaultStudios,
  }) {
    return TagKnowledge._raw(_sanitize(groups), _sanitize(studios));
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'groups': <String>[...groups],
    'studios': <String>[...studios],
  };

  /// 某个键缺失时该项退回内置默认；键存在但内容非法的条目被清理掉。
  static TagKnowledge fromJson(Map<String, dynamic> json) {
    final Object? rawGroups = json['groups'];
    final Object? rawStudios = json['studios'];
    return TagKnowledge._raw(
      rawGroups is List
          ? _sanitize(rawGroups.cast<Object?>().whereType<String>())
          : defaultGroups,
      rawStudios is List
          ? _sanitize(rawStudios.cast<Object?>().whereType<String>())
          : defaultStudios,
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
