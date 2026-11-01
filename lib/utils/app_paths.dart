import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/platform_bridge.dart';
import 'app_platform.dart';

/// 应用数据目录的唯一来源。
///
/// Android 上 `%APPDATA%` 这类环境变量不存在，`resolveAppDataDirectory()` 原来会
/// 一路退到 `Directory.systemTemp`，配置重启就丢。启动时先把 `Context.filesDir`
/// 要回来存进这里，之后再同步取用；Windows 不走这条路径，仍然按 `%APPDATA%` 走。
class AppPaths {
  const AppPaths._();

  static Directory? _dataDirectory;

  /// 应用私有数据目录。
  ///
  /// 初始化失败 (例如 widget 测试里没有通道) 时退回临时目录，调用方不用处理 null。
  static Directory get dataDirectory {
    return _dataDirectory ?? Directory.systemTemp;
  }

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
      // 测试环境没有原生侧，保持临时目录即可。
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
