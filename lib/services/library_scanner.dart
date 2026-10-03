import 'dart:io';
import 'dart:isolate';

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
  });

  final List<MediaEntry> entries;
  final int scannedDirectories;
  final String? error;

  /// 含视频但没有直接 Thumbs 的目录：总数与样本 (封顶
  /// [LibraryScanner.maxSkippedVideoDirSamples] 个)，见 [LibraryScanResult]。
  final int skippedVideoDirCount;
  final List<String> skippedVideoDirs;
}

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
  static const Set<String> skippedDirectoryNames = <String>{
    'thumbs',
    r'$recycle.bin',
    'system volume information',
    '@eadir',
    '#recycle',
    'node_modules',
    'lost+found',
  };

  /// 按媒体库逐个扫描，每扫完一个就通过 [onProgress] 回报，便于界面显示进度。
  /// 停用 ([LibraryConfig.enabled] 为 false) 的媒体库直接跳过。
  ///
  /// [knowledge] 是设置里可编辑的标签名单，[rules] 是目录名 / 文件名的判据表
  /// (见 [NamingRules])，都随扫描一起送进 isolate。
  /// 每个媒体库都跑在独立 isolate 里，因此调用方不会被文件遍历阻塞。
  static Future<ScanReport> scan(
    List<LibraryConfig> libraries, {
    void Function(int index, LibraryScanResult result)? onProgress,
    TagKnowledge? knowledge,
    NamingRules? rules,
  }) async {
    final Stopwatch stopwatch = Stopwatch()..start();
    final List<LibraryConfig> active = _activeLibraries(libraries);
    final List<LibraryScanResult> results = <LibraryScanResult>[];
    final Map<String, dynamic> knowledgeJson =
        (knowledge ?? const TagKnowledge()).toJson();
    final Map<String, dynamic> rulesJson = (rules ?? NamingRules.defaults)
        .toJson();

    for (int i = 0; i < active.length; i++) {
      final LibraryConfig library = active[i];
      final Map<String, dynamic> payload = library.toJson();
      final _LibraryScanPayload raw = await Isolate.run(
        () => _scanOneLibrary(payload, knowledgeJson, rulesJson),
      );
      results.add(_toResult(library, raw));
      onProgress?.call(i, results.last);
    }

    stopwatch.stop();
    return ScanReport(
      libraries: List<LibraryScanResult>.unmodifiable(results),
      elapsed: stopwatch.elapsed,
    );
  }

  /// [scan] 的同步版本，不做 isolate 隔离。
  ///
  /// 给需要确定性时序的调用方使用：widget 测试里 `tester.runAsync` 套 `Isolate.run`
  /// 会让测试 isolate 偶发静默退出，因此测试改走这条通道。耗时很短，
  /// 真实应用一律用 [scan]。
  static ScanReport scanSync(
    List<LibraryConfig> libraries, {
    void Function(int index, LibraryScanResult result)? onProgress,
    TagKnowledge? knowledge,
    NamingRules? rules,
  }) {
    final Stopwatch stopwatch = Stopwatch()..start();
    final List<LibraryConfig> active = _activeLibraries(libraries);
    final List<LibraryScanResult> results = <LibraryScanResult>[];
    final TagKnowledge effective = knowledge ?? const TagKnowledge();
    final NamingRules effectiveRules = rules ?? NamingRules.defaults;

    for (int i = 0; i < active.length; i++) {
      final LibraryConfig library = active[i];
      results.add(
        _toResult(
          library,
          _scanOneLibrary(
            library.toJson(),
            effective.toJson(),
            effectiveRules.toJson(),
          ),
        ),
      );
      onProgress?.call(i, results.last);
    }

    stopwatch.stop();
    return ScanReport(
      libraries: List<LibraryScanResult>.unmodifiable(results),
      elapsed: stopwatch.elapsed,
    );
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
    );
  }

  /// 扫描单个媒体库，运行在隔离线程里，只能返回可跨线程传输的纯数据对象。
  static _LibraryScanPayload _scanOneLibrary(
    Map<String, dynamic> libraryJson,
    Map<String, dynamic> knowledgeJson,
    Map<String, dynamic> rulesJson,
  ) {
    final LibraryConfig library = LibraryConfig.fromJson(libraryJson);
    final Directory root = Directory(library.path);

    if (!root.existsSync()) {
      return const _LibraryScanPayload(
        entries: <MediaEntry>[],
        scannedDirectories: 0,
        error: '目录不存在或不可访问',
      );
    }

    final TagKnowledge knowledge = TagKnowledge.fromJson(knowledgeJson);
    final NamingRules rules = NamingRules.fromJson(rulesJson);
    final _ScanContext context = _ScanContext(
      folderParser: FolderNameParser(
        groups: knowledge.normalizedGroups,
        studios: knowledge.normalizedStudios,
        rules: rules,
      ),
      episodeParser: EpisodeNameParser(rules: rules),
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
    );
  }
}

/// 扫描过程中的可变计数，避免在递归里到处传引用。
class _ScanContext {
  _ScanContext({required this.folderParser, required this.episodeParser});

  final FolderNameParser folderParser;

  final EpisodeNameParser episodeParser;

  int scannedDirectories = 0;

  /// 含视频但没有直接 Thumbs 的目录：没被收录的原因要能说出口，见
  /// [LibraryScanResult.skippedVideoDirs]。计数给全，路径只留样本。
  int skippedVideoDirCount = 0;
  final List<String> skippedVideoDirs = <String>[];

  /// 递归遍历目录，命中海报入口即收集并停止深入。
  void walk(Directory dir, int depth, List<MediaEntry> out) {
    if (depth > LibraryScanner.maxDepth) {
      return;
    }
    scannedDirectories++;

    final List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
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
        } else if (!_shouldSkipDirectory(name)) {
          subDirectories.add(child);
        }
      } else if (child is File &&
          !hasVideo &&
          EpisodeNameParser.isVideoFile(baseNameOf(child.path))) {
        hasVideo = true;
      }
    }

    if (thumbsDir != null) {
      final List<MediaCover> covers = _findCovers(thumbsDir);
      final MediaMeta meta = folderParser.parse(baseNameOf(dir.path));
      // 作品名要交给集数解析：去掉方括号后，文件名里与它同名的那一段是作品名本身，
      // 剩下的一段才是单集名称 (见 `EpisodeNameParser.parse`)。
      final _CollectedMedia media = _collectMedia(dir, seriesTitle: meta.title);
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
      if (skippedVideoDirs.length < LibraryScanner.maxSkippedVideoDirSamples) {
        skippedVideoDirs.add(dir.path);
      }
    }

    for (final Directory sub in subDirectories) {
      walk(sub, depth + 1, out);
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

    void visit(Directory dir, int level) {
      final List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } on FileSystemException {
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
        if (name.toLowerCase() == 'thumbs' || _shouldSkipDirectory(name)) {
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
  /// 所以规则是：**带编号的整组优先**，一个编号都没有时才按常见封面名挑一张
  /// (`Cover` → `folder` → `poster`…)，挑不出来再按文件名排。挑单张那条与「一张封面」
  /// 时代的规则完全一致；编号组内不带编号的图不参与 (`Cover 01.jpg` 旁边的
  /// `fanart.jpg` 不会被当成第 2 张)。
  List<MediaCover> _findCovers(Directory thumbs) {
    final List<FileSystemEntity> children;
    try {
      children = thumbs.listSync(followLinks: false);
    } on FileSystemException {
      return const <MediaCover>[];
    }

    final List<File> images = <File>[
      for (final FileSystemEntity child in children)
        if (child is File && _isImage(child.path)) child,
    ];
    if (images.isEmpty) {
      return const <MediaCover>[];
    }

    final Map<File, int> numbers = <File, int>{};
    for (final File image in images) {
      final int? number = _trailingNumber(_stemOf(image.path));
      if (number != null) {
        numbers[image] = number;
      }
    }

    if (numbers.isEmpty) {
      for (final String preferred in LibraryScanner.coverNames) {
        for (final File image in images) {
          if (_stemOf(image.path).toLowerCase() == preferred) {
            return <MediaCover>[_coverOf(image)];
          }
        }
      }
      images.sort(
        (File a, File b) =>
            TextCollator.compare(baseNameOf(a.path), baseNameOf(b.path)),
      );
      return <MediaCover>[for (final File image in images) _coverOf(image)];
    }

    final List<File> group = numbers.keys.toList(growable: false);
    group.sort((File a, File b) {
      final int na = numbers[a]!;
      final int nb = numbers[b]!;
      if (na != nb) {
        return na.compareTo(nb);
      }
      return TextCollator.compare(baseNameOf(a.path), baseNameOf(b.path));
    });
    return <MediaCover>[for (final File image in group) _coverOf(image)];
  }

  static MediaCover _coverOf(File image) {
    // 封面是横向还是竖向决定海报从哪一侧裁切，所以扫描时就把尺寸读出来 (只读文件头)；
    // 等图片解码出来再改对齐方式会看见封面跳一下。
    return MediaCover(
      path: image.path,
      aspectRatio: ImageHeader.readSync(image.path)?.aspectRatio,
    );
  }

  /// 文件名主干末尾的序号 (`Cover 01` → 1、`01` → 1)，没有数字时为 null。
  static int? _trailingNumber(String stem) {
    final Match? match = RegExp(r'(\d+)\s*$').firstMatch(stem);
    return match == null ? null : int.tryParse(match.group(1)!);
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

  static bool _shouldSkipDirectory(String name) {
    if (name.isEmpty || name.startsWith('.')) {
      return true;
    }
    return LibraryScanner.skippedDirectoryNames.contains(name.toLowerCase());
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
