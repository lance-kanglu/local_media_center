import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/home_stat.dart';
import '../models/media_library.dart';
import '../models/naming_rules.dart';
import '../models/player_kind.dart';
import '../models/tag_knowledge.dart';
import '../models/watched_mark.dart';
import '../utils/app_paths.dart';
import '../utils/app_platform.dart';

/// 配置字段的容错读取：手改 config.json 把类型写坏时按「当没有这个键」处理。
///
/// 列表元素本来就是坏的跳过、好的留下；标量此前是裸 `as` 强转，一个字段写坏
/// 整份配置判损坏，媒体库、播放器、标签知识、收藏、已看完全部陪葬。
String? _readStringOrNull(Map<String, dynamic> json, String key) {
  final Object? value = json[key];
  return value is String ? value : null;
}

String _readString(Map<String, dynamic> json, String key, String fallback) =>
    _readStringOrNull(json, key) ?? fallback;

bool _readBool(Map<String, dynamic> json, String key, bool fallback) {
  final Object? value = json[key];
  return value is bool ? value : fallback;
}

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

  /// 这条记录的身份：**一部作品只留一条**「继续观看」记录。
  ///
  /// 卡片上画的是作品标题、集名与封面，后两者都由续播点 (mpv 的 watch_later) 决定，
  /// 同一部作品的第二条记录在首页上与第一条长得一模一样 —— 此前按「单集文件路径」
  /// 去重，看完第 1 集再看第 2 集就会多出一张重复的卡 (同一个入口目录的多个版本
  /// 各播一集也一样)。身份取系列 id，重扫后目录微调不至于多出一条。
  ///
  /// 系列 id 为空的记录退回文件路径 (大小写不敏感，与 watch_later 的归一化键同
  /// 口径)，至少同一集不会留两条。应用自己写下的记录永远带系列 id (`MediaSeries.id`
  /// 至少是 `0|`)，走不到这条兜底 —— 它服务的是手改 config.json 漏掉 `seriesKey`
  /// 的记录，[RecentPlay.fromJson] 对这种记录按空串容错收下而不是整条丢掉。
  String get dedupeKey =>
      seriesKey.isEmpty ? episodePath.toLowerCase() : seriesKey;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'episodePath': episodePath,
    'episodeLabel': episodeLabel,
    'title': title,
    'seriesKey': seriesKey,
    'playedAt': playedAt.millisecondsSinceEpoch,
  };

  static RecentPlay? fromJson(Map<String, dynamic> json) {
    final String? path = _readStringOrNull(json, 'episodePath');
    final String? title = _readStringOrNull(json, 'title');
    if (path == null || title == null) {
      return null;
    }
    final Object? rawPlayedAt = json['playedAt'];
    return RecentPlay(
      episodePath: path,
      episodeLabel: _readString(json, 'episodeLabel', ''),
      title: title,
      // 手改 config.json 漏了 `seriesKey` 时按空串容错收下，记录的身份退回文件
      // 路径 (见 [RecentPlay.dedupeKey])，而不是整条丢掉 —— 别让手滑删掉整个键
      // 就把播放记录弄没。代价是这张卡跳不回详情页 (系列 id 对不上)，保留可删。
      seriesKey: _readString(json, 'seriesKey', ''),
      playedAt: DateTime.fromMillisecondsSinceEpoch(
        rawPlayedAt is num ? rawPlayedAt.toInt() : 0,
      ),
    );
  }
}

/// 应用配置，持久化到 `%APPDATA%\local_media_center\config.json`。
@immutable
class AppSettings {
  const AppSettings({
    this.libraries = const <LibraryConfig>[],
    this.playerKind = PlayerKind.mpv,
    this.mpvPath = '',
    this.mpvFullscreen = false,
    this.autoLoadSubtitles = true,
    this.subtitleFolderName = defaultSubtitleFolderName,
    this.dandanplayPath = '',
    this.recent = const <RecentPlay>[],
    this.sortMode = SortMode.titleAsc,
    this.activeLibraryPath = '',
    this.hasCompletedFirstRun = false,
    this.tagKnowledge = const TagKnowledge(),
    this.namingRules = const NamingRules(),
    this.favorites = const <String>[],
    this.watched = const <WatchedMark>[],
    this.watchedHintShown = false,
    this.hiddenHomeStats = const <HomeStat>{},
  });

  /// 用户指定的媒体库文件夹列表。
  final List<LibraryConfig> libraries;

  /// 用哪个播放器播放视频，见 [PlayerKind]。
  final PlayerKind playerKind;

  /// 用户手动指定的 mpv 可执行文件路径，留空时自动探测。
  final String mpvPath;

  /// 播放时让 mpv 自己全屏 (给 mpv 传 `--fullscreen=yes`)。
  final bool mpvFullscreen;

  /// 是否把存有外挂字幕的子目录交给 mpv (`--sub-file-paths`)。
  /// 关掉之后 mpv 只会在视频同目录里找字幕。
  final bool autoLoadSubtitles;

  /// 存放外挂字幕的子目录名，相对视频目录，默认 `Subs`。
  final String subtitleFolderName;

  /// 用户手动指定的弹弹 play 可执行文件路径，留空时按 `ddplay:` 专用链的注册项自动识别。
  ///
  /// 留空是常态 (装过弹弹 play 的系统里注册项就带着它的路径)，填它是为了指定**另一个**
  /// 版本 —— 指定了就优先用它，且它必须真的存在 (填错了不悄悄换回注册项里那个，见
  /// `DandanplayProbe`)。
  final String dandanplayPath;

  /// 最近的播放记录，最新的在最前；一部作品只留一条 (见 [RecentPlay.dedupeKey])。
  final List<RecentPlay> recent;

  final SortMode sortMode;

  /// 上次选中的媒体库路径，空串表示「全部媒体库」。
  ///
  /// 用空串而不是 null 当「全部」：`copyWith` 的 null 语义是「这一项不动」，
  /// 而这个字段需要能显式写回「全部」。
  final String activeLibraryPath;

  /// 是否已经完成首次引导，用于决定是否自动弹出「添加媒体库」。
  final bool hasCompletedFirstRun;

  /// 目录名标签的归类名单，可在设置里增删。
  final TagKnowledge tagKnowledge;

  /// 目录名与文件名的判据表，可在设置里改，见 [NamingRules]。
  final NamingRules namingRules;

  /// 收藏的作品 id ([MediaSeries.id]，即 `年份|归一化标题`)，无序去重。
  ///
  /// 收藏的是**整部作品**而不是单个版本或单集：切换版本 / 续播点变化都与收藏无关，
  /// 用系列 id 而不是入口目录路径当身份，重扫后目录微调不至于丢收藏。
  final List<String> favorites;

  /// 用户手动标记为「已看完」的分集，身份是视频文件的取样指纹 (见
  /// [WatchedMark])，与续播逻辑完全无关 —— 标记不推进续播点，续播也不改标记。
  final List<WatchedMark> watched;

  /// 触摸端「长按选集可标记已看完」的一次性提示是否已经弹过。
  ///
  /// 只在 Android 上弹 (桌面端有右键与 E 键，不需要教长按)；弹过就记下来，
  /// 用户进出详情页不会再看到第二次。
  final bool watchedHintShown;

  /// 首页顶部工具条里被隐去的统计项，空集合表示全部显示。
  ///
  /// 存「隐去哪几项」而不是「显示哪几项」：以后新增统计项时，旧配置与默认值
  /// 都会自然把它当作显示，不会因为忘了同步一份「默认显示列表」而让新项默认消失。
  final Set<HomeStat> hiddenHomeStats;

  static const int maxRecent = 24;

  /// 字幕文件夹名的默认值。
  static const String defaultSubtitleFolderName = 'Subs';

  AppSettings copyWith({
    List<LibraryConfig>? libraries,
    PlayerKind? playerKind,
    String? mpvPath,
    bool? mpvFullscreen,
    bool? autoLoadSubtitles,
    String? subtitleFolderName,
    String? dandanplayPath,
    List<RecentPlay>? recent,
    SortMode? sortMode,
    String? activeLibraryPath,
    bool? hasCompletedFirstRun,
    TagKnowledge? tagKnowledge,
    NamingRules? namingRules,
    List<String>? favorites,
    List<WatchedMark>? watched,
    Set<HomeStat>? hiddenHomeStats,
    bool? watchedHintShown,
  }) {
    return AppSettings(
      libraries: libraries ?? this.libraries,
      playerKind: playerKind ?? this.playerKind,
      mpvPath: mpvPath ?? this.mpvPath,
      mpvFullscreen: mpvFullscreen ?? this.mpvFullscreen,
      autoLoadSubtitles: autoLoadSubtitles ?? this.autoLoadSubtitles,
      subtitleFolderName: subtitleFolderName ?? this.subtitleFolderName,
      dandanplayPath: dandanplayPath ?? this.dandanplayPath,
      recent: recent ?? this.recent,
      sortMode: sortMode ?? this.sortMode,
      activeLibraryPath: activeLibraryPath ?? this.activeLibraryPath,
      hasCompletedFirstRun: hasCompletedFirstRun ?? this.hasCompletedFirstRun,
      tagKnowledge: tagKnowledge ?? this.tagKnowledge,
      namingRules: namingRules ?? this.namingRules,
      favorites: favorites ?? this.favorites,
      watched: watched ?? this.watched,
      hiddenHomeStats: hiddenHomeStats ?? this.hiddenHomeStats,
      watchedHintShown: watchedHintShown ?? this.watchedHintShown,
    );
  }

  /// 规范字幕文件夹名：去掉首尾空白，剔除路径分隔符、mpv 的列表分隔符
  /// (`;` 与 `:`，`--sub-file-paths` 用它分隔多个目录) 以及 Windows 文件名
  /// 不允许的字符；清理后为空时退回 [defaultSubtitleFolderName]。
  static String normalizeSubtitleFolderName(String value) {
    final String cleaned = value
        .replaceAll(RegExp(r'[\\/:*?"<>|;]'), '')
        .replaceAll(RegExp(r'[\x00-\x1f]'), '')
        .trim();
    return cleaned.isEmpty ? defaultSubtitleFolderName : cleaned;
  }

  AppSettings withRecent(RecentPlay entry) {
    // 同一部作品不留两条：旧记录整条让位给新的 (身份见 [RecentPlay.dedupeKey])。
    final String key = entry.dedupeKey;
    final List<RecentPlay> next = <RecentPlay>[
      entry,
      for (final RecentPlay item in recent)
        if (item.dedupeKey != key) item,
    ];
    return copyWith(
      recent: List<RecentPlay>.unmodifiable(
        next.length > maxRecent ? next.sublist(0, maxRecent) : next,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 11,
    'libraries': <Map<String, dynamic>>[
      for (final LibraryConfig library in libraries) library.toJson(),
    ],
    'playerKind': playerKind.name,
    'mpvPath': mpvPath,
    'mpvFullscreen': mpvFullscreen,
    'autoLoadSubtitles': autoLoadSubtitles,
    'subtitleFolderName': subtitleFolderName,
    'dandanplayPath': dandanplayPath,
    'recent': <Map<String, dynamic>>[
      for (final RecentPlay item in recent) item.toJson(),
    ],
    'sortMode': sortMode.name,
    'activeLibraryPath': activeLibraryPath,
    'hasCompletedFirstRun': hasCompletedFirstRun,
    'tagKnowledge': tagKnowledge.toJson(),
    'namingRules': namingRules.toJson(),
    'favorites': favorites,
    'watched': <Map<String, dynamic>>[
      for (final WatchedMark mark in watched) mark.toJson(),
    ],
    'watchedHintShown': watchedHintShown,
    // 按枚举顺序写，手改配置文件时看到的是与界面一致的四项，而不是集合的
    // 插入顺序。
    'hiddenHomeStats': <String>[
      for (final HomeStat stat in HomeStat.values)
        if (hiddenHomeStats.contains(stat)) stat.name,
    ],
  };

  static AppSettings fromJson(Map<String, dynamic> json) {
    final List<LibraryConfig> libraries = <LibraryConfig>[];
    final Object? rawLibraries = json['libraries'];
    if (rawLibraries is List) {
      for (final Object? item in rawLibraries) {
        if (item is Map) {
          final LibraryConfig library = LibraryConfig.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (library.path.trim().isNotEmpty) {
            libraries.add(library);
          }
        }
      }
    }

    final List<RecentPlay> recent = <RecentPlay>[];
    final Set<String> recentKeys = <String>{};
    final Object? rawRecent = json['recent'];
    if (rawRecent is List) {
      for (final Object? item in rawRecent) {
        if (item is Map) {
          final RecentPlay? entry = RecentPlay.fromJson(
            Map<String, dynamic>.from(item),
          );
          // 旧配置里同一部作品可能已经攒了好几条 (列表是最新在前)，读取时收敛成
          // 最新那一条 —— 只靠写入端去重的话，这些重复要等下次播放才会消失。
          if (entry != null && recentKeys.add(entry.dedupeKey)) {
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

    TagKnowledge knowledge = const TagKnowledge();
    final Object? rawKnowledge = json['tagKnowledge'];
    if (rawKnowledge is Map && _configVersion(json) >= 4) {
      knowledge = TagKnowledge.fromJson(
        Map<String, dynamic>.from(rawKnowledge),
      );
    }

    NamingRules namingRules = const NamingRules();
    final Object? rawRules = json['namingRules'];
    if (rawRules is Map) {
      namingRules = NamingRules.fromJson(Map<String, dynamic>.from(rawRules));
    }

    final List<String> favorites = <String>[];
    final Object? rawFavorites = json['favorites'];
    if (rawFavorites is List) {
      for (final Object? item in rawFavorites) {
        // 空串与重复都清掉：系列 id 空串没有意义，重复会让计数与去重逻辑变味。
        if (item is String && item.isNotEmpty && !favorites.contains(item)) {
          favorites.add(item);
        }
      }
    }

    final List<WatchedMark> watched = <WatchedMark>[];
    final Object? rawWatched = json['watched'];
    if (rawWatched is List) {
      for (final Object? item in rawWatched) {
        if (item is! Map) {
          continue;
        }
        final WatchedMark? mark = WatchedMark.fromJson(
          Map<String, dynamic>.from(item),
        );
        // 指纹是身份，空指纹与重复指纹都清掉 (重复会让取消标记时留下同名残影)。
        if (mark != null &&
            !watched.any((WatchedMark other) => other.hash == mark.hash)) {
          watched.add(mark);
        }
      }
    }

    final Set<HomeStat> hiddenHomeStats = <HomeStat>{};
    final Object? rawHiddenStats = json['hiddenHomeStats'];
    if (rawHiddenStats is List) {
      // 只认当前枚举里还有的项：手改配置写进旧项 / 错别字不会让首页统计整行消失。
      for (final Object? item in rawHiddenStats) {
        if (item is! String) {
          continue;
        }
        for (final HomeStat stat in HomeStat.values) {
          if (stat.name == item) {
            hiddenHomeStats.add(stat);
            break;
          }
        }
      }
    }

    return AppSettings(
      libraries: List<LibraryConfig>.unmodifiable(libraries),
      mpvPath: _readString(json, 'mpvPath', ''),
      mpvFullscreen: _readBool(json, 'mpvFullscreen', false),
      // 旧版配置里没有这两个键：保持「自动读取字幕子目录、目录名 Subs」的老行为。
      autoLoadSubtitles: _readBool(json, 'autoLoadSubtitles', true),
      subtitleFolderName: normalizeSubtitleFolderName(
        _readString(json, 'subtitleFolderName', defaultSubtitleFolderName),
      ),
      // 旧版配置里没有这两个键：播放器退回 mpv (升级前的行为)，弹弹 play 的路径留空
      // (也就是按专用链的注册项自动识别)。
      playerKind: PlayerKind.fromName(_readStringOrNull(json, 'playerKind')),
      dandanplayPath: _readString(json, 'dandanplayPath', ''),
      recent: List<RecentPlay>.unmodifiable(recent),
      sortMode: sortMode,
      // 旧版配置里没有这个键：默认「全部媒体库」。
      activeLibraryPath: _readString(json, 'activeLibraryPath', ''),
      hasCompletedFirstRun: _readBool(json, 'hasCompletedFirstRun', false),
      tagKnowledge: knowledge,
      namingRules: namingRules,
      favorites: List<String>.unmodifiable(favorites),
      watched: List<WatchedMark>.unmodifiable(watched),
      watchedHintShown: _readBool(json, 'watchedHintShown', false),
      hiddenHomeStats: Set<HomeStat>.unmodifiable(hiddenHomeStats),
    );
  }

  /// 配置文件自己的版本号，缺失时按最初的 1 算。
  ///
  /// 版本 4 起不再内置任何标签名单：旧配置里那份名单 (内置默认，或用户在内置默认
  /// 上改过的结果) 整份丢掉，改由用户在设置页里现归；留着它等于这次改动没落地。
  /// 版本 5 起多记一个「上次选中的媒体库」 ([activeLibraryPath])，旧配置读到空串。
  /// 版本 6 起多记「命名判据表」 ([namingRules])，旧配置读到默认规则。
  /// 版本 7 起多记「收藏的作品」 ([favorites])，旧配置读到空表。
  /// 版本 8 起多记「已看完的分集」 ([watched])，旧配置读到空表。
  /// 版本 9 起多记「用哪个播放器」 ([playerKind]) 与「手动指定的弹弹 play 路径」
  /// ([dandanplayPath])，旧配置读到 mpv + 空路径 (等于升级前的行为，也是自动识别)。
  /// 版本 10 起多记「首页统计里隐去哪几项」 ([hiddenHomeStats])，旧配置读到空集合
  /// (四项全部显示)。
  /// 版本 11 起多记「长按标记已看完的一次性提示是否弹过」 ([watchedHintShown])，
  /// 旧配置读到 false (升级后第一次进详情页会弹一次，之后不再弹)。
  static int _configVersion(Map<String, dynamic> json) =>
      (json['version'] as num?)?.toInt() ?? 1;

  /// 这份配置里是否有会被丢掉的旧版标签名单 (版本 < 4 且名单非空)。
  ///
  /// 丢掉名单是要让用户知道的事，否则他会以为标签分类坏了 —— 读配置时把它记下来，
  /// 由 [SettingsLoadResult] 说明，并在首次落盘后不再出现。
  static bool hasLegacyTagKnowledge(Map<String, dynamic> json) {
    if (_configVersion(json) >= 4) {
      return false;
    }
    final Object? raw = json['tagKnowledge'];
    if (raw is! Map) {
      return false;
    }
    final Object? groups = raw['groups'];
    final Object? studios = raw['studios'];
    return (groups is List && groups.isNotEmpty) ||
        (studios is List && studios.isNotEmpty);
  }
}

/// 一次配置读取的完整结果：拿到什么、以及主文件出过什么事。
@immutable
class SettingsLoadResult {
  const SettingsLoadResult({
    required this.settings,
    this.recoveredFromBackup = false,
    this.fellBackToDefaults = false,
    this.tagKnowledgeReset = false,
    this.detail,
  });

  final AppSettings settings;

  /// 主文件损坏，但已成功从 `config.json.bak` 恢复。
  final bool recoveredFromBackup;

  /// 主文件与备份都不可读，已按默认配置启动。
  final bool fellBackToDefaults;

  /// 旧版配置里的标签名单已按 v1.7 的规则清空 (不再内置标签)。
  final bool tagKnowledgeReset;

  /// 损坏原因，供界面提示。
  final String? detail;

  bool get hasNotice =>
      recoveredFromBackup || fellBackToDefaults || tagKnowledgeReset;

  String get notice {
    if (recoveredFromBackup) {
      return '配置文件损坏，已从备份 (config.json.bak) 恢复。'
          '${detail == null ? '' : '原因：$detail'}';
    }
    if (fellBackToDefaults) {
      return '配置文件无法读取，已按默认配置启动。'
          '原文件保留在 ${detail == null ? '配置目录' : '原位置'}，'
          '确认不再需要后可删除或改名。';
    }
    if (tagKnowledgeReset) {
      return 'v1.7 起不再内置标签名单，配置里原来的标签归类已清空。'
          '到「设置 → 标签知识」把用得到的标签从「未知」拖到「制作公司」或'
          '「压制 / 字幕组」即可，之后不再提示。';
    }
    return '';
  }
}

/// 应用数据目录：`%APPDATA%\local_media_center`，拿不到 APPDATA 时退回用户主目录。
/// 配置 (config.json) 与扫描缓存 (scan_cache.json) 都落在这里。
///
/// Android 上没有这些环境变量，目录由壳通过 `Context.filesDir` 提供，启动时
/// 已经存进 [AppPaths]；不这么走会退到 `Directory.systemTemp`，配置重启即丢。
Directory resolveAppDataDirectory() {
  if (AppPlatform.isAndroid) {
    return AppPaths.dataDirectory;
  }
  final Map<String, String> env = _environment;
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

Map<String, String>? _environmentOverride;

Map<String, String> get _environment =>
    _environmentOverride ?? Platform.environment;

/// 仅测试使用：替换 [resolveAppDataDirectory] 读到的环境变量表。
///
/// 直连 `Platform.environment` 时那几条回退分支 (APPDATA / XDG_CONFIG_HOME /
/// 用户主目录 / 临时目录) 只能靠真机环境成立，测试里换成替身才能逐档断言。
@visibleForTesting
void debugSetEnvironment(Map<String, String>? environment) {
  _environmentOverride = environment;
}

/// 配置读写。零第三方依赖，直接落在 `%APPDATA%` 下。
///
/// 写入是三步的原子流程：先写 `config.json.tmp`，再把旧主文件挪成
/// `config.json.bak`，最后把临时文件改名成主文件。任何一步中断，
/// 主文件要么是旧内容、要么缺失但备份完整，读取时按
/// 主文件 → 备份的顺序恢复，不会出现「半个 JSON」。
class SettingsStore {
  const SettingsStore({this.overrideDirectory});

  /// 仅测试使用：指定配置目录，留空时用 `%APPDATA%\local_media_center`。
  final Directory? overrideDirectory;

  static const String _fileName = 'config.json';

  /// 配置目录：`%APPDATA%\local_media_center`，拿不到 APPDATA 时退回用户主目录。
  Directory resolveDirectory() =>
      overrideDirectory ?? resolveAppDataDirectory();

  File resolveFile() =>
      File('${resolveDirectory().path}${Platform.pathSeparator}$_fileName');

  /// 上一版配置的备份，写盘成功后自动更新。
  File resolveBackupFile() => File('${resolveFile().path}.bak');

  /// 读配置：主文件 → 备份。两者都读不出时按默认值启动并说明原因，
  /// 不再「静默清零」——损坏是重要信息，用户应当知情。
  Future<SettingsLoadResult> load() async {
    final _ConfigRead main = await _read(resolveFile());
    if (main.settings != null) {
      return SettingsLoadResult(
        settings: main.settings!,
        tagKnowledgeReset: main.legacyTagKnowledge,
      );
    }

    final _ConfigRead backup = await _read(resolveBackupFile());
    if (backup.settings != null) {
      return SettingsLoadResult(
        settings: backup.settings!,
        recoveredFromBackup: true,
        tagKnowledgeReset: backup.legacyTagKnowledge,
        detail: main.error,
      );
    }

    if (main.damaged) {
      return SettingsLoadResult(
        settings: const AppSettings(),
        fellBackToDefaults: true,
        detail: main.error,
      );
    }
    // 主文件不存在且没有可用备份：正常的首次启动。
    return SettingsLoadResult(settings: const AppSettings());
  }

  Future<void> save(AppSettings settings) async {
    final Directory dir = resolveDirectory();
    await dir.create(recursive: true);
    final File file = resolveFile();
    final File backup = resolveBackupFile();
    final File temp = File('${file.path}.tmp');

    const JsonEncoder encoder = JsonEncoder.withIndent('  ');
    await temp.writeAsString(encoder.convert(settings.toJson()), flush: true);

    if (await file.exists()) {
      try {
        if (await backup.exists()) {
          await backup.delete();
        }
        await file.rename(backup.path);
      } on FileSystemException {
        // 备份失败不阻塞保存，主文件保持原样。
      }
    }

    try {
      await temp.rename(file.path);
    } on FileSystemException {
      // 个别文件系统不支持改名覆盖目标，退回先删后改；此时主文件短暂缺失，
      // 但备份 (或临时文件) 仍在，读取端兜得住。
      //
      // 兜底这一步自己也可能失败 (删除或二次改名再抛)：整段包进 try，与
      // [FileScanCacheStore.save] 一样 save 不往调用方抛 —— 失败时内容还在
      // 临时文件里，说一声就行。
      try {
        if (await file.exists()) {
          await file.delete();
        }
        await temp.rename(file.path);
      } on Object catch (error) {
        debugPrint('保存配置失败：$error');
      }
    }
  }

  /// 读单个配置文件。文件不存在或为空不算损坏；存在但读不了、解析不了才损坏。
  Future<_ConfigRead> _read(File file) async {
    try {
      if (!await file.exists()) {
        return const _ConfigRead();
      }
      final String text = await file.readAsString();
      if (text.trim().isEmpty) {
        return const _ConfigRead();
      }
      final Object? decoded = jsonDecode(text);
      if (decoded is! Map) {
        return _ConfigRead(damaged: true, error: '文件内容不是 JSON 对象');
      }
      final Map<String, dynamic> json = Map<String, dynamic>.from(decoded);
      return _ConfigRead(
        settings: AppSettings.fromJson(json),
        legacyTagKnowledge: AppSettings.hasLegacyTagKnowledge(json),
      );
    } on Object catch (error) {
      return _ConfigRead(damaged: true, error: '$error');
    }
  }
}

/// 单个配置文件的读取产物。
class _ConfigRead {
  const _ConfigRead({
    this.settings,
    this.damaged = false,
    this.error,
    this.legacyTagKnowledge = false,
  });

  final AppSettings? settings;

  /// 文件存在但不可读 / 不可解析。
  final bool damaged;

  final String? error;

  /// 这份配置带着会被丢掉的旧版标签名单 (见 [AppSettings.hasLegacyTagKnowledge])。
  final bool legacyTagKnowledge;
}
