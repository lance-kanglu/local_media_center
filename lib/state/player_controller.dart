import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import 'settings_controller.dart';

/// mpv 的探测与播放调度：找到 mpv、拼好命令行拉起它，并把播放写进「继续观看」。
class PlayerController extends ChangeNotifier {
  PlayerController(
    this._settings, {
    MpvPlayHandler? playHandler,
    MpvDetectHandler? detectHandler,
    MpvConsoleCheckHandler? consoleCheckHandler,
  }) : _playHandler = playHandler ?? MpvLauncher.play,
       _detectHandler =
           detectHandler ??
           ((String preferred) => MpvLauncher.detect(preferred: preferred)),
       _consoleCheckHandler =
           consoleCheckHandler ?? MpvLauncher.isConsoleSubsystem;

  final SettingsController _settings;

  /// 真正拉起 mpv 的动作，测试里替换成替身以便断言播放请求。
  final MpvPlayHandler _playHandler;

  /// mpv 探测动作，测试里替换成替身以免执行 where.exe。
  final MpvDetectHandler _detectHandler;

  /// 控制台子系统检查，测试里替换成同步替身（见 [MpvConsoleCheckHandler]）。
  final MpvConsoleCheckHandler _consoleCheckHandler;

  String? _mpvExecutable;
  bool _mpvConsoleBuild = false;

  /// 探测到的 mpv 路径，null 表示没找到。
  String? get mpvExecutable => _mpvExecutable;

  /// 探测到的 mpv 是否为控制台子系统程序 (启动时会闪黑窗)。
  bool get mpvIsConsoleBuild => _mpvConsoleBuild;

  /// 最近的播放记录，最新的在最前。
  List<RecentPlay> get recentPlays => _settings.settings.recent;

  /// 探测 mpv：优先用户指定的路径，留空则按 PATH 找。
  Future<void> detect() async {
    _mpvExecutable = await _detectHandler(_settings.settings.mpvPath);
    if (_mpvExecutable != null) {
      _mpvConsoleBuild = await _consoleCheckHandler(_mpvExecutable!);
    }
    notifyListeners();
  }

  /// 手动指定 mpv 路径，传空字符串表示改回自动探测；改完重新探测。
  Future<void> setMpvPath(String path) async {
    await _settings.update(
      (AppSettings current) => current.copyWith(mpvPath: path.trim()),
    );
    await detect();
  }

  /// 是否让 mpv 播放时全屏。
  Future<void> setMpvFullscreen(bool value) async {
    if (_settings.settings.mpvFullscreen == value) {
      return;
    }
    await _settings.update(
      (AppSettings current) => current.copyWith(mpvFullscreen: value),
    );
  }

  /// 是否把子目录里的外挂字幕交给 mpv。
  Future<void> setAutoLoadSubtitles(bool value) async {
    if (_settings.settings.autoLoadSubtitles == value) {
      return;
    }
    await _settings.update(
      (AppSettings current) => current.copyWith(autoLoadSubtitles: value),
    );
  }

  /// 设置存放外挂字幕的子目录名，非法输入按 [AppSettings] 的规则规范化。
  /// 只影响之后的播放，不需要重新扫描媒体库。
  Future<void> setSubtitleFolderName(String value) async {
    final String normalized = AppSettings.normalizeSubtitleFolderName(value);
    if (_settings.settings.subtitleFolderName == normalized) {
      return;
    }
    await _settings.update(
      (AppSettings current) => current.copyWith(subtitleFolderName: normalized),
    );
  }

  /// 用 mpv 播放若干集，并写入播放记录。
  Future<MpvLaunchResult> play(
    MediaSeries series,
    List<MediaEpisode> episodes, {
    String? episodeLabel,
  }) async {
    final String? executable = _mpvExecutable;
    if (executable == null) {
      return const MpvLaunchResult.failure('未找到 mpv，请在设置里指定 mpv.exe 的路径');
    }
    final AppSettings appSettings = _settings.settings;
    final MpvLaunchResult result = await _playHandler(
      MpvPlayRequest(
        executable: executable,
        episodes: episodes,
        title: series.title,
        episodeTitle: episodeLabel,
        fullscreen: appSettings.mpvFullscreen,
        subtitleDirs: MpvLauncher.subtitleDirsFor(
          autoLoad: appSettings.autoLoadSubtitles,
          folderName: appSettings.subtitleFolderName,
          detected:
              _ownerOf(series, episodes)?.subtitleDirs ?? const <String>[],
        ),
      ),
    );
    // 播放记录写连播的起点 (第一集)：海报上的悬停播放据此把第一集交给 mpv，
    // 具体跳到哪一集的哪个进度由 mpv 的 --save-position-on-quit 自己续，
    // 应用层不追踪连播在 mpv 里实际停在哪。
    if (result.ok) {
      await _settings.update(
        (AppSettings current) => current.withRecent(
          RecentPlay(
            episodePath: episodes.first.path,
            episodeLabel: episodes.first.label,
            title: series.title,
            seriesKey: series.id,
            playedAt: DateTime.now(),
          ),
        ),
      );
    }
    return result;
  }

  /// 清空播放记录；不等落盘，界面先更新。
  void clearRecent() {
    unawaited(
      _settings.update(
        (AppSettings current) => current.copyWith(recent: const <RecentPlay>[]),
      ),
    );
  }

  /// 找出这些集数所属的入口目录，用来取该目录的外挂字幕搜索路径。
  static MediaEntry? _ownerOf(MediaSeries series, List<MediaEpisode> episodes) {
    if (episodes.isEmpty) {
      return null;
    }
    final Set<String> paths = <String>{
      for (final MediaEpisode episode in episodes) episode.path,
    };
    for (final MediaEntry version in series.versions) {
      if (version.episodes.any((MediaEpisode e) => paths.contains(e.path))) {
        return version;
      }
    }
    return null;
  }
}
