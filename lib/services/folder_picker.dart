import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/app_platform.dart';
import 'platform_bridge.dart';

/// 选择结果：区分「用户取消」与「调用失败」，界面据此决定是否提示。
class PickerResult {
  const PickerResult.picked(this.path)
    : cancelled = false,
      error = null,
      code = null;

  const PickerResult.cancelled()
    : path = null,
      cancelled = true,
      error = null,
      code = null;

  const PickerResult.failed(this.error, {this.code})
    : path = null,
      cancelled = false;

  final String? path;
  final bool cancelled;
  final String? error;

  /// 原生侧的错误码 (`unmappable_path` 等)，[error] 是它翻译过来的中文。
  ///
  /// 界面偶尔要按类别分流而不是只弹一句提示 —— 例如 SAF 换算不出路径时改走
  /// 「手动输入路径」(见 `pickAndAddLibrary`)。
  final String? code;

  bool get ok => path != null;
}

/// 原生文件夹 / 文件选择器。
///
/// Windows 走 `windows/runner` 里注册的 [IFileOpenDialog] (Vista 之后的现代对话框)，
/// 通道是 `local_media_center/picker`；Android 走系统的 SAF 选择器，通道是
/// `local_media_center/platform`，选中后由壳把 tree URI 换算成真实路径再回来。
/// 两边对界面暴露同一个 [PickerResult]。
class FolderPicker {
  const FolderPicker._();

  static const MethodChannel _channel = MethodChannel(
    'local_media_center/picker',
  );

  /// C++ 侧返回的错误码 → 面向用户的说明。
  /// 错误码本身保持 ASCII，中文文案统一收在 Dart 侧。
  static const Map<String, String> _errorMessages = <String, String>{
    'dialog_create_failed': '无法创建系统文件对话框',
    'dialog_show_failed': '打开系统对话框失败',
  };

  /// Android 壳返回的错误码 → 面向用户的说明，与上面同一套约定。
  static const Map<String, String> _androidErrorMessages = <String, String>{
    'unmappable_path': '这个位置换算不出文件路径，请换一个目录或手动输入路径',
    'permission_denied': '读不了这个目录，请先开启「所有文件访问」',
    'picker_unavailable': '系统里没有文件选择器',
    // 开选择器时抛了 ActivityNotFoundException 之外的异常 (SecurityException 等)：
    // 壳会把它收成这一码并照常回复，Dart 侧才不会挂到超时。
    'picker_failed': '打不开系统选择器，请重试',
    'read_failed': '读取选中的文件失败',
    'busy': '选择器已经打开',
    'picker_lost': '选择器没有返回结果，请重试',
  };

  /// 等原生选择器的最长时间，超过就按「结果丢了」处理。
  ///
  /// 原生侧把 `MethodChannel.Result` 挂在 Activity 上等 `onActivityResult`；
  /// Activity 被系统回收重建 (低内存、或某些 ROM 上打开 SAF 时) 之后那条回复
  /// 不一定还会到 —— 不设上限的话 Dart 侧这个 Future 永远不完成，「添加媒体库」
  /// 就永久卡在等选择器上。90 秒远大于正常操作时间 (用户挑目录通常几秒)，
  /// 又短到不会让人以为按钮坏了。
  @visibleForTesting
  static Duration timeout = const Duration(seconds: 90);

  /// 弹出文件夹选择器。
  static Future<PickerResult> pickFolder({
    String title = '选择文件夹',
    String? initialDirectory,
  }) {
    if (AppPlatform.isAndroid) {
      return _pickAndroid(folders: true);
    }
    return _invoke(<String, Object?>{
      'title': title,
      'initialDirectory': initialDirectory,
    }, folders: true);
  }

  /// 弹出文件选择器。[filterSpec] 用 Windows 过滤器语法，如 `*.exe`。
  ///
  /// Android 的系统文件选择器不支持按扩展名过滤，一律显示全部文件；调用方
  /// (标签知识导入) 自己校验文件内容。
  static Future<PickerResult> pickFile({
    String title = '选择文件',
    String? initialDirectory,
    String filterName = '文件',
    String filterSpec = '*.*',
  }) {
    if (AppPlatform.isAndroid) {
      return _pickAndroid(folders: false);
    }
    return _invoke(<String, Object?>{
      'title': title,
      'initialDirectory': initialDirectory,
      'filterName': filterName,
      'filterSpec': filterSpec,
    }, folders: false);
  }

  static Future<PickerResult> _pickAndroid({required bool folders}) async {
    try {
      final String? path =
          await (folders
                  ? PlatformBridge.pickFolder()
                  : PlatformBridge.pickFile())
              .timeout(timeout);
      if (path == null || path.isEmpty) {
        return const PickerResult.cancelled();
      }
      return PickerResult.picked(path);
    } on PlatformException catch (error) {
      return PickerResult.failed(
        _androidErrorMessages[error.code] ?? error.message ?? error.code,
        code: error.code,
      );
    } on TimeoutException {
      return PickerResult.failed(
        _androidErrorMessages['picker_lost']!,
        code: 'picker_lost',
      );
    } on MissingPluginException {
      return const PickerResult.failed('当前平台不支持原生选择器');
    }
  }

  static Future<PickerResult> _invoke(
    Map<String, Object?> arguments, {
    required bool folders,
  }) async {
    try {
      final String? path = await _channel.invokeMethod<String>(
        folders ? 'pickFolder' : 'pickFile',
        arguments,
      );
      if (path == null || path.isEmpty) {
        return const PickerResult.cancelled();
      }
      return PickerResult.picked(path);
    } on PlatformException catch (error) {
      return PickerResult.failed(
        _errorMessages[error.code] ?? error.message ?? error.code,
      );
    } on MissingPluginException {
      return const PickerResult.failed('当前平台不支持原生选择器');
    }
  }
}
