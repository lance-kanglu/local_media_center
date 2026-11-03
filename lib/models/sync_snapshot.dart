import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/settings_store.dart';
import 'naming_rules.dart';
import 'tag_knowledge.dart';
import 'watched_mark.dart';

/// 可以同步的四类配置与记录。
///
/// 媒体库、播放器、排序与首页统计**不在**这里：它们本来就是「这台设备自己的
/// 事情」，跨设备同步只会把两边的差异搅在一起。`recent` (播放记录) 也不在 ——
/// 它记的是绝对路径，换一台设备就指不到同一个文件。
enum SyncCategory {
  watched('watched', '观看标记', '已看完的分集，按视频内容指纹识别，换设备也能对上'),
  favorites('favorites', '收藏', '收藏的作品，按「年份|标题」识别，重扫或换设备都不丢'),
  tagKnowledge('tagKnowledge', '标签知识', '制作公司 / 压制组 / 导演 / 主演 / 其他名单'),
  namingRules('namingRules', '匹配规则', '目录名与文件名的解析判据');

  const SyncCategory(this.wireName, this.label, this.description);

  /// 写进快照 `categories` 的键名。
  ///
  /// 不叫 `name` 是因为枚举自带一个 `name` (就是常量名)，同名会编译不过；两者
  /// 现在恰好一致，但它们是两件事，以后改文件名不影响线上的键名。
  final String wireName;

  /// 设置页里的开关标题。
  final String label;

  /// 设置页里的开关说明。
  final String description;

  static SyncCategory? fromWire(String value) {
    for (final SyncCategory category in SyncCategory.values) {
      if (category.wireName == value) {
        return category;
      }
    }
    return null;
  }
}

/// 快照内容不是本应用认识的格式 (或来自更新版本) 时抛出。
class SyncFormatException implements Exception {
  const SyncFormatException(this.message);

  /// 面向用户的说明，可以直接显示在状态行上。
  final String message;

  @override
  String toString() => message;
}

/// 一份同步快照：云端 `config.json` 与每个历史版本的内容。
///
/// 这里只做「结构 + 序列化 + 合并」，不碰任何 I/O；读写由 `SyncStore` 与
/// `SyncEngine` 负责。
@immutable
class SyncSnapshot {
  const SyncSnapshot({
    required this.categories,
    this.watched = const <WatchedMark>[],
    this.favorites = const <String>[],
    this.tagKnowledge = const TagKnowledge(),
    this.namingRules = const NamingRules(),
    this.revision = 0,
    this.updatedAt,
    this.device = '',
  });

  /// 载荷格式版本。改语义时加 1，读到更大的版本一律拒绝。
  static const int schemaVersion = 1;

  /// 写在 `app` 字段里的应用标识，用来挡住「把别的文件指成了同步文件」。
  static const String appId = 'local_media_center';

  /// 这份载荷里**确实带着数据**的分类。
  ///
  /// 关掉的分类不在这里 —— 读的一方据此区分「这台设备没同步它」与「它被清空了」。
  final Set<SyncCategory> categories;

  final List<WatchedMark> watched;
  final List<String> favorites;
  final TagKnowledge tagKnowledge;
  final NamingRules namingRules;

  /// 只用于展示与版本文件名，不参与正确性判断。
  final int revision;

  /// 只用于展示。
  final DateTime? updatedAt;

  /// 生成这份快照的设备短 id。
  final String device;

  bool has(SyncCategory category) => categories.contains(category);

  /// 从当前配置里取出一份待上传的快照，只带上 [categories] 里启用的分类。
  factory SyncSnapshot.fromSettings(
    AppSettings settings,
    Set<SyncCategory> categories,
  ) {
    final bool watched = categories.contains(SyncCategory.watched);
    return SyncSnapshot(
      categories: Set<SyncCategory>.unmodifiable(categories),
      watched: watched
          ? List<WatchedMark>.unmodifiable(settings.watched)
          : const <WatchedMark>[],
      favorites: categories.contains(SyncCategory.favorites)
          ? List<String>.unmodifiable(settings.favorites)
          : const <String>[],
      tagKnowledge: categories.contains(SyncCategory.tagKnowledge)
          ? settings.tagKnowledge
          : const TagKnowledge(),
      namingRules: categories.contains(SyncCategory.namingRules)
          ? settings.namingRules
          : const NamingRules(),
    );
  }

  /// 盖上传时的时间戳与版本号 (合并完、写云端之前调用)。
  SyncSnapshot stamped({
    required int revision,
    required DateTime at,
    required String device,
  }) {
    return SyncSnapshot(
      categories: categories,
      watched: watched,
      favorites: favorites,
      tagKnowledge: tagKnowledge,
      namingRules: namingRules,
      revision: revision,
      updatedAt: at,
      device: device,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'schema': schemaVersion,
      'app': appId,
      'revision': revision,
      'updatedAt': (updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
          .millisecondsSinceEpoch,
      'device': device,
      // 按枚举顺序写，手看 JSON 时与界面上的顺序一致。
      'categories': <String>[
        for (final SyncCategory category in SyncCategory.values)
          if (categories.contains(category)) category.wireName,
      ],
      if (categories.contains(SyncCategory.watched))
        'watched': <Map<String, dynamic>>[
          for (final WatchedMark mark in watched) mark.toJson(),
        ],
      if (categories.contains(SyncCategory.favorites))
        'favorites': <String>[...favorites],
      if (categories.contains(SyncCategory.tagKnowledge))
        'tagKnowledge': tagKnowledge.toJson(),
      if (categories.contains(SyncCategory.namingRules))
        'namingRules': namingRules.toJson(),
    };
  }

  /// 紧凑编码 (不带缩进)：64 份历史版本按缩进排版会白白胀大一倍。
  String encode() => jsonEncode(toJson());

  static SyncSnapshot decode(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const SyncFormatException('云端文件不是合法的 JSON');
    }
    if (decoded is! Map) {
      throw const SyncFormatException('云端文件内容不是 JSON 对象');
    }
    return SyncSnapshot.fromJson(Map<String, dynamic>.from(decoded));
  }

  /// 容错读取：坏掉的分类整类跳过，不拖垮整份快照。
  ///
  /// `categories` 以**真的读到数据**为准 —— 声明了却没有数据键的分类按「没同步
  /// 它」处理，绝不能当成「它是空的」，否则一次手改就会把云端的记录清空。
  static SyncSnapshot fromJson(Map<String, dynamic> json) {
    final Object? rawSchema = json['schema'];
    if (rawSchema is num && rawSchema.toInt() > schemaVersion) {
      throw SyncFormatException(
        '云端快照来自更新的版本 (schema ${rawSchema.toInt()})，请先升级应用',
      );
    }
    final Object? rawApp = json['app'];
    if (rawApp is String && rawApp.isNotEmpty && rawApp != appId) {
      throw SyncFormatException('这不是本应用的同步文件 (app = $rawApp)');
    }

    final Set<SyncCategory> declared = <SyncCategory>{};
    final Object? rawCategories = json['categories'];
    if (rawCategories is List) {
      for (final Object? item in rawCategories) {
        if (item is String) {
          final SyncCategory? category = SyncCategory.fromWire(item);
          if (category != null) {
            declared.add(category);
          }
        }
      }
    }

    final Set<SyncCategory> present = <SyncCategory>{
      if (json['watched'] is List) SyncCategory.watched,
      if (json['favorites'] is List) SyncCategory.favorites,
      if (json['tagKnowledge'] is Map) SyncCategory.tagKnowledge,
      if (json['namingRules'] is Map) SyncCategory.namingRules,
    };

    final Object? rawRevision = json['revision'];
    final Object? rawUpdatedAt = json['updatedAt'];
    final Object? rawDevice = json['device'];

    return SyncSnapshot(
      // 没写 `categories` 的手改文件按「数据键」推断；写了就取交集。
      categories: Set<SyncCategory>.unmodifiable(
        declared.isEmpty ? present : declared.intersection(present),
      ),
      watched: _readWatched(json['watched']),
      favorites: _readFavorites(json['favorites']),
      tagKnowledge: json['tagKnowledge'] is Map
          ? TagKnowledge.fromJson(
              Map<String, dynamic>.from(json['tagKnowledge'] as Map),
            )
          : const TagKnowledge(),
      namingRules: json['namingRules'] is Map
          ? NamingRules.fromJson(
              Map<String, dynamic>.from(json['namingRules'] as Map),
            )
          : const NamingRules(),
      revision: rawRevision is num ? rawRevision.toInt() : 0,
      updatedAt: rawUpdatedAt is num
          ? DateTime.fromMillisecondsSinceEpoch(rawUpdatedAt.toInt())
          : null,
      device: rawDevice is String ? rawDevice : '',
    );
  }

  static List<WatchedMark> _readWatched(Object? raw) {
    if (raw is! List) {
      return const <WatchedMark>[];
    }
    final List<WatchedMark> marks = <WatchedMark>[];
    final Set<String> seen = <String>{};
    for (final Object? item in raw) {
      if (item is! Map) {
        continue;
      }
      final WatchedMark? mark = WatchedMark.fromJson(
        Map<String, dynamic>.from(item),
      );
      // 指纹是身份：重复的只留第一条 (与 AppSettings 读配置的口径一致)。
      if (mark != null && seen.add(mark.hash)) {
        marks.add(mark);
      }
    }
    return List<WatchedMark>.unmodifiable(marks);
  }

  static List<String> _readFavorites(Object? raw) {
    if (raw is! List) {
      return const <String>[];
    }
    final List<String> favorites = <String>[];
    final Set<String> seen = <String>{};
    for (final Object? item in raw) {
      if (item is String && item.isNotEmpty && seen.add(item)) {
        favorites.add(item);
      }
    }
    return List<String>.unmodifiable(favorites);
  }
}

/// 两份快照在 [categories] 这些分类上的内容是否一致。
///
/// **按语义比，不按字节比**：标记与收藏是集合 (顺序不算变化)，标签名单按
/// 「组 + 归一化标签」的成员关系比，规则按字段比。否则两台设备内容一样、列表
/// 顺序不同，就会互相触发上传。
bool sameContent(SyncSnapshot a, SyncSnapshot b, Set<SyncCategory> categories) {
  for (final SyncCategory category in categories) {
    if (a.has(category) != b.has(category)) {
      return false;
    }
    if (!a.has(category)) {
      continue;
    }
    switch (category) {
      case SyncCategory.watched:
        if (!_sameMarks(a.watched, b.watched)) {
          return false;
        }
      case SyncCategory.favorites:
        if (!_sameStrings(a.favorites, b.favorites)) {
          return false;
        }
      case SyncCategory.tagKnowledge:
        if (!_sameTags(a.tagKnowledge, b.tagKnowledge)) {
          return false;
        }
      case SyncCategory.namingRules:
        if (a.namingRules != b.namingRules) {
          return false;
        }
    }
  }
  return true;
}

/// 三路合并的结果。
@immutable
class SyncMergeResult {
  const SyncMergeResult({required this.snapshot, required this.conflicts});

  final SyncSnapshot snapshot;

  /// 两边改了同一个键的值、且不一致的次数。合并时一律保留本地，这个数只用于
  /// 在界面上说明「有几项没听云端的」。
  final int conflicts;
}

/// 三路合并：本地、云端、上次同步时的基准 (base) 各一份，逐键取「变过的那边」。
///
/// 判定顺序是这套设计的地基，四个分类共用同一套：
///
/// ```
/// if (local == remote)      -> local
/// else if (local == base)   -> remote
/// else if (remote == base)  -> local
/// else                      -> local   (真冲突，保留本地)
/// ```
///
/// 删除天然会传播 (「这个键不在」本身就是一个可比较的值)，不需要墓碑记录。
/// [base] 为空 (首次同步、或 `sync_state.json` 丢了) 时退化成并集，什么都不会删。
SyncMergeResult mergeSnapshots({
  required SyncSnapshot? base,
  required SyncSnapshot local,
  required SyncSnapshot remote,
  required Set<SyncCategory> categories,
}) {
  int conflicts = 0;
  void conflict() => conflicts++;

  // 启用的分类 ∪ 云端已有的分类：关掉的分类原样透传云端那份，否则一台关了就
  // 会把它从云端抹掉。两边都没有数据的分类不写进去 —— 「没同步它」与「它是空
  // 的」是两件事，混了就会在别的设备上被当成删除。
  final Set<SyncCategory> mergedCategories = <SyncCategory>{
    for (final SyncCategory category in categories)
      if (local.has(category) || remote.has(category)) category,
    ...remote.categories,
  };

  /// 两边都带这个分类、且基准也带它时返回 [base]；否则返回 null，合并退化成
  /// 并集，不推断任何删除。
  SyncSnapshot? baseFor(SyncCategory category) =>
      base != null && base.has(category) ? base : null;

  /// 真冲突只在基准存在时才算：首次同步 (base 为空) 时两边都有的标量值不同，
  /// 按「保留本地」处理就够了，报成冲突只会吓用户一跳。
  void Function() conflictFor(SyncCategory category) =>
      baseFor(category) == null ? _noConflict : conflict;

  // 一边没有这个分类 = 那边没在同步它，直接取另一边的整份，不参与逐键比较。
  List<WatchedMark> pickWatched() {
    if (!local.has(SyncCategory.watched)) {
      return remote.watched;
    }
    if (!remote.has(SyncCategory.watched)) {
      return local.watched;
    }
    return _mergeWatched(
      base: baseFor(SyncCategory.watched),
      local: local,
      remote: remote,
      onConflict: conflictFor(SyncCategory.watched),
    );
  }

  List<String> pickFavorites() {
    if (!local.has(SyncCategory.favorites)) {
      return remote.favorites;
    }
    if (!remote.has(SyncCategory.favorites)) {
      return local.favorites;
    }
    return _mergeFavorites(
      base: baseFor(SyncCategory.favorites),
      local: local,
      remote: remote,
      onConflict: conflictFor(SyncCategory.favorites),
    );
  }

  TagKnowledge pickTagKnowledge() {
    if (!local.has(SyncCategory.tagKnowledge)) {
      return remote.tagKnowledge;
    }
    if (!remote.has(SyncCategory.tagKnowledge)) {
      return local.tagKnowledge;
    }
    return _mergeTagKnowledge(
      base: baseFor(SyncCategory.tagKnowledge),
      local: local,
      remote: remote,
      onConflict: conflictFor(SyncCategory.tagKnowledge),
    );
  }

  NamingRules pickNamingRules() {
    if (!local.has(SyncCategory.namingRules)) {
      return remote.namingRules;
    }
    if (!remote.has(SyncCategory.namingRules)) {
      return local.namingRules;
    }
    return _mergeNamingRules(
      base: baseFor(SyncCategory.namingRules),
      local: local,
      remote: remote,
      onConflict: conflictFor(SyncCategory.namingRules),
    );
  }

  final SyncSnapshot merged = SyncSnapshot(
    categories: Set<SyncCategory>.unmodifiable(mergedCategories),
    watched: mergedCategories.contains(SyncCategory.watched)
        ? pickWatched()
        : const <WatchedMark>[],
    favorites: mergedCategories.contains(SyncCategory.favorites)
        ? pickFavorites()
        : const <String>[],
    tagKnowledge: mergedCategories.contains(SyncCategory.tagKnowledge)
        ? pickTagKnowledge()
        : const TagKnowledge(),
    namingRules: mergedCategories.contains(SyncCategory.namingRules)
        ? pickNamingRules()
        : const NamingRules(),
    revision: <int>[
      local.revision,
      remote.revision,
      base?.revision ?? 0,
    ].reduce((int a, int b) => a > b ? a : b),
  );

  return SyncMergeResult(snapshot: merged, conflicts: conflicts);
}

List<WatchedMark> _mergeWatched({
  required SyncSnapshot? base,
  required SyncSnapshot local,
  required SyncSnapshot remote,
  required void Function() onConflict,
}) {
  final Map<String, WatchedMark> fromBase = _marksByHash(base?.watched);
  final Map<String, WatchedMark> fromLocal = _marksByHash(local.watched);
  final Map<String, WatchedMark> fromRemote = _marksByHash(remote.watched);

  final List<String> order = <String>[
    ...fromLocal.keys,
    for (final String hash in fromRemote.keys)
      if (!fromLocal.containsKey(hash)) hash,
  ];

  final List<WatchedMark> merged = <WatchedMark>[];
  for (final String hash in order) {
    final WatchedMark? localValue = fromLocal[hash];
    final WatchedMark? remoteValue = fromRemote[hash];
    final WatchedMark? baseValue = fromBase[hash];

    if (localValue != null &&
        remoteValue != null &&
        _sameMark(localValue, remoteValue)) {
      merged.add(localValue);
      continue;
    }
    if (_sameMarkOrBothMissing(localValue, baseValue)) {
      if (remoteValue != null) {
        merged.add(remoteValue);
      }
      continue;
    }
    if (_sameMarkOrBothMissing(remoteValue, baseValue)) {
      if (localValue != null) {
        merged.add(localValue);
      }
      continue;
    }
    onConflict();
    if (localValue != null) {
      merged.add(localValue);
    }
  }
  return List<WatchedMark>.unmodifiable(merged);
}

List<String> _mergeFavorites({
  required SyncSnapshot? base,
  required SyncSnapshot local,
  required SyncSnapshot remote,
  required void Function() onConflict,
}) {
  return _mergeStringSet(
    base: base?.favorites,
    local: local.favorites,
    remote: remote.favorites,
    onConflict: onConflict,
  );
}

TagKnowledge _mergeTagKnowledge({
  required SyncSnapshot? base,
  required SyncSnapshot local,
  required SyncSnapshot remote,
  required void Function() onConflict,
}) {
  return TagKnowledge.sanitized(
    groups: _mergeStringSet(
      base: base?.tagKnowledge.groups,
      local: local.tagKnowledge.groups,
      remote: remote.tagKnowledge.groups,
      onConflict: onConflict,
    ),
    studios: _mergeStringSet(
      base: base?.tagKnowledge.studios,
      local: local.tagKnowledge.studios,
      remote: remote.tagKnowledge.studios,
      onConflict: onConflict,
    ),
    directors: _mergeStringSet(
      base: base?.tagKnowledge.directors,
      local: local.tagKnowledge.directors,
      remote: remote.tagKnowledge.directors,
      onConflict: onConflict,
    ),
    actors: _mergeStringSet(
      base: base?.tagKnowledge.actors,
      local: local.tagKnowledge.actors,
      remote: remote.tagKnowledge.actors,
      onConflict: onConflict,
    ),
    others: _mergeStringSet(
      base: base?.tagKnowledge.others,
      local: local.tagKnowledge.others,
      remote: remote.tagKnowledge.others,
      onConflict: onConflict,
    ),
  );
}

NamingRules _mergeNamingRules({
  required SyncSnapshot? base,
  required SyncSnapshot local,
  required SyncSnapshot remote,
  required void Function() onConflict,
}) {
  final Map<String, dynamic> fromBase =
      base?.namingRules.toJson() ?? <String, dynamic>{};
  final Map<String, dynamic> fromLocal = local.namingRules.toJson();
  final Map<String, dynamic> fromRemote = remote.namingRules.toJson();

  final Map<String, dynamic> merged = <String, dynamic>{};
  final Set<String> keys = <String>{...fromLocal.keys, ...fromRemote.keys};

  for (final String key in keys) {
    final Object? localValue = fromLocal[key];
    final Object? remoteValue = fromRemote[key];
    final Object? baseValue = fromBase[key];

    if (_sameJson(localValue, remoteValue)) {
      merged[key] = localValue;
    } else if (_sameJson(localValue, baseValue)) {
      merged[key] = remoteValue;
    } else if (_sameJson(remoteValue, baseValue)) {
      merged[key] = localValue;
    } else {
      onConflict();
      merged[key] = localValue;
    }
  }
  return NamingRules.fromJson(merged);
}

/// 字符串集合的三路合并：键是归一化后的值，值是原样显示的文本。
///
/// 标签名单与收藏共用 (收藏的键就是值本身)。输出顺序是「本地顺序 + 只在云端
/// 出现的按云端顺序追加」，两台设备不会因为顺序不同而反复对传。
List<String> _mergeStringSet({
  required List<String>? base,
  required List<String> local,
  required List<String> remote,
  required void Function() onConflict,
}) {
  Map<String, String> keyed(List<String>? values) {
    return <String, String>{
      for (final String value in values ?? const <String>[])
        if (TagKnowledge.normalize(value).isNotEmpty)
          TagKnowledge.normalize(value): value,
    };
  }

  final Map<String, String> fromBase = keyed(base);
  final Map<String, String> fromLocal = keyed(local);
  final Map<String, String> fromRemote = keyed(remote);

  final List<String> order = <String>[
    ...fromLocal.keys,
    for (final String key in fromRemote.keys)
      if (!fromLocal.containsKey(key)) key,
  ];

  final List<String> merged = <String>[];
  for (final String key in order) {
    final String? localValue = fromLocal[key];
    final String? remoteValue = fromRemote[key];
    final String? baseValue = fromBase[key];

    if (localValue != null &&
        remoteValue != null &&
        localValue == remoteValue) {
      merged.add(localValue);
      continue;
    }
    if (localValue == baseValue) {
      if (remoteValue != null) {
        merged.add(remoteValue);
      }
      continue;
    }
    if (remoteValue == baseValue) {
      if (localValue != null) {
        merged.add(localValue);
      }
      continue;
    }
    onConflict();
    if (localValue != null) {
      merged.add(localValue);
    }
  }
  return List<String>.unmodifiable(merged);
}

/// 两份快照的差异，用于「同步后提示」与「恢复历史版本前的预览」。
@immutable
class SyncDiff {
  const SyncDiff({this.added = 0, this.removed = 0, this.changed = 0});

  final int added;
  final int removed;
  final int changed;

  bool get isEmpty => added == 0 && removed == 0 && changed == 0;

  int get total => added + removed + changed;

  String get summary => '新增 $added 项，删除 $removed 项，修改 $changed 项';
}

/// 从 [from] 变到 [to] 的差异：`added` 是只在 to 里的键，`removed` 是只在 from
/// 里的，`changed` 是两边都有但值不同的。
SyncDiff diffSnapshots(
  SyncSnapshot from,
  SyncSnapshot to,
  Set<SyncCategory> categories,
) {
  int added = 0;
  int removed = 0;
  int changed = 0;

  void compare(Map<String, String> a, Map<String, String> b) {
    for (final MapEntry<String, String> entry in b.entries) {
      final String? before = a[entry.key];
      if (before == null) {
        added++;
      } else if (before != entry.value) {
        changed++;
      }
    }
    for (final String key in a.keys) {
      if (!b.containsKey(key)) {
        removed++;
      }
    }
  }

  for (final SyncCategory category in categories) {
    if (!to.has(category)) {
      continue;
    }
    switch (category) {
      case SyncCategory.watched:
        compare(
          <String, String>{
            for (final WatchedMark mark in from.watched)
              mark.hash:
                  '${mark.markedAt.millisecondsSinceEpoch}|'
                  '${mark.label}|${mark.sizeBytes}',
          },
          <String, String>{
            for (final WatchedMark mark in to.watched)
              mark.hash:
                  '${mark.markedAt.millisecondsSinceEpoch}|'
                  '${mark.label}|${mark.sizeBytes}',
          },
        );
      case SyncCategory.favorites:
        compare(
          <String, String>{for (final String id in from.favorites) id: id},
          <String, String>{for (final String id in to.favorites) id: id},
        );
      case SyncCategory.tagKnowledge:
        compare(_tagIndex(from.tagKnowledge), _tagIndex(to.tagKnowledge));
      case SyncCategory.namingRules:
        compare(
          <String, String>{
            for (final MapEntry<String, dynamic> entry
                in from.namingRules.toJson().entries)
              entry.key: '${entry.value}',
          },
          <String, String>{
            for (final MapEntry<String, dynamic> entry
                in to.namingRules.toJson().entries)
              entry.key: '${entry.value}',
          },
        );
    }
  }

  return SyncDiff(added: added, removed: removed, changed: changed);
}

/// 把快照里的 [categories] 覆盖到本地配置上；没带的分类原样保留。
///
/// 走 `copyWith`，媒体库、播放器、排序这些不同步的字段一点不动。
AppSettings applySnapshot(
  AppSettings current,
  SyncSnapshot snapshot,
  Set<SyncCategory> categories,
) {
  bool take(SyncCategory category) =>
      categories.contains(category) && snapshot.has(category);

  return current.copyWith(
    watched: take(SyncCategory.watched)
        ? List<WatchedMark>.unmodifiable(snapshot.watched)
        : null,
    favorites: take(SyncCategory.favorites)
        ? List<String>.unmodifiable(snapshot.favorites)
        : null,
    tagKnowledge: take(SyncCategory.tagKnowledge)
        ? snapshot.tagKnowledge
        : null,
    namingRules: take(SyncCategory.namingRules) ? snapshot.namingRules : null,
  );
}

Map<String, WatchedMark> _marksByHash(List<WatchedMark>? marks) {
  return <String, WatchedMark>{
    for (final WatchedMark mark in marks ?? const <WatchedMark>[])
      mark.hash: mark,
  };
}

bool _sameMark(WatchedMark a, WatchedMark b) =>
    a.hash == b.hash &&
    a.markedAt.millisecondsSinceEpoch == b.markedAt.millisecondsSinceEpoch &&
    a.label == b.label &&
    a.sizeBytes == b.sizeBytes;

bool _sameMarkOrBothMissing(WatchedMark? a, WatchedMark? b) {
  if (a == null || b == null) {
    return a == null && b == null;
  }
  return _sameMark(a, b);
}

bool _sameMarks(List<WatchedMark> a, List<WatchedMark> b) {
  if (a.length != b.length) {
    return false;
  }
  final Map<String, WatchedMark> left = _marksByHash(a);
  for (final WatchedMark mark in b) {
    final WatchedMark? other = left[mark.hash];
    if (other == null || !_sameMark(other, mark)) {
      return false;
    }
  }
  return true;
}

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) {
    return false;
  }
  final Set<String> left = <String>{
    for (final String value in a) TagKnowledge.normalize(value),
  };
  final Set<String> right = <String>{
    for (final String value in b) TagKnowledge.normalize(value),
  };
  return setEquals(left, right);
}

bool _sameTags(TagKnowledge a, TagKnowledge b) {
  return setEquals(_normalized(a.groups), _normalized(b.groups)) &&
      setEquals(_normalized(a.studios), _normalized(b.studios)) &&
      setEquals(_normalized(a.directors), _normalized(b.directors)) &&
      setEquals(_normalized(a.actors), _normalized(b.actors)) &&
      setEquals(_normalized(a.others), _normalized(b.others));
}

Set<String> _normalized(List<String> values) => <String>{
  for (final String value in values)
    if (TagKnowledge.normalize(value).isNotEmpty) TagKnowledge.normalize(value),
};

Map<String, String> _tagIndex(TagKnowledge knowledge) {
  final Map<String, String> index = <String, String>{};
  void add(String group, List<String> values) {
    for (final String value in values) {
      final String key = TagKnowledge.normalize(value);
      if (key.isNotEmpty) {
        index['$group|$key'] = value;
      }
    }
  }

  add('groups', knowledge.groups);
  add('studios', knowledge.studios);
  add('directors', knowledge.directors);
  add('actors', knowledge.actors);
  add('others', knowledge.others);
  return index;
}

/// 合并退化成并集时用的空冲突回调。
void _noConflict() {}

bool _sameJson(Object? a, Object? b) {
  if (a is List && b is List) {
    return listEquals(a, b);
  }
  return a == b;
}
