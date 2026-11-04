import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/state/player_controller.dart';
import 'package:local_media_center/state/settings_controller.dart';
import 'package:local_media_center/utils/app_platform.dart';

import 'test_helpers.dart';

/// watch_later 条目的解析与「读不出来」的清点。
///
/// 续播记录读不出时应用退回应用内播放记录 (这是对的 —— 记录只是锦上添花)，
/// 但降级要让人看得见：这组用例钉住两件事 —— 什么算「读不出来」、什么算
/// 「认识但不是视频」，以及 `PlayerController.watchLaterNotice` 把异常数
/// 换算成的一句提示。
void main() {
  late Directory sandbox;
  late Directory watchLaterDir;

  WatchLaterStore store() =>
      WatchLaterStore(settingsStore: SettingsStore(overrideDirectory: sandbox));

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('lmc_watch_later_');
    watchLaterDir = Directory(
      '${sandbox.path}${Platform.pathSeparator}${WatchLaterStore.directoryName}',
    )..createSync();
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  File writeEntry(String name, String content) =>
      File('${watchLaterDir.path}${Platform.pathSeparator}$name')
        ..writeAsStringSync(content);

  group('路径归一化', () {
    tearDown(() => AppPlatform.debugSetAndroid(null));

    test('分隔符统一成反斜杠', () {
      AppPlatform.debugSetAndroid(false);
      expect(normalizeWatchLaterPath('/a/b.mkv'), r'\a\b.mkv');
    });

    test('Windows 上大小写不敏感：同一个文件折成同一个键', () {
      AppPlatform.debugSetAndroid(false);
      expect(
        normalizeWatchLaterPath(r'D:\动画\EP1.mkv'),
        normalizeWatchLaterPath(r'd:\动画\ep1.mkv'),
      );
    });

    test('Android 上保留大小写：只差大小写的两集不能撞键', () {
      // 大小写敏感的卷上 EP1.mkv 与 ep1.mkv 是两个文件。折成小写会让它们进同一个
      // 键，续播点指到错的那一集。
      AppPlatform.debugSetAndroid(true);
      expect(
        normalizeWatchLaterPath('/sdcard/动画/EP1.mkv'),
        isNot(normalizeWatchLaterPath('/sdcard/动画/ep1.mkv')),
      );
    });
  });

  group('解析合法条目', () {
    test('mpv 0.41 实测格式：路径注释 + start', () {
      writeEntry('A', '# D:\\动画\\全修。 [01].mkv\nstart=2.461000\n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.unreadableCount, 0);
      expect(snapshot.entries, hasLength(1));
      final WatchLaterEntry entry = snapshot.entries.values.single;
      expect(entry.path, r'D:\动画\全修。 [01].mkv');
      expect(entry.position, const Duration(seconds: 2, milliseconds: 461));
    });

    test('没有 start= 也算条目，位置为 null', () {
      writeEntry('A', '# D:\\a\\b.mkv\n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries.values.single.position, isNull);
      expect(snapshot.unreadableCount, 0);
    });

    test('start 只认第一个出现的；零与负数不算位置', () {
      writeEntry('A', '# D:\\a\\b.mkv\nstart=0\nstart=5\n');
      expect(
        store().readSnapshotSync().entries[r'd:\a\b.mkv']!.position,
        isNull,
      );
      writeEntry('B', '# D:\\a\\c.mkv\nstart=-1.0\nstart=5\n');
      expect(
        store().readSnapshotSync().entries[r'd:\a\c.mkv']!.position,
        isNull,
      );
    });

    test('条目的键按归一化路径给 (分隔符与大小写)', () {
      writeEntry('A', '# D:/动画/B.MKV\n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries.keys.single, r'd:\动画\b.mkv');
    });
  });

  test('目录指纹随条目变化，用来决定要不要重读', () {
    // 从 resume_test 搬过来的：它属于 store 自己，不属于「续播点从哪来」。
    expect(store().signatureSync(), '0:0');
    writeEntry('指纹一', r'# D:\a\b.mkv');
    final String first = store().signatureSync();
    expect(first, isNot('0:0'));
    writeEntry('指纹二', r'# D:\a\c.mkv');
    expect(store().signatureSync(), isNot(first), reason: '条目数变了指纹就得变');
  });

  group('读不出来的条目要被数出来', () {
    test('头部不是 # 注释 (没开 write-filename 或格式变了)', () {
      writeEntry('A', 'start=12.5\n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries, isEmpty);
      expect(snapshot.unreadableCount, 1);
    });

    test('空文件与完全读不动的文件', () {
      writeEntry('A', '');
      expect(store().readSnapshotSync().unreadableCount, 1);
    });

    test('redirect entry 认识但不算异常', () {
      writeEntry('B', '# redirect entry\n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries, isEmpty);
      expect(snapshot.unreadableCount, 0);
    });

    test('头部只有 # 的空路径算读不出来，不是 redirect', () {
      writeEntry('A', '#\n');
      writeEntry('B', '#   \n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries, isEmpty);
      expect(snapshot.unreadableCount, 2);
    });

    test('合法与非法混在一个目录里各归各位', () {
      writeEntry('A', '# D:\\a\\b.mkv\nstart=1\n');
      writeEntry('B', 'not-a-watch-later-file\n');
      writeEntry('C', '# redirect entry\n');
      writeEntry('D', '# D:\\a\\c.mkv\n');
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries, hasLength(2));
      expect(snapshot.unreadableCount, 1);
    });

    test('watch_later 目录不存在时空快照', () {
      watchLaterDir.deleteSync();
      final WatchLaterSnapshot snapshot = store().readSnapshotSync();
      expect(snapshot.entries, isEmpty);
      expect(snapshot.unreadableCount, 0);
    });

    test('readSync 仍然只给条目 (兼容只关心条目的调用方)', () {
      writeEntry('A', '# D:\\a\\b.mkv\n');
      writeEntry('B', 'garbage\n');
      expect(store().readSync(), hasLength(1));
    });
  });

  group('PlayerController 的降级提示', () {
    PlayerController makePlayer() => PlayerController(
      SettingsController(store: InMemorySettingsStore(const AppSettings())),
      watchLater: store(),
    );

    test('有读不出来的条目时提示非空，异常个数在文案里', () {
      writeEntry('A', 'garbage\n');
      writeEntry('B', 'garbage\n');
      final PlayerController player = makePlayer();
      addTearDown(player.dispose);
      final String? notice = player.watchLaterNotice;
      expect(notice, isNotNull);
      expect(notice, contains('2 个'));
    });

    test('全部条目正常时提示为 null', () {
      writeEntry('A', '# D:\\a\\b.mkv\nstart=3.5\n');
      writeEntry('B', '# redirect entry\n');
      final PlayerController player = makePlayer();
      addTearDown(player.dispose);
      expect(player.watchLaterNotice, isNull);
    });

    test('条目被修好 (删除) 后重新对指纹，提示跟着消失', () {
      writeEntry('A', 'garbage\n');
      final PlayerController player = makePlayer();
      addTearDown(player.dispose);
      expect(player.watchLaterNotice, isNotNull);
      File('${watchLaterDir.path}${Platform.pathSeparator}A').deleteSync();
      // 同一轮界面重建里快照是记忆化的，AppState 在通知重建前会作废它；
      // 这里手动做同一件事，模拟「下一次重建」。
      player.invalidateWatchLaterSnapshot();
      expect(player.watchLaterNotice, isNull);
    });
  });
}
