import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/app_platform.dart';
import '../utils/json_read.dart';
import 'media_entry.dart';

/// 海报墙排序方式。
///
/// 标签是首页排序下拉里显示的名字：标题按拼音比较，首播方向写进「最近 / 最早」，
/// 不再用「(新 → 旧)」这种括号箭头。
enum SortMode {
  titleAsc('标题拼音'),
  yearDesc('最近首播'),
  yearAsc('最早首播'),
  recent('最近修改');

  const SortMode(this.label);

  final String label;
}

/// 一个媒体库：用户指定的本地文件夹，扫描时遍历其子文件夹找海报入口。
@immutable
class LibraryConfig {
  const LibraryConfig({
    required this.path,
    this.customName,
    this.enabled = true,
  });

  final String path;

  /// 用户自定义名称，为空时用目录名。
  final String? customName;

  /// 关闭后不参与扫描，但仍保留在配置里。
  final bool enabled;

  /// 展示名：自定义名优先，否则取路径末段。
  String get displayName {
    final String? name = customName;
    if (name != null && name.trim().isNotEmpty) {
      return name.trim();
    }
    return baseNameOf(path);
  }

  LibraryConfig copyWith({String? path, String? customName, bool? enabled}) {
    return LibraryConfig(
      path: path ?? this.path,
      customName: customName ?? this.customName,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    if (customName != null) 'customName': customName,
    'enabled': enabled,
  };

  static LibraryConfig fromJson(Map<String, dynamic> json) {
    final Object? rawPath = json['path'];
    final Object? rawName = json['customName'];
    final Object? rawEnabled = json['enabled'];
    return LibraryConfig(
      path: rawPath is String ? rawPath : '',
      customName: rawName is String ? rawName : null,
      enabled: rawEnabled is bool ? rawEnabled : true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LibraryConfig &&
      other.path == path &&
      other.customName == customName &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(path, customName, enabled);

  @override
  String toString() => 'LibraryConfig($path, enabled=$enabled)';
}

/// 取路径末段，兼容 Windows 反斜杠与结尾斜杠。
///
/// 手写分隔符扫描而不是正则：扫描器对每个目录 / 文件都要取一次末段，全量扫
/// 数千个文件就是上万次正则编译 (原来这里有两条)，与 v1.52「I/O 砍半」的方向相反。
String baseNameOf(String path) {
  int end = path.length;
  while (end > 0) {
    final int unit = path.codeUnitAt(end - 1);
    if (unit != 0x2F && unit != 0x5C) {
      break; // '/' 或 '\'
    }
    end--;
  }
  if (end == 0) {
    return path; // 全是分隔符 (`/`、`C:\`) 时保持原样
  }
  int start = end;
  while (start > 0) {
    final int unit = path.codeUnitAt(start - 1);
    if (unit == 0x2F || unit == 0x5C) {
      break;
    }
    start--;
  }
  return path.substring(start, end);
}

/// 扫描时「目录读不了」的类别。
///
/// 光有「0 个入口」说不清问题：目录不存在是路径写错，权限不足要去开「所有文件
/// 访问」，共享冲突是别的进程锁着 —— 三种的处理办法完全不同，所以分类一路带到
/// 界面 (`LibraryController.scanError` 与设置页的媒体库行)。
enum ScanIssueKind {
  permissionDenied('权限不足'),
  notFound('目录不存在'),
  other('其它错误');

  const ScanIssueKind(this.label);

  /// 面向用户的中文说明。
  final String label;

  /// 从 `FileSystemException` 里的 OS 错误码归类。
  ///
  /// **两端的码表不同，不能合并成一张**：POSIX (Android) 的权限不足是 `EPERM` 1 /
  /// `EACCES` 13、不存在是 `ENOENT` 2；Windows 的权限不足是 `ERROR_ACCESS_DENIED` 5、
  /// 不存在是 `ERROR_FILE_NOT_FOUND` 2 / `ERROR_PATH_NOT_FOUND` 3。Windows 上 1 是
  /// `ERROR_INVALID_FUNCTION`、13 是 `ERROR_INVALID_DATA` (磁盘 / 文件系统故障一类)，
  /// 把它们也说成「权限不足」会把用户引去开权限白转一圈。其余 (共享冲突、路径过长、
  /// `ENOTDIR`) 归「其它」。
  static ScanIssueKind fromOsErrorCode(int? code) {
    if (AppPlatform.isAndroid) {
      switch (code) {
        case 1: // EPERM
        case 13: // EACCES
          return ScanIssueKind.permissionDenied;
        case 2: // ENOENT
          return ScanIssueKind.notFound;
        default:
          return ScanIssueKind.other;
      }
    }
    switch (code) {
      case 5: // ERROR_ACCESS_DENIED
        return ScanIssueKind.permissionDenied;
      case 2: // ERROR_FILE_NOT_FOUND
      case 3: // ERROR_PATH_NOT_FOUND
        return ScanIssueKind.notFound;
      default:
        return ScanIssueKind.other;
    }
  }

  static ScanIssueKind fromException(FileSystemException error) {
    return fromOsErrorCode(error.osError?.errorCode);
  }

  /// 缓存里读到未知名字时退回 [other]，不让旧缓存拖崩整次扫描。
  static ScanIssueKind fromName(String? name) {
    for (final ScanIssueKind kind in ScanIssueKind.values) {
      if (kind.name == name) {
        return kind;
      }
    }
    return ScanIssueKind.other;
  }
}

/// 一个读不了的目录：路径 + 类别 (+ 原始错误信息，供「其它」这一类解释)。
@immutable
class ScanIssue {
  const ScanIssue({required this.path, required this.kind, this.message});

  final String path;

  final ScanIssueKind kind;

  /// 原始错误信息；目录能定位到具体原因时才有。
  final String? message;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    'kind': kind.name,
    if (message != null) 'message': message,
  };

  static ScanIssue? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final Object? path = raw['path'];
    if (path is! String || path.isEmpty) {
      return null;
    }
    final Object? message = raw['message'];
    final Object? kind = raw['kind'];
    return ScanIssue(
      path: path,
      kind: ScanIssueKind.fromName(kind is String ? kind : null),
      message: message is String ? message : null,
    );
  }

  @override
  String toString() => 'ScanIssue(${kind.label}, $path)';
}

/// 单个媒体库的扫描结果。
@immutable
class LibraryScanResult {
  const LibraryScanResult({
    required this.library,
    required this.entries,
    this.error,
    this.scannedDirectories = 0,
    this.skippedVideoDirCount = 0,
    this.skippedVideoDirs = const <String>[],
    this.unreadableDirCount = 0,
    this.unreadableDirs = const <ScanIssue>[],
    this.tooDeepDirCount = 0,
    this.tooDeepDirs = const <String>[],
    this.entryFingerprints = const <String, String>{},
    this.reusedEntryCount = 0,
  });

  final LibraryConfig library;

  final List<MediaEntry> entries;

  /// 目录不存在或不可读时的说明，正常时为 null。
  final String? error;

  final int scannedDirectories;

  /// 含视频文件但没有直接 Thumbs 文件夹的目录数 —— 「这个目录为什么没成为
  /// 海报入口」的答案。入口目录、空目录与只有无关文件的目录都不算。
  final int skippedVideoDirCount;

  /// 上述目录的路径样本，封顶 [LibraryScanner.maxSkippedVideoDirSamples] 个；
  /// 超出时只保证 [skippedVideoDirCount] 准确。
  final List<String> skippedVideoDirs;

  /// 扫描途中读不了 (被拒 / 消失 / 其它 I/O 错误) 的目录数。
  ///
  /// 库根读不了不算在这里 —— 那是 [error]，整库都没扫到。这里是「扫是扫完了，
  /// 但有几个目录进不去」，结果可能不完整。
  final int unreadableDirCount;

  /// 上述目录的样本 (含类别)，封顶 [LibraryScanner.maxUnreadableDirSamples] 个。
  final List<ScanIssue> unreadableDirs;

  /// 嵌套超过深度上限、这一轮没有下探的目录数。
  ///
  /// 它们不是错误：扫描最多下探 [LibraryScanner.maxDepth] 层，用户如果把海报入口
  /// 埋在更深的目录里，这一轮就是收不到。以前这种子树**静默丢弃** —— 墙上少了作品，
  /// 界面上找不到任何线索。现在计入诊断，设置页与扫描失败行一起说出来。
  final int tooDeepDirCount;

  /// 上述目录的样本，封顶 [LibraryScanner.maxTooDeepDirSamples] 个。
  final List<String> tooDeepDirs;

  /// 每个入口的指纹 (入口目录路径 → 指纹)，随结果落缓存：下次扫描指纹没变的
  /// 入口直接复用旧解析结果，见 `LibraryScanner.fingerprintOf`。
  final Map<String, String> entryFingerprints;

  /// 这次扫描里指纹命中、直接复用旧解析结果的入口数 (诊断用)。
  final int reusedEntryCount;

  bool get ok => error == null;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'library': library.toJson(),
    'entries': <Map<String, dynamic>>[
      for (final MediaEntry entry in entries) entry.toJson(),
    ],
    'error': error,
    'scannedDirectories': scannedDirectories,
    'skippedVideoDirCount': skippedVideoDirCount,
    'skippedVideoDirs': List<String>.from(skippedVideoDirs),
    'unreadableDirCount': unreadableDirCount,
    'unreadableDirs': <Map<String, dynamic>>[
      for (final ScanIssue issue in unreadableDirs) issue.toJson(),
    ],
    'tooDeepDirCount': tooDeepDirCount,
    'tooDeepDirs': List<String>.from(tooDeepDirs),
    'entryFingerprints': Map<String, String>.from(entryFingerprints),
    'reusedEntryCount': reusedEntryCount,
  };

  static LibraryScanResult? fromJson(Map<String, dynamic> json) {
    final Object? rawLibrary = json['library'];
    if (rawLibrary is! Map) {
      return null;
    }
    final List<MediaEntry> entries = <MediaEntry>[];
    for (final Object? item in readList(json, 'entries')) {
      if (item is! Map) {
        continue;
      }
      final MediaEntry? entry = MediaEntry.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (entry != null) {
        entries.add(entry);
      }
    }
    final Map<String, String> fingerprints = <String, String>{};
    final Object? rawFingerprints = json['entryFingerprints'];
    if (rawFingerprints is Map) {
      for (final MapEntry<Object?, Object?> item in rawFingerprints.entries) {
        final Object? key = item.key;
        final Object? value = item.value;
        if (key is String && value is String) {
          fingerprints[key] = value;
        }
      }
    }
    return LibraryScanResult(
      library: LibraryConfig.fromJson(Map<String, dynamic>.from(rawLibrary)),
      entries: entries,
      error: readStringOrNull(json, 'error'),
      scannedDirectories: readInt(json, 'scannedDirectories', 0),
      skippedVideoDirCount: readInt(json, 'skippedVideoDirCount', 0),
      skippedVideoDirs: <String>[
        for (final Object? item in readList(json, 'skippedVideoDirs'))
          if (item is String) item,
      ],
      unreadableDirCount: readInt(json, 'unreadableDirCount', 0),
      unreadableDirs: <ScanIssue>[
        for (final Object? item in readList(json, 'unreadableDirs'))
          if (ScanIssue.fromJson(item) case final ScanIssue issue) issue,
      ],
      tooDeepDirCount: readInt(json, 'tooDeepDirCount', 0),
      tooDeepDirs: <String>[
        for (final Object? item in readList(json, 'tooDeepDirs'))
          if (item is String) item,
      ],
      entryFingerprints: fingerprints,
      reusedEntryCount: readInt(json, 'reusedEntryCount', 0),
    );
  }

  @override
  String toString() =>
      'LibraryScanResult(${library.displayName}, ${entries.length} entries, '
      'skipped=$skippedVideoDirCount, unreadable=$unreadableDirCount, '
      'error=$error)';
}

/// 一次全量扫描的汇总结果。
@immutable
class ScanReport {
  const ScanReport({
    required this.libraries,
    required this.elapsed,
    this.parseContext = '',
  });

  final List<LibraryScanResult> libraries;

  final Duration elapsed;

  /// 解析上下文指纹 (标签名单 + 命名判据的规范序列化)。
  ///
  /// 目录名 / 文件名解析成什么全由这两份数据决定：下次扫描上下文一致、且某个
  /// 入口的指纹没变时，该入口直接复用旧结果 (见 `LibraryScanner.scan` 的
  /// [previous])。旧缓存没有这个字段时为空串，等于「不可复用」。
  final String parseContext;

  /// 这次扫描里指纹命中、直接复用旧解析结果的入口总数 (诊断用)。
  int get reusedEntryCount => libraries.fold(
    0,
    (int sum, LibraryScanResult r) => sum + r.reusedEntryCount,
  );

  /// 这次扫描里没有复用、重新解析过的入口数 —— 对用户就是「新增入口」。
  ///
  /// 全部入口都复用等于 0；首次扫描或解析上下文变了时等于 [totalEntries]。
  /// 这里同时包含真正新出现的入口与内容变过 (指纹失效) 的入口，两者都得重解析，
  /// 首页也只说「新增」这一层意思。
  int get newEntryCount => totalEntries - reusedEntryCount;

  /// 判断媒体库路径能不能用：空串与「目录不存在」各给一句话，可用时返回 null。
  ///
  /// 只做一次同步 `stat`。异步版本 (`await dir.exists()`) 会让「添加媒体库」这条
  /// 链路在 widget 测试的 FakeAsync 区里永远等不到结果 (见 `test/test_helpers.dart`
  /// 顶部的硬约束)，而本地路径的一次 stat 不值得为它付这个代价 —— 端到端用例
  /// 因此能覆盖「点快捷入口 → 真的加进媒体库」。
  static String? validateLibraryPath(String path) {
    if (path.trim().isEmpty) {
      return '路径不能为空';
    }
    if (!Directory(path).existsSync()) {
      return '目录不存在';
    }
    return null;
  }

  List<MediaEntry> get allEntries => <MediaEntry>[
    for (final LibraryScanResult result in libraries) ...result.entries,
  ];

  int get totalEntries => libraries.fold(
    0,
    (int sum, LibraryScanResult r) => sum + r.entries.length,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'libraries': <Map<String, dynamic>>[
      for (final LibraryScanResult result in libraries) result.toJson(),
    ],
    'elapsedMs': elapsed.inMilliseconds,
    'parseContext': parseContext,
  };

  static ScanReport? fromJson(Map<String, dynamic> json) {
    final List<LibraryScanResult> results = <LibraryScanResult>[];
    for (final Object? item in readList(json, 'libraries')) {
      if (item is! Map) {
        continue;
      }
      final LibraryScanResult? result = LibraryScanResult.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (result != null) {
        results.add(result);
      }
    }
    return ScanReport(
      libraries: List<LibraryScanResult>.unmodifiable(results),
      elapsed: Duration(milliseconds: readInt(json, 'elapsedMs', 0)),
      parseContext: readString(json, 'parseContext', ''),
    );
  }

  @override
  String toString() =>
      'ScanReport(${libraries.length} libraries, $totalEntries entries)';
}
