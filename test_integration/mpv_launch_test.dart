import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/services/library_scanner.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/player_launcher.dart';

/// 真实环境集成测试：会调用本机的 mpv，并短暂弹出一个播放窗口。
///
/// 它不在 `test/` 目录下，所以 `flutter test` 不会顺带跑它，需要显式执行：
///
/// ```
/// flutter test test_integration/mpv_launch_test.dart
/// ```
///
/// 可用环境变量 `LMC_TEST_LIBRARY` 指定用来取样本视频的媒体库，
/// 默认用本机真实媒体库；目录不存在时相关用例自动跳过。
void main() {
  const String defaultLibrary = r'D:\资源\[03] 兴趣\影视';

  String libraryRoot() =>
      Platform.environment['LMC_TEST_LIBRARY'] ?? defaultLibrary;

  test('自动探测 mpv，并优先选中 GUI 子系统的 mpv.exe', () async {
    final String? executable = await MpvLauncher.detect();
    expect(executable, isNotNull, reason: '本机应已安装 mpv');
    expect(executable!.toLowerCase(), endsWith('mpv.exe'));
    expect(File(executable).existsSync(), isTrue);

    final String? version = await MpvLauncher.version(executable);
    expect(version, isNotNull);
    expect(version!.toLowerCase(), contains('mpv'));
    // ignore: avoid_print
    print('检测到 mpv：$executable -> $version');

    expect(await MpvLauncher.isConsoleSubsystem(executable), isFalse);
  });

  test('能区分控制台子系统程序 (mpv.com) 与 GUI 程序 (mpv.exe)', () async {
    final String? executable = await MpvLauncher.detect();
    if (executable == null) {
      markTestSkipped('本机没有 mpv');
      return;
    }
    final String comPath =
        '${executable.substring(0, executable.length - 4)}.com';
    if (!File(comPath).existsSync()) {
      markTestSkipped('同目录下没有 mpv.com');
      return;
    }
    expect(await MpvLauncher.isConsoleSubsystem(comPath), isTrue);
    expect(await MpvLauncher.isConsoleSubsystem(executable), isFalse);
  });

  test('用真实 mpv 播放真实视频，进程确实被拉起', () async {
    final String root = libraryRoot();
    if (!Directory(root).existsSync()) {
      markTestSkipped('样本媒体库不存在：$root');
      return;
    }
    final String? executable = await MpvLauncher.detect();
    if (executable == null) {
      markTestSkipped('本机没有 mpv');
      return;
    }

    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: root),
    ]);
    final MediaEntry entry = report.allEntries.firstWhere(
      (MediaEntry e) => e.episodes.isNotEmpty,
      orElse: () => throw StateError('样本媒体库里没有找到含视频的海报入口'),
    );
    final MediaEpisode episode = entry.episodes.first;

    final Set<int> before = await _mpvProcessIds();
    // 走真实的分发入口 (PlayerLauncher)，与界面点播放是同一条路。
    final PlayResult result = await PlayerLauncher.play(
      PlayRequest(
        kind: PlayerKind.mpv,
        executable: executable,
        episodes: <MediaEpisode>[episode],
        title: entry.meta.title,
        episodeTitle: episode.label,
        subtitleDirs: entry.subtitleDirs,
      ),
    );
    expect(result.ok, isTrue, reason: result.message);
    expect(result.playedCount, 1);

    // 给 mpv 一点启动时间，再确认确实多出了一个 mpv 进程。
    await Future<void>.delayed(const Duration(seconds: 4));
    final Set<int> after = await _mpvProcessIds();
    final Set<int> started = after.difference(before);

    // 只结束本次测试拉起的那个进程，不动用户自己开的 mpv。
    for (final int pid in started) {
      await Process.run('taskkill', <String>['/PID', '$pid', '/F']);
    }

    expect(
      started,
      isNotEmpty,
      reason: 'mpv 进程没有被拉起：before=$before after=$after',
    );
    // ignore: avoid_print
    print('mpv 已拉起并清理，pid=$started，播放文件=${episode.fileName}');
  });
}

/// 列出当前正在运行的 mpv 进程 id。
Future<Set<int>> _mpvProcessIds() async {
  final ProcessResult result = await Process.run('tasklist', <String>[
    '/FI',
    'IMAGENAME eq mpv.exe',
    '/FO',
    'CSV',
    '/NH',
  ], stdoutEncoding: const SystemEncoding());
  final Set<int> ids = <int>{};
  for (final String line in ((result.stdout as String?) ?? '').split(
    RegExp(r'\r?\n'),
  )) {
    final List<String> cells = line
        .split('","')
        .map((String cell) => cell.replaceAll('"', '').trim())
        .toList();
    if (cells.length >= 2 && cells.first.toLowerCase() == 'mpv.exe') {
      final int? pid = int.tryParse(cells[1]);
      if (pid != null) {
        ids.add(pid);
      }
    }
  }
  return ids;
}
