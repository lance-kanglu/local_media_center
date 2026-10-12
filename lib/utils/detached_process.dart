import 'dart:io';

import 'package:flutter/foundation.dart';

/// 「把子进程拉起来」这一步的签名，[startDetached] 通过它启动外部程序。
///
/// 测试注入替身用 —— 真跑会真的拉起一个外部程序。只管启动，不管解释结果。
typedef ProcessStarter = Future<void> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  required ProcessStartMode mode,
});

Future<void> _start(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  required ProcessStartMode mode,
}) async {
  await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    mode: mode,
    runInShell: false,
  );
}

/// 测试缝，见 [ProcessStarter]。
@visibleForTesting
ProcessStarter debugProcessStarter = _start;

/// 以脱离父进程的方式拉起一个外部程序，成功返回 null、失败返回原因。
///
/// 播放器要在本程序退出之后继续活着，所以优先 [ProcessStartMode.detached]；
/// 少数环境不支持 detached 模式 (实测抛 `ProcessException`)，退回普通启动 ——
/// 播放器是独立进程，父进程退出后仍然存活。
///
/// 退回那一步用 [ProcessStartMode.inheritStdio] 而**不是**默认的
/// [ProcessStartMode.normal]：normal 会把子进程的 stdout / stderr 接成管道
/// (见 dart:io 里 `Process` 的「Standard I/O streams」一节)，而这里没人去读，
/// 管道一满子进程就把自己堵死 (播放器卡住不动)；inheritStdio 让它直接继承本
/// 进程的 stdio 句柄，没有管道，也就没有这个坑。
///
/// 只负责启动，不解释失败：措辞由调用方决定 (「启动 mpv 失败」与「启动弹弹 play
/// 失败」是同一件事的两种说法)。
Future<String?> startDetached(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
}) async {
  try {
    await debugProcessStarter(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.detached,
    );
    return null;
  } on ProcessException {
    try {
      await debugProcessStarter(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        mode: ProcessStartMode.inheritStdio,
      );
      return null;
    } on Object catch (error) {
      return '$error';
    }
  } on Object catch (error) {
    return '$error';
  }
}
