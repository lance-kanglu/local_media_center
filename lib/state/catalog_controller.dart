import 'package:flutter/foundation.dart';

import '../models/home_stat.dart';
import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/media_library.dart';
import '../models/media_meta.dart';
import '../services/settings_store.dart';
import '../utils/text_collator.dart';
import 'library_controller.dart';
import 'settings_controller.dart';

/// 海报墙的浏览视图：搜索关键字、当前媒体库与排序方式决定展示哪些系列，
/// 以及按系列 id 取回系列 (供「继续观看」跳回详情页)。
///
/// 展示结果是纯派生数据，这里用「输入即缓存键」的记忆化：扫描报告 (按对象
/// 身份)、排序、关键字、媒体库任一变化都会自然失效，不需要调用方记得清缓存。
class CatalogController extends ChangeNotifier {
  CatalogController(this._library, this._settings);

  final LibraryController _library;
  final SettingsController _settings;

  String _query = '';
  String? _activeLibraryPath;
  String? _pendingOpenSeriesId;
  bool _onlyFavorites = false;

  bool _seriesComputed = false;
  ScanReport? _seriesReport;
  List<MediaSeries>? _allSeriesCache;
  Map<String, MediaSeries>? _seriesIndex;
  (Object?, SortMode, String, String?, List<String>, bool)? _visibleKey;
  List<MediaSeries>? _visibleCache;

  String get query => _query;

  /// 当前排序方式 (存放在配置里，排序是浏览视图的事)。
  SortMode get sortMode => _settings.settings.sortMode;

  /// 当前选中的媒体库路径，null 表示全部媒体库。
  String? get activeLibraryPath => _activeLibraryPath;

  /// 「只看收藏」开关：只影响当前会话的浏览视图，不落盘。
  bool get onlyFavorites => _onlyFavorites;

  /// 首页需要直接打开的作品 id，未消费时非空。
  String? get pendingOpenSeriesId => _pendingOpenSeriesId;

  /// 当前筛选与排序下要展示的系列列表。
  List<MediaSeries> get visibleSeries {
    final ScanReport? report = _library.report;
    final List<String> favorites = _settings.settings.favorites;
    final (Object?, SortMode, String, String?, List<String>, bool) key = (
      report,
      _settings.settings.sortMode,
      _query,
      _activeLibraryPath,
      // 收藏名单换了 (实例由 copyWith 换出)，可见结果也要跟着重算。
      favorites,
      _onlyFavorites,
    );
    final List<MediaSeries>? cached = _visibleCache;
    if (cached != null && _visibleKey == key) {
      return cached;
    }
    final List<MediaSeries> grouped = groupIntoSeries(_visibleEntries(report));
    final List<MediaSeries> result = _sorted(
      _onlyFavorites
          ? <MediaSeries>[
              for (final MediaSeries series in grouped)
                if (favorites.contains(series.id)) series,
            ]
          : grouped,
    );
    _visibleKey = key;
    _visibleCache = result;
    return result;
  }

  void setQuery(String value) {
    if (_query == value) {
      return;
    }
    _query = value;
    notifyListeners();
  }

  /// 改选中的媒体库并落盘；[path] 为 null 表示「全部媒体库」。
  ///
  /// 落盘是异步的 (与 [setSortMode] 同一条队列)，界面先按新选择重画。
  Future<void> setActiveLibrary(String? path) {
    if (_activeLibraryPath == path) {
      return Future<void>.value();
    }
    _activeLibraryPath = path;
    notifyListeners();
    return _settings.update(
      (AppSettings current) => current.copyWith(activeLibraryPath: path ?? ''),
    );
  }

  /// 启动时把上次选中的媒体库接回来。
  ///
  /// 只在它仍然是「已配置且启用」的库时接管：库被删掉或被停用之后不能再把海报墙
  /// 过滤成空墙 (停用的库不参与扫描，选中它只会得到一面空墙)。遇到这种过期选择
  /// 就地清掉，免得每次启动都白试一遍。
  void restoreStoredSelection() {
    final AppSettings settings = _settings.settings;
    final String stored = settings.activeLibraryPath;
    if (stored.isEmpty) {
      return;
    }
    final bool usable = settings.libraries.any(
      (LibraryConfig library) => library.path == stored && library.enabled,
    );
    if (usable) {
      if (_activeLibraryPath != stored) {
        _activeLibraryPath = stored;
        notifyListeners();
      }
      return;
    }
    _settings.update(
      (AppSettings current) => current.copyWith(activeLibraryPath: ''),
    );
  }

  /// 改排序方式并落盘；展示结果在下次取 [visibleSeries] 时按新方式重算。
  Future<void> setSortMode(SortMode mode) {
    if (_settings.settings.sortMode == mode) {
      return Future<void>.value();
    }
    return _settings.update(
      (AppSettings current) => current.copyWith(sortMode: mode),
    );
  }

  /// 显示 / 隐藏首页顶部工具条的一项统计，立即落盘。
  ///
  /// 四项允许全开也允许全关；顺序由 [HomeStat.values] 固定，这里刻意不提供
  /// 调整顺序的入口。落盘的是「隐去哪几项」(见 `AppSettings.hiddenHomeStats`)。
  Future<void> setHomeStatVisible(HomeStat stat, bool visible) {
    final Set<HomeStat> hidden = <HomeStat>{
      ..._settings.settings.hiddenHomeStats,
    };
    final bool changed = visible ? hidden.remove(stat) : hidden.add(stat);
    if (!changed) {
      return Future<void>.value();
    }
    return _settings.update(
      (AppSettings current) =>
          current.copyWith(hiddenHomeStats: Set<HomeStat>.unmodifiable(hidden)),
    );
  }

  /// 切「只看收藏」。只影响当前会话的浏览视图，刻意不落盘：
  /// 开关是「这次只想看收藏」的临时意图，不像排序那样属于浏览习惯。
  void setOnlyFavorites(bool value) {
    if (_onlyFavorites == value) {
      return;
    }
    _onlyFavorites = value;
    notifyListeners();
  }

  /// 这部作品收没收藏。
  bool isFavorite(String seriesId) =>
      _settings.settings.favorites.contains(seriesId);

  /// 收藏 / 取消收藏一部作品 (整个系列，不区分版本)，立即落盘。
  Future<void> toggleFavorite(String seriesId) {
    return _settings.update((AppSettings config) {
      final bool nowFavorite = !config.favorites.contains(seriesId);
      return config.copyWith(
        favorites: List<String>.unmodifiable(<String>[
          for (final String id in config.favorites)
            if (id != seriesId) id,
          if (nowFavorite) seriesId,
        ]),
      );
    });
  }

  /// 按系列 id 取回系列，用于从播放记录跳转。
  MediaSeries? seriesById(String id) {
    _ensureSeriesCaches();
    return _seriesIndex![id];
  }

  /// 取出并清空待打开的作品 id。
  String? consumePendingOpen() {
    final String? pending = _pendingOpenSeriesId;
    _pendingOpenSeriesId = null;
    return pending;
  }

  /// 把启动参数解析成系列 id 并记为待打开：
  /// 先按入口目录路径精确匹配，再退化为标题关键字。
  void openTarget(String target) {
    final String needle = target
        .replaceAll(RegExp(r'[\\/]+$'), '')
        .toLowerCase();
    if (needle.isEmpty) {
      return;
    }

    String? id;
    for (final MediaSeries series in _allSeries()) {
      for (final MediaEntry entry in series.versions) {
        if (entry.dirPath.replaceAll(RegExp(r'[\\/]+$'), '').toLowerCase() ==
                needle ||
            baseNameOf(entry.dirPath).toLowerCase() == needle) {
          id = series.id;
          break;
        }
      }
      if (id != null) {
        break;
      }
    }

    if (id == null) {
      for (final MediaSeries series in _allSeries()) {
        if (series.title.toLowerCase().contains(needle)) {
          id = series.id;
          break;
        }
      }
    }

    if (id != null) {
      _pendingOpenSeriesId = id;
      notifyListeners();
    }
  }

  List<MediaEntry> _visibleEntries(ScanReport? report) {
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
    _ensureSeriesCaches();
    return _allSeriesCache!;
  }

  /// 全部系列与 id 索引按扫描报告身份记忆化，报告一换自然重算。
  ///
  /// 报告本身可能是 null (还没有媒体库、或全部停用)，所以「算没算过」不能靠
  /// 报告是不是 null 判断，另用 [_seriesComputed] 记账。
  void _ensureSeriesCaches() {
    final ScanReport? report = _library.report;
    if (_seriesComputed && identical(report, _seriesReport)) {
      return;
    }
    final List<MediaSeries> result = report == null
        ? const <MediaSeries>[]
        : groupIntoSeries(report.allEntries);
    _seriesComputed = true;
    _seriesReport = report;
    _allSeriesCache = result;
    _seriesIndex = <String, MediaSeries>{
      for (final MediaSeries series in result) series.id: series,
    };
  }

  List<MediaSeries> _sorted(List<MediaSeries> input) {
    final List<MediaSeries> result = List<MediaSeries>.of(input);
    result.sort(comparatorFor(_settings.settings.sortMode));
    return result;
  }

  /// [SortMode] 归哪条比较器。抽出来是为了让单测能断言「每档排完是什么顺序」——
  /// 比较器本身写错、或哪档接错了比较器，界面都不报错，只是顺序不对。
  @visibleForTesting
  static Comparator<MediaSeries> comparatorFor(SortMode mode) {
    if (mode == SortMode.titleAsc) {
      return _byTitle;
    }
    if (mode == SortMode.yearAsc) {
      return _byYearAsc;
    }
    if (mode == SortMode.yearDesc) {
      return _byYearDesc;
    }
    return _byRecentlyModified;
  }

  /// 标题序的全序版本：同名的重制版靠系列 id (`年份|归一化标题`) 分开。
  ///
  /// 比较器返回 0 就等于把顺序交给分组插入序 —— 同标题不同年份的作品一旦
  /// tie，重扫或增删作品后墙内顺序会整体重排。
  static int _byTitle(MediaSeries a, MediaSeries b) {
    final int byTitle = TextCollator.compare(a.title, b.title);
    return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
  }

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
    final int byMonth = (a.month ?? 0).compareTo(b.month ?? 0);
    return byMonth != 0 ? byMonth : _byTitle(a, b);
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
    final int byMonth = (b.month ?? 0).compareTo(a.month ?? 0);
    return byMonth != 0 ? byMonth : _byTitle(a, b);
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
}
