import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/app_log.dart';
import '../utils/app_platform.dart';

/// 打开目录时交给 `explorer.exe` 的参数。
///
/// 只把目录本身作为唯一参数，**不要**加 `/select,` 前缀。实测 (`Process.run`)：
///
/// - `/select,<目录>` 在目录**不含空格**时正常，含空格时只打开默认位置 (落在「文档」)；
/// - 只传目录本身时，含空格、方括号、`&` 与日文的目录名都能正确打开。
///
/// 差别就在空格：Dart 在 Windows 上会给含空格的参数整体加引号 (单独传目录时正是靠它
/// 才没被空格拆开)，而 explorer 认不出被引号包住的 `/select,` 开关。媒体库目录名里空格
/// 是常态，所以旧的写法等于从未生效；现在打开的正是目录本身。
@visibleForTesting
List<String> explorerOpenArguments(String path) => <String>[path];

/// 启动外部进程的入口。**只给测试注入替身用** —— 真跑会弹出资源管理器窗口。
@visibleForTesting
Future<ProcessResult> Function(String executable, List<String> arguments)
debugExplorerRunner = Process.run;

/// 在资源管理器里打开一个目录 (媒体入口目录 / 日志目录都走它)。
///
/// 不等结果，也不让异常冲出去 (与 `PlayerController.clearRecent` 同一种
/// `unawaited` 收口)：打开文件夹只是个旁路动作，启动失败记一笔即可，
/// 不值得变成未处理异常。
void openInExplorer(String path) {
  if (!AppPlatform.isWindows) {
    return;
  }
  unawaited(_runExplorer(path));
}

Future<void> _runExplorer(String path) async {
  try {
    await debugExplorerRunner('explorer.exe', explorerOpenArguments(path));
  } on Object catch (error) {
    AppLog.log('打开目录失败：$error');
  }
}
