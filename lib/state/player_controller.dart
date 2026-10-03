import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/resume_point.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../services/watch_later_store.dart';
import 'settings_controller.dart';

/// mpv 的探测与播放调度：找到 mpv、拼好命令行拉起它，并把播放写进「继续观看」。
class PlayerController extends ChangeNotifier {
  PlayerController(
    this._settings, {
    MpvPlayHandler? playHandler,
    MpvDetectHandler? detectHandler,
    MpvConsoleCheckHandler? consoleCheckHandler,
    WatchLaterStore? watchLater,
  }) : _playHandler = playHandler ?? MpvLauncher.play,
       _detectHandler =
           detectHandler ??
           ((String preferred) => MpvLauncher.detect(preferred: preferred)),
       _consoleCheckHandler =
           consoleCheckHandler ?? MpvLauncher.isConsoleSubsystem,
       _watchLater = watchLater ?? const WatchLaterStore();

  final SettingsController _settings;

  /// 真正拉起 mpv 的动作，测试里替换成替身以便断言播放请求。
  final MpvPlayHandler _playHandler;

  /// mpv 探测动作，测试里替换成替身以免执行 where.exe。
  final MpvDetectHandler _detectHandler;

  /// 控制台子系统检查，测试里替换成同步替身 (见 [MpvConsoleCheckHandler])。
  final MpvConsoleCheckHandler _consoleCheckHandler;

  /// mpv 的续播记录，用来回答「上次看到第几集」。
  final WatchLaterStore _watchLater;

  /// 解析过的续播快照与它对应的目录指纹，见 [_watchLaterSnapshot]。
  WatchLaterSnapshot? _watchLaterSnapshotCache;
  String? _watchLaterSignature;

  String? _mpvExecutable;
  bool _mpvConsoleBuild = false;

  /// 探测到的 mpv 路径，null 表示没找到。
  String? get mpvExecutable => _mpvExecutable;

  /// 探测到的 mpv 是否为控制台子系统程序 (启动时会闪黑窗)。
  bool get mpvIsConsoleBuild => _mpvConsoleBuild;

  /// mpv 的续播记录里有解读不了的条目时的一句人话，正常时为 null。
  ///
  /// 读不出来的那些条目对应的作品会退回应用内播放记录 (或从头开始)，续播本身
  /// 不值得报错；这里只是把降级说出来 —— 静默降级的表现是「续播忽然回到第一集」，
  /// 用户无从排查。走 [ _watchLaterSnapshot] 的同一份缓存，指纹没变时不重读文件。
  String? get watchLaterNotice => _noticeOf(_watchLaterSnapshot());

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
        watchLaterDir: _watchLater.resolveDirectory().path,
        subtitleDirs: MpvLauncher.subtitleDirsFor(
          autoLoad: appSettings.autoLoadSubtitles,
          folderName: appSettings.subtitleFolderName,
          detected:
              _ownerOf(series, episodes)?.subtitleDirs ?? const <String>[],
        ),
      ),
    );
    // 播放记录写下这一批的起点 (第一集)：它是「本次是从哪一集起播的」，连播时
    // 真正的进度只有 mpv 的 watch_later 知道，所以续播先问 [resumePointFor]，
    // 这条记录只是 mpv 记录读不到时的兜底。mpv 退出时若把条目删掉 (播完一整集
    // 就会删)，兜底也不会指着一集已经看完的。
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

  /// 从续播点接着看：把该集及其之后的集数一起交给 mpv。
  ///
  /// 后面几集是为了连播不断档 —— mpv 从续播那一集的位置接着放，放完自动进下一集，
  /// 与「播放全部」是同一种连播，只是起点不同。
  Future<MpvLaunchResult> playFrom(MediaSeries series, ResumePoint resume) {
    final MediaEntry entry = series.versions[resume.versionIndex];
    final int at = entry.episodes.indexWhere(
      (MediaEpisode episode) => episode.path == resume.episode.path,
    );
    final List<MediaEpisode> episodes = at < 0
        ? <MediaEpisode>[resume.episode]
        : entry.episodes.sublist(at);
    return play(series, episodes, episodeLabel: resume.episode.label);
  }

  /// 清空播放记录；不等落盘，界面先更新。
  void clearRecent() {
    unawaited(
      _settings.update(
        (AppSettings current) => current.copyWith(recent: const <RecentPlay>[]),
      ),
    );
  }

  /// 这部作品该从哪一集接着看；完全没有记录时返回 null (从头开始)。
  ///
  /// 先看 mpv 的 watch_later：它记的是「真的播过哪个文件」，连播 (「播放全部」) 时
  /// 播到了第几集只有它知道 —— 应用自己的播放记录只记下起播的那一集，用它续播会
  /// 从第一集重来。watch_later 读不到时 (用户在 mpv 配置里关了续播、或目录被清过)
  /// 退回应用记录，仍然比「永远从头」强。
  ResumePoint? resumePointFor(MediaSeries series) {
    final Map<String, WatchLaterEntry> watched = _watchLaterSnapshot().entries;
    ResumePoint? best;
    DateTime? bestAt;
    for (int i = 0; i < series.versions.length; i++) {
      for (final MediaEpisode episode in series.versions[i].episodes) {
        final WatchLaterEntry? entry =
            watched[normalizeWatchLaterPath(episode.path)];
        if (entry == null) {
          continue;
        }
        if (bestAt == null || entry.updatedAt.isAfter(bestAt)) {
          bestAt = entry.updatedAt;
          best = ResumePoint(
            episode: episode,
            versionIndex: i,
            position: entry.position,
          );
        }
      }
    }
    if (best != null) {
      return best;
    }

    for (final RecentPlay item in recentPlays) {
      if (item.seriesKey != series.id) {
        continue;
      }
      for (int i = 0; i < series.versions.length; i++) {
        for (final MediaEpisode episode in series.versions[i].episodes) {
          if (episode.path == item.episodePath) {
            return ResumePoint(episode: episode, versionIndex: i);
          }
        }
      }
    }
    return null;
  }

  /// 续播快照按「目录指纹」记忆化：指纹没变时不重读文件内容，只做一次
  /// listSync + statSync。
  ///
  /// 指纹里含最新修改时间，所以 mpv 退出写完条目之后下一次查询就会重读 —— 这正是
  /// 「看完第 7 集退出，回来点续播」那条路径必须拿到新数据的地方。海报墙每张卡
  /// 的 [resumePointFor] 与首页的 [watchLaterNotice] 共用这一份缓存。
  WatchLaterSnapshot _watchLaterSnapshot() {
    final String signature = _watchLater.signatureSync();
    final WatchLaterSnapshot? cached = _watchLaterSnapshotCache;
    if (cached != null && signature == _watchLaterSignature) {
      return cached;
    }
    final WatchLaterSnapshot snapshot = _watchLater.readSnapshotSync();
    _watchLaterSignature = signature;
    _watchLaterSnapshotCache = snapshot;
    return snapshot;
  }

  /// 快照里读不出来的条目换算成一句提示；没有异常时为 null。
  static String? _noticeOf(WatchLaterSnapshot snapshot) {
    final int unreadable = snapshot.unreadableCount;
    if (unreadable <= 0) {
      return null;
    }
    return '有 $unreadable 个 mpv 续播条目解读不了 (mpv 写下的格式本程序认不出)，'
        '相关作品改按应用内的播放记录续播';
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
