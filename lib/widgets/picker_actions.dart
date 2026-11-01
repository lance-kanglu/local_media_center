import 'dart:io';

import 'package:flutter/material.dart';

import '../models/media_library.dart';
import '../models/tag_knowledge.dart';
import '../services/folder_picker.dart';
import '../services/platform_bridge.dart';
import '../services/tag_knowledge_transfer.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../utils/app_platform.dart';
import 'add_library_dialog.dart';
import 'manual_path_dialog.dart';

/// 弹出文件夹选择器，把标签知识名单导出到所选文件夹下的
/// [tagKnowledgeExportFileName]。
Future<void> exportTagKnowledge(BuildContext context) async {
  final AppState state = AppScope.read(context);
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  if (!await ensureStorageAccess(context, state)) {
    return;
  }
  if (!context.mounted) {
    return;
  }
  final PickerResult result = await _withPickerHint(
    context,
    () => FolderPicker.pickFolder(title: '选择导出到的文件夹'),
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

  try {
    final String path = writeTagKnowledgeExportFile(
      result.path!,
      state.config.settings.tagKnowledge,
    );
    messenger.showSnackBar(SnackBar(content: Text('已导出：$path')));
  } on FileSystemException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text('导出失败：${error.message}')));
  }
}

/// 弹出文件选择器挑一份导出文件，校验后**整体替换**标签名单。
///
/// 替换前弹确认 (带两边的条数)：导入是覆盖而不是合并，点错了会丢掉现有归类；
/// 解析失败只提示，不动现有名单。
Future<void> importTagKnowledge(BuildContext context) async {
  final AppState state = AppScope.read(context);
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  final PickerResult result = await _withPickerHint(
    context,
    () => FolderPicker.pickFile(
      title: '选择标签知识文件',
      filterName: '标签知识 (tag_knowledge.json)',
      filterSpec: '*.json',
    ),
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

  final TagKnowledge incoming;
  try {
    incoming = readTagKnowledgeExportFile(result.path!);
  } on FormatException catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text('导入失败：${error.message}，名单未改动')),
    );
    return;
  }

  final TagKnowledge current = state.config.settings.tagKnowledge;
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: const Text('导入标签知识'),
      content: Text(
        '将用文件里的 ${incoming.groups.length} 个压制 / 字幕组、'
        '${incoming.studios.length} 个制作公司，替换当前的 '
        '${current.groups.length} 个压制 / 字幕组、'
        '${current.studios.length} 个制作公司。当前归类会被覆盖。',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('导入'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) {
    return;
  }
  await state.library.updateTagKnowledge(incoming);
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        '已导入 ${incoming.groups.length} 个压制 / 字幕组、'
        '${incoming.studios.length} 个制作公司',
      ),
    ),
  );
}

/// 确认已经拿到「所有文件访问」；没有就解释清楚并送去系统设置。
///
/// Android 11+ 读共享存储必须有这枚特殊权限，而它只能在系统设置里开、没有运行时
/// 弹窗。其它平台恒为已授权，这里直接放行。
Future<bool> ensureStorageAccess(BuildContext context, AppState state) async {
  await state.storage.refresh();
  if (state.storage.granted) {
    return true;
  }
  if (!context.mounted) {
    return false;
  }
  final bool? go = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: const Text('需要「所有文件访问」', style: TextStyle(fontSize: 17)),
      content: const Text(
        '媒体库在共享存储里。Android 11 起要先开启「所有文件访问」，'
        '本程序才能扫描目录、把视频交给播放器。\n\n'
        '点「去开启」后在系统设置里打开开关，返回应用会自动重新检查。',
        style: TextStyle(fontSize: 13, height: 1.7),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('去开启'),
        ),
      ],
    ),
  );
  if (go == true) {
    await state.storage.request();
  }
  return state.storage.granted;
}

/// 添加一个媒体库：Android 先给「快捷入口 / 系统选择器 / 手动输入」三条路，
/// 其它平台直接弹原生文件夹选择器。
Future<void> pickAndAddLibrary(BuildContext context) async {
  final AppState state = AppScope.read(context);
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  if (!await ensureStorageAccess(context, state)) {
    return;
  }
  if (!context.mounted) {
    return;
  }
  final String? initial = state.library.libraries.isEmpty
      ? null
      : state.library.libraries.first.path;

  if (AppPlatform.isAndroid) {
    // 块存储的根目录已经在壳里备好 (`getStorageRoots`)，点一下就加，比在 SAF 里
    // 从根目录逐层点到目标快得多。
    final List<String> roots = await _storageRoots();
    if (!context.mounted) {
      return;
    }
    final AddLibraryRequest? request = await showAddLibraryDialog(
      context,
      roots: roots,
      existingPaths: <String>[
        for (final LibraryConfig library in state.library.libraries)
          library.path,
      ],
    );
    if (request == null || !context.mounted) {
      return;
    }
    switch (request.source) {
      case AddLibrarySource.directory:
        await _addLibrary(context, state, messenger, request.path!);
        return;
      case AddLibrarySource.manualInput:
        await _addManually(context, state, messenger);
        return;
      case AddLibrarySource.systemPicker:
        break; // 往下走 SAF
    }
  }

  if (!context.mounted) {
    return;
  }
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
    await _manualPathFallback(context, state, messenger, result);
    return;
  }
  await _addLibrary(context, state, messenger, result.path!);
}

/// 存储根目录清单；通道不可用时退回空表 (快捷入口整块不出现，其它两条路照常)。
Future<List<String>> _storageRoots() async {
  try {
    return await PlatformBridge.storageRoots();
  } catch (_) {
    return const <String>[];
  }
}

/// 添加一个已知路径并给出结果提示。
Future<void> _addLibrary(
  BuildContext context,
  AppState state,
  ScaffoldMessengerState messenger,
  String path,
) async {
  final String? error = await state.library.addLibrary(path);
  if (error != null) {
    messenger.showSnackBar(SnackBar(content: Text(error)));
    return;
  }
  messenger.showSnackBar(SnackBar(content: Text('已添加媒体库：$path')));
}

/// 让用户手动输入路径并添加。[reason] 是「为什么走到这一步」的一句话。
Future<void> _addManually(
  BuildContext context,
  AppState state,
  ScaffoldMessengerState messenger, {
  String? reason,
}) async {
  final String? added = await showManualPathDialog(
    context,
    reason: reason,
    submit: state.library.addLibrary,
  );
  if (added != null && context.mounted) {
    messenger.showSnackBar(SnackBar(content: Text('已添加媒体库：$added')));
  }
}

/// SAF 换算不出真实路径时的兜底：让用户手动输入。
///
/// Android 的系统选择器里，「最近」「下载」这类入口给的是 `content://` 虚拟目录，
/// 换算不出 `/storage/...` (壳返回 `unmappable_path`)，而选择器本身没有「上一级」
/// 可以退。除了手打路径没有别的走法，所以这一档不再只弹一句错误。
///
/// Windows 的原生对话框给的一直是真实路径，出错说明系统层面有问题，手打没意义 ——
/// 那里照旧只提示。
Future<void> _manualPathFallback(
  BuildContext context,
  AppState state,
  ScaffoldMessengerState messenger,
  PickerResult result,
) async {
  if (!AppPlatform.isAndroid || result.code != 'unmappable_path') {
    messenger.showSnackBar(SnackBar(content: Text('打开选择器失败：${result.error}')));
    return;
  }
  if (!context.mounted) {
    return;
  }
  // 不预填上一个媒体库的路径：填成已存在的库只会换来一句「已经在列表里」。
  await _addManually(context, state, messenger, reason: result.error);
}

/// 弹出文件选择器挑一个 mpv 可执行文件。
Future<String?> pickMpvExecutable(BuildContext context) async {
  final AppState state = AppScope.read(context);
  final PickerResult result = await _withPickerHint(
    context,
    () => FolderPicker.pickFile(
      title: '选择 mpv 可执行文件',
      initialDirectory: _directoryOf(state.player.mpvExecutable),
      filterName: 'mpv (mpv.exe)',
      filterSpec: '*.exe',
    ),
  );
  return result.ok ? result.path : null;
}

/// 弹出文件选择器挑一个弹弹 play 可执行文件。
Future<String?> pickDandanplayExecutable(BuildContext context) async {
  final AppState state = AppScope.read(context);
  return _pickExecutable(
    context,
    title: '选择弹弹 play 可执行文件',
    filterName: '弹弹 play (dandanplay.exe)',
    initialDirectory: _directoryOf(
      state.player.dandanplayProbe?.executable ??
          state.config.settings.dandanplayPath,
    ),
  );
}

/// 选一个 `.exe`：起点优先用已经识别到的那个可执行文件，其次用配置里写的路径。
Future<String?> _pickExecutable(
  BuildContext context, {
  required String title,
  required String filterName,
  String? initialDirectory,
}) async {
  final PickerResult result = await _withPickerHint(
    context,
    () => FolderPicker.pickFile(
      title: title,
      initialDirectory: initialDirectory,
      filterName: filterName,
      filterSpec: '*.exe',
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

/// 原生对话框弹出前给一个过程提示，避免按钮按下去毫无反馈的观感。
Future<PickerResult> _withPickerHint(
  BuildContext context,
  Future<PickerResult> Function() action,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    const SnackBar(
      content: Text('正在打开系统选择器. . .'),
      duration: Duration(seconds: 12),
    ),
  );
  try {
    return await action();
  } finally {
    messenger.hideCurrentSnackBar();
  }
}
