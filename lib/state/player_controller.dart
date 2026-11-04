import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/player_kind.dart';
import '../models/resume_point.dart';
import '../services/android_player_launcher.dart';
import '../services/dandanplay_launcher.dart';
import '../services/mpv_launcher.dart';
import '../services/playback_confirmation.dart';
import '../services/player_launcher.dart';
import '../services/settings_store.dart';
import '../services/watch_later_store.dart';
import '../utils/app_platform.dart';
import 'settings_controller.dart';

/// 播放调度：探测当前选中的播放器、把播放请求交给它，并把播放写进「继续观看」。
///
/// 探测只做当前那一档的事 —— 选系统默认时既不找 mpv 也不查注册表，选 mpv 时也不去
/// 碰弹弹 play；换播放器时重新探一次。续播位置仍然只有 mpv 会留给应用
/// (watch_later，见 [resumePointFor])，其余三档退回应用自己的播放记录。
class PlayerController extends ChangeNotifier {
  PlayerController(
    this._settings, {
    PlayHandler? playHandler,
    MpvDetectHandler? detectHandler,
    MpvConsoleCheckHandler? consoleCheckHandler,
    MpvVersionHandler? versionHandler,
    DandanplayProbeHandler? dandanplayProbeHandler,
    AndroidPlayerProbeHandler? androidPlayerProbeHandler,
    WatchLaterStore? watchLater,
    PlaybackConfirmation? playbackConfirmation,
  }) : _playHandler = playHandler ?? PlayerLauncher.play,
       _confirmation = playbackConfirmation ?? PlaybackConfirmation(),
       _detectHandler =
           detectHandler ??
           ((String preferred) => MpvLauncher.detect(preferred: preferred)),
       _consoleCheckHandler =
           consoleCheckHandler ?? MpvLauncher.isConsoleSubsystem,
       _versionHandler = versionHandler ?? MpvLauncher.version,
       _dandanplayProbeHandler =
           dandanplayProbeHandler ?? DandanplayLauncher.probe,
       _androidPlayerProbeHandler =
           androidPlayerProbeHandler ?? _probeAndroidPlayer,
       _watchLater = watchLater ?? const WatchLaterStore();

  final SettingsController _settings;

  /// 真正拉起播放器的动作，测试里替换成替身以便断言播放请求。
  final PlayHandler _playHandler;

  /// mpv 探测动作，测试里替换成替身以免执行 where.exe。
  final MpvDetectHandler _detectHandler;

  /// 控制台子系统检查，测试里替换成同步替身 (见 [MpvConsoleCheckHandler])。
  final MpvConsoleCheckHandler _consoleCheckHandler;

  /// 「验证」时跑 `mpv --version` 的动作，测试里替换成替身 (见 [MpvVersionHandler])。
  final MpvVersionHandler _versionHandler;

  /// 弹弹 play 探测动作，测试里替换成替身以免执行 reg.exe。
  final DandanplayProbeHandler _dandanplayProbeHandler;

  /// Android 上「按包名调起」的播放器的安装探测动作，测试里替换成同步替身以免
  /// 真的发平台通道。
  final AndroidPlayerProbeHandler _androidPlayerProbeHandler;

  /// mpv 的续播记录，用来回答「上次看到第几集」。
  final WatchLaterStore _watchLater;

  /// Android 上「丢给外部播放器」的播放记录确认门 (见 [PlaybackConfirmation])。
  final PlaybackConfirmation _confirmation;

  /// 解析过的续播快照与它对应的目录指纹，见 [_watchLaterSnapshot]。
  WatchLaterSnapshot? _watchLaterSnapshotCache;
  String? _watchLaterSignature;

  /// 这份快照已经跟磁盘对过指纹了：同一轮界面重建里再读就只拿缓存，
  /// 见 [invalidateWatchLaterSnapshot]。
  bool _watchLaterVerified = false;

  String? _mpvExecutable;
  bool _mpvConsoleBuild = false;
  DandanplayProbe? _dandanplayProbe;

  /// Android 上各包名播放器装没装；只在 Android 上探测当前选中的那一档。
  final Map<PlayerKind, bool> _androidInstalled = <PlayerKind, bool>{};

  /// 探测请求的序号：只有最新一轮的结果才作数，见 [detect]。
  int _detectRequest = 0;

  /// 已经销毁：探测跨 await 之后不许再 [notifyListeners]。
  ///
  /// 对已销毁的 `ChangeNotifier` 通知会触发 debug 断言；应用退出与测试 teardown
  /// 时探测 (where.exe / reg.exe) 恰好还在路上就是这条路径。
  bool _disposed = false;

  /// 当前选中的播放器。
  PlayerKind get kind => _settings.settings.playerKind;

  /// 探测到的 mpv 路径，null 表示没找到 (或当前用的不是 mpv)。
  String? get mpvExecutable => _mpvExecutable;

  /// 探测到的 mpv 是否为控制台子系统程序 (启动时会闪黑窗)。
  bool get mpvIsConsoleBuild => _mpvConsoleBuild;

  /// 弹弹 play 的探测结果，当前用的不是弹弹 play 时为 null。
  DandanplayProbe? get dandanplayProbe => _dandanplayProbe;

  /// 设备上装没装 [kind] 这一档的 Android 应用；没探过的按没装算。
  bool androidPlayerInstalled(PlayerKind kind) =>
      _androidInstalled[kind] ?? false;

  /// 当前选中的播放器能不能用。
  ///
  /// 交给系统打开永远是「能用」：有没有关联程序是系统的事，本程序不参与决定。
  /// 概念版只查装没装 —— 装了之后认不认这个文件由它自己的 Intent filter 决定，
  /// 真不认时播放会带着壳给的原因失败。
  bool get ready => switch (kind) {
    PlayerKind.mpv => _mpvExecutable != null,
    PlayerKind.dandanplay => _dandanplayProbe?.ready ?? false,
    PlayerKind.dandanplayAndroid ||
    PlayerKind.mxPlayerPro ||
    PlayerKind.vlcAndroid => androidPlayerInstalled(kind),
    PlayerKind.system => true,
  };

  /// 当前播放器的一行现状，引导页与设置页共用同一份措辞。
  String get statusText {
    switch (kind) {
      case PlayerKind.mpv:
        final String? executable = _mpvExecutable;
        return executable == null
            ? '未找到 mpv，播放前请在设置里指定 mpv.exe 的路径'
            : '已找到 mpv：$executable';
      case PlayerKind.dandanplay:
        final DandanplayProbe? probe = _dandanplayProbe;
        if (probe == null) {
          return '还没探测弹弹 play';
        }
        if (probe.preferredMissing) {
          return '指定的 dandanplay.exe 不存在：${probe.preferredPath}';
        }
        final String? executable = probe.executable;
        if (executable != null) {
          return '已找到弹弹 play：$executable';
        }
        if (probe.protocolCommand != null) {
          return '弹弹 play 的专用链已注册，但解析不出程序路径';
        }
        return '没找到弹弹 play，请先安装它，或在设置里指定 dandanplay.exe 的路径';
      case PlayerKind.dandanplayAndroid:
      case PlayerKind.mxPlayerPro:
      case PlayerKind.vlcAndroid:
        final AndroidPlayer player = androidPlayerFor(kind)!;
        return AndroidPlayerLauncher.statusTextOf(
          player,
          androidPlayerInstalled(kind),
        );
      case PlayerKind.system:
        return '播放时把视频文件交给系统里注册的播放器打开';
    }
  }

  /// mpv 的续播记录里有解读不了的条目时的一句人话，正常时为 null。
  ///
  /// 读不出来的那些条目对应的作品会退回应用内播放记录 (或从头开始)，续播本身
  /// 不值得报错；这里只是把降级说出来 —— 静默降级的表现是「续播忽然回到第一集」，
  /// 用户无从排查。走 [_watchLaterSnapshot] 的同一份缓存，指纹没变时不重读文件。
  String? get watchLaterNotice => _noticeOf(_watchLaterSnapshot());

  /// 丢掉「快照已对过指纹」的信任，下一次查询重新给 watch_later 目录算一轮指纹。
  ///
  /// 由 `AppState` 在每次通知界面重建之前调用 (见它的 `notifyListeners` 覆写)：
  /// 一轮 build 里「续播提示 + 海报墙 + 继续观看」会读好几遍，每遍都
  /// `listSync` + 逐条 `statSync` 是白付的同步 I/O；而两次通知之间必须重新对一次
  /// 指纹 —— mpv 退出写完条目后，正是「下一次重建」这一刻要看到新数据
  /// (看完第 7 集退出、回来点续播)。
  void invalidateWatchLaterSnapshot() {
    _watchLaterVerified = false;
  }

  /// 最近的播放记录，最新的在最前；**一部作品只有一条** (见 [RecentPlay.dedupeKey])。
  List<RecentPlay> get recentPlays => _settings.settings.recent;

  /// 探测当前选中的播放器。
  ///
  /// 只探当前这一档：mpv 找可执行文件 (再顺手看看它是不是控制台子系统程序)，
  /// 弹弹 play 读专用链注册表项 (顺带把 dandanplay.exe 解析出来)，概念版查包名
  /// 装没装，系统默认不用探。
  ///
  /// 连着切播放器时会有多轮探测交错 (每轮里面还有好几次 await)：只认最新一轮的
  /// 结果，过期那轮的中间产物一律丢掉 —— 否则先发的探测可能后到，把刚换好的
  /// 播放器又写回旧的那份。
  Future<void> detect() async {
    final int request = ++_detectRequest;
    final AppSettings settings = _settings.settings;
    _mpvExecutable = null;
    _mpvConsoleBuild = false;
    _dandanplayProbe = null;
    _androidInstalled.clear();
    // Android 上没有 mpv、没有注册表，`where` / `reg` 两条命令必然白跑；唯一要探的
    // 是当前这一档的包名装没装 (走平台通道，不是进程)。
    if (AppPlatform.isAndroid) {
      final AndroidPlayer? target = androidPlayerFor(settings.playerKind);
      if (target != null) {
        final bool installed = await _androidPlayerProbeHandler(
          target.packageName,
        );
        if (request != _detectRequest || _disposed) {
          return;
        }
        _androidInstalled[target.kind] = installed;
      }
      if (!_disposed) {
        notifyListeners();
      }
      return;
    }
    switch (settings.playerKind) {
      case PlayerKind.mpv:
        final String? executable = await _detectHandler(settings.mpvPath);
        if (request != _detectRequest || _disposed) {
          return;
        }
        _mpvExecutable = executable;
        if (executable != null) {
          final bool consoleBuild = await _consoleCheckHandler(executable);
          if (request != _detectRequest || _disposed) {
            return;
          }
          _mpvConsoleBuild = consoleBuild;
        }
      case PlayerKind.dandanplay:
        // 留空时按 `ddplay:` 专用链的注册项自动识别，填了就优先用填的那个。
        final DandanplayProbe probe = await _dandanplayProbeHandler(
          settings.dandanplayPath,
        );
        if (request != _detectRequest || _disposed) {
          return;
        }
        _dandanplayProbe = probe;
      case PlayerKind.dandanplayAndroid:
      case PlayerKind.mxPlayerPro:
      case PlayerKind.vlcAndroid:
      case PlayerKind.system:
        // 三个包名播放器只在 Android 上可选，上面那个分支已经探过了；Windows 上
        // 读到这三档时配置早就被 `SettingsController._normalize` 夹成 mpv 了。
        break;
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 设置页「验证 mpv」：跑一次 `mpv --version` 并把版本行带回来；没法跑时为 null。
  ///
  /// 起进程这件事经注入通道做，与弹弹 play 的「验证」对称 —— 界面只负责展示，
  /// widget 测试里换成替身就不必真的拉起 mpv。
  Future<String?> verifyMpvVersion() async {
    final String? executable = _mpvExecutable;
    if (executable == null) {
      return null;
    }
    return _versionHandler(executable);
  }

  /// 换播放器；换完按新播放器重新探测一遍。
  Future<void> setPlayerKind(PlayerKind value) async {
    if (!PlayerKind.available.contains(value)) {
      return;
    }
    if (_settings.settings.playerKind == value) {
      return;
    }
    await _settings.update(
      (AppSettings current) => current.copyWith(playerKind: value),
    );
    await detect();
  }

  /// 手动指定 mpv 路径，传空字符串表示改回自动探测；改完重新探测。
  Future<void> setMpvPath(String path) async {
    await _settings.update(
      (AppSettings current) => current.copyWith(mpvPath: path.trim()),
    );
    await detect();
  }

  /// 手动指定弹弹 play 的可执行文件，传空字符串表示改回自动识别；改完重新探测。
  Future<void> setDandanplayPath(String path) async {
    await _settings.update(
      (AppSettings current) => current.copyWith(dandanplayPath: path.trim()),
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

  /// 用当前选中的播放器播放若干集，并写入播放记录。
  Future<PlayResult> play(
    MediaSeries series,
    List<MediaEpisode> episodes, {
    String? episodeLabel,
  }) async {
    final AppSettings settings = _settings.settings;
    final String? unavailable = _unavailableReason(settings);
    if (unavailable != null) {
      return PlayResult.failure(unavailable);
    }

    final PlayResult result = await _playHandler(
      PlayRequest(
        kind: settings.playerKind,
        episodes: episodes,
        executable: _executableFor(settings),
        title: series.title,
        episodeTitle: episodeLabel,
        fullscreen: settings.mpvFullscreen,
        watchLaterDir: _watchLater.resolveDirectory().path,
        subtitleDirs: MpvLauncher.subtitleDirsFor(
          autoLoad: settings.autoLoadSubtitles,
          folderName: settings.subtitleFolderName,
          detected:
              _ownerOf(series, episodes)?.subtitleDirs ?? const <String>[],
        ),
      ),
    );
    // 播放记录写下这一批的起点 (第一集)：它是「本次是从哪一集起播的」，连播时
    // 真正的进度只有 mpv 的 watch_later 知道，所以续播先问 [resumePointFor]，
    // 这条记录只是 mpv 记录读不到时的兜底 (用别的播放器时它就是唯一依据)。
    // mpv 退出时若把条目删掉 (播完一整集就会删)，兜底也不会指着一集已经看完的。
    if (result.ok) {
      // 记实际起播的那一集：请求的第一集可能已被滤掉 (文件不在)，记它会让续播
      // 指向一集死文件，见 [PlayResult.firstPlayedPath]。
      final MediaEpisode started = episodes.firstWhere(
        (MediaEpisode episode) => episode.path == result.firstPlayedPath,
        orElse: () => episodes.first,
      );
      Future<void> record() => _settings.update(
        (AppSettings current) => current.withRecent(
          RecentPlay(
            episodePath: started.path,
            episodeLabel: started.label,
            title: series.title,
            seriesKey: series.id,
            playedAt: DateTime.now(),
          ),
        ),
      );
      // Android 上这两条路都只保证 Intent 发出去了：「交给系统」可能先弹「打开
      // 方式」，「弹弹 play 概念版」也可能收下文件后报解析失败 —— 用户取消 / 退回
      // 时也算成功。所以记录要等应用真的退到后台才算播了 (见
      // [PlaybackConfirmation])；mpv / Windows 的弹弹 play 直接把进程拉起来，
      // 不必等。
      if (AppPlatform.isAndroid) {
        await _confirmation.expect(record);
      } else {
        await record();
      }
    }
    return result;
  }

  /// 应用退到后台 (hidden / paused)：确认「交给系统播放」确实发生了。
  Future<void> noteAppBackground() => _confirmation.enteredBackground();

  /// 应用回到前台：没等到后台就回来的，说明选择器被取消，丢掉待写的记录。
  void noteAppForeground() => _confirmation.returnedToForeground();

  /// 从续播点接着看：把该集及其之后的集数一起交给播放器。
  ///
  /// 后面几集是为了连播不断档 —— mpv 从续播那一集的位置接着放，放完自动进下一集，
  /// 与「播放全部」是同一种连播，只是起点不同；弹弹 play 的专用链、Android 上的
  /// 概念版与交给系统打开这三条路只带得动起播那一集，多出来的集数由它们自己决定
  /// 要不要接。
  Future<PlayResult> playFrom(MediaSeries series, ResumePoint resume) {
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

  /// 删掉一条「继续观看」记录 (卡片右上角悬停出现的小叉)；同样不等落盘。
  ///
  /// 按记录的身份删 (见 [RecentPlay.dedupeKey])：一部作品只会有一条记录，所以删掉
  /// 这一条就等于把这部作品从「继续观看」里拿下来，海报墙与续播兜底同时跟着变。
  void removeRecent(RecentPlay entry) {
    final String key = entry.dedupeKey;
    unawaited(
      _settings.update(
        (AppSettings current) => current.copyWith(
          recent: List<RecentPlay>.unmodifiable(
            current.recent.where((RecentPlay item) => item.dedupeKey != key),
          ),
        ),
      ),
    );
  }

  /// 这部作品该从哪一集接着看；完全没有记录时返回 null (从头开始)。
  ///
  /// 先看 mpv 的 watch_later：它记的是「真的播过哪个文件」，连播 (「播放全部」) 时
  /// 播到了第几集只有它知道 —— 应用自己的播放记录只记下起播的那一集，用它续播会
  /// 从第一集重来。watch_later 读不到时 (用户在 mpv 配置里关了续播、目录被清过，
  /// 或用的根本不是 mpv) 退回应用记录，仍然比「永远从头」强。
  ResumePoint? resumePointFor(MediaSeries series) {
    return _resumePointOf(series, _watchLaterSnapshot().entries);
  }

  /// 一批作品的续播点一次算完：目录指纹只做一轮。
  ///
  /// [resumePointFor] 每调一次就给 watch_later 目录做一轮指纹 (listSync + 每条目
  /// 一次 statSync，同步 I/O 全在 UI 线程上)；海报墙一屏十几张卡逐张调用就是把
  /// 目录翻十几遍。墙这类「一次画一批」的调用方走这里。
  Map<String, ResumePoint?> resumePointsFor(Iterable<MediaSeries> series) {
    final Map<String, WatchLaterEntry> watched = _watchLaterSnapshot().entries;
    return <String, ResumePoint?>{
      for (final MediaSeries item in series)
        item.id: _resumePointOf(item, watched),
    };
  }

  ResumePoint? _resumePointOf(
    MediaSeries series,
    Map<String, WatchLaterEntry> watched,
  ) {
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

  /// 现在这一档还不能播时的原因；可以播时返回 null。
  ///
  /// 拦在这里而不是让每一档各自失败：几种「找不到播放器」的措辞只有一处维护，
  /// 界面拿到的是同一形状的结果。
  String? _unavailableReason(AppSettings settings) {
    switch (settings.playerKind) {
      case PlayerKind.mpv:
        if (_mpvExecutable == null) {
          return '未找到 mpv，请在设置里指定 mpv.exe 的路径';
        }
      case PlayerKind.dandanplay:
        final DandanplayProbe? probe = _dandanplayProbe;
        if (probe == null || !probe.ready) {
          return probe?.preferredMissing ?? false
              ? '指定的 dandanplay.exe 不存在，点「自动」改回专用链里注册的那个'
              : '没找到弹弹 play，请先安装它，或在设置里指定 dandanplay.exe 的路径';
        }
      case PlayerKind.dandanplayAndroid:
      case PlayerKind.mxPlayerPro:
      case PlayerKind.vlcAndroid:
        if (!androidPlayerInstalled(settings.playerKind)) {
          final AndroidPlayer player = androidPlayerFor(settings.playerKind)!;
          return '没找到${player.appName}，'
              '请先在设备上安装它，或在设置里改成「系统默认」';
        }
      case PlayerKind.system:
        break;
    }
    return null;
  }

  /// 交给当前播放器的可执行文件：mpv 是探测到的 mpv，弹弹 play 是手动指定或从
  /// 专用链注册命令里解析出来的 dandanplay.exe (都没有时留空，改走专用链)，
  /// 两个包名播放器与交给系统打开时没有可执行文件。
  String _executableFor(AppSettings settings) => switch (settings.playerKind) {
    PlayerKind.mpv => _mpvExecutable ?? '',
    PlayerKind.dandanplay => _dandanplayProbe?.executable ?? '',
    PlayerKind.dandanplayAndroid ||
    PlayerKind.mxPlayerPro ||
    PlayerKind.vlcAndroid => '',
    PlayerKind.system => '',
  };

  /// 默认的安装探测：按包名问平台通道。
  static Future<bool> _probeAndroidPlayer(String package) async {
    for (final AndroidPlayer player in androidPlayers) {
      if (player.packageName == package) {
        return AndroidPlayerLauncher.isInstalled(player);
      }
    }
    return false;
  }

  /// 续播快照按「目录指纹」记忆化：指纹没变时不重读文件内容，只做一次
  /// listSync + statSync；同一轮界面重建里连这轮指纹也省掉。
  ///
  /// 指纹里含最新修改时间，所以 mpv 退出写完条目之后下一次查询就会重读 —— 这正是
  /// 「看完第 7 集退出，回来点续播」那条路径必须拿到新数据的地方。海报墙每张卡
  /// 的 [resumePointFor] 与首页的 [watchLaterNotice] 共用这一份缓存。
  WatchLaterSnapshot _watchLaterSnapshot() {
    // Android 上没有 mpv，watch_later 目录永远是空的：别再为它做一次
    // listSync + statSync，续播直接走应用自己的播放记录。
    if (AppPlatform.isAndroid) {
      return const WatchLaterSnapshot();
    }
    final WatchLaterSnapshot? cached = _watchLaterSnapshotCache;
    if (cached != null && _watchLaterVerified) {
      return cached;
    }
    final String signature = _watchLater.signatureSync();
    _watchLaterVerified = true;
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

  @override
  void dispose() {
    _disposed = true;
    // 关掉时还没确认的记录直接丢掉：没落盘就是没记，宁缺毋滥。
    _confirmation.dispose();
    super.dispose();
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
