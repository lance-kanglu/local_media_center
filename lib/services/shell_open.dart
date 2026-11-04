import 'package:flutter/services.dart';

import '../utils/app_platform.dart';
import '../utils/mime_type.dart';
import 'platform_bridge.dart';

/// 交给系统打开的动作签名：成功返回 null，失败返回一句面向用户的原因。
///
/// 单测注入替身用 —— 真实调用会真的弹出播放窗口。
typedef ShellOpenHandler = Future<String?> Function(String target);

/// 把文件或 `ddplay:` 这类专用链交给系统，由系统关联的程序打开。
///
/// Windows 的通道在 `windows/runner/shell_open.cpp`，底层是 `ShellExecuteExW`；
/// Android 的通道在 `MainActivity.kt`，用 FileProvider 产出 `content://` 再发
/// `ACTION_VIEW`。「用哪个程序打开」完全按系统里注册的关联走，本程序不参与决定 ——
/// 这正是「系统默认播放器」这一档要的语义。
class ShellOpen {
  const ShellOpen._();

  static const MethodChannel _channel = MethodChannel(
    'local_media_center/shell',
  );

  /// Win32 错误码 → 面向用户的说明。
  ///
  /// 壳把 `GetLastError()` 的数字原样带回来 (错误码本身保持与语言无关)，中文文案
  /// 统一收在 Dart 侧，与选择器那套一致。
  static const Map<int, String> _errorMessages = <int, String>{
    2: '文件不存在', // ERROR_FILE_NOT_FOUND
    3: '路径不存在', // ERROR_PATH_NOT_FOUND
    31: '系统里没有能打开它的程序', // SE_ERR_NOASSOC
    1155: '系统里没有能打开它的程序', // ERROR_NO_ASSOCIATION
    1223: '操作已取消', // ERROR_CANCELLED
  };

  /// Android 壳的错误码 → 面向用户的说明。
  static const Map<String, String> _androidErrorMessages = <String, String>{
    'no_handler': '系统里没有能播放它的应用，请先安装一个视频播放器',
    'package_missing': '没有安装这个应用',
    'file_not_found': '视频文件不存在',
    'unmappable_path': '无法把这个文件交给系统',
    // startActivity 抛了 ActivityNotFoundException 之外的异常 (SecurityException 等)：
    // 壳同样收成这一码，保证调用方的 Future 一定有结果。
    'open_failed': '无法调起播放器，请重试',
    'bad_args': '没有可打开的目标',
  };

  /// 请系统打开 [target]：可以是一个文件路径，也可以是一条已注册的专用链
  /// (例如 `ddplay:` 开头的弹弹 play 专用链)。成功返回 null。
  static Future<String?> open(String target) async {
    if (target.trim().isEmpty) {
      return '没有可打开的目标';
    }
    if (AppPlatform.isAndroid) {
      return _openOnAndroid(target);
    }
    try {
      await _channel.invokeMethod<void>('open', <String, Object?>{
        'target': target,
      });
      return null;
    } on PlatformException catch (error) {
      return _describe(error);
    } on MissingPluginException {
      return '当前平台不支持交给系统打开';
    }
  }

  /// 把 [target] 只交给 [package] 这个应用打开 (Android)。
  ///
  /// 与 [open] 的唯一差别是 Intent 上带了包名：系统不再弹「打开方式」，直接进
  /// 指定应用；文件仍然经 FileProvider 变成 `content://`，读权限只随这一次 Intent
  /// 下发。「弹弹 play 概念版」那一档走的就是这条路 —— 它认不认这个文件由它自己
  /// 的 Intent filter 决定，认不出时壳回 `no_handler`，没装时回 `package_missing`。
  static Future<String?> openInPackage(String target, String package) async {
    if (target.trim().isEmpty) {
      return '没有可打开的目标';
    }
    if (package.trim().isEmpty) {
      return '没有指定要打开它的应用';
    }
    if (!AppPlatform.isAndroid) {
      return '只有 Android 能指定应用打开';
    }
    return _openOnAndroid(target, package: package);
  }

  /// Android 的公共实现：`content://` + `ACTION_VIEW`，可带目标包名。
  static Future<String?> _openOnAndroid(
    String target, {
    String? package,
  }) async {
    try {
      await PlatformBridge.openFile(
        target,
        videoMimeForPath(target),
        package: package,
      );
      return null;
    } on PlatformException catch (error) {
      return _androidErrorMessages[error.code] ?? error.message ?? error.code;
    } on MissingPluginException {
      return '当前平台不支持交给系统打开';
    }
  }

  /// 平台错误 → 中文说明。认不出错误码时把数字带上，便于对日志。
  static String _describe(PlatformException error) {
    final int? code = int.tryParse(error.message ?? '');
    final String? known = code == null ? null : _errorMessages[code];
    if (known != null) {
      return known;
    }
    if (code != null) {
      return '系统拒绝打开 (错误码 $code)';
    }
    return error.message ?? error.code;
  }
}
