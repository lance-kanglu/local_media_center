import 'package:flutter/services.dart';

/// 选择结果：区分「用户取消」与「调用失败」，界面据此决定是否提示。
class PickerResult {
  const PickerResult.picked(this.path) : cancelled = false, error = null;

  const PickerResult.cancelled() : path = null, cancelled = true, error = null;

  const PickerResult.failed(this.error) : path = null, cancelled = false;

  final String? path;
  final bool cancelled;
  final String? error;

  bool get ok => path != null;
}

/// Windows 原生文件夹 / 文件选择器。
///
/// 通过方法通道调用 windows/runner 里注册的 [IFileOpenDialog]
/// (Vista 之后的现代对话框)，全程进程内调用，不启动外部进程；
/// 通道实现在 `windows/runner/folder_picker.cpp`。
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

  /// 弹出文件夹选择器。
  static Future<PickerResult> pickFolder({
    String title = '选择文件夹',
    String? initialDirectory,
  }) {
    return _invoke(<String, Object?>{
      'title': title,
      'initialDirectory': initialDirectory,
    }, folders: true);
  }

  /// 弹出文件选择器。[filterSpec] 用 Windows 过滤器语法，如 `*.exe`。
  static Future<PickerResult> pickFile({
    String title = '选择文件',
    String? initialDirectory,
    String filterName = '文件',
    String filterSpec = '*.*',
  }) {
    return _invoke(<String, Object?>{
      'title': title,
      'initialDirectory': initialDirectory,
      'filterName': filterName,
      'filterSpec': filterSpec,
    }, folders: false);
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
