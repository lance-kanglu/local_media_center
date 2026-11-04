import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/platform_bridge.dart';
import 'app_platform.dart';

/// 应用数据目录的唯一来源：配置、扫描缓存、同步状态与日志都从这里派生，
/// 别在各处自己拼路径。
///
/// Android 上 `%APPDATA%` 这类环境变量不存在，目录由壳通过 `Context.filesDir`
/// 提供，启动时存进这里；桌面端按 [resolveAppDataDirectory] 的规则落到
/// `%APPDATA%\local_media_center`。两者都拿不到时退回临时目录，调用方不用处理 null。
class AppPaths {
  const AppPaths._();

  static Directory? _dataDirectory;

  /// 应用私有数据目录。
  ///
  /// Android 还没初始化 (例如 widget 测试里没有通道) 时退回临时目录；桌面端
  /// 永远算得出来，不依赖初始化。
  static Directory get dataDirectory =>
      _dataDirectory ??
      (AppPlatform.isAndroid
          ? Directory.systemTemp
          : resolveAppDataDirectory());

  /// 在 `runApp` 之前调用一次。
  static Future<void> initialize() async {
    if (!AppPlatform.isAndroid) {
      return;
    }
    try {
      final String? path = await PlatformBridge.dataDirectory();
      if (path != null && path.isNotEmpty) {
        _dataDirectory = Directory(path);
      }
    } on MissingPluginException {
      // 测试环境没有原生侧，保持默认目录即可。
    } on PlatformException {
      // 同上。
    }
  }

  /// 仅测试使用：指定数据目录，传 null 恢复默认。
  @visibleForTesting
  static void debugSetDataDirectory(Directory? directory) {
    _dataDirectory = directory;
  }
}

/// 应用数据目录：`%APPDATA%\local_media_center`，拿不到 APPDATA 时退回用户主目录。
/// 配置 (config.json)、扫描缓存 (scan_cache.json)、同步状态与日志都落在这里。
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
