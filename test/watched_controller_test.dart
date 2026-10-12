import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/watched_mark.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/settings_controller.dart';
import 'package:local_media_center/state/watched_controller.dart';

import 'test_helpers.dart';

/// 「已看完」标记的读写规则，与界面无关：
///
/// - 标记的身份是视频文件的**取样指纹**而不是路径，落盘进 `config.json`；
/// - 指纹按需算、会话内缓存；**一条标记都没有时不读盘** —— 这条让没用上这个功能的
///   用户零成本，也让所有不碰标记的 widget 测试不会被真实文件 I/O 拖住；
/// - 文件读不出来时「什么都不改」，不能写进一条永远匹配不上的脏标记。
void main() {
  const MediaEpisode first = MediaEpisode(
    path: r'E:\动画\作品\ep [01].mp4',
    fileName: 'ep [01].mp4',
    displayName: 'ep',
    number: '01',
    numberValue: 1,
    sizeBytes: 1024,
  );
  const MediaEpisode second = MediaEpisode(
    path: r'E:\动画\作品\ep [02].mp4',
    fileName: 'ep [02].mp4',
    displayName: 'ep',
    number: '02',
    numberValue: 2,
    sizeBytes: 2048,
  );

  late InMemorySettingsStore store;
  late List<String> readPaths;
  late bool failRead;

  /// 假指纹按**文件名**派生 (真实指纹按文件内容)，于是同一集换个目录还是同一个
  /// 指纹 —— 「身份是文件而不是路径」这条才测得出来。
  String fakeHash(String path) =>
      'fp:${path.split(Platform.pathSeparator).last}';

  Future<WatchedController> makeController({
    List<WatchedMark> marks = const <WatchedMark>[],
  }) async {
    store = InMemorySettingsStore(AppSettings(watched: marks));
    final SettingsController settings = SettingsController(store: store);
    await settings.load();
    return WatchedController(
      settings,
      fingerprint: (String path) async {
        readPaths.add(path);
        if (failRead) {
          throw const FileSystemExceptionStub();
        }
        return fakeHash(path);
      },
    );
  }

  setUp(() {
    readPaths = <String>[];
    failRead = false;
  });

  test('标记落盘的是指纹而不是路径，再标记一次取消', () async {
    final WatchedController watched = await makeController();

    expect(
      await watched.toggle(first, label: '作品 · 第 01 集'),
      WatchedToggleResult.marked,
    );
    expect(store.settings.watched, hasLength(1));
    expect(store.settings.watched.single.hash, fakeHash(first.path));
    expect(store.settings.watched.single.label, '作品 · 第 01 集');
    // 顺手记下标记当时的文件大小，供下次读盘前粗筛。
    expect(store.settings.watched.single.sizeBytes, first.sizeBytes);
    expect(watched.isWatched(first), isTrue);
    expect(watched.isWatched(second), isFalse);

    expect(await watched.toggle(first), WatchedToggleResult.unmarked);
    expect(store.settings.watched, isEmpty);
    expect(watched.isWatched(first), isFalse);
    // 两次切换各落盘一次。
    expect(store.saveCount, 2);
  });

  test('同一个文件换个路径照样算已看完 (身份是指纹)', () async {
    final WatchedController watched = await makeController(
      marks: <WatchedMark>[
        WatchedMark(hash: fakeHash(first.path), markedAt: DateTime(2026)),
      ],
    );
    const MediaEpisode moved = MediaEpisode(
      path: r'D:\备份\别的目录\ep [01].mp4',
      fileName: 'ep [01].mp4',
      displayName: 'ep',
      number: '01',
      numberValue: 1,
      sizeBytes: 4096,
    );
    watched.prefetch(<MediaEpisode>[moved]);
    await pumpEventQueue();
    expect(watched.isWatched(moved), isTrue);
  });

  test('大小对不上的集数不读盘，对得上的才算', () async {
    final WatchedController watched = await makeController(
      marks: <WatchedMark>[
        WatchedMark(
          hash: fakeHash(first.path),
          markedAt: DateTime(2026),
          sizeBytes: first.sizeBytes,
        ),
      ],
    );

    // 标记里记着 1024 字节，第二集是 2048：连文件都不必打开。
    watched.prefetch(<MediaEpisode>[second]);
    await pumpEventQueue();
    expect(readPaths, isEmpty);

    watched.prefetch(<MediaEpisode>[first]);
    await pumpEventQueue();
    expect(readPaths, <String>[first.path]);
    expect(watched.isWatched(first), isTrue);
  });

  test('文件读不出来时什么都不改', () async {
    final WatchedController watched = await makeController();
    failRead = true;

    expect(await watched.toggle(first), WatchedToggleResult.unreadable);
    expect(store.settings.watched, isEmpty);
    expect(store.saveCount, 0);
  });

  test('一条标记都没有时不读盘，有标记时才补指纹', () async {
    final WatchedController empty = await makeController();
    empty.prefetch(<MediaEpisode>[first, second]);
    await pumpEventQueue();
    expect(readPaths, isEmpty);

    readPaths = <String>[];
    // 这条标记没记文件大小 (旧配置)：粗筛整条关掉，退回逐个读盘。
    final WatchedController watched = await makeController(
      marks: <WatchedMark>[
        WatchedMark(hash: fakeHash(first.path), markedAt: DateTime(2026)),
      ],
    );
    int notifications = 0;
    watched.addListener(() => notifications++);

    watched.prefetch(<MediaEpisode>[first, second]);
    // build 会反复调用 prefetch：重复调用只补队列里缺的那几集，不重复读盘。
    watched.prefetch(<MediaEpisode>[first, second]);
    await pumpEventQueue();

    expect(readPaths, <String>[first.path, second.path]);
    expect(watched.isWatched(first), isTrue);
    expect(watched.isWatched(second), isFalse);
    expect(notifications, 1);

    // 第二次预取直接命中会话缓存，不再读盘、也不再通知。
    watched.prefetch(<MediaEpisode>[first, second]);
    await pumpEventQueue();
    expect(readPaths, hasLength(2));
    expect(notifications, 1);
  });

  test('扫描到的大小变了就当换了文件，重新算一次指纹', () async {
    final WatchedController watched = await makeController(
      marks: <WatchedMark>[
        WatchedMark(hash: fakeHash(first.path), markedAt: DateTime(2026)),
      ],
    );
    watched.prefetch(<MediaEpisode>[first]);
    await pumpEventQueue();
    expect(readPaths, <String>[first.path]);

    const MediaEpisode replaced = MediaEpisode(
      path: r'E:\动画\作品\ep [01].mp4',
      fileName: 'ep [01].mp4',
      displayName: 'ep',
      number: '01',
      numberValue: 1,
      sizeBytes: 999,
    );
    watched.prefetch(<MediaEpisode>[replaced]);
    await pumpEventQueue();
    expect(readPaths, <String>[first.path, replaced.path]);
  });

  test('指纹在 dispose 之后才读完时不再通知 (不踩已销毁的 ChangeNotifier)', () async {
    final Completer<String> gate = Completer<String>();
    store = InMemorySettingsStore(
      AppSettings(
        watched: <WatchedMark>[
          WatchedMark(
            hash: fakeHash(first.path),
            markedAt: DateTime(2026),
            sizeBytes: first.sizeBytes,
          ),
        ],
      ),
    );
    final SettingsController settings = SettingsController(store: store);
    await settings.load();
    final WatchedController watched = WatchedController(
      settings,
      fingerprint: (String path) async {
        readPaths.add(path);
        return gate.future;
      },
    );

    watched.prefetch(<MediaEpisode>[first]);
    // 后台那条链这会儿正挂在指纹读盘上 —— 这时销毁它。
    watched.dispose();
    gate.complete(fakeHash(first.path));
    await pumpEventQueue();

    // 读盘该做完还是做完，只是不再通知：收尾若还去 notifyListeners，
    // ChangeNotifier 的「已销毁」断言会把异常漏进 zone，本用例直接失败。
    expect(readPaths, <String>[first.path]);
    expect(watched.isWatched(first), isTrue);
  });
}

/// 测试里模拟「文件读不出来」的异常，不依赖 dart:io 的真实错误类型。
class FileSystemExceptionStub implements Exception {
  const FileSystemExceptionStub();

  @override
  String toString() => '文件读不出来 (测试替身)';
}
