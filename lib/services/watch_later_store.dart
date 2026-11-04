import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/app_platform.dart';
import 'settings_store.dart';

/// 把视频路径归一化成可以互相比较的键：分隔符统一成反斜杠，Windows 上再折成小写。
///
/// mpv 写回来的路径就是应用交给它的那一条，正常情况下逐字相同；这里只是为了
/// 容忍 `--ignore-path-in-watch-later-config` 之类的写法与大小写差异。
///
/// **只有 Windows 折大小写**：NTFS 不区分大小写，`EP1.mkv` 与 `ep1.mkv` 是同一个
/// 文件，折了才能把 mpv 写回的路径与扫描结果对上。Android 的卷区分大小写，折小写
/// 会让只差大小写的两集撞进同一个键 —— 续播点指到错的那一集。
String normalizeWatchLaterPath(String path) {
  final String unified = path.trim().replaceAll('/', r'\');
  return AppPlatform.isWindows ? unified.toLowerCase() : unified;
}

/// mpv 记下的一个「看到哪」条目。
@immutable
class WatchLaterEntry {
  const WatchLaterEntry({
    required this.path,
    required this.updatedAt,
    this.position,
  });

  /// mpv 写在条目顶部的视频路径原文。
  final String path;

  /// 条目文件的修改时间，用来判断哪一集是最近看的。
  final DateTime updatedAt;

  /// 上次退出时的播放位置 (mpv 的 `start=`)，读不出时为 null。
  final Duration? position;

  /// 用于和扫描结果比对的键，见 [normalizeWatchLaterPath]。
  String get key => normalizeWatchLaterPath(path);
}

/// 一次「读出 watch_later 目录」的完整产物。
@immutable
class WatchLaterSnapshot {
  const WatchLaterSnapshot({
    this.entries = const <String, WatchLaterEntry>{},
    this.unreadableCount = 0,
  });

  /// 解读成功的条目，键是 [WatchLaterEntry.key]。
  final Map<String, WatchLaterEntry> entries;

  /// 存在但解读不了的条目数：文件头部不是 mpv 写的路径注释、内容读不动、
  /// 或者 mpv 哪天换了条目格式。
  ///
  /// 续播缺失本身不值得报错 (还有应用内播放记录兜底)，但「降级发生过」要让人
  /// 看得见 —— 静默降级的表现是「续播忽然回到第一集」，用户无从排查。
  final int unreadableCount;
}

/// 读 mpv 写在 watch_later 目录里的续播记录。
///
/// 本应用拉起 mpv 时会把 `--watch-later-directory` 指到自己的数据目录
/// (`%APPDATA%\local_media_center\watch_later`)，并要求 mpv 把文件名写进条目顶部的
/// 注释 (`--write-filename-in-watch-later-config=yes`)。于是「用户上次看到第几集」
/// 在应用侧变得可读 —— 条目文件名本身是路径的哈希，看不出对应哪一集，注释里才有
/// 完整路径。mpv 0.41 实测的条目长这样：
///
/// ```
/// # E:\待定\动画\[2025.01] 全修。\全修。 [01].mkv
/// start=2.461000
/// ```
///
/// 为什么必须靠 mpv：连播 (「播放全部」) 时应用只知道起点那一集，播到第几集只有
/// mpv 自己清楚；而 mpv 只在正常退出时写这个文件，所以读到的永远是「上次真的看过的
/// 那一集」。
///
/// 读盘一律走同步 API：`testWidgets` 里悬挂的异步文件 I/O 会让测试 isolate 静默
/// 退出 (见 test/test_helpers.dart 顶部)，而这里的数据量很小 —— 一个条目一个文件。
class WatchLaterStore {
  const WatchLaterStore({this.settingsStore = const SettingsStore()});

  /// 用来定位应用数据目录；默认与 `config.json` 同一个根。
  final SettingsStore settingsStore;

  /// 目录名，写在 [SettingsStore] 的配置目录下面。
  static const String directoryName = 'watch_later';

  /// watch_later 目录。
  Directory resolveDirectory() => Directory(
    '${settingsStore.resolveDirectory().path}'
    '${Platform.pathSeparator}$directoryName',
  );

  /// 目录指纹：条目数 + 最新修改时间。内容没变时不必逐文件读盘。
  ///
  /// mpv 每写一次条目都会动最新修改时间，所以指纹足以判断「要不要重读」；
  /// 只做 listSync + statSync，比逐个读内容便宜得多。
  String signatureSync() {
    final Directory dir = resolveDirectory();
    if (!dir.existsSync()) {
      return 'none';
    }
    int count = 0;
    int newest = 0;
    try {
      for (final FileSystemEntity entity in dir.listSync()) {
        if (entity is! File) {
          continue;
        }
        count++;
        final int stamp = entity.statSync().modified.millisecondsSinceEpoch;
        if (stamp > newest) {
          newest = stamp;
        }
      }
    } on Object {
      return 'none';
    }
    return '$count:$newest';
  }

  /// 读出目录里的全部条目，键是 [WatchLaterEntry.key]。
  ///
  /// 等价于 [readSnapshotSync].entries，给只关心条目本身的调用方用。
  Map<String, WatchLaterEntry> readSync() => readSnapshotSync().entries;

  /// 读出目录里的条目，并数清「存在但解读不了」的条目 ([WatchLaterSnapshot.unreadableCount])。
  ///
  /// 目录不存在时返回空快照；解读不了的条目不进结果也不报错 —— 它们的职责是
  /// 被数出来，让界面把「续播记录部分失效」说出来，见 [WatchLaterSnapshot]。
  WatchLaterSnapshot readSnapshotSync() {
    final Directory dir = resolveDirectory();
    Map<String, WatchLaterEntry> result = const <String, WatchLaterEntry>{};
    int unreadable = 0;
    if (!dir.existsSync()) {
      return const WatchLaterSnapshot();
    }
    List<FileSystemEntity> entities;
    try {
      entities = dir.listSync();
    } on Object {
      return const WatchLaterSnapshot();
    }
    result = <String, WatchLaterEntry>{};
    for (final FileSystemEntity entity in entities) {
      if (entity is! File) {
        continue;
      }
      switch (_parse(entity)) {
        case _ParsedEntry(:final WatchLaterEntry entry):
          result[entry.key] = entry;
        case _RedirectEntry():
          // mpv 给目录写的续播记录，认识它，只是它不是视频。
          break;
        case _UnreadableEntry():
          unreadable++;
      }
    }
    return WatchLaterSnapshot(entries: result, unreadableCount: unreadable);
  }

  /// 解析单个条目。不是「某个视频的续播记录」时给出原因：
  /// [_RedirectEntry] 是 mpv 对目录写的记录 (正常，跳过)；[_UnreadableEntry]
  /// 是真读不出来的 (格式不认识、内容损坏)，要计入 [WatchLaterSnapshot.unreadableCount]。
  static _ParseOutcome _parse(File file) {
    try {
      final List<String> lines = file.readAsLinesSync();
      if (lines.isEmpty) {
        return const _UnreadableEntry();
      }
      final String head = lines.first.trim();
      if (!head.startsWith('#')) {
        // 没开 --write-filename-in-watch-later-config 时条目里没有路径，
        // 认不出是哪一集 —— 与格式变更一样，都算读不出来。
        return const _UnreadableEntry();
      }
      final String path = head.substring(1).trim();
      // 目录也有续播记录 (mpv 写成 `# redirect entry`)，那不是视频，跳过。
      if (path == 'redirect entry') {
        return const _RedirectEntry();
      }
      if (path.isEmpty) {
        // 只有 `#` 而后面没有路径：认不出是哪一集，与格式变更一样算读不出来。
        return const _UnreadableEntry();
      }
      Duration? position;
      for (final String line in lines) {
        if (!line.startsWith('start=')) {
          continue;
        }
        final double? seconds = double.tryParse(line.substring(6).trim());
        if (seconds != null && seconds > 0) {
          position = Duration(milliseconds: (seconds * 1000).round());
        }
        break;
      }
      return _ParsedEntry(
        WatchLaterEntry(
          path: path,
          updatedAt: file.statSync().modified,
          position: position,
        ),
      );
    } on Object {
      return const _UnreadableEntry();
    }
  }
}

/// [WatchLaterStore._parse] 的三种结局。
sealed class _ParseOutcome {
  const _ParseOutcome();
}

/// 一个视频的续播记录。
class _ParsedEntry extends _ParseOutcome {
  const _ParsedEntry(this.entry);

  final WatchLaterEntry entry;
}

/// mpv 给目录写的 redirect entry：认识，但不是视频。
class _RedirectEntry extends _ParseOutcome {
  const _RedirectEntry();
}

/// 读不出来：格式不认识、头部没有路径注释、内容损坏。
class _UnreadableEntry extends _ParseOutcome {
  const _UnreadableEntry();
}
