import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/models/sync_snapshot.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/models/watched_mark.dart';
import 'package:local_media_center/services/settings_store.dart';

const Set<SyncCategory> _all = <SyncCategory>{
  SyncCategory.watched,
  SyncCategory.favorites,
  SyncCategory.tagKnowledge,
  SyncCategory.namingRules,
};

WatchedMark _mark(String hash, {String label = '', int size = 0}) {
  return WatchedMark(
    hash: hash,
    markedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    label: label,
    sizeBytes: size,
  );
}

SyncSnapshot _snapshot() {
  return SyncSnapshot(
    categories: _all,
    watched: <WatchedMark>[_mark('h1', label: '作品 · 第 1 集', size: 123)],
    favorites: <String>['2016|标题'],
    tagKnowledge: const TagKnowledge(
      groups: <String>['ABC'],
      studios: <String>['Studio'],
    ),
    namingRules: const NamingRules(titleSplit: TitleSplitPolicy.matchOnly),
    revision: 7,
    updatedAt: DateTime.fromMillisecondsSinceEpoch(1762142400000),
    device: '7f3a9c',
  );
}

void main() {
  group('编码与解码', () {
    test('四个分类完整往返', () {
      final SyncSnapshot original = _snapshot();
      final SyncSnapshot decoded = SyncSnapshot.decode(original.encode());

      expect(decoded.categories, original.categories);
      expect(decoded.watched.single.hash, 'h1');
      expect(decoded.watched.single.label, '作品 · 第 1 集');
      expect(decoded.watched.single.sizeBytes, 123);
      expect(decoded.favorites, <String>['2016|标题']);
      expect(decoded.tagKnowledge, original.tagKnowledge);
      expect(decoded.namingRules, original.namingRules);
      expect(decoded.revision, 7);
      expect(decoded.device, '7f3a9c');
      expect(decoded.updatedAt?.millisecondsSinceEpoch, 1762142400000);
    });

    test('只写启用的分类，其余键不出现', () {
      final Map<String, dynamic> json = SyncSnapshot.fromSettings(
        const AppSettings(favorites: <String>['A']),
        const <SyncCategory>{SyncCategory.favorites},
      ).toJson();

      expect(json['categories'], <String>['favorites']);
      expect(json.containsKey('watched'), isFalse);
      expect(json.containsKey('tagKnowledge'), isFalse);
      expect(json.containsKey('namingRules'), isFalse);
      expect(json['favorites'], <String>['A']);
    });

    test('启用的分类即使为空也写出来', () {
      final Map<String, dynamic> json = SyncSnapshot.fromSettings(
        const AppSettings(),
        const <SyncCategory>{SyncCategory.watched},
      ).toJson();

      expect(json['watched'], isEmpty);
      expect(SyncSnapshot.fromJson(json).has(SyncCategory.watched), isTrue);
    });

    test('更新版本的快照直接拒绝', () {
      expect(
        () => SyncSnapshot.decode('{"schema":2,"app":"local_media_center"}'),
        throwsA(isA<SyncFormatException>()),
      );
    });

    test('别的应用的文件直接拒绝', () {
      expect(
        () => SyncSnapshot.decode('{"schema":1,"app":"other_app"}'),
        throwsA(isA<SyncFormatException>()),
      );
    });

    test('不是 JSON 时报格式错误', () {
      expect(
        () => SyncSnapshot.decode('<html>404</html>'),
        throwsA(isA<SyncFormatException>()),
      );
    });
  });

  group('容错读取', () {
    test('声明了却没有数据键的分类按「没同步它」处理', () {
      final SyncSnapshot snapshot = SyncSnapshot.fromJson(<String, dynamic>{
        'schema': 1,
        'categories': <String>['watched', 'favorites'],
        'favorites': <String>[],
      });

      expect(snapshot.has(SyncCategory.watched), isFalse);
      expect(snapshot.has(SyncCategory.favorites), isTrue);
    });

    test('没写 categories 的手改文件按数据键推断', () {
      final SyncSnapshot snapshot = SyncSnapshot.fromJson(<String, dynamic>{
        'schema': 1,
        'watched': <Object?>[],
      });

      expect(snapshot.categories, <SyncCategory>{SyncCategory.watched});
    });

    test('坏条目逐条跳过，不拖垮整份', () {
      final SyncSnapshot snapshot = SyncSnapshot.fromJson(<String, dynamic>{
        'schema': 1,
        'categories': <String>['watched', 'favorites'],
        'watched': <Object?>[
          <String, dynamic>{'hash': 'h1'},
          <String, dynamic>{'nope': true},
          'bad',
          <String, dynamic>{'hash': 'h1', 'label': '重复的'},
        ],
        'favorites': <Object?>['A', 'A', '', 3],
      });

      expect(snapshot.watched.length, 1);
      expect(snapshot.watched.single.label, '');
      expect(snapshot.favorites, <String>['A']);
    });
  });

  group('应用到本地配置', () {
    const AppSettings current = AppSettings(
      libraries: <LibraryConfig>[LibraryConfig(path: r'D:\Media')],
      playerKind: PlayerKind.system,
      mpvPath: r'C:\mpv.exe',
      favorites: <String>['旧收藏'],
      watched: <WatchedMark>[],
      tagKnowledge: TagKnowledge(groups: <String>['旧标签']),
      namingRules: NamingRules(titleSplit: TitleSplitPolicy.off),
    );

    test('只覆盖传入的启用分类，也不碰不同步的字段', () {
      final AppSettings applied = applySnapshot(
        current,
        _snapshot(),
        const <SyncCategory>{SyncCategory.watched, SyncCategory.favorites},
      );

      expect(applied.watched.single.hash, 'h1');
      expect(applied.favorites, <String>['2016|标题']);
      // 没在传入集合里：保持原样。
      expect(applied.tagKnowledge, current.tagKnowledge);
      expect(applied.namingRules, current.namingRules);
      // 不同步的字段一律不动。
      expect(applied.libraries, current.libraries);
      expect(applied.playerKind, PlayerKind.system);
      expect(applied.mpvPath, r'C:\mpv.exe');
    });

    test('快照里没有的分类不会被清空', () {
      const SyncSnapshot partial = SyncSnapshot(
        categories: <SyncCategory>{SyncCategory.favorites},
        favorites: <String>['新收藏'],
      );

      final AppSettings applied = applySnapshot(current, partial, _all);

      expect(applied.favorites, <String>['新收藏']);
      expect(applied.watched, current.watched);
      expect(applied.tagKnowledge, current.tagKnowledge);
    });
  });

  group('差异统计', () {
    test('新增、删除、修改各算各的', () {
      final SyncSnapshot from = SyncSnapshot(
        categories: _all,
        watched: <WatchedMark>[_mark('h1', label: '旧')],
        favorites: <String>['A', 'B'],
      );
      final SyncSnapshot to = SyncSnapshot(
        categories: _all,
        watched: <WatchedMark>[_mark('h1', label: '新')],
        favorites: <String>['B', 'C'],
      );

      final SyncDiff diff = diffSnapshots(from, to, _all);
      expect(diff.added, 1);
      expect(diff.removed, 1);
      expect(diff.changed, 1);
      expect(diff.total, 3);
      expect(diff.summary, '新增 1 项，删除 1 项，修改 1 项');
    });

    test('内容一样时差异为空', () {
      final SyncSnapshot snapshot = _snapshot();
      expect(diffSnapshots(snapshot, snapshot, _all).isEmpty, isTrue);
    });
  });
}
