import 'package:flutter/foundation.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/media_library.dart';
import '../models/resume_point.dart';
import '../models/tag_knowledge.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../services/watch_later_store.dart';
import 'catalog_controller.dart';
import 'library_controller.dart';
import 'player_controller.dart';
import 'settings_controller.dart';

export 'library_controller.dart' show LibraryScanHandler;

/// 全局应用状态：组装配置、媒体库、浏览视图与播放四个领域控制器，
/// 负责启动编排与跨控制器的动作，对外保持统一的查询 / 命令接口。
///
/// 各领域的状态与逻辑都在 `lib/state/` 下的同级控制器里，这里只做接线；
/// 一段逻辑如果开始变长，就该搬去对应的控制器，别堆回来。
class AppState extends ChangeNotifier {
  factory AppState({
    SettingsStore? store,
    MpvPlayHandler? playHandler,
    MpvDetectHandler? detectHandler,
    MpvConsoleCheckHandler? consoleCheckHandler,
    LibraryScanHandler? scanHandler,
    WatchLaterStore? watchLaterStore,
  }) {
    final SettingsController settings = SettingsController(store: store);
    final LibraryController library = LibraryController(
      settings,
      scanHandler: scanHandler,
    );
    return AppState._(
      settings,
      library,
      CatalogController(library, settings),
      PlayerController(
        settings,
        playHandler: playHandler,
        detectHandler: detectHandler,
        consoleCheckHandler: consoleCheckHandler,
        watchLater: watchLaterStore,
      ),
    );
  }

  AppState._(this._settings, this._library, this._catalog, this._player) {
    for (final ChangeNotifier controller in <ChangeNotifier>[
      _settings,
      _library,
      _catalog,
      _player,
    ]) {
      controller.addListener(notifyListeners);
    }
  }

  final SettingsController _settings;
  final LibraryController _library;
  final CatalogController _catalog;
  final PlayerController _player;

  bool _booting = true;

  bool get booting => _booting;

  AppSettings get settings => _settings.settings;

  String? get configNotice => _settings.configNotice;

  List<LibraryConfig> get libraries => settings.libraries;

  bool get hasLibraries => settings.libraries.isNotEmpty;

  SortMode get sortMode => settings.sortMode;

  ScanReport? get report => _library.report;

  bool get scanning => _library.scanning;

  /// 扫描进度文本，形如 `正在扫描 动画 (1/2)`。
  String? get scanStatus => _library.scanStatus;

  String? get scanError => _library.scanError;

  /// 扫描耗时，未扫描过时为 null。
  Duration? get lastScanElapsed => _library.lastScanElapsed;

  /// 已经扫描到的海报入口总数。
  int get totalEntryCount => _library.totalEntryCount;

  /// 全部媒体库「含视频但没有 Thumbs」的目录总数。
  int get totalSkippedVideoDirs => _library.totalSkippedVideoDirs;

  /// 某个媒体库「含视频但没有 Thumbs」的目录数，用于设置页统计。
  int skippedVideoDirCountOf(String libraryPath) =>
      _library.skippedVideoDirCountOf(libraryPath);

  /// 某个媒体库「含视频但没有 Thumbs」的目录样本，供设置页弹窗列出。
  List<String> skippedVideoDirsOf(String libraryPath) =>
      _library.skippedVideoDirsOf(libraryPath);

  /// 首页空墙提示：有媒体库扫完一个入口都没有、但下面有含视频的目录时非 null。
  String? get emptyWallHint => _library.emptyWallHint;

  Set<String>? get scannedTagTexts => _library.scannedTagTexts;

  List<String> get unknownTags => _library.unknownTags;

  String get query => _catalog.query;

  /// 当前选中的媒体库路径，null 表示全部媒体库。
  String? get activeLibraryPath => _catalog.activeLibraryPath;

  /// 当前筛选与排序下要展示的系列列表。
  List<MediaSeries> get visibleSeries => _catalog.visibleSeries;

  /// 首页需要直接打开的作品 id，未消费时非空。
  String? get pendingOpenSeriesId => _catalog.pendingOpenSeriesId;

  /// 探测到的 mpv 路径，null 表示没找到。
  String? get mpvExecutable => _player.mpvExecutable;

  /// 探测到的 mpv 是否为控制台子系统程序 (启动时会闪黑窗)。
  bool get mpvIsConsoleBuild => _player.mpvIsConsoleBuild;

  /// mpv 的续播记录里有解读不了的条目时的一句人话，正常时为 null。
  String? get watchLaterNotice => _player.watchLaterNotice;

  List<RecentPlay> get recentPlays => _player.recentPlays;

  /// 读取配置、探测 mpv、按需自动扫描。
  ///
  /// [openTarget] 来自启动参数：可以是一个海报入口目录的路径，也可以是一段标题关键字，
  /// 扫描完成后由首页取出并直接打开对应作品。
  Future<void> bootstrap({String? openTarget}) async {
    _booting = true;
    notifyListeners();

    await _settings.load();
    // 先把上次选中的媒体库与排序方式接回来，再扫描 —— 首次画出来的墙就是用户
    // 上次离开时的样子，不会先闪一下「全部媒体库」再切成某个库。
    _catalog.restoreStoredSelection();
    await _player.detect();
    _booting = false;
    notifyListeners();

    if (hasLibraries) {
      await _library.rescan();
    }

    final String target = (openTarget ?? '').trim();
    if (target.isNotEmpty) {
      _catalog.openTarget(target);
    }
  }

  /// 取出并清空待打开的作品 id。
  String? consumePendingOpen() => _catalog.consumePendingOpen();

  /// 全量重扫所有启用的媒体库。
  Future<void> rescan() => _library.rescan();

  /// 添加一个媒体库并立即扫描；返回非 null 时是不能添加的原因。
  Future<String?> addLibrary(String path) => _library.addLibrary(path);

  /// 移除一个媒体库并立即扫描。
  Future<void> removeLibrary(String path) async {
    // 选中的媒体库要先撤掉，否则重扫的每一帧都会按已不存在的路径过滤出空墙。
    if (_catalog.activeLibraryPath == path) {
      _catalog.setActiveLibrary(null);
    }
    await _library.removeLibrary(path);
  }

  /// 启用 / 停用一个媒体库并立即扫描。
  Future<void> toggleLibrary(String path) => _library.toggleLibrary(path);

  /// 更新标签名单并重新扫描，让新的归类立刻反映到海报墙。
  Future<void> updateTagKnowledge(TagKnowledge knowledge) =>
      _library.updateTagKnowledge(knowledge);

  /// 切换媒体库并落盘；传 null 表示「全部媒体库」。
  Future<void> setActiveLibrary(String? path) =>
      _catalog.setActiveLibrary(path);

  void setQuery(String value) => _catalog.setQuery(value);

  Future<void> setSortMode(SortMode mode) => _catalog.setSortMode(mode);

  /// 手动指定 mpv 路径，传空字符串表示改回自动探测。
  Future<void> setMpvPath(String path) => _player.setMpvPath(path);

  /// 是否让 mpv 播放时全屏。
  Future<void> setMpvFullscreen(bool value) => _player.setMpvFullscreen(value);

  /// 是否把子目录里的外挂字幕交给 mpv。
  Future<void> setAutoLoadSubtitles(bool value) =>
      _player.setAutoLoadSubtitles(value);

  /// 设置存放外挂字幕的子目录名，非法输入按 [AppSettings] 的规则规范化。
  Future<void> setSubtitleFolderName(String value) =>
      _player.setSubtitleFolderName(value);

  /// 用 mpv 播放若干集，并写入播放记录。
  Future<MpvLaunchResult> play(
    MediaSeries series,
    List<MediaEpisode> episodes, {
    String? episodeLabel,
  }) => _player.play(series, episodes, episodeLabel: episodeLabel);

  /// 这部作品的续播点；没有任何记录时返回 null (从头开始)。
  ResumePoint? resumePointFor(MediaSeries series) =>
      _player.resumePointFor(series);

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

  void clearRecent() => _player.clearRecent();

  /// 某个媒体库扫描到的入口数，用于设置页统计。
  int entryCountOf(String libraryPath) => _library.entryCountOf(libraryPath);

  /// 按媒体库路径取出扫描到的入口，供详情页定位系列使用。
  List<MediaEntry> entriesOf(String libraryPath) =>
      _library.entriesOf(libraryPath);

  /// 按系列 id 取回系列，用于从播放记录跳转。
  MediaSeries? seriesById(String id) => _catalog.seriesById(id);

  @override
  void dispose() {
    for (final ChangeNotifier controller in <ChangeNotifier>[
      _settings,
      _library,
      _catalog,
      _player,
    ]) {
      controller.removeListener(notifyListeners);
      controller.dispose();
    }
    super.dispose();
  }
}
