import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/sync_snapshot.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/models/watched_mark.dart';

/// 三路合并的判定表与四个分类的键口径。
///
/// 这张表是整套同步的地基：本地、云端、`base` 各一份，逐键取「变过的那边」。
/// 改 [mergeSnapshots] 之前先把它当成规格读一遍 —— 每加一条分支都要能在这里
/// 找到对应的行。
const Set<SyncCategory> _all = <SyncCategory>{
  SyncCategory.watched,
  SyncCategory.favorites,
  SyncCategory.tagKnowledge,
  SyncCategory.namingRules,
};

WatchedMark _mark(
  String hash, {
  String label = '',
  int at = 1000,
  int size = 0,
}) {
  return WatchedMark(
    hash: hash,
    markedAt: DateTime.fromMillisecondsSinceEpoch(at),
    label: label,
    sizeBytes: size,
  );
}

SyncSnapshot _snapshot({
  Set<SyncCategory> categories = _all,
  List<WatchedMark> watched = const <WatchedMark>[],
  List<String> favorites = const <String>[],
  TagKnowledge tagKnowledge = const TagKnowledge(),
  NamingRules namingRules = const NamingRules(),
  int revision = 0,
}) {
  return SyncSnapshot(
    categories: categories,
    watched: watched,
    favorites: favorites,
    tagKnowledge: tagKnowledge,
    namingRules: namingRules,
    revision: revision,
  );
}

SyncMergeResult _merge({
  SyncSnapshot? base,
  required SyncSnapshot local,
  required SyncSnapshot remote,
}) {
  return mergeSnapshots(
    base: base,
    local: local,
    remote: remote,
    categories: _all,
  );
}

void main() {
  group('判定表 (以收藏为集合键)', () {
    test('本地新增：base 空、云端没有', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(favorites: <String>['A']),
        remote: _snapshot(),
      );
      expect(result.snapshot.favorites, <String>['A']);
      expect(result.conflicts, 0);
    });

    test('云端新增：base 空、本地没有', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(),
        remote: _snapshot(favorites: <String>['A']),
      );
      expect(result.snapshot.favorites, <String>['A']);
    });

    test('两边各加各的：取并集', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(favorites: <String>['A']),
        remote: _snapshot(favorites: <String>['B']),
      );
      expect(result.snapshot.favorites, <String>['A', 'B']);
    });

    test('本地删除会传播到云端那份', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(favorites: <String>['A']),
        local: _snapshot(),
        remote: _snapshot(favorites: <String>['A']),
      );
      expect(result.snapshot.favorites, isEmpty);
      expect(result.conflicts, 0);
    });

    test('云端删除会传播到本地', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(favorites: <String>['A']),
        local: _snapshot(favorites: <String>['A']),
        remote: _snapshot(),
      );
      expect(result.snapshot.favorites, isEmpty);
    });

    test('两边都删', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(favorites: <String>['A']),
        local: _snapshot(),
        remote: _snapshot(),
      );
      expect(result.snapshot.favorites, isEmpty);
    });

    test('两边各删一条不同的：两条删除都生效', () {
      // 逐键看：A 是「云端删了、本地没动」→ 删；B 是「本地删了、云端没动」→ 删。
      final SyncMergeResult result = _merge(
        base: _snapshot(favorites: <String>['A', 'B']),
        local: _snapshot(favorites: <String>['A']),
        remote: _snapshot(favorites: <String>['B']),
      );
      expect(result.snapshot.favorites, isEmpty);
    });

    test('两边各加一条：两条新增都留下', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(favorites: <String>['A']),
        local: _snapshot(favorites: <String>['A', 'B']),
        remote: _snapshot(favorites: <String>['A', 'C']),
      );
      expect(result.snapshot.favorites, <String>['A', 'B', 'C']);
    });
  });

  group('判定表 (以观看标记的值为可变字段)', () {
    test('只有本地改了值：取本地', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(watched: <WatchedMark>[_mark('h1', label: '旧')]),
        local: _snapshot(watched: <WatchedMark>[_mark('h1', label: '本地')]),
        remote: _snapshot(watched: <WatchedMark>[_mark('h1', label: '旧')]),
      );
      expect(result.snapshot.watched.single.label, '本地');
      expect(result.conflicts, 0);
    });

    test('只有云端改了值：取云端', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(watched: <WatchedMark>[_mark('h1', label: '旧')]),
        local: _snapshot(watched: <WatchedMark>[_mark('h1', label: '旧')]),
        remote: _snapshot(watched: <WatchedMark>[_mark('h1', label: '云端')]),
      );
      expect(result.snapshot.watched.single.label, '云端');
      expect(result.conflicts, 0);
    });

    test('两边都改了同一个值：保留本地并计数', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(watched: <WatchedMark>[_mark('h1', label: '旧')]),
        local: _snapshot(watched: <WatchedMark>[_mark('h1', label: '本地')]),
        remote: _snapshot(watched: <WatchedMark>[_mark('h1', label: '云端')]),
      );
      expect(result.snapshot.watched.single.label, '本地');
      expect(result.conflicts, 1);
    });

    test('首次同步 (无 base) 两边值不同：保留本地，但不算冲突', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(watched: <WatchedMark>[_mark('h1', label: '本地')]),
        remote: _snapshot(watched: <WatchedMark>[_mark('h1', label: '云端')]),
      );
      expect(result.snapshot.watched.single.label, '本地');
      expect(result.conflicts, 0);
    });

    test('输出顺序是本地顺序 + 只在云端出现的那些', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(watched: <WatchedMark>[_mark('b'), _mark('a')]),
        remote: _snapshot(watched: <WatchedMark>[_mark('a'), _mark('c')]),
      );
      expect(
        result.snapshot.watched.map((WatchedMark mark) => mark.hash),
        <String>['b', 'a', 'c'],
      );
    });
  });

  group('命名规则 (逐字段)', () {
    const NamingRules custom = NamingRules(
      premierePattern: r'^(\d{4})$',
      titleSplit: TitleSplitPolicy.off,
    );

    test('只有本地改：取本地', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(),
        local: _snapshot(namingRules: custom),
        remote: _snapshot(),
      );
      expect(result.snapshot.namingRules, custom);
      expect(result.conflicts, 0);
    });

    test('两边改不同字段：各取各的', () {
      const NamingRules remote = NamingRules(titleSplit: TitleSplitPolicy.off);
      final SyncMergeResult result = _merge(
        base: _snapshot(),
        local: _snapshot(
          namingRules: const NamingRules(premierePattern: r'^(\d{4})$'),
        ),
        remote: _snapshot(namingRules: remote),
      );
      expect(result.snapshot.namingRules.premierePattern, r'^(\d{4})$');
      expect(result.snapshot.namingRules.titleSplit, TitleSplitPolicy.off);
      expect(result.conflicts, 0);
    });

    test('两边改同一字段：保留本地并计数', () {
      final SyncMergeResult result = _merge(
        base: _snapshot(),
        local: _snapshot(
          namingRules: const NamingRules(
            titleSplit: TitleSplitPolicy.matchOnly,
          ),
        ),
        remote: _snapshot(
          namingRules: const NamingRules(titleSplit: TitleSplitPolicy.off),
        ),
      );
      expect(
        result.snapshot.namingRules.titleSplit,
        TitleSplitPolicy.matchOnly,
      );
      expect(result.conflicts, 1);
    });
  });

  group('标签知识', () {
    test('按「组 + 归一化标签」比：同名不同组各算一条', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(
          tagKnowledge: const TagKnowledge(groups: <String>['ABC']),
        ),
        remote: _snapshot(
          tagKnowledge: const TagKnowledge(studios: <String>['ABC']),
        ),
      );
      expect(result.snapshot.tagKnowledge.groups, <String>['ABC']);
      expect(result.snapshot.tagKnowledge.studios, <String>['ABC']);
    });

    test('大小写不同的同名标签按一条合并，保留先出现的那份写法', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(
          tagKnowledge: const TagKnowledge(groups: <String>['ABC']),
        ),
        remote: _snapshot(
          tagKnowledge: const TagKnowledge(groups: <String>['abc']),
        ),
      );
      expect(result.snapshot.tagKnowledge.groups, <String>['ABC']);
    });
  });

  group('分类开关', () {
    test('本地没同步的分类原样透传云端那份', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(
          categories: const <SyncCategory>{SyncCategory.watched},
        ),
        remote: _snapshot(
          categories: const <SyncCategory>{
            SyncCategory.watched,
            SyncCategory.tagKnowledge,
          },
          tagKnowledge: const TagKnowledge(groups: <String>['云端']),
        ),
      );
      expect(
        result.snapshot.categories,
        containsAll(<SyncCategory>[
          SyncCategory.watched,
          SyncCategory.tagKnowledge,
        ]),
      );
      expect(result.snapshot.tagKnowledge.groups, <String>['云端']);
    });

    test('本地关掉某分类后，云端删掉的条目不会被本地「补回来」', () {
      final SyncMergeResult result = _merge(
        // base 里有标签，本地这次没启用标签，云端也已经把它清空了。
        base: _snapshot(
          tagKnowledge: const TagKnowledge(groups: <String>['旧']),
        ),
        local: _snapshot(
          categories: const <SyncCategory>{SyncCategory.watched},
        ),
        remote: _snapshot(
          categories: const <SyncCategory>{
            SyncCategory.watched,
            SyncCategory.tagKnowledge,
          },
        ),
      );
      expect(result.snapshot.tagKnowledge.groups, isEmpty);
    });

    test('两边都没有的分类不写进结果', () {
      final SyncMergeResult result = _merge(
        local: _snapshot(
          categories: const <SyncCategory>{SyncCategory.watched},
        ),
        remote: _snapshot(
          categories: const <SyncCategory>{SyncCategory.watched},
        ),
      );
      expect(result.snapshot.categories, <SyncCategory>{SyncCategory.watched});
    });
  });

  group('内容比较', () {
    test('顺序不同不算内容变化', () {
      final SyncSnapshot a = _snapshot(favorites: <String>['A', 'B']);
      final SyncSnapshot b = _snapshot(favorites: <String>['b', 'a']);
      expect(sameContent(a, b, _all), isTrue);
    });

    test('标记的说明文字变了算内容变化', () {
      final SyncSnapshot a = _snapshot(
        watched: <WatchedMark>[_mark('h1', label: '旧')],
      );
      final SyncSnapshot b = _snapshot(
        watched: <WatchedMark>[_mark('h1', label: '新')],
      );
      expect(sameContent(a, b, _all), isFalse);
    });

    test('一边没有某个分类时算内容变化', () {
      final SyncSnapshot a = _snapshot(
        categories: const <SyncCategory>{SyncCategory.watched},
      );
      final SyncSnapshot b = _snapshot();
      expect(sameContent(a, b, _all), isFalse);
    });
  });
}
