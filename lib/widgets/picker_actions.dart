import 'package:flutter/material.dart';

import '../services/folder_picker.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';

/// 弹出文件夹选择器并把选中的文件夹加入媒体库。
Future<void> pickAndAddLibrary(BuildContext context) async {
  final AppState state = AppScope.read(context);
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  final String? initial = state.libraries.isEmpty ? null : state.libraries.first.path;
  final PickerResult result = await _withPickerHint(
    context,
    () => FolderPicker.pickFolder(title: '选择媒体库文件夹', initialDirectory: initial),
  );
  if (!context.mounted) {
    return;
  }
  if (result.cancelled) {
    return;
  }
  if (!result.ok) {
    messenger.showSnackBar(SnackBar(content: Text('打开选择器失败：${result.error}')));
    return;
  }

  final String? error = await state.addLibrary(result.path!);
  if (error != null) {
    messenger.showSnackBar(SnackBar(content: Text(error)));
  } else {
    messenger.showSnackBar(
      SnackBar(content: Text('已添加媒体库：${result.path}')),
    );
  }
}

/// 弹出文件选择器挑一个 mpv 可执行文件。
Future<String?> pickMpvExecutable(BuildContext context) async {
  final AppState state = AppScope.read(context);
  final PickerResult result = await _withPickerHint(
    context,
    () => FolderPicker.pickFile(
      title: '选择 mpv 可执行文件',
      initialDirectory: _directoryOf(state.mpvExecutable),
      filterName: 'mpv (mpv.exe)',
      filterSpec: '*.exe',
      defaultName: 'mpv.exe',
    ),
  );
  return result.ok ? result.path : null;
}

/// 从可执行文件路径取出所在目录，作为选择器的起始位置。
String? _directoryOf(String? executable) {
  if (executable == null) {
    return null;
  }
  final int index = executable.lastIndexOf(RegExp(r'[\\/]'));
  return index < 0 ? null : executable.substring(0, index);
}

/// 原生对话框首次调用需要编译互操作代码，给一个明确的过程提示。
Future<PickerResult> _withPickerHint(
  BuildContext context,
  Future<PickerResult> Function() action,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    const SnackBar(
      content: Text('正在打开系统选择器. . . (首次调用需要几秒准备)'),
      duration: Duration(seconds: 12),
    ),
  );
  try {
    return await action();
  } finally {
    messenger.hideCurrentSnackBar();
  }
}
