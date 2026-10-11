import 'dart:io';

/// 以脱离父进程的方式拉起一个外部程序，成功返回 null、失败返回原因。
///
/// 播放器要在本程序退出之后继续活着，所以优先 [ProcessStartMode.detached]；
/// 少数环境不支持 detached 模式 (实测抛 `ProcessException`)，退回普通启动 ——
/// 播放器是独立进程，父进程退出后仍然存活。
///
/// 只负责启动，不解释失败：措辞由调用方决定 (「启动 mpv 失败」与「启动弹弹 play
/// 失败」是同一件事的两种说法)。
Future<String?> startDetached(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
}) async {
  try {
    await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
    return null;
  } on ProcessException {
    try {
      await Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        runInShell: false,
      );
      return null;
    } on Object catch (error) {
      return '$error';
    }
  } on Object catch (error) {
    return '$error';
  }
}
