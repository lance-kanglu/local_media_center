import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/media_library.dart';

/// 一条播放记录，用于首页的「继续观看」。
@immutable
class RecentPlay {
  const RecentPlay({
    required this.episodePath,
    required this.episodeLabel,
    required this.title,
    required this.seriesKey,
    required this.playedAt,
  });

  final String episodePath;

  /// 集数展示名，如 `第 01 集`。
  final String episodeLabel;

  /// 所属系列标题。
  final String title;

  /// 归属系列的 [MediaSeries.id]，用于跳回详情页。
  final String seriesKey;

  final DateTime playedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'episodePath': episodePath,
    'episodeLabel': episodeLabel,
    'title': title,
    'seriesKey': seriesKey,
    'playedAt': playedAt.millisecondsSinceEpoch,
  };

  static RecentPlay? fromJson(Map<String, dynamic> json) {
    final String? path = json['episodePath'] as String?;
    final String? title = json['title'] as String?;
    final String? seriesKey = json['seriesKey'] as String?;
    if (path == null || title == null || seriesKey == null) {
      return null;
    }
    return RecentPlay(
      episodePath: path,
      episodeLabel: (json['episodeLabel'] as String?) ?? '',
      title: title,
      seriesKey: seriesKey,
      playedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['playedAt'] as num?)?.toInt() ?? 0,
      ),
    );
  }
}

/// 应用配置，持久化到 `%APPDATA%\local_media_center\config.json`。
@immutable
class AppSettings {
  const AppSettings({
    this.libraries = const <LibraryConfig>[],
    this.mpvPath = '',
    this.recent = const <RecentPlay>[],
    this.sortMode = SortMode.titleAsc,
    this.hasCompletedFirstRun = false,
  });

  /// 用户指定的媒体库文件夹列表。
  final List<LibraryConfig> libraries;

  /// 用户手动指定的 mpv 可执行文件路径，留空时自动探测。
  final String mpvPath;

  /// 最近的播放记录，最新的在最前。
  final List<RecentPlay> recent;

  final SortMode sortMode;

  /// 是否已经完成首次引导，用于决定是否自动弹出「添加媒体库」。
  final bool hasCompletedFirstRun;

  static const int maxRecent = 24;

  AppSettings copyWith({
    List<LibraryConfig>? libraries,
    String? mpvPath,
    List<RecentPlay>? recent,
    SortMode? sortMode,
    bool? hasCompletedFirstRun,
  }) {
    return AppSettings(
      libraries: libraries ?? this.libraries,
      mpvPath: mpvPath ?? this.mpvPath,
      recent: recent ?? this.recent,
      sortMode: sortMode ?? this.sortMode,
      hasCompletedFirstRun: hasCompletedFirstRun ?? this.hasCompletedFirstRun,
    );
  }

  AppSettings withRecent(RecentPlay entry) {
    final List<RecentPlay> next = <RecentPlay>[
      entry,
      for (final RecentPlay item in recent)
        if (item.episodePath != entry.episodePath) item,
    ];
    return copyWith(
      recent: List<RecentPlay>.unmodifiable(
        next.length > maxRecent ? next.sublist(0, maxRecent) : next,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 1,
    'libraries': <Map<String, dynamic>>[
      for (final LibraryConfig library in libraries) library.toJson(),
    ],
    'mpvPath': mpvPath,
    'recent': <Map<String, dynamic>>[
      for (final RecentPlay item in recent) item.toJson(),
    ],
    'sortMode': sortMode.name,
    'hasCompletedFirstRun': hasCompletedFirstRun,
  };

  static AppSettings fromJson(Map<String, dynamic> json) {
    final List<LibraryConfig> libraries = <LibraryConfig>[];
    final Object? rawLibraries = json['libraries'];
    if (rawLibraries is List) {
      for (final Object? item in rawLibraries) {
        if (item is Map) {
          final LibraryConfig library =
              LibraryConfig.fromJson(Map<String, dynamic>.from(item));
          if (library.path.trim().isNotEmpty) {
            libraries.add(library);
          }
        }
      }
    }

    final List<RecentPlay> recent = <RecentPlay>[];
    final Object? rawRecent = json['recent'];
    if (rawRecent is List) {
      for (final Object? item in rawRecent) {
        if (item is Map) {
          final RecentPlay? entry =
              RecentPlay.fromJson(Map<String, dynamic>.from(item));
          if (entry != null) {
            recent.add(entry);
          }
        }
      }
    }

    SortMode sortMode = SortMode.titleAsc;
    final Object? rawSort = json['sortMode'];
    if (rawSort is String) {
      for (final SortMode mode in SortMode.values) {
        if (mode.name == rawSort) {
          sortMode = mode;
          break;
        }
      }
    }

    return AppSettings(
      libraries: List<LibraryConfig>.unmodifiable(libraries),
      mpvPath: (json['mpvPath'] as String?) ?? '',
      recent: List<RecentPlay>.unmodifiable(recent),
      sortMode: sortMode,
      hasCompletedFirstRun: (json['hasCompletedFirstRun'] as bool?) ?? false,
    );
  }
}

/// 配置读写。零第三方依赖，直接落在 `%APPDATA%` 下。
class SettingsStore {
  const SettingsStore({this.overrideDirectory});

  /// 仅测试使用：指定配置目录，留空时用 `%APPDATA%\local_media_center`。
  final Directory? overrideDirectory;

  static const String _fileName = 'config.json';

  /// 配置目录：`%APPDATA%\local_media_center`，拿不到 APPDATA 时退回用户主目录。
  Directory resolveDirectory() {
    final Directory? override = overrideDirectory;
    if (override != null) {
      return override;
    }
    final Map<String, String> env = Platform.environment;
    final String? appData = env['APPDATA'] ?? env['XDG_CONFIG_HOME'];
    if (appData != null && appData.trim().isNotEmpty) {
      return Directory('$appData${Platform.pathSeparator}local_media_center');
    }
    final String? home = env['USERPROFILE'] ?? env['HOME'];
    if (home != null && home.trim().isNotEmpty) {
      return Directory('$home${Platform.pathSeparator}.local_media_center');
    }
    return Directory.systemTemp;
  }

  File resolveFile() =>
      File('${resolveDirectory().path}${Platform.pathSeparator}$_fileName');

  Future<AppSettings> load() async {
    final File file = resolveFile();
    try {
      if (!await file.exists()) {
        return const AppSettings();
      }
      final String text = await file.readAsString();
      if (text.trim().isEmpty) {
        return const AppSettings();
      }
      final Object? decoded = jsonDecode(text);
      if (decoded is! Map) {
        return const AppSettings();
      }
      return AppSettings.fromJson(Map<String, dynamic>.from(decoded));
    } on Object {
      // 配置损坏时按默认值启动，不阻塞用户。
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    final File file = resolveFile();
    await file.parent.create(recursive: true);
    const JsonEncoder encoder = JsonEncoder.withIndent('  ');
    await file.writeAsString(encoder.convert(settings.toJson()), flush: true);
  }
}
