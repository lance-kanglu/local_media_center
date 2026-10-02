import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/media_library.dart';
import '../models/media_meta.dart';
import '../models/tag_knowledge.dart';
import '../services/library_scanner.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../utils/text_collator.dart';

/// 全量扫描的函数签名，便于测试替换成不做 isolate 隔离的同步版本。
typedef LibraryScanHandler = Future<ScanReport> Function(
  List<LibraryConfig> libraries, {
  void Function(int index, LibraryScanResult result)? onProgress,
  TagKnowledge? knowledge,
});

/// 全局应用状态：配置、扫描结果、筛选条件与播放调度。
class AppState extends ChangeNotifier {
  AppState({
    SettingsStore? store,
    MpvPlayHandler? playHandler,
    MpvDetectHandler? detectHandler,
    MpvConsoleCheckHandler? consoleCheckHandler,
    LibraryScanHandler? scanHandler,
  }) : _store = store ?? const SettingsStore(),
       _playHandler = playHandler ?? MpvLauncher.play,
       _detectHandler =
           detectHandler ??
           ((String preferred) => MpvLauncher.detect(preferred: preferred)),
       _consoleCheckHandler =
           consoleCheckHandler ?? MpvLauncher.isConsoleSubsystem,
       _scanHandler = scanHandler ?? LibraryScanner.scan;

  final SettingsStore _store;

  /// 真正拉起 mpv 的动作，测试里替换成替身以便断言播放请求。
  final MpvPlayHandler _playHandler;

  /// mpv 探测动作，测试里替换成替身以免执行 where.exe。
  final MpvDetectHandler _detectHandler;

  /// 控制台子系统检查，测试里替换成同步替身（见 [MpvConsoleCheckHandler]）。
  final MpvConsoleCheckHandler _consoleCheckHandler;

  /// 媒体库扫描动作，测试里替换成同步版本。
  final LibraryScanHandler _scanHandler;

  AppSettings _settings = const AppSettings();
  ScanReport? _report;
  bool _booting = true;
  bool _scanning = false;
  String? _scanStatus;
  String? _scanError;
  String? _activeLibraryPath;
  String _query = '';
  String? _mpvExecutable;
  bool _mpvConsoleBuild = false;
  String? _configNotice;
  Future<void> _persistQueue = Future<void>.value();

  List<MediaSeries>? _visibleCache;
  List<MediaSeries>? _allSeriesCache;
  Map<String, MediaSeries>? _seriesIndex;
  String? _pendingOpenSeriesId;

  AppSettings get settings => _settings;

  ScanReport? get report => _report;

  bool get booting => _booting;

  bool get scanning => _scanning;

  /// 扫描进度文本，形如 `正在扫描 动画 (1/2)`。
  String? get scanStatus => _scanStatus;

  String? get scanError => _scanError;

  /// 配置文件损坏时的说明 (已恢复或已按默认值启动)，正常时为 null。
  String? get configNotice => _configNotice;

  String get query => _query;

  SortMode get sortMode => _settings.sortMode;

  /// 当前选中的媒体库路径，null 表示全部媒体库。
  String? get activeLibraryPath => _activeLibraryPath;

  List<LibraryConfig> get libraries => _settings.libraries;

  /// 探测到的 mpv 路径，null 表示没找到。
  String? get mpvExecutable => _mpvExecutable;

  /// 探测到的 mpv 是否为控制台子系统程序 (启动时会闪黑窗)。
  bool get mpvIsConsoleBuild => _mpvConsoleBuild;

  List<RecentPlay> get recentPlays => _settings.recent;

  /// 是否已经配置了媒体库。
  bool get hasLibraries => _settings.libraries.isNotEmpty;

  /// 已经扫描到的海报入口总数。
  int get totalEntryCount => _report?.totalEntries ?? 0;

  /// 扫描耗时，未扫描过时为 null。
  Duration? get lastScanElapsed => _report?.elapsed;

  /// 读取配置、探测 mpv、按需自动扫描。
  ///
  /// [openTarget] 来自启动参数：可以是一个海报入口目录的路径，也可以是一段标题关键字，
  /// 扫描完成后由首页取出并直接打开对应作品。
  Future<void> bootstrap({String? openTarget}) async {
    _booting = true;
    notifyListeners();

    final SettingsLoadResult loaded = await _store.load();
    _settings = loaded.settings;
    if (loaded.hasNotice) {
      _configNotice = loaded.notice;
    }
    if (loaded.tagKnowledgeReset) {
      // 丢掉旧版标签名单是一次性的迁移：立刻按新版本落盘，
      // 否则下次启动还会读到旧名单、再提示一遍。
      await _persist();
    }
    await _detectMpv();
    _booting = false;
    notifyListeners();

    if (_settings.libraries.isNotEmpty) {
      await rescan();
    }

    final String target = (openTarget ?? '').trim();
    if (target.isNotEmpty) {
      _pendingOpenSeriesId = _resolveOpenTarget(target);
      if (_pendingOpenSeriesId != null) {
        notifyListeners();
      }
    }
  }

  /// 首页需要直接打开的作品 id，未消费时非空。
  String? get pendingOpenSeriesId => _pendingOpenSeriesId;

  /// 取出并清空待打开的作品 id。
  String? consumePendingOpen() {
    final String? pending = _pendingOpenSeriesId;
    _pendingOpenSeriesId = null;
    return pending;
  }

  /// 把启动参数解析成系列 id：先按入口目录路径精确匹配，再退化为标题关键字。
  String? _resolveOpenTarget(String target) {
    final String needle = target
        .replaceAll(RegExp(r'[\\/]+$'), '')
        .toLowerCase();

    for (final MediaSeries series in _allSeries()) {
      for (final MediaEntry entry in series.versions) {
        if (entry.dirPath.replaceAll(RegExp(r'[\\/]+$'), '').toLowerCase() ==
            needle) {
          return series.id;
        }
        if (baseNameOf(entry.dirPath).toLowerCase() == needle) {
          return series.id;
        }
      }
    }

    for (final MediaSeries series in _allSeries()) {
      if (series.title.toLowerCase().contains(needle)) {
        return series.id;
      }
    }
    return null;
  }

  /// 重新探测 mpv。
  Future<void> _detectMpv() async {
    _mpvExecutable = await _detectHandler(_settings.mpvPath);
    if (_mpvExecutable != null) {
      _mpvConsoleBuild = await _consoleCheckHandler(_mpvExecutable!);
    }
  }

  /// 全量重扫所有启用的媒体库。
  Future<void> rescan() async {
    if (_settings.libraries.every(
      (LibraryConfig library) => !library.enabled,
    )) {
      _report = null;
      _invalidate();
      notifyListeners();
      return;
    }

    _scanning = true;
    _scanError = null;
    _scanStatus = '准备扫描. . .';
    notifyListeners();

    final List<LibraryConfig> enabled = <LibraryConfig>[
      for (final LibraryConfig library in _settings.libraries)
        if (library.enabled) library,
    ];

    try {
      final ScanReport report = await _scanHandler(
        _settings.libraries,
        onProgress: (int index, LibraryScanResult result) {
          _scanStatus =
              '正在扫描 ${result.library.displayName} (${index + 1}/${enabled.length})';
          notifyListeners();
        },
        knowledge: _settings.tagKnowledge,
      );
      _report = report;

      final List<String> failures = <String>[
        for (final LibraryScanResult result in report.libraries)
          if (!result.ok) '${result.library.displayName}：${result.error}',
      ];
      _scanError = failures.isEmpty ? null : failures.join('；');
    } on Object catch (error) {
      _scanError = '扫描失败：$error';
    } finally {
      _scanning = false;
      _scanStatus = null;
      _invalidate();
      notifyListeners();
    }
  }

  /// 添加一个媒体库并立即扫描。
  Future<String?> addLibrary(String path) async {
    final String normalized = _normalizePath(path);
    final String? invalid = await ScanReport.validateLibraryPath(normalized);
    if (invalid != null) {
      return invalid;
    }
    final bool exists = _settings.libraries.any(
      (LibraryConfig library) =>
          library.path.toLowerCase() == normalized.toLowerCase(),
    );
    if (exists) {
      return '该文件夹已经在媒体库列表中';
    }

    _settings = _settings.copyWith(
      libraries: <LibraryConfig>[
        ..._settings.libraries,
        LibraryConfig(path: normalized),
      ],
      hasCompletedFirstRun: true,
    );
    _invalidate();
    notifyListeners();
    await _persist();
    await rescan();
    return null;
  }

  /// 移除一个媒体库。
  Future<void> removeLibrary(String path) async {
    _settings = _settings.copyWith(
      libraries: <LibraryConfig>[
        for (final LibraryConfig library in _settings.libraries)
          if (library.path != path) library,
      ],
    );
    if (_activeLibraryPath == path) {
      _activeLibraryPath = null;
    }
    _invalidate();
    notifyListeners();
    await _persist();
    await rescan();
  }

  /// 启用 / 停用一个媒体库。
  Future<void> toggleLibrary(String path) async {
    _settings = _settings.copyWith(
      libraries: <LibraryConfig>[
        for (final LibraryConfig library in _settings.libraries)
          if (library.path == path)
            library.copyWith(enabled: !library.enabled)
          else
            library,
      ],
    );
    _invalidate();
    notifyListeners();
    await _persist();
    await rescan();
  }

  /// 手动指定 mpv 路径，传空字符串表示改回自动探测。
  Future<void> setMpvPath(String path) async {
    _settings = _settings.copyWith(mpvPath: path.trim());
    notifyListeners();
    await _persist();
    await _detectMpv();
    notifyListeners();
  }

  /// 是否让 mpv 播放时全屏。
  Future<void> setMpvFullscreen(bool value) async {
    if (_settings.mpvFullscreen == value) {
      return;
    }
    _settings = _settings.copyWith(mpvFullscreen: value);
    notifyListeners();
    await _persist();
  }

  /// 是否把子目录里的外挂字幕交给 mpv。
  Future<void> setAutoLoadSubtitles(bool value) async {
    if (_settings.autoLoadSubtitles == value) {
      return;
    }
    _settings = _settings.copyWith(autoLoadSubtitles: value);
    notifyListeners();
    await _persist();
  }

  /// 设置存放外挂字幕的子目录名，非法输入按 [AppSettings] 的规则规范化。
  /// 只影响之后的播放，不需要重新扫描媒体库。
  Future<void> setSubtitleFolderName(String value) async {
    final String normalized = AppSettings.normalizeSubtitleFolderName(value);
    if (_settings.subtitleFolderName == normalized) {
      return;
    }
    _settings = _settings.copyWith(subtitleFolderName: normalized);
    notifyListeners();
    await _persist();
  }

  /// 更新标签名单并重新扫描，让新的归类立刻反映到海报墙。
  Future<void> updateTagKnowledge(TagKnowledge knowledge) async {
    if (knowledge == _settings.tagKnowledge) {
      return;
    }
    _settings = _settings.copyWith(tagKnowledge: knowledge);
    _invalidate();
    notifyListeners();
    await _persist();
    await rescan();
  }

  void setActiveLibrary(String? path) {
    if (_activeLibraryPath == path) {
      return;
    }
    _activeLibraryPath = path;
    _invalidate();
    notifyListeners();
  }

  void setQuery(String value) {
    if (_query == value) {
      return;
    }
    _query = value;
    _invalidate();
    notifyListeners();
  }

  Future<void> setSortMode(SortMode mode) async {
    if (_settings.sortMode == mode) {
      return;
    }
    _settings = _settings.copyWith(sortMode: mode);
    _invalidate();
    notifyListeners();
    await _persist();
  }

  void clearRecent() {
    _settings = _settings.copyWith(recent: const <RecentPlay>[]);
    notifyListeners();
    unawaited(_persist());
  }

  /// 某个媒体库扫描到的入口数，用于设置页统计。
  int entryCountOf(String libraryPath) {
    final ScanReport? report = _report;
    if (report == null) {
      return 0;
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == libraryPath) {
        return result.entries.length;
      }
    }
    return 0;
  }

  /// 扫描结果里还没归类的标签：既不是规格 / 语言，也没落进「标签知识」的两张名单。
  ///
  /// 这不是一份持久化名单，而是从扫描结果现算的：用户在设置页把某个标签拖进
  /// 制作公司或压制 / 字幕组之后，重新扫描时它就有了归属，自然从这里消失。
  /// 排序先按出现次数从多到少，次数相同再按系统排序规则排，保证列表稳定。
  List<String> get unknownTags {
    final _ScanTagIndex index = _scanTagIndex();
    final Map<String, String> display = index.unknownDisplay;
    final List<String> result = <String>[
      for (final String key in display.keys) display[key]!,
    ];
    result.sort((String a, String b) {
      final int byCount = index.unknownCounts[TagKnowledge.normalize(b)]!
          .compareTo(index.unknownCounts[TagKnowledge.normalize(a)]!);
      return byCount != 0 ? byCount : TextCollator.compare(a, b);
    });
    return result;
  }

  /// 当前扫描结果里出现过的全部标签 (归一化文本)。
  ///
  /// 设置页拿它判断「名单里的条目还在不在库里」：不在的渲染成灰色。
  /// 还没扫描过 ([report] 为 null，例如一个媒体库都没有、或全部停用) 时返回 null ——
  /// 没有扫描结果就无从判断，此时不该把整份名单都判成「库里没有」。
  Set<String>? get scannedTagTexts {
    if (_report == null) {
      return null;
    }
    return _scanTagIndex().all;
  }

  /// 把当前扫描结果里的标签过一遍，同时得到「全部标签」与「未归类标签的计数」。
  ///
  /// 两个 getter 都要走这一遍 (设置页一次构建里各调一次)，因此共用一个内部方法，
  /// 免得两处各写一份同样的双层循环。
  _ScanTagIndex _scanTagIndex() {
    final Set<String> all = <String>{};
    final Map<String, int> unknownCounts = <String, int>{};
    final Map<String, String> unknownDisplay = <String, String>{};

    for (final MediaEntry entry
        in _report?.allEntries ?? const <MediaEntry>[]) {
      for (final MediaTag tag in entry.meta.tags) {
        final String key = TagKnowledge.normalize(tag.text);
        if (key.isEmpty) {
          continue;
        }
        all.add(key);
        if (tag.kind != TagKind.unknown) {
          continue;
        }
        unknownCounts[key] = (unknownCounts[key] ?? 0) + 1;
        unknownDisplay.putIfAbsent(key, () => tag.text);
      }
    }

    return _ScanTagIndex(
      all: all,
      unknownCounts: unknownCounts,
      unknownDisplay: unknownDisplay,
    );
  }

  /// 按媒体库路径取出扫描到的入口，供详情页定位系列使用。
  List<MediaEntry> entriesOf(String libraryPath) {
    final ScanReport? report = _report;
    if (report == null) {
      return const <MediaEntry>[];
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == libraryPath) {
        return result.entries;
      }
    }
    return const <MediaEntry>[];
  }

  /// 当前筛选与排序下要展示的系列列表。
  List<MediaSeries> get visibleSeries {
    final List<MediaSeries>? cached = _visibleCache;
    if (cached != null) {
      return cached;
    }
    final List<MediaEntry> entries = _visibleEntries();
    final List<MediaSeries> result = _sorted(groupIntoSeries(entries));
    _visibleCache = result;
    return result;
  }

  /// 按系列 id 取回系列，用于从播放记录跳转。
  MediaSeries? seriesById(String id) {
    final Map<String, MediaSeries>? cached = _seriesIndex;
    if (cached != null) {
      return cached[id];
    }
    final Map<String, MediaSeries> index = <String, MediaSeries>{
      for (final MediaSeries series in _allSeries()) series.id: series,
    };
    _seriesIndex = index;
    return index[id];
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
    final MpvLaunchResult result = await _playHandler(
      MpvPlayRequest(
        executable: executable,
        episodes: episodes,
        title: series.title,
        episodeTitle: episodeLabel,
        fullscreen: _settings.mpvFullscreen,
        subtitleDirs: MpvLauncher.subtitleDirsFor(
          autoLoad: _settings.autoLoadSubtitles,
          folderName: _settings.subtitleFolderName,
          detected:
              _ownerOf(series, episodes)?.subtitleDirs ?? const <String>[],
        ),
      ),
    );
    // 播放记录写连播的起点 (第一集)：海报上的悬停播放据此把第一集交给 mpv，
    // 具体跳到哪一集的哪个进度由 mpv 的 --save-position-on-quit 自己续，
    // 应用层不追踪连播在 mpv 里实际停在哪。
    if (result.ok) {
      _settings = _settings.withRecent(
        RecentPlay(
          episodePath: episodes.first.path,
          episodeLabel: episodes.first.label,
          title: series.title,
          seriesKey: series.id,
          playedAt: DateTime.now(),
        ),
      );
      notifyListeners();
      await _persist();
    }
    return result;
  }

  List<MediaEntry> _visibleEntries() {
    final ScanReport? report = _report;
    if (report == null) {
      return const <MediaEntry>[];
    }

    List<MediaEntry> entries;
    final String? active = _activeLibraryPath;
    if (active == null) {
      entries = report.allEntries;
    } else {
      entries = <MediaEntry>[
        for (final LibraryScanResult result in report.libraries)
          if (result.library.path == active) ...result.entries,
      ];
    }

    final String needle = _query.trim().toLowerCase();
    if (needle.isEmpty) {
      return entries;
    }
    return <MediaEntry>[
      for (final MediaEntry entry in entries)
        if (_matches(entry, needle)) entry,
    ];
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

  /// 标题、目录名、标签、集数文件名都参与搜索。
  static bool _matches(MediaEntry entry, String needle) {
    if (entry.meta.title.toLowerCase().contains(needle)) {
      return true;
    }
    if (entry.folderName.toLowerCase().contains(needle)) {
      return true;
    }
    for (final MediaTag tag in entry.meta.tags) {
      if (tag.text.toLowerCase().contains(needle)) {
        return true;
      }
    }
    if (entry.episodes.any(
      (MediaEpisode episode) => episode.fileName.toLowerCase().contains(needle),
    )) {
      return true;
    }
    return entry.dirPath.toLowerCase().contains(needle);
  }

  List<MediaSeries> _allSeries() {
    final List<MediaSeries>? cached = _allSeriesCache;
    if (cached != null) {
      return cached;
    }
    final ScanReport? report = _report;
    if (report == null) {
      return const <MediaSeries>[];
    }
    final List<MediaSeries> result = groupIntoSeries(report.allEntries);
    _allSeriesCache = result;
    return result;
  }

  List<MediaSeries> _sorted(List<MediaSeries> input) {
    final List<MediaSeries> result = List<MediaSeries>.of(input);
    final SortMode mode = _settings.sortMode;
    if (mode == SortMode.titleAsc) {
      result.sort(_byTitle);
    } else if (mode == SortMode.yearAsc) {
      result.sort(_byYearAsc);
    } else if (mode == SortMode.yearDesc) {
      result.sort(_byYearDesc);
    } else {
      result.sort(_byRecentlyModified);
    }
    return result;
  }

  static int _byTitle(MediaSeries a, MediaSeries b) =>
      TextCollator.compare(a.title, b.title);

  /// 缺年份的一律排在最后，其次按月，最后按标题。
  static int _byYearAsc(MediaSeries a, MediaSeries b) {
    final int? yearA = a.year;
    final int? yearB = b.year;
    if (yearA == null && yearB == null) {
      return _byTitle(a, b);
    }
    if (yearA == null) {
      return 1;
    }
    if (yearB == null) {
      return -1;
    }
    if (yearA != yearB) {
      return yearA.compareTo(yearB);
    }
    return (a.month ?? 0).compareTo(b.month ?? 0);
  }

  static int _byYearDesc(MediaSeries a, MediaSeries b) {
    final int? yearA = a.year;
    final int? yearB = b.year;
    if (yearA == null && yearB == null) {
      return _byTitle(a, b);
    }
    if (yearA == null) {
      return 1;
    }
    if (yearB == null) {
      return -1;
    }
    if (yearA != yearB) {
      return yearB.compareTo(yearA);
    }
    return (b.month ?? 0).compareTo(a.month ?? 0);
  }

  static int _byRecentlyModified(MediaSeries a, MediaSeries b) {
    final DateTime? left = a.latestModifiedAt;
    final DateTime? right = b.latestModifiedAt;
    if (left == null && right == null) {
      return _byTitle(a, b);
    }
    if (left == null) {
      return 1;
    }
    if (right == null) {
      return -1;
    }
    final int byTime = right.compareTo(left);
    return byTime != 0 ? byTime : _byTitle(a, b);
  }

  void _invalidate() {
    _visibleCache = null;
    _allSeriesCache = null;
    _seriesIndex = null;
  }

  /// 把保存动作串成队列，避免两次写入交叠出半个 JSON；
  /// 排在后面的保存拿到的总是最新快照。
  Future<void> _persist() {
    final Future<void> next = _persistQueue.then((_) async {
      final AppSettings snapshot = _settings;
      try {
        await _store.save(snapshot);
      } on Object catch (error) {
        debugPrint('保存配置失败：$error');
      }
    });
    _persistQueue = next;
    return next;
  }

  static String _normalizePath(String path) {
    var value = path.trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1).trim();
    }
    return value;
  }
}

/// 一次「把扫描结果里的标签过一遍」的产物，见 [AppState._scanTagIndex]。
@immutable
class _ScanTagIndex {
  const _ScanTagIndex({
    required this.all,
    required this.unknownCounts,
    required this.unknownDisplay,
  });

  /// 归一化后的全部标签文本，用来判断名单里的条目还在不在库里。
  final Set<String> all;

  /// 未归类标签 (归一化文本) → 出现次数。
  final Map<String, int> unknownCounts;

  /// 未归类标签 (归一化文本) → 展示用原文 (第一次见到的那个写法)。
  final Map<String, String> unknownDisplay;
}
