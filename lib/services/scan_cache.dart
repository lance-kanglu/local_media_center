import 'dart:convert';
import 'dart:io';

import '../models/media_library.dart';
import '../utils/app_log.dart';
import '../utils/app_paths.dart';
import '../utils/json_read.dart';

/// 扫描结果缓存的读写通道。
///
/// 缓存只解决一件事：**首屏不用等全量扫描** —— 启动时把上次的扫描结果先放上墙，
/// 后台重扫完成后再整份替换。全量遍历本身仍在后台进行，缓存不跳过任何目录
/// (目录 mtime 不往上传播，拿它跳过子树会漏掉深层改动)。
///
/// 缓存按「上下文指纹」失效：媒体库清单、标签名单、命名判据任一变化，上次的
/// 解析结果就不作数，读出来直接丢弃。指纹由调用方算好传进来 (见
/// `LibraryController.cacheContext`)，存储层只负责比对。
abstract class ScanCacheStore {
  /// 读缓存；[context] 与缓存里的指纹不一致、文件缺失或损坏时返回 null。
  Future<ScanReport?> load(String context);

  /// 写缓存。[report] 会整份覆盖旧缓存。
  Future<void> save(String context, ScanReport report);
}

/// 空实现：不读不写。测试与 `tool\` 下的测量台用它彻底避开真实磁盘 ——
/// widget 测试里「不被等待的真实异步文件 I/O」会让测试 isolate 静默退出，
/// 测量台则承诺绝不写盘。
class NullScanCacheStore implements ScanCacheStore {
  const NullScanCacheStore();

  @override
  Future<ScanReport?> load(String context) async => null;

  @override
  Future<void> save(String context, ScanReport report) async {}
}

/// 文件实现：`%APPDATA%\local_media_center\scan_cache.json`，写入是两步原子流程
/// (先写 .tmp 再改名覆盖)，中断只会留下旧缓存或没有缓存，不会读到半个 JSON。
class FileScanCacheStore implements ScanCacheStore {
  const FileScanCacheStore({this.overrideDirectory});

  /// 仅测试使用：指定目录，留空时用 [resolveAppDataDirectory]。
  final Directory? overrideDirectory;

  static const String _fileName = 'scan_cache.json';
  static const int _formatVersion = 1;

  Directory resolveDirectory() =>
      overrideDirectory ?? resolveAppDataDirectory();

  File resolveFile() =>
      File('${resolveDirectory().path}${Platform.pathSeparator}$_fileName');

  @override
  Future<ScanReport?> load(String context) async {
    final File file = resolveFile();
    try {
      if (!await file.exists()) {
        return null;
      }
      final String text = await file.readAsString();
      if (text.trim().isEmpty) {
        return null;
      }
      final Object? decoded = jsonDecode(text);
      if (decoded is! Map) {
        return null;
      }
      final Map<String, dynamic> json = Map<String, dynamic>.from(decoded);
      if (readInt(json, 'version', 0) != _formatVersion) {
        return null;
      }
      if (readStringOrNull(json, 'context') != context) {
        return null;
      }
      final Object? rawReport = json['report'];
      if (rawReport is! Map) {
        return null;
      }
      return ScanReport.fromJson(Map<String, dynamic>.from(rawReport));
    } on Object catch (error) {
      // 缓存读不出来不值得报错：没有缓存就是回到「等扫描」的旧行为。
      AppLog.log('读扫描缓存失败：$error');
      return null;
    }
  }

  @override
  Future<void> save(String context, ScanReport report) async {
    final Directory dir = resolveDirectory();
    final File file = resolveFile();
    final File temp = File('${file.path}.tmp');
    try {
      // 目录创建也放在 try 里：它失败的异常以前直抛进 `rescan` 的 catch，
      // 把**已成功**的扫描报成「扫描失败」，还跳过其后的缺 Thumbs 诊断汇总。
      // 缓存写不进去不是扫描失败，只该记一行日志。
      await dir.create(recursive: true);
      const JsonEncoder encoder = JsonEncoder.withIndent('  ');
      await temp.writeAsString(
        encoder.convert(<String, dynamic>{
          'version': _formatVersion,
          'context': context,
          'report': report.toJson(),
        }),
        flush: true,
      );
      try {
        await temp.rename(file.path);
      } on FileSystemException {
        // 个别文件系统不支持改名覆盖目标，退回先删后改。
        if (await file.exists()) {
          await file.delete();
        }
        await temp.rename(file.path);
      }
    } on Object catch (error) {
      AppLog.log('写扫描缓存失败：$error');
    }
  }
}
