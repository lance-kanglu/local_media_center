import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/media_entry.dart';
import '../models/media_library.dart';
import '../models/media_meta.dart';
import '../models/naming_rules.dart';
import '../models/tag_knowledge.dart';
import '../services/library_scanner.dart';
import '../services/platform_bridge.dart';
import '../services/scan_cache.dart';
import '../services/settings_store.dart';
import '../utils/app_platform.dart';
import '../utils/text_collator.dart';
import 'settings_controller.dart';

/// 扫描的函数签名，便于测试替换成不做 isolate 隔离的同步版本。
///
/// [previous] 是上次的扫描结果，供增量复用 (指纹没变的入口跳过解析)；
/// 解析上下文变了时由 `LibraryScanner` 内部判定并整份弃用，调用方尽管传。
typedef LibraryScanHandler = Future<ScanReport> Function(
  List<LibraryConfig> libraries, {
  void Function(int index, LibraryScanResult result)? onProgress,
  TagKnowledge? knowledge,
  NamingRules? rules,
  ScanReport? previous,
});

/// 媒体库清单与扫描结果：添加 / 移除 / 启停媒体库、全量重扫、
/// 扫描状态与结果查询，以及从扫描结果现算的标签索引。
///
/// 扫描结果同时落一份缓存 ([ScanCacheStore])：启动时 [loadCache] 先把上次的墙
/// 放上屏，[rescan] 完成后再整份替换，用户不必对着空墙等全量遍历。
class LibraryController extends ChangeNotifier {
  LibraryController(
    this._settings, {
    LibraryScanHandler? scanHandler,
    ScanCacheStore? cacheStore,
  }) : _scanHandler = scanHandler ?? LibraryScanner.scan,
       _cache = cacheStore ?? const FileScanCacheStore();

  final SettingsController _settings;
  final LibraryScanHandler _scanHandler;
  final ScanCacheStore _cache;

  ScanReport? _report;
  bool _scanning = false;
  String? _scanStatus;
  String? _scanError;

  /// 已经销毁：扫描 (跨 await) 与补扫递归收尾时不许再 [notifyListeners]。
  ///
  /// 对已销毁的 `ChangeNotifier` 通知会触发 debug 断言；应用退出与测试 teardown
  /// 时扫描回调恰好还在路上就是这条路径。
  bool _disposed = false;

  ScanReport? get report => _report;

  /// 媒体库清单 (含停用的)，由配置域代管、这里给出领域视图。
  List<LibraryConfig> get libraries => _settings.settings.libraries;

  /// 是否已经添加过媒体库 (启用与否都算)。
  bool get hasLibraries => libraries.isNotEmpty;

  bool get scanning => _scanning;

  /// 扫描进度文本，形如 `正在扫描 动画 (1/2)`。
  String? get scanStatus => _scanStatus;

  String? get scanError => _scanError;

  /// 扫描耗时，未扫描过时为 null。
  Duration? get lastScanElapsed => _report?.elapsed;

  /// 已经扫描到的海报入口总数。
  int get totalEntryCount => _report?.totalEntries ?? 0;

  /// 某个媒体库「含视频但没有 Thumbs」的目录数，用于设置页统计。
  int skippedVideoDirCountOf(String libraryPath) {
    final ScanReport? report = _report;
    if (report == null) {
      return 0;
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == libraryPath) {
        return result.skippedVideoDirCount;
      }
    }
    return 0;
  }

  /// 某个媒体库扫描途中读不了的目录数 (0 表示没有)。
  int unreadableDirCountOf(String libraryPath) {
    final ScanReport? report = _report;
    if (report == null) {
      return 0;
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == libraryPath) {
        return result.unreadableDirCount;
      }
    }
    return 0;
  }

  /// 某个媒体库因嵌套过深而没继续下探的目录数 (0 表示没有)。
  int tooDeepDirCountOf(String libraryPath) {
    final ScanReport? report = _report;
    if (report == null) {
      return 0;
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == libraryPath) {
        return result.tooDeepDirCount;
      }
    }
    return 0;
  }

  /// 某个媒体库「含视频但没有 Thumbs」的目录样本 (供设置页弹窗列出)。
  List<String> skippedVideoDirsOf(String libraryPath) {
    final ScanReport? report = _report;
    if (report == null) {
      return const <String>[];
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == libraryPath) {
        return result.skippedVideoDirs;
      }
    }
    return const <String>[];
  }

  /// 首页空墙提示：某个媒体库一个入口都没扫到、但它下面明明有含视频的目录时，
  /// 把「为什么没收录」说出口 —— 缺 Thumbs，不是没东西。
  ///
  /// 只有整库为空才算「用户会对着空墙发愣」；库里有入口但漏了几个目录的情况
  /// 由设置页的每库统计负责，不在首页占一整条。
  String? get emptyWallHint {
    final ScanReport? report = _report;
    if (report == null) {
      return null;
    }
    final List<String> names = <String>[];
    int totalSkipped = 0;
    for (final LibraryScanResult result in report.libraries) {
      if (!result.ok ||
          result.entries.isNotEmpty ||
          result.skippedVideoDirCount == 0) {
        continue;
      }
      names.add(result.library.displayName);
      totalSkipped += result.skippedVideoDirCount;
    }
    if (names.isEmpty) {
      return null;
    }
    final String where = names.length == 1
        ? '「${names.single}」'
        : '${names.length} 个媒体库';
    return '$where里没有扫到海报入口：有 $totalSkipped 个目录含视频，'
        '但它们缺少直接的 Thumbs 文件夹。把封面放进目录下的 Thumbs 文件夹，'
        '重新扫描即可收录。';
  }

  /// 启动时先出缓存里的墙：不等扫描，把上次的结果直接放上屏。
  ///
  /// 指纹 (媒体库清单 / 标签名单 / 命名判据) 对不上时缓存作废，等 [rescan]。
  /// 返回是否真的用上了缓存。
  Future<bool> loadCache() async {
    final ScanReport? cached = await _cache.load(cacheContext());
    if (cached == null) {
      return false;
    }
    _report = cached;
    if (!_disposed) {
      notifyListeners();
    }
    return true;
  }

  /// 缓存指纹：决定「上次的解析结果这次还作不作数」。
  ///
  /// 媒体库清单、标签名单、命名判据任一变化，目录名 / 文件名的解析结果就会不同，
  /// 缓存跟着作废 —— 宁可退回「等扫描」，也不能拿旧规则的结果糊弄用户。
  String cacheContext() {
    final AppSettings settings = _settings.settings;
    return jsonEncode(<String, dynamic>{
      'libraries': <Map<String, dynamic>>[
        for (final LibraryConfig library in settings.libraries)
          library.toJson(),
      ],
      'tagKnowledge': settings.tagKnowledge.toJson(),
      'namingRules': settings.namingRules.toJson(),
    });
  }

  /// 全量重扫所有启用的媒体库。
  Future<void> rescan() async {
    if (_scanning) {
      // 扫描已经在跑：不并发第二份 (两份交错只会互相覆盖结果)，也不排队 ——
      // 连点「重新扫描」本来就该什么都不发生。配置若在扫描中途被改过 (增删库、
      // 改标签名单 / 命名判据)，这一轮收尾时会自己发现并补一轮，见末尾。
      return;
    }
    final List<LibraryConfig> libraries = _settings.settings.libraries;
    if (libraries.every((LibraryConfig library) => !library.enabled)) {
      _report = null;
      // 入口处的两条通知也要看 _disposed：同步合并之后的
      // `unawaited(library.rescan())` 会落在应用销毁的窗口里，对已销毁的
      // ChangeNotifier 通知会触发 debug 断言。
      if (!_disposed) {
        notifyListeners();
      }
      return;
    }

    // 指纹快照：报告是这份配置扫出来的，落缓存就得配这份配置的指纹。扫描结束
    // 才取指纹的话，中途改过配置就会落一份「指纹与内容不配」的缓存，下次启动
    // 按指纹命中、先上一堵错的墙。
    final String contextAtStart = cacheContext();
    _scanning = true;
    _scanError = null;
    _scanStatus = '准备扫描. . .';
    if (!_disposed) {
      notifyListeners();
    }

    final List<LibraryConfig> enabled = <LibraryConfig>[
      for (final LibraryConfig library in libraries)
        if (library.enabled) library,
    ];

    try {
      final ScanReport report = await _scanHandler(
        libraries,
        onProgress: (int index, LibraryScanResult result) {
          if (_disposed) {
            return;
          }
          _scanStatus =
              '正在扫描 ${result.library.displayName} (${index + 1}/${enabled.length})';
          notifyListeners();
        },
        knowledge: _settings.settings.tagKnowledge,
        rules: _settings.settings.namingRules,
        // 增量复用的基准：上次的报告 (缓存载入的也算)。解析上下文变了
        // (改过标签名单 / 命名判据) 时由扫描器自己判定并整份弃用。
        previous: _report,
      );
      _report = report;
      // 整份结果落缓存，供下次启动先出墙；写失败不影响本次结果 (FileScanCacheStore
      // 自己吞掉并打日志)。指纹用开扫时的快照。
      await _cache.save(contextAtStart, report);

      final List<String> failures = <String>[];
      for (final LibraryScanResult result in report.libraries) {
        if (!result.ok) {
          failures.add('${result.library.displayName}：${result.error}');
          continue;
        }
        final List<String> notes = <String>[
          if (_unreadableSummary(result) case final String summary) summary,
          if (_tooDeepSummary(result) case final String summary) summary,
        ];
        if (notes.isNotEmpty) {
          failures.add('${result.library.displayName}：${notes.join('；')}');
        }
      }
      _scanError = failures.isEmpty ? null : failures.join('；');
    } on Object catch (error) {
      _scanError = '扫描失败：$error';
    } finally {
      _scanning = false;
      _scanStatus = null;
      if (!_disposed) {
        notifyListeners();
      }
    }
    if (_disposed) {
      return;
    }

    // 扫描期间配置变过：这一轮的结果已经过期，补一轮把墙修回来。不这么做的话，
    // 「添加媒体库」落在扫描窗口里会被静默丢掉，墙要等到下一次手动重扫才对。
    if (cacheContext() != contextAtStart) {
      await rescan();
    }
  }

  /// 添加一个媒体库；返回非 null 时是不能添加的原因。
  ///
  /// 库落进配置就立即返回，整轮扫描在后台跑：U 盘冷扫可能要十几秒，把「添加」
  /// 对话框一直卡在「正在添加. . .」比让墙晚几秒出来糟得多。扫描进度由设置页 /
  /// 首页的状态条显示；扫描期间再改配置时，当前这轮收尾会自己补一轮。
  Future<String?> addLibrary(String path) async {
    var normalized = _normalizePath(path);
    if (LibraryScanner.isSystemDirectoryPath(normalized)) {
      // Android 的 `Android/data`、`Android/obb` 等受系统保护，扫描也只会得到空库。
      // 在入口就拦住，比让用户对着一个 0 入口的媒体库发愣强。
      return '这个目录受系统保护 (Android/data 一类)，请换一个位置';
    }
    normalized = await _resolveAndroidPath(normalized);
    if (LibraryScanner.isSystemDirectoryPath(normalized)) {
      return '这个目录受系统保护 (Android/data 一类)，请换一个位置';
    }
    final String? invalid = ScanReport.validateLibraryPath(normalized);
    if (invalid != null) {
      return invalid;
    }
    final bool exists = _settings.settings.libraries.any(
      (LibraryConfig library) =>
          library.path.toLowerCase() == normalized.toLowerCase(),
    );
    if (exists) {
      return '该文件夹已经在媒体库列表中';
    }

    await _settings.update(
      (AppSettings current) => current.copyWith(
        libraries: <LibraryConfig>[
          ...current.libraries,
          LibraryConfig(path: normalized),
        ],
        hasCompletedFirstRun: true,
      ),
    );
    unawaited(rescan());
    return null;
  }

  /// Android 上把 `/storage/<卷 id>` 换成壳给出的真实挂载点。
  ///
  /// 非 Android 平台、老壳 (没有这个通道方法) 或映射失败时都原样返回，让后面的
  /// `existsSync` 照常给出「目录不存在」。
  static Future<String> _resolveAndroidPath(String path) async {
    if (!AppPlatform.isAndroid) {
      return path;
    }
    try {
      final String? resolved = await PlatformBridge.resolveStoragePath(path);
      if (resolved == null || resolved.trim().isEmpty) {
        return path;
      }
      return _normalizePath(resolved);
    } on MissingPluginException {
      return path;
    } on PlatformException {
      return path;
    }
  }

  /// 移除一个媒体库并立即扫描。
  Future<void> removeLibrary(String path) async {
    await _settings.update(
      (AppSettings current) => current.copyWith(
        libraries: <LibraryConfig>[
          for (final LibraryConfig library in current.libraries)
            if (library.path != path) library,
        ],
      ),
    );
    await rescan();
  }

  /// 启用 / 停用一个媒体库并立即扫描。
  Future<void> toggleLibrary(String path) async {
    await _settings.update(
      (AppSettings current) => current.copyWith(
        libraries: <LibraryConfig>[
          for (final LibraryConfig library in current.libraries)
            if (library.path == path)
              library.copyWith(enabled: !library.enabled)
            else
              library,
        ],
      ),
    );
    await rescan();
  }

  /// 更新标签名单并重新扫描，让新的归类立刻反映到海报墙。
  Future<void> updateTagKnowledge(TagKnowledge knowledge) async {
    if (knowledge == _settings.settings.tagKnowledge) {
      return;
    }
    await _settings.update(
      (AppSettings current) => current.copyWith(tagKnowledge: knowledge),
    );
    await rescan();
  }

  /// 更新命名判据表并重新扫描，让新认的形态立刻反映到海报墙。
  Future<void> updateNamingRules(NamingRules rules) async {
    if (rules == _settings.settings.namingRules) {
      return;
    }
    await _settings.update(
      (AppSettings current) => current.copyWith(namingRules: rules),
    );
    await rescan();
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
  List<String> get unknownTags => _scanTagIndex().unknown;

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

  /// [_scanTagIndex] 的记忆化：扫描结果还是那一份就不再全量重扫。
  ScanReport? _tagIndexReport;
  _ScanTagIndex? _tagIndexCache;

  /// 把当前扫描结果里的标签过一遍，同时得到「全部标签」与「未归类标签」。
  ///
  /// 两个 getter 都要走这一遍 (设置页一次构建里各调一次)，因此共用一个内部方法，
  /// 免得两处各写一份同样的双层循环；结果按 [_report] **实例身份**记忆化
  /// (照 [CatalogController] 的做法) —— 每次 build 都重扫全库标签太贵，
  /// 排序里的 [TextCollator.compare] 还要走 FFI。
  _ScanTagIndex _scanTagIndex() {
    final ScanReport? report = _report;
    final _ScanTagIndex? cached = _tagIndexCache;
    if (cached != null && identical(_tagIndexReport, report)) {
      return cached;
    }

    final Set<String> all = <String>{};
    final Map<String, int> unknownCounts = <String, int>{};
    final Map<String, String> unknownDisplay = <String, String>{};

    for (final MediaEntry entry in report?.allEntries ?? const <MediaEntry>[]) {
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

    final List<String> unknown = <String>[
      for (final String key in unknownDisplay.keys) unknownDisplay[key]!,
    ];
    unknown.sort((String a, String b) {
      final int byCount = unknownCounts[TagKnowledge.normalize(b)]!.compareTo(
        unknownCounts[TagKnowledge.normalize(a)]!,
      );
      return byCount != 0 ? byCount : TextCollator.compare(a, b);
    });

    final _ScanTagIndex result = _ScanTagIndex(
      all: all,
      unknown: List<String>.unmodifiable(unknown),
    );
    _tagIndexReport = report;
    _tagIndexCache = result;
    return result;
  }

  /// 「嵌套超过深度上限」的说明：数量 + 一个样本路径。
  ///
  /// 这不是错误：扫描最多下探 [LibraryScanner.maxDepth] 层，入口埋得更深时这一轮
  /// 就是收不到。以前这种子树静默丢弃，用户只看到墙上少了作品 —— 现在说出来，
  /// 并给出是哪些目录，让人能自己决定把入口挪上来还是接受漏收。
  static String? _tooDeepSummary(LibraryScanResult result) {
    if (result.tooDeepDirCount == 0) {
      return null;
    }
    final String sample = result.tooDeepDirs.isEmpty
        ? ''
        : '，例如 ${result.tooDeepDirs.first}';
    return '有 ${result.tooDeepDirCount} 个目录嵌套超过 '
        '${LibraryScanner.maxDepth} 层没有继续下探'
        '$sample';
  }

  /// 「有目录读不了」的说明：类别 + 数量 + 一个样本路径。
  ///
  /// 读不了的目录会让结果不完整 (那个目录里的入口不会出现在墙上)，所以即使
  /// 整库不是完全失败也要说一声；类别决定用户该去开权限还是改路径。
  static String? _unreadableSummary(LibraryScanResult result) {
    if (result.unreadableDirCount == 0) {
      return null;
    }
    final Map<ScanIssueKind, int> byKind = <ScanIssueKind, int>{};
    for (final ScanIssue issue in result.unreadableDirs) {
      byKind[issue.kind] = (byKind[issue.kind] ?? 0) + 1;
    }
    // 样本封顶时各类之和会小于总数，提示「其余未列出」而不是编一个假的分布。
    final bool truncated =
        result.unreadableDirs.length < result.unreadableDirCount;
    final String kinds = <String>[
      for (final MapEntry<ScanIssueKind, int> entry in byKind.entries)
        '${entry.key.label} ${entry.value} 个',
      if (truncated)
        '其余 ${result.unreadableDirCount - result.unreadableDirs.length} 个未列出',
    ].join('、');
    final String sample = result.unreadableDirs.isEmpty
        ? ''
        : '，例如 ${result.unreadableDirs.first.path}';
    return '扫描时有 ${result.unreadableDirCount} 个目录读不了 ($kinds)$sample，结果可能不完整';
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static String _normalizePath(String path) {
    var value = path.trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1).trim();
    }
    return value;
  }
}

/// 一次「把扫描结果里的标签过一遍」的产物，见 [LibraryController._scanTagIndex]。
@immutable
class _ScanTagIndex {
  const _ScanTagIndex({required this.all, required this.unknown});

  /// 归一化后的全部标签文本，用来判断名单里的条目还在不在库里。
  final Set<String> all;

  /// 未归类标签的展示文本，按出现次数从多到少、次数相同按系统排序规则排。
  final List<String> unknown;
}
