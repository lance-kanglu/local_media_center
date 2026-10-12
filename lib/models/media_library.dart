import 'dart:io';

import 'package:flutter/foundation.dart';

import 'media_entry.dart';

/// 海报墙排序方式。
enum SortMode {
  titleAsc('标题'),
  yearDesc('首播 (新 → 旧)'),
  yearAsc('首播 (旧 → 新)'),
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
String baseNameOf(String path) {
  final String trimmed = path.replaceAll(RegExp(r'[\\/]+$'), '');
  if (trimmed.isEmpty) {
    return path;
  }
  final int index = trimmed.lastIndexOf(RegExp(r'[\\/]'));
  return index < 0 ? trimmed : trimmed.substring(index + 1);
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
    'entryFingerprints': Map<String, String>.from(entryFingerprints),
  };

  static LibraryScanResult? fromJson(Map<String, dynamic> json) {
    final Object? rawLibrary = json['library'];
    if (rawLibrary is! Map) {
      return null;
    }
    final List<MediaEntry> entries = <MediaEntry>[];
    for (final Object? item
        in (json['entries'] as List?) ?? const <Object?>[]) {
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
        if (item.key is String && item.value is String) {
          fingerprints[item.key! as String] = item.value! as String;
        }
      }
    }
    return LibraryScanResult(
      library: LibraryConfig.fromJson(Map<String, dynamic>.from(rawLibrary)),
      entries: entries,
      error: json['error'] as String?,
      scannedDirectories: (json['scannedDirectories'] as num?)?.toInt() ?? 0,
      skippedVideoDirCount:
          (json['skippedVideoDirCount'] as num?)?.toInt() ?? 0,
      skippedVideoDirs: <String>[
        for (final Object? item
            in (json['skippedVideoDirs'] as List?) ?? const <Object?>[])
          if (item is String) item,
      ],
      entryFingerprints: fingerprints,
    );
  }

  @override
  String toString() =>
      'LibraryScanResult(${library.displayName}, ${entries.length} entries, '
      'skipped=$skippedVideoDirCount, error=$error)';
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

  /// 除封面外，判断媒体库路径是否可用。目录检查走异步 I/O，不阻塞 UI 线程。
  static Future<String?> validateLibraryPath(String path) async {
    if (path.trim().isEmpty) {
      return '路径不能为空';
    }
    final Directory dir = Directory(path);
    if (!await dir.exists()) {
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
    for (final Object? item
        in (json['libraries'] as List?) ?? const <Object?>[]) {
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
      elapsed: Duration(
        milliseconds: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      ),
      parseContext: (json['parseContext'] as String?) ?? '',
    );
  }

  @override
  String toString() =>
      'ScanReport(${libraries.length} libraries, $totalEntries entries)';
}
