import 'dart:io';

import 'package:flutter/foundation.dart';

import 'settings_store.dart';

/// 把视频路径归一化成可以互相比较的键：分隔符统一成反斜杠、大小写不敏感。
///
/// mpv 写回来的路径就是应用交给它的那一条，正常情况下逐字相同；这里只是为了
/// 容忍 `--ignore-path-in-watch-later-config` 之类的写法与大小写差异。
String normalizeWatchLaterPath(String path) =>
    path.trim().replaceAll('/', r'\').toLowerCase();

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

  /// 读出目录里全部条目，键是 [WatchLaterEntry.key]。
  ///
  /// 目录不存在、条目读不动或格式不认识时一律跳过：续播记录只是锦上添花，
  /// 缺了它还有应用自己的播放记录兜底，不值得为它报错。
  Map<String, WatchLaterEntry> readSync() {
    final Directory dir = resolveDirectory();
    final Map<String, WatchLaterEntry> result = <String, WatchLaterEntry>{};
    if (!dir.existsSync()) {
      return result;
    }
    List<FileSystemEntity> entities;
    try {
      entities = dir.listSync();
    } on Object {
      return result;
    }
    for (final FileSystemEntity entity in entities) {
      if (entity is! File) {
        continue;
      }
      final WatchLaterEntry? entry = _parse(entity);
      if (entry != null) {
        result[entry.key] = entry;
      }
    }
    return result;
  }

  /// 解析单个条目；不是「某个视频的续播记录」时返回 null。
  static WatchLaterEntry? _parse(File file) {
    try {
      final List<String> lines = file.readAsLinesSync();
      if (lines.isEmpty) {
        return null;
      }
      final String head = lines.first.trim();
      if (!head.startsWith('#')) {
        // 没开 --write-filename-in-watch-later-config 时条目里没有路径，认不出是哪一集。
        return null;
      }
      final String path = head.substring(1).trim();
      // 目录也有续播记录 (mpv 写成 `# redirect entry`)，那不是视频，跳过。
      if (path.isEmpty || path == 'redirect entry') {
        return null;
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
      return WatchLaterEntry(
        path: path,
        updatedAt: file.statSync().modified,
        position: position,
      );
    } on Object {
      return null;
    }
  }
}
