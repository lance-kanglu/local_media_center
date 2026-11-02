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
    this.entryFingerprints = const <String, String>{},
    this.reusedEntryCount = 0,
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

  /// 每个入口的指纹 (目录路径 → 指纹)，见 [LibraryScanResult.entryFingerprints]。
  final Map<String, String> entryFingerprints;

  /// 这次扫描里指纹命中、直接复用旧解析结果的入口数。
  final int reusedEntryCount;
}

/// 一次扫描的编排输入 (见 `LibraryScanner._plan`)：跳过停用的库之后的清单、
/// 两份纯数据判据、解析上下文指纹与旧条目表。
typedef _ScanPlan = ({
  List<LibraryConfig> active,
  Map<String, dynamic> knowledgeJson,
  Map<String, dynamic> rulesJson,
  String parseContext,
  Map<String, dynamic>? previousJson,
});

/// 一个媒体库的扫描输入 (见 `LibraryScanner._workOf`)：全是纯数据，闭包里
/// 只捕获它就能送进 isolate —— 领域对象一律不进闭包。
typedef _ScanWork = ({
  Map<String, dynamic> libraryJson,
  Map<String, dynamic> knowledgeJson,
  Map<String, dynamic> rulesJson,
  Object? previousJson,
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

  /// 入口目录内部再下探的层数。
  static const int episodeSubLevels = 1;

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

  /// 认可的封面扩展名 (小写，不含点)。
  static const Set<String> imageExtensions = <String>{
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'gif',
    'avif',
    'jfif',
  };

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
  /// `/sdcard/Android` 及其子路径；`/storage/emulated/0/Movies/Android` 不算。
  static final RegExp _androidSystemDirectory = RegExp(
    r'^/(?:sdcard|storage/[^/]+(?:/[^/]+)?)/android(?:/|$)',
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
        _toResult(library, await Isolate.run(() => _scanOneLibrary(work))),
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
      results.add(_toResult(library, _scanOneLibrary(_workOf(plan, library))));
      onProgress?.call(i, results.last);
    }
    return _toReport(results, stopwatch, plan.parseContext);
  }

  /// [scan] 与 [scanSync] 共用的准备步骤：跳过停用的库、算解析上下文指纹、
  /// 把上次结果整编成纯数据的旧条目表。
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
      previousJson: _previousJson(previous, parseContext),
    );
  }

  /// 一个媒体库的活儿：库清单 JSON + 两份判据 + 这个库的旧条目表，全是纯数据。
  static _ScanWork _workOf(_ScanPlan plan, LibraryConfig library) {
    final Map<String, dynamic>? previousJson = plan.previousJson;
    return (
      libraryJson: library.toJson(),
      knowledgeJson: plan.knowledgeJson,
      rulesJson: plan.rulesJson,
      previousJson: previousJson == null
          ? null
          : previousJson[library.path.toLowerCase()],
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

  /// 把上次结果整编成「媒体库 → (入口路径 → 指纹 + 旧条目)」的纯数据表，
  /// 喂给 isolate。上下文不一致、或旧条目没有指纹 (更早版本的缓存) 时返回 null。
  static Map<String, dynamic>? _previousJson(
    ScanReport? previous,
    String parseContext,
  ) {
    if (previous == null || previous.parseContext != parseContext) {
      return null;
    }
    final Map<String, dynamic> byLibrary = <String, dynamic>{};
    for (final LibraryScanResult result in previous.libraries) {
      final Map<String, dynamic> entries = <String, dynamic>{};
      for (final MediaEntry entry in result.entries) {
        final String? fingerprint = result.entryFingerprints[entry.dirPath];
        if (fingerprint == null) {
          continue;
        }
        entries[entry.dirPath.toLowerCase()] = <String, dynamic>{
          'fingerprint': fingerprint,
          'entry': entry.toJson(),
        };
      }
      byLibrary[result.library.path.toLowerCase()] = entries;
    }
    return byLibrary;
  }

  static List<LibraryConfig> _activeLibraries(List<LibraryConfig> libraries) {
    return <LibraryConfig>[
      for (final LibraryConfig library in libraries)
        if (library.enabled) library,
    ];
  }

  static LibraryScanResult _toResult(
    LibraryConfig library,
    _LibraryScanPayload raw,
  ) {
    return LibraryScanResult(
      library: library,
      entries: List<MediaEntry>.unmodifiable(raw.entries),
      error: raw.error,
      scannedDirectories: raw.scannedDirectories,
      skippedVideoDirCount: raw.skippedVideoDirCount,
      skippedVideoDirs: List<String>.unmodifiable(raw.skippedVideoDirs),
      unreadableDirCount: raw.unreadableDirCount,
      unreadableDirs: List<ScanIssue>.unmodifiable(raw.unreadableDirs),
      entryFingerprints: Map<String, String>.unmodifiable(
        raw.entryFingerprints,
      ),
      reusedEntryCount: raw.reusedEntryCount,
    );
  }

  /// 扫描单个媒体库，运行在隔离线程里，只能返回可跨线程传输的纯数据对象。
  ///
  /// [work] 是这一个库的全部输入 (见 [_workOf])，全是纯数据，闭包里只捕获它
  /// 就能送进 isolate；[work.previousJson] 是这个媒体库上次的
  /// 「入口路径 → 指纹 + 旧条目」表，只在解析上下文没变时非空，见 [_previousJson]。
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
    final Object? previousJson = work.previousJson;
    final _ScanContext context = _ScanContext(
      folderParser: FolderNameParser(
        groups: knowledge.normalizedGroups,
        studios: knowledge.normalizedStudios,
        rules: rules,
      ),
      episodeParser: EpisodeNameParser(rules: rules),
      previous: previousJson is Map
          ? Map<String, dynamic>.from(previousJson)
          : const <String, dynamic>{},
    );
    final List<MediaEntry> entries = <MediaEntry>[];
    try {
      context.walk(root, 0, entries);
    } on FileSystemException catch (error) {
      return _LibraryScanPayload(
        entries: entries,
        scannedDirectories: context.scannedDirectories,
        error: '扫描中断：${error.message}',
      );
    }

    final ScanIssue? rootIssue = context.rootIssue;
    if (rootIssue != null) {
      // 库根自己都列不出来：整库等于 0 个入口，必须说清是哪一类 (权限不足 /
      // 目录不存在 / 其它)，否则用户只看到一面空墙。
      return _LibraryScanPayload(
        entries: entries,
        scannedDirectories: context.scannedDirectories,
        error: _describeRootIssue(rootIssue),
      );
    }

    // 目录名按系统排序规则排，保证扫描结果顺序稳定。
    entries.sort(
      (MediaEntry a, MediaEntry b) =>
          TextCollator.compare(a.folderName, b.folderName),
    );
    return _LibraryScanPayload(
      entries: entries,
      scannedDirectories: context.scannedDirectories,
      skippedVideoDirCount: context.skippedVideoDirCount,
      skippedVideoDirs: context.skippedVideoDirs,
      unreadableDirCount: context.unreadableDirCount,
      unreadableDirs: context.unreadableDirs,
      entryFingerprints: context.entryFingerprints,
      reusedEntryCount: context.reusedEntryCount,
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
  static String fingerprintOf(Directory entryDir) {
    final List<String> parts = <String>[];
    // 入参可能带尾部分隔符 (`dir\`)：`listSync` 回来的子路径与它之间只有一个
    // 分隔符，先裁掉尾部分隔符再 +1 才是相对名的起点，否则每个相对名都多截
    // 一个字符 (指纹照样稳定，只是与不带尾部分隔符的入参对不上)。
    final String root = entryDir.path.replaceAll(RegExp(r'[\\/]+$'), '');
    final int rootLength = root.length + 1;
    String dirStat = '?';
    try {
      final FileStat info = entryDir.statSync();
      dirStat = '${info.modified.microsecondsSinceEpoch}';
    } on FileSystemException {
      // 同下：指纹宁可失准也不要让整个库扫不出来。
    }
    parts.add('|dir|$dirStat');

    final List<FileSystemEntity> children;
    try {
      children = listResolved(entryDir);
    } on FileSystemException {
      parts.sort();
      return _fnv1a64(parts.join('\n'));
    }

    Directory? thumbsDir;
    final List<Directory> subDirectories = <Directory>[];
    for (final FileSystemEntity child in children) {
      if (child is Directory) {
        final String name = baseNameOf(child.path);
        if (name.toLowerCase() == 'thumbs') {
          thumbsDir = child;
        } else if (!_ScanContext._shouldSkipDirectory(child.path)) {
          subDirectories.add(child);
        }
      } else if (child is File) {
        _addFingerprintFile(child, rootLength, parts);
      }
    }
    // 下探一层：与 [_collectMedia] 同一深度，更深的文件解析时不读。
    for (final Directory sub in subDirectories) {
      try {
        for (final FileSystemEntity child in listResolved(sub)) {
          if (child is File) {
            _addFingerprintFile(child, rootLength, parts);
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    // Thumbs 直下的封面：与 [_findCovers] 同一范围 (它只列一层)。
    if (thumbsDir != null) {
      try {
        for (final FileSystemEntity child in listResolved(thumbsDir)) {
          if (child is File) {
            _addFingerprintFile(child, rootLength, parts);
          }
        }
      } on FileSystemException {
        // 同上。
      }
    }
    parts.sort();
    return _fnv1a64(parts.join('\n'));
  }

  static void _addFingerprintFile(
    File file,
    int rootLength,
    List<String> parts,
  ) {
    String stat = '?';
    try {
      final FileStat info = file.statSync();
      stat = '${info.size}|${info.modified.microsecondsSinceEpoch}';
    } on FileSystemException {
      // stat 不到就记成问号，见 [fingerprintOf] 的说明。
    }
    parts.add('${file.path.substring(rootLength)}|$stat');
  }

  /// FNV-1a 64 位，定长 16 位十六进制。选它是因为几行就能写对、无依赖、跨进程
  /// 稳定 (Dart 的 `String.hashCode` 不保证跨进程 / 跨版本一致，不能当持久化指纹)。
  ///
  /// 乘法在 VM 上按 64 位回绕，但 [int.toRadixString] 对负数会打出负号，所以
  /// 高低 32 位分开格式化 —— 指纹是字符串比较，带负号会让同一份内容在高位变化
  /// 时格式都不稳定。
  static String _fnv1a64(String input) {
    int hash = 0xcbf29ce484222325;
    for (final int unit in input.codeUnits) {
      hash ^= unit;
      hash = hash * 0x100000001b3;
    }
    final int hi = (hash >> 32) & 0xFFFFFFFF;
    final int lo = hash & 0xFFFFFFFF;
    return '${hi.toRadixString(16).padLeft(8, '0')}'
        '${lo.toRadixString(16).padLeft(8, '0')}';
  }
}

/// 扫描过程中的可变计数，避免在递归里到处传引用。
class _ScanContext {
  _ScanContext({
    required this.folderParser,
    required this.episodeParser,
    this.previous = const <String, dynamic>{},
  });

  final FolderNameParser folderParser;

  final EpisodeNameParser episodeParser;

  /// 上次扫描的「入口路径 (小写) → {fingerprint, entry}」表，纯数据。
  /// 空表表示没有可用的上次结果，全部入口按完整解析走。
  final Map<String, dynamic> previous;

  int scannedDirectories = 0;

  /// 含视频但没有直接 Thumbs 的目录：没被收录的原因要能说出口，见
  /// [LibraryScanResult.skippedVideoDirs]。计数给全，路径只留样本。
  int skippedVideoDirCount = 0;
  final List<String> skippedVideoDirs = <String>[];

  /// 本次扫到的每个入口的指纹 (目录路径 → 指纹)，随结果落缓存供下次增量。
  final Map<String, String> entryFingerprints = <String, String>{};

  /// 指纹命中、直接复用旧解析结果的入口数。
  int reusedEntryCount = 0;

  /// 扫描途中读不了的目录：数量给全，样本封顶。
  int unreadableDirCount = 0;
  final List<ScanIssue> unreadableDirs = <ScanIssue>[];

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
    final String real = _realPathOf(dir);
    if (!_walkingRealPaths.add(real)) {
      return null;
    }
    return real;
  }

  /// 目录的真实路径。解析不出来 (目录刚被删、权限不足) 时退化成字面路径：
  /// 断环在这种目录上失效，但 [LibraryScanner.maxDepth] 仍能兜底。
  static String _realPathOf(Directory dir) {
    try {
      return dir.resolveSymbolicLinksSync();
    } on FileSystemException {
      return dir.path;
    }
  }

  /// 递归遍历目录，命中海报入口即收集并停止深入。
  void walk(Directory dir, int depth, List<MediaEntry> out) {
    if (depth > LibraryScanner.maxDepth) {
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
        // 指纹先算：它只读文件元数据，比重解析 (图片头 + 逐个文件名解析) 便宜得多。
        final String fingerprint = LibraryScanner.fingerprintOf(dir);
        entryFingerprints[dir.path] = fingerprint;

        // 指纹命中就整条复用：解析上下文没变 (调用方保证) 且语义范围内的文件
        // 没动过，旧 MediaEntry 与现算的结果逐字段一致。
        final Map<String, dynamic>? reuse =
            previous[dir.path.toLowerCase()] as Map<String, dynamic>?;
        if (reuse != null && reuse['fingerprint'] == fingerprint) {
          final MediaEntry? entry = MediaEntry.fromJson(
            Map<String, dynamic>.from(reuse['entry'] as Map),
          );
          if (entry != null) {
            out.add(entry);
            reusedEntryCount++;
            return;
          }
        }

        final MediaMeta meta = folderParser.parse(baseNameOf(dir.path));
        // 作品名要交给集数解析：去掉方括号后，文件名里与它同名的那一段是作品名本身，
        // 剩下的一段才是单集名称 (见 `EpisodeNameParser.parse`)。
        final _CollectedMedia media = _collectMedia(
          dir,
          seriesTitle: meta.title,
        );
        final List<MediaCover> covers = _findCovers(thumbsDir);
        if (covers.isNotEmpty || media.episodes.isNotEmpty) {
          out.add(
            MediaEntry(
              dirPath: dir.path,
              meta: meta,
              covers: covers,
              episodes: media.episodes,
              modifiedAt: _modifiedAt(dir),
              subtitleDirs: media.subtitleDirs,
            ),
          );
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

  /// 收集入口目录下的视频与存放外挂字幕的子目录名。
  ///
  /// [seriesTitle] 是入口目录名解析出的作品名，随视频文件一起交给集数解析。
  _CollectedMedia _collectMedia(
    Directory entry, {
    required String seriesTitle,
  }) {
    final List<MediaEpisode> collected = <MediaEpisode>[];
    final Set<String> subtitleDirs = <String>{};

    // 链接可能把同一个真实目录指两遍 (`SP` 指回入口目录本身)：按真实路径去重，
    // 否则同一集会被列两遍 —— 下探只有一层，去重用一个集合就够 (不必像 walk
    // 那样维护下探栈)。
    final Set<String> visited = <String>{};

    void visit(Directory dir, int level) {
      if (!visited.add(_realPathOf(dir))) {
        return;
      }
      final List<FileSystemEntity> children;
      try {
        children = _childrenOf(dir);
      } on FileSystemException catch (error) {
        _noteUnreadable(dir.path, error);
        return;
      }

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
              sizeBytes: _sizeOf(child),
            ),
          );
          continue;
        }
        if (level > 0 && _isSubtitle(child.path)) {
          subtitleDirs.add(baseNameOf(dir.path));
        }
      }

      if (level >= LibraryScanner.episodeSubLevels) {
        return;
      }
      for (final FileSystemEntity child in children) {
        if (child is! Directory) {
          continue;
        }
        final String name = baseNameOf(child.path);
        if (name.toLowerCase() == 'thumbs' ||
            _shouldSkipDirectory(child.path)) {
          continue;
        }
        visit(child, level + 1);
      }
    }

    visit(entry, 0);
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
  List<MediaCover> _findCovers(Directory thumbs) {
    final List<FileSystemEntity> children;
    try {
      children = _childrenOf(thumbs);
    } on FileSystemException catch (error) {
      _noteUnreadable(thumbs.path, error);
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

    // 编号组的判据：同一主干下 ≥2 张 (去重后即 ≥2 个不同序号)。孤立的编号文件
    // 不配叫组 —— 一张 `screenshot_2024.jpg` 就把正牌 `Cover.jpg` 挤出去的事
    // (判据太松) 到此为止。多个主干都够格时取张数最多的那个，再按主干名排，
    // 保证同一份 Thumbs 每次扫出同一组。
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

    if (group == null) {
      // 常见封面名按「主干去掉序号」比对：孤立的 `Cover 01.jpg` 也算 `Cover`
      // (判据收紧后它进不了编号组，但仍然该被认下)。同名命中多张时编号的排前，
      // 保持「带编号的优先」的老语义。
      final List<File> pool =
          <File>[
            for (final File image in numbered.values) image,
            ...unnumbered,
          ]..sort((File a, File b) {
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

  /// 同号多张图取舍用的扩展名优先级，越小越优先 (jpg 最像正经封面)。
  static int _coverExtRank(File image) {
    const List<String> order = <String>[
      'jpg',
      'jpeg',
      'png',
      'webp',
      'bmp',
      'gif',
      'avif',
      'jfif',
    ];
    final int dot = image.path.lastIndexOf('.');
    final String ext = dot <= 0
        ? ''
        : image.path.substring(dot + 1).toLowerCase();
    final int index = order.indexOf(ext);
    return index < 0 ? order.length : index;
  }

  /// 文件名主干与它末尾的序号 (`Cover 01` → ('Cover', 1)、`screenshot_2024`
  /// → ('screenshot', 2024)、`01` → ('', 1))，没有数字时序号为 null。
  ///
  /// 主干与序号之间的分隔符归到分隔符里：`Cover 01` 与 `Cover01` 同组。
  static (String, int?) _splitTrailingNumber(String stem) {
    final Match? match = RegExp(r'^(.*?)(\d+)\s*$').firstMatch(stem);
    if (match == null) {
      return (stem, null);
    }
    final int? number = int.tryParse(match.group(2)!);
    if (number == null) {
      return (stem, null);
    }
    final String base = match.group(1)!.replaceAll(RegExp(r'[\s._\-]+$'), '');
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

  static int _sizeOf(File file) {
    try {
      return file.statSync().size;
    } on FileSystemException {
      return 0;
    }
  }

  static DateTime? _modifiedAt(Directory dir) {
    try {
      return dir.statSync().modified;
    } on FileSystemException {
      return null;
    }
  }
}

/// 一次入口目录收集的产物：视频列表 + 存有外挂字幕的子目录名。
class _CollectedMedia {
  const _CollectedMedia({required this.episodes, required this.subtitleDirs});

  final List<MediaEpisode> episodes;

  /// 相对入口目录的子目录名，例如 `Subs`；空表示字幕与视频同目录 (mpv 默认就能找到)。
  final List<String> subtitleDirs;
}
