import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models/media_cover.dart';
import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/media_library.dart';
import '../models/media_meta.dart';
import '../models/naming_rules.dart';
import '../models/tag_knowledge.dart';
import '../utils/fnv1a.dart';
import '../utils/text_collator.dart';
import 'episode_name_parser.dart';
import 'folder_name_parser.dart';
import 'image_header.dart';

/// 单个媒体库的原始扫描产物，用于从隔离线程传回主线程。
class _LibraryScanPayload {
  const _LibraryScanPayload({
    required this.entries,
    required this.scannedDirectories,
    this.error,
    this.skippedVideoDirCount = 0,
    this.skippedVideoDirs = const <String>[],
    this.unreadableDirCount = 0,
    this.unreadableDirs = const <ScanIssue>[],
    this.tooDeepDirCount = 0,
    this.tooDeepDirs = const <String>[],
    this.entryFingerprints = const <String, String>{},
    this.reusedKeys = const <String>[],
  });

  final List<MediaEntry> entries;
  final int scannedDirectories;
  final String? error;

  /// 含视频但没有直接 Thumbs 的目录：总数与样本 (封顶
  /// [LibraryScanner.maxSkippedVideoDirSamples] 个)，见 [LibraryScanResult]。
  final int skippedVideoDirCount;
  final List<String> skippedVideoDirs;

  /// 扫描途中读不了的目录：总数与样本 (含类别，封顶
  /// [LibraryScanner.maxUnreadableDirSamples] 个)，见 [LibraryScanResult]。
  final int unreadableDirCount;
  final List<ScanIssue> unreadableDirs;

  /// 超过 [LibraryScanner.maxDepth] 被放弃的子树：总数与样本，见
  /// [LibraryScanResult.tooDeepDirs]。
  final int tooDeepDirCount;
  final List<String> tooDeepDirs;

  /// 每个入口的指纹 (目录路径 → 指纹)，见 [LibraryScanResult.entryFingerprints]。
  final Map<String, String> entryFingerprints;

  /// 指纹命中、可以整条复用的入口 (小写目录路径)。
  ///
  /// 旧条目对象留在主 isolate 里 —— 隔离线程只回 key，比把上次全部条目序列化
  /// 送进来、再把命中项反序列化出去便宜一个量级 (2000 入口约 2 MB / 每轮 60 ms)。
  final List<String> reusedKeys;
}

/// 上次结果里可复用的部分：每个媒体库的「入口路径 (小写) → 指纹」与同一批
/// 入口的旧条目对象。两张表用同一把 key，命中时主 isolate 直接取对象。
class _PreviousScan {
  const _PreviousScan({
    this.fingerprints = const <String, Map<String, String>>{},
    this.entries = const <String, Map<String, MediaEntry>>{},
  });

  /// 没有可复用的上次结果 (首扫、或解析上下文变了)。
  static const _PreviousScan none = _PreviousScan();

  final Map<String, Map<String, String>> fingerprints;
  final Map<String, Map<String, MediaEntry>> entries;

  Map<String, String> fingerprintsOf(String libraryPath) =>
      fingerprints[libraryPath.toLowerCase()] ?? const <String, String>{};

  Map<String, MediaEntry> entriesOf(String libraryPath) =>
      entries[libraryPath.toLowerCase()] ?? const <String, MediaEntry>{};
}

/// 一次扫描的编排输入 (见 `LibraryScanner._plan`)：跳过停用的库之后的清单、
/// 两份纯数据判据、解析上下文指纹与上次结果。
typedef _ScanPlan = ({
  List<LibraryConfig> active,
  Map<String, dynamic> knowledgeJson,
  Map<String, dynamic> rulesJson,
  String parseContext,
  _PreviousScan previous,
});

/// 一个媒体库的扫描输入 (见 `LibraryScanner._workOf`)：全是纯数据，闭包里
/// 只捕获它就能送进 isolate —— 领域对象一律不进闭包，旧条目只带指纹不带对象。
typedef _ScanWork = ({
  Map<String, dynamic> libraryJson,
  Map<String, dynamic> knowledgeJson,
  Map<String, dynamic> rulesJson,
  Map<String, String> previousFingerprints,
});

/// 扫描用户指定的媒体库文件夹，找出全部「海报入口」。
///
/// 规则 (与需求一一对应)：
/// 1. 从媒体库根目录开始递归遍历所有子文件夹；
/// 2. 某个目录下直接存在 `Thumbs` 文件夹时，该目录就是一个海报入口，不再继续深入；
/// 3. 海报取 `Thumbs` 下的 `Cover` 图片，找不到时退回其它常见封面名；
/// 4. 视频文件取自入口目录，并在入口目录下再下探一层 (兼容 `SP/`、`CD1/` 之类排布)；
/// 5. 元数据全部由目录名与文件名推断，不做刮削。
class LibraryScanner {
  const LibraryScanner._();

  /// 递归深度上限，避免软链接环或异常目录树把扫描拖死。
  static const int maxDepth = 8;

  /// 「含视频但没有 Thumbs」的目录最多留几个样本路径。
  ///
  /// 数量本身永远给全；超过上限后不再记路径，界面只提示「其余 N 个未列出」，
  /// 免得一个堆满散装视频的库把诊断信息撑成一份目录清单。
  static const int maxSkippedVideoDirSamples = 200;

  /// 「读不了的目录」最多留几个样本，理由同上。
  static const int maxUnreadableDirSamples = 200;

  /// 「超过 [maxDepth] 没继续下探」的目录最多留几个样本，理由同上。
  ///
  /// 这一类比「读不了」更少见，也更容易是用户自己的目录树太绕；留样本是为了
  /// 让人能自己去看那一层到底有什么，而不是只看到一个数字。
  static const int maxTooDeepDirSamples = 100;

  /// 目录列举的底层入口 (原始实体，链接仍是 `Link`)。
  ///
  /// 生产路径就是 `Directory.listSync(followLinks: false)`。扫描一律经
  /// [listResolved] 走它 —— 那一层才把链接按目标分类。抽出这一层是为了测试：
  /// 「有目录但读不了」在 Windows 上得改 ACL 才造得出来 (还会污染临时目录)，
  /// 而「读不了要分类说清楚」正是这批逻辑的要点 —— 测试用
  /// [debugSetDirectoryLister] 换成一个按路径抛 `FileSystemException` 的实现，
  /// 就能确定性验证 EACCES / ENOENT / 其它三档的走向。
  static List<FileSystemEntity> Function(Directory directory) listDirectory =
      _defaultListDirectory;

  /// 测试用：替换 [listDirectory]；传 null 恢复默认。
  @visibleForTesting
  static void debugSetDirectoryLister(
    List<FileSystemEntity> Function(Directory directory)? lister,
  ) {
    listDirectory = lister ?? _defaultListDirectory;
  }

  static List<FileSystemEntity> _defaultListDirectory(Directory directory) {
    return directory.listSync(followLinks: false);
  }

  /// 文件 / 目录 stat 的唯一入口。
  ///
  /// 与 [listDirectory] 同理，抽出来是为了测「一次扫描里每个文件只 stat 一次」
  /// 这条不变量：测试换一个计数的包装，不必碰真实文件系统之外的东西。
  static FileStat? Function(FileSystemEntity entity) statEntity = _defaultStat;

  /// 测试用：替换 [statEntity]；传 null 恢复默认。
  @visibleForTesting
  static void debugSetStatReader(
    FileStat? Function(FileSystemEntity entity)? reader,
  ) {
    statEntity = reader ?? _defaultStat;
  }

  static FileStat? _defaultStat(FileSystemEntity entity) {
    try {
      return entity.statSync();
    } on FileSystemException {
      return null;
    }
  }

  /// 目录的真实路径 (断环与去重都用它)。
  ///
  /// 解析不出来 (目录刚被删、权限不足) 时退化成字面路径：断环在这类目录上
  /// 失效，但 [maxDepth] 仍能兜底。
  static String _realPathOf(Directory dir) {
    try {
      return dir.resolveSymbolicLinksSync();
    } on FileSystemException {
      return dir.path;
    }
  }

  /// 列一个目录，并把符号链接 / 目录联接解析成它指向的 `Directory` / `File`。
  ///
  /// Windows 上 `listSync(followLinks: false)` 把 `mklink /J` 造出来的联接报成
  /// `Link`，而扫描的判断只认 `Directory` / `File` —— 于是「`Thumbs` 是联接」的
  /// 整部作品会从墙上消失，「入口目录是联接」时连跳过计数都没有，首页还会误报
  /// 「这些目录缺少直接的 Thumbs 文件夹」。这里把每个 `Link` 按目标类型换成
  /// `Directory` / `File`，**路径仍用链接自己的**：那是用户看得见的路径，也是
  /// 能正常读的路径。
  ///
  /// 不用 `listSync(followLinks: true)`：目录成环时它会在系统调用里一直往下列、
  /// 拿不到返回，环必须由扫描按真实路径自己断 (见 `_ScanContext` 的下探栈)。
  ///
  /// [onUnresolvable] 在某个链接解析失败时回调 (坏链接、目标被移走)，调用方按
  /// 「读不了」记一笔 —— 静默跳过等于让链接再次「看不见」。
  static List<FileSystemEntity> listResolved(
    Directory directory, {
    void Function(String path, FileSystemException error)? onUnresolvable,
  }) {
    final List<FileSystemEntity> children = listDirectory(directory);
    final List<FileSystemEntity> resolved = <FileSystemEntity>[];
    for (final FileSystemEntity child in children) {
      if (child is! Link) {
        resolved.add(child);
        continue;
      }
      try {
        resolved.add(_resolvedLink(child));
      } on FileSystemException catch (error) {
        onUnresolvable?.call(child.path, error);
      }
    }
    return resolved;
  }

  /// 把一个链接换成「按目标类型分类、路径仍指向链接自己」的实体。
  ///
  /// 目标既不是目录也不是文件 (通常是目标已被删掉的悬空联接) 时抛
  /// `FileSystemException`，交给 [listResolved] 记成读不了。
  static FileSystemEntity _resolvedLink(Link link) {
    final String target = link.resolveSymbolicLinksSync();
    switch (FileSystemEntity.typeSync(target)) {
      case FileSystemEntityType.directory:
        return Directory(link.path);
      case FileSystemEntityType.file:
        return File(link.path);
      case FileSystemEntityType.notFound:
        throw FileSystemException('链接指向的目标不存在', link.path);
      default:
        throw FileSystemException('链接指向的不是文件或目录', link.path);
    }
  }

  /// 封面候选名 (不含扩展名，小写)，按优先级排列。
  static const List<String> coverNames = <String>[
    'cover',
    'folder',
    'poster',
    'thumb',
    'fanart',
    '封面',
    '海报',
  ];

  /// 封面扩展名的优先级顺序 (小写，不含点)：越靠前越优先。
  ///
  /// `jpg` 最像正经封面，其余按常见程度排。**[imageExtensions] 就是它派生出来的
  /// 集合** —— 加新格式只改这一处，不会再出现「优先级表里没有 → 静默排到最后」
  /// 那种「加了格式却等于没加」。
  static const List<String> coverExtensionOrder = <String>[
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'gif',
    'avif',
    'jfif',
  ];

  /// 认可的封面扩展名 (小写，不含点)，由 [coverExtensionOrder] 派生。
  static const Set<String> imageExtensions = <String>{...coverExtensionOrder};

  /// 外挂字幕扩展名 (小写，不含点)。
  static const Set<String> subtitleExtensions = <String>{
    'srt',
    'ass',
    'ssa',
    'sub',
    'idx',
    'vtt',
    'sup',
    'smi',
    'mks',
  };

  /// 遍历时跳过的目录名 (小写比较)。
  ///
  /// 只放「名字本身就说明它不是媒体」的那些：Windows 的回收站与卷信息、
  /// 群晖的 `@eaDir`、`node_modules`、Linux 的 `lost+found`，以及 FAT / exFAT
  /// 外置存储上的 `LOST.DIR`。按名字判的代价是「用户真有个同名作品目录也会被跳过」，
  /// 所以清单要短，位置相关的 (Android 的 `Android/`) 另走
  /// [isSystemDirectoryPath]。
  static const Set<String> skippedDirectoryNames = <String>{
    'thumbs',
    r'$recycle.bin',
    'system volume information',
    '@eadir',
    '#recycle',
    'node_modules',
    'lost+found',
    'lost.dir',
  };

  /// Android 共享存储根下的 `Android/`：`data`、`obb` 在 Android 11 起对第三方
  /// 应用一律不可读，`media` 是别的应用的数据目录。
  ///
  /// 按**位置**判而不是按名字判：把整个内部存储当媒体库时该跳过它，但用户自己的
  /// 媒体库里完全可以有一个叫 `Android` 的作品目录 —— 那一个要照常扫。
  /// 匹配 `/storage/emulated/0/Android`、`/storage/1234-ABCD/Android`、
  /// `/mnt/media_rw/1234-ABCD/Android`、`/sdcard/Android` 及其子路径；
  /// `/storage/emulated/0/Movies/Android` 不算。
  static final RegExp _androidSystemDirectory = RegExp(
    r'^/(?:sdcard|storage/[^/]+(?:/[^/]+)?|mnt/media_rw/[^/]+)/android(?:/|$)',
    caseSensitive: false,
  );

  /// 这个路径是不是 Android 的系统目录 (见 [_androidSystemDirectory])。
  ///
  /// 判断只看路径文本，不碰文件系统：扫描在 isolate 里跑、界面线程也可能调它。
  static bool isSystemDirectoryPath(String path) {
    return _androidSystemDirectory.hasMatch(path.replaceAll('\\', '/'));
  }

  /// 按媒体库逐个扫描，每扫完一个就通过 [onProgress] 回报，便于界面显示进度。
  /// 停用 ([LibraryConfig.enabled] 为 false) 的媒体库直接跳过。
  ///
  /// [knowledge] 是设置里可编辑的标签名单，[rules] 是目录名 / 文件名的判据表
  /// (见 [NamingRules])，都随扫描一起送进 isolate。
  /// 每个媒体库都跑在独立 isolate 里，因此调用方不会被文件遍历阻塞。
  ///
  /// [previous] 是上次的扫描结果：解析上下文 ([ScanReport.parseContext]) 一致、
  /// 且某个入口的指纹没变时，该入口直接复用旧的 [MediaEntry]，跳过解析与图片头
  /// 读取。遍历仍全量 (要发现新增 / 删除的入口)，省的是解析这一步。
  ///
  /// 与 [scanSync] **只差「一个媒体库怎么跑」** —— 这里送进独立 isolate。
  /// 其余编排 (跳过停用、上下文指纹、旧条目表、进度回报、报告组装) 都在
  /// [_plan] / [_workOf] / [_toReport] 里共用，改一处忘另一处的分叉面只剩这一行。
  static Future<ScanReport> scan(
    List<LibraryConfig> libraries, {
    void Function(int index, LibraryScanResult result)? onProgress,
    TagKnowledge? knowledge,
    NamingRules? rules,
    ScanReport? previous,
  }) async {
    final Stopwatch stopwatch = Stopwatch()..start();
    final _ScanPlan plan = _plan(
      libraries,
      knowledge: knowledge,
      rules: rules,
      previous: previous,
    );
    final List<LibraryScanResult> results = <LibraryScanResult>[];

    for (int i = 0; i < plan.active.length; i++) {
      final LibraryConfig library = plan.active[i];
      // isolate 只收纯数据：活儿先装进 _ScanWork，闭包里不捕获领域对象。
      final _ScanWork work = _workOf(plan, library);
      results.add(
        _toResult(
          library,
          await Isolate.run(() => _scanOneLibrary(work)),
          plan.previous.entriesOf(library.path),
        ),
      );
      onProgress?.call(i, results.last);
    }
    return _toReport(results, stopwatch, plan.parseContext);
  }

  /// [scan] 的同步版本，不做 isolate 隔离。
  ///
  /// 给需要确定性时序的调用方使用：widget 测试里 `tester.runAsync` 套 `Isolate.run`
  /// 会让测试 isolate 偶发静默退出，因此测试改走这条通道。耗时很短，
  /// 真实应用一律用 [scan]。
  ///
  /// 与 [scan] **只差「一个媒体库怎么跑」** —— 这里在本进程直接跑。
  static ScanReport scanSync(
    List<LibraryConfig> libraries, {
    void Function(int index, LibraryScanResult result)? onProgress,
    TagKnowledge? knowledge,
    NamingRules? rules,
    ScanReport? previous,
  }) {
    final Stopwatch stopwatch = Stopwatch()..start();
    final _ScanPlan plan = _plan(
      libraries,
      knowledge: knowledge,
      rules: rules,
      previous: previous,
    );
    final List<LibraryScanResult> results = <LibraryScanResult>[];

    for (int i = 0; i < plan.active.length; i++) {
      final LibraryConfig library = plan.active[i];
      results.add(
        _toResult(
          library,
          _scanOneLibrary(_workOf(plan, library)),
          plan.previous.entriesOf(library.path),
        ),
      );
      onProgress?.call(i, results.last);
    }
    return _toReport(results, stopwatch, plan.parseContext);
  }

  /// [scan] 与 [scanSync] 共用的准备步骤：跳过停用的库、算解析上下文指纹、
  /// 挑出上次结果里还能复用的入口。
  static _ScanPlan _plan(
    List<LibraryConfig> libraries, {
    TagKnowledge? knowledge,
    NamingRules? rules,
    ScanReport? previous,
  }) {
    final Map<String, dynamic> knowledgeJson =
        (knowledge ?? const TagKnowledge()).toJson();
    final Map<String, dynamic> rulesJson = (rules ?? NamingRules.defaults)
        .toJson();
    final String parseContext = parseContextOf(knowledgeJson, rulesJson);
    return (
      active: _activeLibraries(libraries),
      knowledgeJson: knowledgeJson,
      rulesJson: rulesJson,
      parseContext: parseContext,
      previous: _previousOf(previous, parseContext),
    );
  }

  /// 一个媒体库的活儿：库清单 JSON + 两份判据 + 这个库的入口指纹表，全是纯数据。
  static _ScanWork _workOf(_ScanPlan plan, LibraryConfig library) {
    return (
      libraryJson: library.toJson(),
      knowledgeJson: plan.knowledgeJson,
      rulesJson: plan.rulesJson,
      previousFingerprints: plan.previous.fingerprintsOf(library.path),
    );
  }

  /// 把全部结果组装成报告 (顺手停表)。
  static ScanReport _toReport(
    List<LibraryScanResult> results,
    Stopwatch stopwatch,
    String parseContext,
  ) {
    stopwatch.stop();
    return ScanReport(
      libraries: List<LibraryScanResult>.unmodifiable(results),
      elapsed: stopwatch.elapsed,
      parseContext: parseContext,
    );
  }

  /// 解析上下文指纹：标签名单与命名判据的规范序列化。
  ///
  /// 目录名 / 文件名解析成什么全由这两份数据决定，它们一变旧结果就作废 ——
  /// 增量复用只在上下文相同的两次扫描之间发生 (见 [ScanReport.parseContext])。
  static String parseContextOf(
    Map<String, dynamic> knowledgeJson,
    Map<String, dynamic> rulesJson,
  ) {
    return jsonEncode(<String, dynamic>{
      'knowledge': knowledgeJson,
      'rules': rulesJson,
    });
  }

  /// 上次结果里还能复用的部分。
  ///
  /// 上下文不一致、或旧条目没有指纹 (更早版本的缓存) 时返回空表 —— 后者等于
  /// 「一律重解析」，不会拿旧结果凑数。
  static _PreviousScan _previousOf(ScanReport? previous, String parseContext) {
    if (previous == null || previous.parseContext != parseContext) {
      return _PreviousScan.none;
    }
    final Map<String, Map<String, String>> fingerprints =
        <String, Map<String, String>>{};
    final Map<String, Map<String, MediaEntry>> entries =
        <String, Map<String, MediaEntry>>{};
    for (final LibraryScanResult result in previous.libraries) {
      final String libraryKey = result.library.path.toLowerCase();
      final Map<String, String> byEntry = <String, String>{};
      final Map<String, MediaEntry> entryObjects = <String, MediaEntry>{};
      for (final MediaEntry entry in result.entries) {
        final String? fingerprint = result.entryFingerprints[entry.dirPath];
        if (fingerprint == null) {
          continue;
        }
        final String entryKey = entry.dirPath.toLowerCase();
        byEntry[entryKey] = fingerprint;
        entryObjects[entryKey] = entry;
      }
      fingerprints[libraryKey] = byEntry;
      entries[libraryKey] = entryObjects;
    }
    return _PreviousScan(fingerprints: fingerprints, entries: entries);
  }

  static List<LibraryConfig> _activeLibraries(List<LibraryConfig> libraries) {
    return <LibraryConfig>[
      for (final LibraryConfig library in libraries)
        if (library.enabled) library,
    ];
  }

  /// 把一个媒体库的原始产物组装成结果：命中的入口由主 isolate 用上次的对象
  /// 补齐 (隔离线程只回了 key)，最后按目录名归并成一个有序列表。
  static LibraryScanResult _toResult(
    LibraryConfig library,
    _LibraryScanPayload raw,
    Map<String, MediaEntry> previousEntries,
  ) {
    // 命中的条目按「上次结果里的顺序」取，而不是按隔离线程回来的枚举顺序：
    // 上次的结果自己就是按目录名排好的，照它取出来直接有序，归并才有前提。
    final Set<String> reusedKeys = raw.reusedKeys.toSet();
    final List<MediaEntry> reused = <MediaEntry>[
      for (final MapEntry<String, MediaEntry> previous
          in previousEntries.entries)
        if (reusedKeys.contains(previous.key)) previous.value,
    ];
    return LibraryScanResult(
      library: library,
      entries: List<MediaEntry>.unmodifiable(
        _mergeEntries(raw.entries, reused),
      ),
      error: raw.error,
      scannedDirectories: raw.scannedDirectories,
      skippedVideoDirCount: raw.skippedVideoDirCount,
      skippedVideoDirs: List<String>.unmodifiable(raw.skippedVideoDirs),
      unreadableDirCount: raw.unreadableDirCount,
      unreadableDirs: List<ScanIssue>.unmodifiable(raw.unreadableDirs),
      tooDeepDirCount: raw.tooDeepDirCount,
      tooDeepDirs: List<String>.unmodifiable(raw.tooDeepDirs),
      entryFingerprints: Map<String, String>.unmodifiable(
        raw.entryFingerprints,
      ),
      reusedEntryCount: reused.length,
    );
  }

  /// 把「这次新解析的」与「命中的旧条目」按目录名归并。
  ///
  /// 两份输入各自已经按同一个键排好 (新结果在 isolate 里排过，旧结果上一轮就是
  /// 排好的)，归并是 O(n) 次比较；在主 isolate 里重排 2000 条要走一遍中文
  /// 排序 FFI，正是「增量重扫别卡界面」要避开的开销。
  static List<MediaEntry> _mergeEntries(
    List<MediaEntry> fresh,
    List<MediaEntry> reused,
  ) {
    if (reused.isEmpty) {
      return fresh;
    }
    if (fresh.isEmpty) {
      return reused;
    }
    final List<MediaEntry> merged = <MediaEntry>[];
    int i = 0;
    int j = 0;
    while (i < fresh.length && j < reused.length) {
      final int order = TextCollator.compare(
        fresh[i].folderName,
        reused[j].folderName,
      );
      if (order <= 0) {
        merged.add(fresh[i++]);
      } else {
        merged.add(reused[j++]);
      }
    }
    merged.addAll(fresh.skip(i));
    merged.addAll(reused.skip(j));
    return merged;
  }

  /// 扫描单个媒体库，运行在隔离线程里，只能返回可跨线程传输的纯数据对象。
  ///
  /// [work] 是这一个库的全部输入 (见 [_workOf])，全是纯数据，闭包里只捕获它
  /// 就能送进 isolate；[work.previousFingerprints] 是这个媒体库上次的
  /// 「入口路径 → 指纹」表，只在解析上下文没变时非空，见 [_PreviousScan]。
  static _LibraryScanPayload _scanOneLibrary(_ScanWork work) {
    final LibraryConfig library = LibraryConfig.fromJson(work.libraryJson);
    final Directory root = Directory(library.path);

    if (!root.existsSync()) {
      // 存在性与可读性分开说：不存在是路径写错，存在但列不出来是权限问题
      // (见下面 walk 里对库根的 FileSystemException 处理)。
      return const _LibraryScanPayload(
        entries: <MediaEntry>[],
        scannedDirectories: 0,
        error: '目录不存在',
      );
    }

    if (LibraryScanner.isSystemDirectoryPath(library.path)) {
      // 用户手动把 `Android/data` 一类填成媒体库：进去也是空的，直接把原因说清。
      return const _LibraryScanPayload(
        entries: <MediaEntry>[],
        scannedDirectories: 0,
        error: '这个目录受系统保护，读不了',
      );
    }

    final TagKnowledge knowledge = TagKnowledge.fromJson(work.knowledgeJson);
    final NamingRules rules = NamingRules.fromJson(work.rulesJson);
    final _ScanContext context = _ScanContext(
      folderParser: FolderNameParser(
        groups: knowledge.normalizedGroups,
        studios: knowledge.normalizedStudios,
        directors: knowledge.normalizedDirectors,
        actors: knowledge.normalizedActors,
        others: knowledge.normalizedOthers,
        rules: rules,
      ),
      episodeParser: EpisodeNameParser(rules: rules),
      previousFingerprints: work.previousFingerprints,
    );
    final List<MediaEntry> entries = <MediaEntry>[];
    try {
      context.walk(root, 0, entries);
    } on FileSystemException catch (error) {
      return _payloadOf(context, entries, error: '扫描中断：${error.message}');
    }

    final ScanIssue? rootIssue = context.rootIssue;
    if (rootIssue != null) {
      // 库根自己都列不出来：整库等于 0 个入口，必须说清是哪一类 (权限不足 /
      // 目录不存在 / 其它)，否则用户只看到一面空墙。
      return _payloadOf(context, entries, error: _describeRootIssue(rootIssue));
    }
    return _payloadOf(context, entries);
  }

  /// 把 [context] 攒下的东西整份装进结果，**出错路径也一样**。
  ///
  /// 中断 / 根目录读不了时，已经扫到的入口、指纹与诊断必须跟着出去：只带
  /// entries 与 error 的话，下一轮重扫会丢掉「哪些入口指纹没变」(全部重解析)，
  /// 而「跳过 / 读不了的目录」计数也清零 —— 界面上像是那些入口凭空消失了。
  static _LibraryScanPayload _payloadOf(
    _ScanContext context,
    List<MediaEntry> entries, {
    String? error,
  }) {
    // 目录名按系统排序规则排，保证扫描结果顺序稳定 (出错中断时也排)。
    entries.sort(
      (MediaEntry a, MediaEntry b) =>
          TextCollator.compare(a.folderName, b.folderName),
    );
    return _LibraryScanPayload(
      entries: entries,
      scannedDirectories: context.scannedDirectories,
      error: error,
      skippedVideoDirCount: context.skippedVideoDirCount,
      skippedVideoDirs: context.skippedVideoDirs,
      unreadableDirCount: context.unreadableDirCount,
      unreadableDirs: context.unreadableDirs,
      tooDeepDirCount: context.tooDeepDirCount,
      tooDeepDirs: context.tooDeepDirs,
      entryFingerprints: context.entryFingerprints,
      reusedKeys: context.reusedKeys,
    );
  }

  /// 库根目录读不了时给用户看的一句话。
  static String _describeRootIssue(ScanIssue issue) {
    switch (issue.kind) {
      case ScanIssueKind.permissionDenied:
        return '权限不足，读不了这个目录';
      case ScanIssueKind.notFound:
        return '目录不存在';
      case ScanIssueKind.other:
        return '读不了这个目录：${issue.message ?? '未知错误'}';
    }
  }

  /// 入口目录的指纹：解析语义范围内全部文件的 `(相对路径, 大小, 修改时间)`
  /// 排序后哈希。
  ///
  /// 「语义范围」精确对应解析时读过的那些文件 —— 入口目录直下的文件 (视频与
  /// 同目录字幕)、下探一层的子目录直下的文件 (`SP/`、`Subs/` 里的集数与字幕)、
  /// 以及 `Thumbs` 直下的封面 (更深的子目录 [MediaEntry] 解析时根本不看)。连同
  /// 入口目录自己的 mtime (它进 [MediaEntry.modifiedAt])。范围内任何文件增删改名
  /// 都会换指纹；范围外的动静不影响解析结果，也不该让指纹白白失效。
  ///
  /// 用文件元数据而不是内容哈希：stat 一次就够，而「同大小同 mtime 的不同内容」
  /// 在真实媒体库里基本不存在 (复制工具保 mtime 也保大小)。
  ///
  /// 扫描内部**不再走这条函数** —— 它把列举与 stat 的结果收进
  /// [_EntrySnapshot]，用 [_fingerprintFrom] 算出同一串结果 (少列 2 遍目录、
  /// 少 stat 一倍文件)。这里给自己列一遍的调用方 (测试 / 外部核对) 留着，两边
  /// 算的是同一套 parts，`test/incremental_scan_test.dart` 拿它对账。
  static String fingerprintOf(Directory entryDir) {
    final _EntrySnapshot? snapshot = _EntrySnapshot.capture(
      entryDir,
      list: listResolved,
    );
    if (snapshot != null) {
      return _fingerprintFrom(
        snapshot.dirPath,
        snapshot.dirStat,
        snapshot.stamps,
      );
    }
    // 入口目录自己列不出来：与历来的行为一致 —— 只留目录 mtime，读不到记 `?`。
    return _fingerprintFrom(
      entryDir.path,
      statEntity(entryDir),
      const <String, FileStat?>{},
    );
  }

  /// 指纹的算法本体：`|dir|` 一行 + 每个文件一行，整体排序后哈希。
  ///
  /// [dirPath] 是入口目录路径 (可带尾部分隔符)，相对名按它截；[stamps] 是
  /// 「文件绝对路径 → stat 结果」，读不到时为 null (记成 `?`)。
  static String _fingerprintFrom(
    String dirPath,
    FileStat? dirStat,
    Map<String, FileStat?> stamps,
  ) {
    // 入参可能带尾部分隔符 (`dir\`)：`listSync` 回来的子路径与它之间只有一个
    // 分隔符，先裁掉尾部分隔符再 +1 才是相对名的起点，否则每个相对名都多截
    // 一个字符 (指纹照样稳定，只是与不带尾部分隔符的入参对不上)。
    final int rootLength = _trimTrailingSeparators(dirPath).length + 1;
    final List<String> parts = <String>[
      '|dir|${dirStat == null ? '?' : dirStat.modified.microsecondsSinceEpoch}',
    ];
    for (final MapEntry<String, FileStat?> file in stamps.entries) {
      final FileStat? info = file.value;
      final String stat = info == null
          ? '?'
          : '${info.size}|${info.modified.microsecondsSinceEpoch}';
      parts.add('${file.key.substring(rootLength)}|$stat');
    }
    parts.sort();
    return fnv1a64Hex(parts.join('\n'));
  }
}

/// 扫描热路径上的三条正则：文件名末尾的序号、主干尾部隔断、目录尾分隔符。
///
/// 它们每次调用都要用 (`_splitTrailingNumber` 还会被封面排序比较器按
/// O(n log n) 次调用)，逐次 `RegExp(...)` 是白付的编译开销 —— 全量扫数千个
/// 文件就是上万次。
final RegExp _trailingNumberRe = RegExp(r'^(.*?)(\d+)\s*$');
final RegExp _trailingPunctuationRe = RegExp(r'[\s._\-]+$');
final RegExp _trailingSeparatorsRe = RegExp(r'[\\/]+$');

String _trimTrailingSeparators(String path) =>
    path.replaceAll(_trailingSeparatorsRe, '');

/// 扫描过程中的可变计数，避免在递归里到处传引用。
class _ScanContext {
  _ScanContext({
    required this.folderParser,
    required this.episodeParser,
    this.previousFingerprints = const <String, String>{},
  });

  final FolderNameParser folderParser;

  final EpisodeNameParser episodeParser;

  /// 上次扫描的「入口路径 (小写) → 指纹」。空表表示没有可用的上次结果，
  /// 全部入口按完整解析走。
  final Map<String, String> previousFingerprints;

  int scannedDirectories = 0;

  /// 含视频但没有直接 Thumbs 的目录：没被收录的原因要能说出口，见
  /// [LibraryScanResult.skippedVideoDirs]。计数给全，路径只留样本。
  int skippedVideoDirCount = 0;
  final List<String> skippedVideoDirs = <String>[];

  /// 本次扫到的每个入口的指纹 (目录路径 → 指纹)，随结果落缓存供下次增量。
  final Map<String, String> entryFingerprints = <String, String>{};

  /// 指纹命中、可以整条复用的入口 (小写目录路径)。
  ///
  /// 旧条目对象留在主 isolate，这里只带 key —— 见 [_PreviousScan]。
  final List<String> reusedKeys = <String>[];

  /// 扫描途中读不了的目录：数量给全，样本封顶。
  int unreadableDirCount = 0;
  final List<ScanIssue> unreadableDirs = <ScanIssue>[];

  /// 超过 [LibraryScanner.maxDepth] 没继续下探的目录：数量给全，样本封顶。
  ///
  /// 这些子树里的海报入口这一轮扫不到 (用户会看到墙上少了作品)，所以要能说出来；
  /// 目录树深过 8 层是用户自己的排布，不是错误，文案上按「未扫描」而不是「失败」。
  int tooDeepDirCount = 0;
  final List<String> tooDeepDirs = <String>[];

  /// 库根目录自己读不了时的那一条 (walk 的 `depth == 0` 抛异常)；null 表示
  /// 根目录读得动。整库都没扫到与「扫完了但有几个子目录进不去」是两码事。
  ScanIssue? rootIssue;

  /// 记一条「这个目录读不了」。数量永远给全，路径只留样本。
  void _noteUnreadable(String path, FileSystemException error) {
    unreadableDirCount++;
    if (unreadableDirs.length >= LibraryScanner.maxUnreadableDirSamples) {
      return;
    }
    unreadableDirs.add(
      ScanIssue(
        path: path,
        kind: ScanIssueKind.fromException(error),
        message: error.osError?.message ?? error.message,
      ),
    );
  }

  /// 列目录：链接按目标分类，坏链接按「读不了」记一笔 (见
  /// [LibraryScanner.listResolved])。
  List<FileSystemEntity> _childrenOf(Directory dir) {
    return LibraryScanner.listResolved(dir, onUnresolvable: _noteBadLink);
  }

  /// 已经记过的坏链接路径。
  ///
  /// 入口目录会被列不止一次 (walk 与 `_collectMedia` 各一次，指纹那次不回调)，
  /// 同一个悬空联接跟着记两笔，会把「N 个读不了」虚报成两倍。按路径去重。
  final Set<String> _notedBadLinks = <String>{};

  /// 记一笔「这个链接解析不了」。同一条链接只记一次。
  void _noteBadLink(String path, FileSystemException error) {
    if (_notedBadLinks.add(path)) {
      _noteUnreadable(path, error);
    }
  }

  /// 正在下探的目录的真实路径 (断环用)。进入时加入、退出时移除 —— 用下探栈
  /// 而不是全局集合：两条不同的链接指向同一个真实目录时两边都该照常收录，
  /// 只有「链接指回了正在下探的祖先」才是环。
  final Set<String> _walkingRealPaths = <String>{};

  /// 把一个目录压进下探栈，返回它的真实路径；已经在栈上 (成环) 时返回 null。
  String? _enterDirectory(Directory dir) {
    final String real = LibraryScanner._realPathOf(dir);
    if (!_walkingRealPaths.add(real)) {
      return null;
    }
    return real;
  }

  /// 递归遍历目录，命中海报入口即收集并停止深入。
  void walk(Directory dir, int depth, List<MediaEntry> out) {
    if (depth > LibraryScanner.maxDepth) {
      // 太深就不再往下：以前这里静默 return，用户只看到墙上少了作品、没有任何
      // 提示。现在计入「过深未扫」诊断，由设置页与扫描失败行说出来。
      tooDeepDirCount++;
      if (tooDeepDirs.length < LibraryScanner.maxTooDeepDirSamples) {
        tooDeepDirs.add(dir.path);
      }
      return;
    }
    // 链接指回正在下探的祖先时，这条分支已经没有新东西可扫了 —— 直接放弃，
    // 免得同一个真实目录被反复列到 maxDepth 才停 (成环时那是纯浪费)。
    final String? realPath = _enterDirectory(dir);
    if (realPath == null) {
      return;
    }
    scannedDirectories++;

    try {
      final List<FileSystemEntity> children;
      try {
        children = _childrenOf(dir);
      } on FileSystemException catch (error) {
        // 读不了不等于扫不动：子目录抛异常只记一笔继续扫，库根抛异常才整库失败 ——
        // 后者是「0 个入口」唯一需要解释的场景。
        if (depth == 0) {
          rootIssue = ScanIssue(
            path: dir.path,
            kind: ScanIssueKind.fromException(error),
            message: error.osError?.message ?? error.message,
          );
        } else {
          _noteUnreadable(dir.path, error);
        }
        return;
      }

      Directory? thumbsDir;
      final List<Directory> subDirectories = <Directory>[];
      bool hasVideo = false;
      for (final FileSystemEntity child in children) {
        if (child is Directory) {
          final String name = baseNameOf(child.path);
          if (name.toLowerCase() == 'thumbs') {
            thumbsDir = child;
          } else if (!_shouldSkipDirectory(child.path)) {
            subDirectories.add(child);
          }
        } else if (child is File &&
            !hasVideo &&
            EpisodeNameParser.isVideoFile(baseNameOf(child.path))) {
          hasVideo = true;
        }
      }

      if (thumbsDir != null) {
        // 一次列举把「指纹要的元数据」与「解析要的清单」一起收齐：入口目录
        // 刚在上面列过 (children 就在手上)，Thumbs 与下探一层只列这一次。
        final _EntrySnapshot? snapshot = _EntrySnapshot.capture(
          dir,
          list: _childrenOf,
          entryChildren: children,
          onUnreadable: _noteUnreadable,
        );
        if (snapshot == null) {
          // 入口目录这一轮刚列出来，再列一次不该失败；真失败就按读不了收场。
          _noteUnreadable(dir.path, const FileSystemException('目录读不了'));
          return;
        }
        final MediaEntry? entry = _buildEntry(dir, snapshot);
        if (entry != null) {
          out.add(entry);
        }
        return;
      }

      if (hasVideo) {
        // 没被收录的最常见原因就在这里：有视频，但没有 Thumbs。入口目录自己
        // (走了上面那个 return) 与被跳过的系统目录都不会走到这一步。
        skippedVideoDirCount++;
        if (skippedVideoDirs.length <
            LibraryScanner.maxSkippedVideoDirSamples) {
          skippedVideoDirs.add(dir.path);
        }
      }

      for (final Directory sub in subDirectories) {
        walk(sub, depth + 1, out);
      }
    } finally {
      _walkingRealPaths.remove(realPath);
    }
  }

  /// 解析一个入口：指纹命中时只记下 key (旧条目由主 isolate 用现成对象补回)，
  /// 返回 null 表示「不用新解析」。
  MediaEntry? _buildEntry(Directory dir, _EntrySnapshot snapshot) {
    final String fingerprint = _EntrySnapshot.fingerprint(snapshot);
    entryFingerprints[dir.path] = fingerprint;

    // 指纹命中就整条复用：解析上下文没变 (调用方保证) 且语义范围内的文件没动过，
    // 旧 MediaEntry 与现算的结果逐字段一致 —— 连图片头都不必读。
    final String key = dir.path.toLowerCase();
    if (previousFingerprints[key] == fingerprint) {
      reusedKeys.add(key);
      return null;
    }

    final MediaMeta meta = folderParser.parse(baseNameOf(dir.path));
    // 作品名要交给集数解析：去掉方括号后，文件名里与它同名的那一段是作品名本身，
    // 剩下的一段才是单集名称 (见 `EpisodeNameParser.parse`)。
    final _CollectedMedia media = _collectMedia(
      snapshot,
      seriesTitle: meta.title,
    );
    final List<MediaCover> covers = _findCovers(snapshot);
    if (covers.isEmpty && media.episodes.isEmpty) {
      return null;
    }
    return MediaEntry(
      dirPath: dir.path,
      meta: meta,
      covers: covers,
      episodes: media.episodes,
      modifiedAt: snapshot.dirStat?.modified,
      subtitleDirs: media.subtitleDirs,
    );
  }

  /// 收集入口目录下的视频与存放外挂字幕的子目录名。
  ///
  /// [seriesTitle] 是入口目录名解析出的作品名，随视频文件一起交给集数解析。
  _CollectedMedia _collectMedia(
    _EntrySnapshot snapshot, {
    required String seriesTitle,
  }) {
    final List<MediaEpisode> collected = <MediaEpisode>[];
    final Set<String> subtitleDirs = <String>{};

    /// [subtitleDir] 非空表示这批文件在子目录里：那里的字幕要记下目录名，
    /// 播放器才知道去哪儿找。
    void collect(List<FileSystemEntity> children, {String? subtitleDir}) {
      for (final FileSystemEntity child in children) {
        if (child is! File) {
          continue;
        }
        final MediaEpisode? episode = episodeParser.parse(
          child.path,
          seriesTitle: seriesTitle,
        );
        if (episode != null) {
          collected.add(
            MediaEpisode(
              path: episode.path,
              fileName: episode.fileName,
              displayName: episode.displayName,
              episodeTitle: episode.episodeTitle,
              number: episode.number,
              numberValue: episode.numberValue,
              marks: episode.marks,
              // 大小来自快照里那一次 stat，不再为每个视频单读一遍。
              sizeBytes: snapshot.stamps[child.path]?.size ?? 0,
            ),
          );
          continue;
        }
        if (subtitleDir != null && _isSubtitle(child.path)) {
          subtitleDirs.add(subtitleDir);
        }
      }
    }

    collect(snapshot.entryChildren);
    for (final _SubDirectoryScan sub in snapshot.subDirectories) {
      collect(sub.children, subtitleDir: baseNameOf(sub.dir.path));
    }

    collected.sort(EpisodeNameParser.compare);
    final List<String> dirs = subtitleDirs.toList()..sort();
    return _CollectedMedia(episodes: collected, subtitleDirs: dirs);
  }

  /// 在 `Thumbs` 目录里找封面，返回按序号排好的一组。
  ///
  /// 真实媒体库的多封面形态是 `Cover 01.jpg`、`Cover 02.jpg` 这样与分集一一对应的
  /// 编号组 —— 它们的主干 (`Cover 01`) 不等于 `Cover`，落不到「常见封面名」那条规则里。
  /// 所以规则是：**同名主干下有 ≥2 张不同序号的图才算编号组**，整组优先；
  /// 编号全是孤立的 (像 `Cover.jpg` 旁边单张 `screenshot_2024.jpg`) 与一个编号都没有
  /// 一样，按常见封面名挑一张 (`Cover` → `folder` → `poster`…，按主干比对，
  /// `Cover 01` 也算 `Cover`)，挑不出来再按文件名排。
  /// 挑单张那条与「一张封面」时代的规则完全一致；编号组内不带编号的图不参与
  /// (`Cover 01.jpg` 旁边的 `fanart.jpg` 不会被当成第 2 张)；同号的多张图
  /// (`Cover 01.jpg` 与 `Cover 01.png`) 只留扩展名优先级最高的那张。
  List<MediaCover> _findCovers(_EntrySnapshot snapshot) {
    final List<FileSystemEntity>? children = snapshot.thumbChildren;
    if (children == null) {
      // Thumbs 列不出来 (权限 / 坏链接)：封面为空，入口照常收录 —— 读不了
      // 那笔账在 [_EntrySnapshot.capture] 里已经记过。
      return const <MediaCover>[];
    }

    final List<File> images = <File>[
      for (final FileSystemEntity child in children)
        if (child is File && _isImage(child.path)) child,
    ];
    if (images.isEmpty) {
      return const <MediaCover>[];
    }

    // 同 (主干, 序号) 去重：`Cover 01.jpg` 与 `Cover 01.png` 不能双双入选，
    // 否则「一集一张」的封面映射错位；扩展名排在前面的赢。
    final Map<String, File> numbered = <String, File>{};
    final Map<String, String> numberedBase = <String, String>{};
    final List<File> unnumbered = <File>[];
    for (final File image in images) {
      final (String base, int? number) = _splitTrailingNumber(
        _stemOf(image.path),
      );
      if (number == null) {
        unnumbered.add(image);
        continue;
      }
      final String key = '${base.toLowerCase()}#$number';
      final File? kept = numbered[key];
      if (kept == null || _coverExtRank(image) < _coverExtRank(kept)) {
        numbered[key] = image;
        numberedBase[key] = base;
      }
    }

    // 编号组优先；没有够格的组才退回「常见封面名挑一张」。
    final List<File>? group = _numberedCoverGroup(numbered, numberedBase);
    if (group == null) {
      return _coversFromCommonNames(numbered, unnumbered);
    }

    group.sort((File a, File b) {
      final int na = _splitTrailingNumber(_stemOf(a.path)).$2!;
      final int nb = _splitTrailingNumber(_stemOf(b.path)).$2!;
      if (na != nb) {
        return na.compareTo(nb);
      }
      return TextCollator.compare(baseNameOf(a.path), baseNameOf(b.path));
    });
    return <MediaCover>[for (final File image in group) _coverOf(image)];
  }

  /// 编号组：同一主干下 ≥2 张不同序号的图，按张数取最多的那个 (并列按主干名排)。
  ///
  /// 孤立的编号文件不配叫组 —— 一张 `screenshot_2024.jpg` 就把正牌 `Cover.jpg`
  /// 挤出去的事 (判据太松) 到此为止。返回 null 表示没有够格的组。
  List<File>? _numberedCoverGroup(
    Map<String, File> numbered,
    Map<String, String> numberedBase,
  ) {
    final Map<String, List<File>> clusters = <String, List<File>>{};
    for (final MapEntry<String, File> entry in numbered.entries) {
      final String base = numberedBase[entry.key]!.toLowerCase();
      (clusters[base] ??= <File>[]).add(entry.value);
    }
    List<File>? group;
    for (final List<File> cluster in clusters.values) {
      if (cluster.length < 2) {
        continue;
      }
      if (group == null ||
          cluster.length > group.length ||
          (cluster.length == group.length &&
              TextCollator.compare(
                    _stemOf(cluster.first.path),
                    _stemOf(group.first.path),
                  ) <
                  0)) {
        group = cluster;
      }
    }
    return group;
  }

  /// 没有编号组时按常见封面名挑一张；都挑不出来就按文件名排。
  ///
  /// 比对时用「主干去掉序号」：孤立的 `Cover 01.jpg` 也算 `Cover` (判据收紧后
  /// 它进不了编号组，但仍然该被认下)。同名命中多张时编号的排前，保持「带编号的
  /// 优先」的老语义。
  List<MediaCover> _coversFromCommonNames(
    Map<String, File> numbered,
    List<File> unnumbered,
  ) {
    final List<File> pool =
        <File>[for (final File image in numbered.values) image, ...unnumbered]
          ..sort((File a, File b) {
            final int? na = _splitTrailingNumber(_stemOf(a.path)).$2;
            final int? nb = _splitTrailingNumber(_stemOf(b.path)).$2;
            if ((na == null) != (nb == null)) {
              return na == null ? 1 : -1;
            }
            if (na != null && nb != null && na != nb) {
              return na.compareTo(nb);
            }
            return TextCollator.compare(baseNameOf(a.path), baseNameOf(b.path));
          });
    for (final String preferred in LibraryScanner.coverNames) {
      for (final File image in pool) {
        if (_splitTrailingNumber(_stemOf(image.path)).$1.toLowerCase() ==
            preferred) {
          return <MediaCover>[_coverOf(image)];
        }
      }
    }
    pool.sort(
      (File a, File b) =>
          TextCollator.compare(baseNameOf(a.path), baseNameOf(b.path)),
    );
    return <MediaCover>[for (final File image in pool) _coverOf(image)];
  }

  /// 同号多张图取舍用的扩展名优先级，越小越优先 (jpg 最像正经封面)。
  ///
  /// 顺序的唯一来源是 [coverExtensionOrder] —— 以前这里手抄了一份表，加新格式时
  /// 忘了同步就会静默变成最低优先级。
  static int _coverExtRank(File image) {
    final int dot = image.path.lastIndexOf('.');
    final String ext = dot <= 0
        ? ''
        : image.path.substring(dot + 1).toLowerCase();
    final int index = LibraryScanner.coverExtensionOrder.indexOf(ext);
    return index < 0 ? LibraryScanner.coverExtensionOrder.length : index;
  }

  /// 文件名主干与它末尾的序号 (`Cover 01` → ('Cover', 1)、`screenshot_2024`
  /// → ('screenshot', 2024)、`01` → ('', 1))，没有数字时序号为 null。
  ///
  /// 主干与序号之间的分隔符归到分隔符里：`Cover 01` 与 `Cover01` 同组。
  static (String, int?) _splitTrailingNumber(String stem) {
    final Match? match = _trailingNumberRe.firstMatch(stem);
    if (match == null) {
      return (stem, null);
    }
    final int? number = int.tryParse(match.group(2)!);
    if (number == null) {
      return (stem, null);
    }
    final String base = match.group(1)!.replaceAll(_trailingPunctuationRe, '');
    return (base, number);
  }

  static MediaCover _coverOf(File image) {
    // 封面是横向还是竖向决定海报从哪一侧裁切，所以扫描时就把尺寸读出来 (只读文件头)；
    // 等图片解码出来再改对齐方式会看见封面跳一下。
    return MediaCover(
      path: image.path,
      aspectRatio: ImageHeader.readSync(image.path)?.aspectRatio,
    );
  }

  static bool _isImage(String path) {
    final int dot = path.lastIndexOf('.');
    if (dot <= 0 || dot == path.length - 1) {
      return false;
    }
    return LibraryScanner.imageExtensions.contains(
      path.substring(dot + 1).toLowerCase(),
    );
  }

  static bool _isSubtitle(String path) {
    final int dot = path.lastIndexOf('.');
    if (dot <= 0 || dot == path.length - 1) {
      return false;
    }
    return LibraryScanner.subtitleExtensions.contains(
      path.substring(dot + 1).toLowerCase(),
    );
  }

  static String _stemOf(String path) {
    final String name = baseNameOf(path);
    final int dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }

  /// 这个目录要不要跳过：名字表 (含隐藏目录) 与位置规则，两条都看路径。
  ///
  /// 位置规则见 [LibraryScanner.isSystemDirectoryPath] —— 同一个名字
  /// (`Android`) 在内部存储根下该跳过、在用户自己的媒体库深处照常扫，
  /// 所以判据只能是完整路径。
  static bool _shouldSkipDirectory(String path) {
    final String name = baseNameOf(path);
    if (name.isEmpty || name.startsWith('.')) {
      return true;
    }
    if (LibraryScanner.skippedDirectoryNames.contains(name.toLowerCase())) {
      return true;
    }
    return LibraryScanner.isSystemDirectoryPath(path);
  }
}

/// 一次入口目录列举收齐的原始数据：指纹与解析共用同一份。
///
/// 以前是「指纹列 3 遍目录、解析再列 2 遍、每个视频 stat 2 次」，同一个入口
/// 目录被列 3 次、`Thumbs` 2 次、每个视频 stat 2 次。这里一次列举就把指纹要的
/// 元数据 ([stamps]、[dirStat]) 与解析要的清单 ([entryChildren]、
/// [subDirectories]、[thumbChildren]) 全收下来 —— 指纹退化成纯计算。
class _EntrySnapshot {
  const _EntrySnapshot({
    required this.dirPath,
    required this.dirStat,
    required this.stamps,
    required this.entryChildren,
    required this.subDirectories,
    required this.thumbChildren,
  });

  /// 入口目录路径 (已裁掉尾部分隔符)：指纹里的相对名以它为起点。
  final String dirPath;

  /// 入口目录自己的 stat (它的 mtime 进 [MediaEntry.modifiedAt] 与指纹)。
  final FileStat? dirStat;

  /// 语义范围内每个文件的 stat：绝对路径 → stat 结果 (读不到时 null)。
  final Map<String, FileStat?> stamps;

  /// 入口目录直下的实体。
  final List<FileSystemEntity> entryChildren;

  /// 下探一层的子目录与它们直下的实体 (`SP/`、`CD1/`、`Subs/`)。
  final List<_SubDirectoryScan> subDirectories;

  /// `Thumbs` 直下的实体；null 表示 `Thumbs` 列不出来。
  final List<FileSystemEntity>? thumbChildren;

  /// 列一个入口目录并收齐语义范围内的元数据；入口目录自己列不出来时返回 null。
  ///
  /// [list] 是目录列举入口 (扫描用它带「坏链接记一笔」的那一层，测试与
  /// [LibraryScanner.fingerprintOf] 用不带回调的默认实现)；[entryChildren] 是
  /// 调用方已经列好的入口直下实体 —— 传进来就不必再列一遍。
  static _EntrySnapshot? capture(
    Directory dir, {
    required List<FileSystemEntity> Function(Directory dir) list,
    List<FileSystemEntity>? entryChildren,
    void Function(String path, FileSystemException error)? onUnreadable,
  }) {
    final List<FileSystemEntity> children;
    if (entryChildren != null) {
      children = entryChildren;
    } else {
      try {
        children = list(dir);
      } on FileSystemException {
        return null;
      }
    }

    final Map<String, FileStat?> stamps = <String, FileStat?>{};
    final List<_SubDirectoryScan> subDirectories = <_SubDirectoryScan>[];
    Directory? thumbs;

    // 链接可能把同一个真实目录指两遍 (`SP` 指回入口目录本身)：按真实路径去重，
    // 否则同一批视频会被解析成两遍集数。入口目录自己先占位。
    final Set<String> visited = <String>{LibraryScanner._realPathOf(dir)};

    for (final FileSystemEntity child in children) {
      if (child is Directory) {
        if (baseNameOf(child.path).toLowerCase() == 'thumbs') {
          thumbs = child;
          continue;
        }
        if (_ScanContext._shouldSkipDirectory(child.path)) {
          continue;
        }
        if (!visited.add(LibraryScanner._realPathOf(child))) {
          continue;
        }
        final List<FileSystemEntity> subChildren;
        try {
          subChildren = list(child);
        } on FileSystemException catch (error) {
          onUnreadable?.call(child.path, error);
          continue;
        }
        subDirectories.add(
          _SubDirectoryScan(dir: child, children: subChildren),
        );
        for (final FileSystemEntity sub in subChildren) {
          if (sub is File) {
            stamps[sub.path] = LibraryScanner.statEntity(sub);
          }
        }
      } else if (child is File) {
        stamps[child.path] = LibraryScanner.statEntity(child);
      }
    }

    List<FileSystemEntity>? thumbChildren;
    if (thumbs != null) {
      try {
        thumbChildren = list(thumbs);
      } on FileSystemException catch (error) {
        // Thumbs 读不了：封面为空，入口照常收录。
        onUnreadable?.call(thumbs.path, error);
      }
      for (final FileSystemEntity child
          in thumbChildren ?? const <FileSystemEntity>[]) {
        if (child is File) {
          stamps[child.path] = LibraryScanner.statEntity(child);
        }
      }
    }

    return _EntrySnapshot(
      dirPath: _trimTrailingSeparators(dir.path),
      dirStat: LibraryScanner.statEntity(dir),
      stamps: stamps,
      entryChildren: children,
      subDirectories: subDirectories,
      thumbChildren: thumbChildren,
    );
  }

  /// 这个入口的指纹 (见 [LibraryScanner.fingerprintOf] 的口径)，纯计算。
  static String fingerprint(_EntrySnapshot snapshot) {
    return LibraryScanner._fingerprintFrom(
      snapshot.dirPath,
      snapshot.dirStat,
      snapshot.stamps,
    );
  }
}

/// 入口目录下探一层的一个子目录，连同它直下的实体。
class _SubDirectoryScan {
  const _SubDirectoryScan({required this.dir, required this.children});

  final Directory dir;
  final List<FileSystemEntity> children;
}

/// 一次入口目录收集的产物：视频列表 + 存有外挂字幕的子目录名。
class _CollectedMedia {
  const _CollectedMedia({required this.episodes, required this.subtitleDirs});

  final List<MediaEpisode> episodes;

  /// 相对入口目录的子目录名，例如 `Subs`；空表示字幕与视频同目录 (mpv 默认就能找到)。
  final List<String> subtitleDirs;
}
