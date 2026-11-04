import 'package:flutter/material.dart';

import '../../app_info.dart';
import '../../services/explorer.dart';
import '../../utils/app_log.dart';
import '../../utils/app_platform.dart';

/// 「关于」对话框：显示软件名称与版本信息。
///
/// 版式与播放器面板「验证」弹出的 mpv 检测结果一致 —— 17 号标题 + 13 号正文，
/// 右下角「打开日志目录」与「关闭」；正文用 [SelectableText]，报问题时能直接
/// 选中复制出去。
Future<void> showAppAboutDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('关于', style: TextStyle(fontSize: 17)),
      content: SelectableText(
        '${AppInfo.name}\n'
        '版本 ${AppInfo.versionLabel}\n\n'
        '字体：HarmonyOS Sans (C) Huawei Device Co., Ltd.\n'
        '字体许可见随应用附带的 LICENSE-HarmonyOS-Sans.txt。',
        style: const TextStyle(fontSize: 13, height: 1.7),
      ),
      actions: <Widget>[
        // 日志目录只在这里给入口：release 版没有控制台，用户报「扫描不到 / 同步
        // 不上」时，作者要的就是这份文件。Android 上没有通用的「在文件管理器里
        // 打开这个目录」入口，与详情页的「打开目录」同一个取舍。
        if (!AppPlatform.isAndroid)
          TextButton(
            onPressed: () => openInExplorer(AppLog.resolveDirectory().path),
            child: const Text('打开日志目录'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
