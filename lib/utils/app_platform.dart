import 'dart:io';

import 'package:flutter/foundation.dart';

/// 运行平台判定。
///
/// 平台分支一律走这里，不直接散落 `Platform.isAndroid`：widget 测试在 Windows
/// 宿主机上跑，[debugSetAndroid] 让「Android 才走的分支」也能被单测覆盖。
class AppPlatform {
  const AppPlatform._();

  static bool? _androidOverride;

  /// 当前是不是 Android。
  static bool get isAndroid => _androidOverride ?? Platform.isAndroid;

  /// 当前是不是 Windows。
  static bool get isWindows => !isAndroid && Platform.isWindows;

  /// 仅测试使用：强制把平台当成 Android (`true`) 或非 Android (`false`)。
  @visibleForTesting
  static void debugSetAndroid(bool? value) {
    _androidOverride = value;
  }
}
