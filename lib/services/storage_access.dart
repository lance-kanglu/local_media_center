import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/app_platform.dart';
import 'platform_bridge.dart';

/// 「所有文件访问」(MANAGE_EXTERNAL_STORAGE) 的状态。
///
/// 媒体库是用户任意指定的目录，扫描与播放都直接走 `dart:io`，所以 Android 11+
/// 必须先拿到这枚特殊权限。它不在运行时权限弹窗里，只能把用户送去系统设置页，
/// 因此这里只维护「当前有没有」与「去开启」，界面负责把话说清楚。
class StorageAccess extends ChangeNotifier {
  StorageAccess({
    Future<bool> Function()? hasAccess,
    Future<bool> Function()? request,
  }) : _hasAccess = hasAccess ?? _defaultHasAccess,
       _request = request ?? _defaultRequest;

  static Future<bool> _defaultHasAccess() async {
    if (!AppPlatform.isAndroid) {
      return true;
    }
    try {
      return await PlatformBridge.hasAllFilesAccess();
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// 打开系统的开关页；返回有没有真的打开 (见 [PlatformBridge.requestAllFilesAccess])。
  static Future<bool> _defaultRequest() async {
    if (!AppPlatform.isAndroid) {
      return true;
    }
    try {
      return await PlatformBridge.requestAllFilesAccess();
    } on MissingPluginException {
      // 测试环境没有原生侧：当作已打开，界面不必再教用户去哪里找。
      return true;
    } on PlatformException {
      return false;
    }
  }

  final Future<bool> Function() _hasAccess;
  final Future<bool> Function() _request;

  bool _granted = true;
  bool _checked = false;

  /// 当前是否已经拿到全盘访问。非 Android 平台恒为 true。
  bool get granted => _granted;

  /// 是否已经检查过一次 (首次检查前界面不必急着提示)。
  bool get checked => _checked;

  /// 重新检查权限；状态变了才通知监听者。
  Future<void> refresh() async {
    final bool value = await _hasAccess();
    final bool changed = !_checked || value != _granted;
    _checked = true;
    _granted = value;
    if (changed) {
      notifyListeners();
    }
  }

  /// 打开系统设置页，等用户回来后再 [refresh] 一次。
  ///
  /// 返回值是「系统里有没有真的打开某个页面」：false 表示这个 ROM 两个标准
  /// Intent 都不认，界面要改成教用户手动去找 (见 `openAllFilesAccessSettings`)。
  Future<bool> request() async {
    final bool opened = await _request();
    await refresh();
    return opened;
  }
}
