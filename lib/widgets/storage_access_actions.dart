import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../state/app_state.dart';

/// 送用户去开「所有文件访问」；系统里没有直达入口时把路径说清楚。
///
/// Android 11+ 的这枚特殊权限没有运行时弹窗，只能去系统设置里开。壳会依次试
/// 三个入口：应用级的「所有文件访问」页、全局的「所有文件访问」页、应用详情页。
/// 但国产 ROM 常把这项权限收进自家权限管家 (有的叫「权限管理」，有的藏在「特殊
/// 权限」里)，三个 Intent 都可能没人接 —— 此时点「去开启」什么都不会发生，
/// 用户只会以为按钮坏了。壳返回「有没有真的打开」，这里据此给兜底说明。
Future<void> openAllFilesAccessSettings(
  BuildContext context,
  AppState state,
) async {
  final bool opened = await state.storage.request();
  if (opened || !context.mounted) {
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: const Text('系统里没有直达入口', style: TextStyle(fontSize: 17)),
      content: const Text(
        '这个系统没有响应「所有文件访问」的设置入口 (常见于国产 ROM 的权限管家)。'
        '请手动去找：\n\n'
        '设置 → 应用 → 找到「本地媒体中心」→ 权限 → 所有文件访问，'
        '打开开关后返回应用即可。\n\n'
        '各品牌的位置略有差异，也可能叫「特殊应用权限」或「权限管理」。',
        style: TextStyle(fontSize: 13, height: 1.7),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 需要权限时给一句说明并送去设置页；已经在授权状态时直接返回 true。
///
/// 添加媒体库 / 导出标签知识这类动作在 Android 上都得先过这一关：没授权时
/// 扫描只会报一串 Permission denied，不如先把话讲清楚。
Future<bool> ensureAllFilesAccess(BuildContext context, AppState state) async {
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
  if (go == true && context.mounted) {
    await openAllFilesAccessSettings(context, state);
  }
  return state.storage.granted;
}

/// 一行「去开启」按钮，权限条与授权引导面板共用。
///
/// 按钮本身不关心权限状态 (调用方只在需要时画它)，这里只负责把「打开设置 →
/// 万一系统不认就教用户手动找」这条链路接到一起。
class OpenAllFilesAccessButton extends StatelessWidget {
  const OpenAllFilesAccessButton({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return TextButton.icon(
      onPressed: () => openAllFilesAccessSettings(context, state),
      icon: const Icon(Icons.open_in_new_rounded, size: 15),
      label: const Text('去开启'),
    );
  }
}

/// 授权引导面板里那颗主按钮 (带底色)，与 [OpenAllFilesAccessButton] 同一动作。
class OpenAllFilesAccessPrimaryButton extends StatelessWidget {
  const OpenAllFilesAccessPrimaryButton({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return FilledButton.icon(
      onPressed: () => openAllFilesAccessSettings(context, state),
      icon: const Icon(Icons.open_in_new_rounded, size: 18),
      label: const Text('去开启'),
    );
  }
}
