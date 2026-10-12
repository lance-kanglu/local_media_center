import 'play_result.dart';
import 'shell_open.dart';

/// 「系统默认」这一档的播放：把视频文件交给系统去打开。
///
/// 具体是哪个播放器、带什么参数，本程序一概不管 —— 系统里注册的文件关联说了算，
/// 这也正是「系统默认」的语义。一次只打开一个文件：`ShellExecuteExW` 一次只能交给
/// 一个目标，把整批集数一起丢过去会弹出十几个播放器窗口。
class SystemPlayerLauncher {
  const SystemPlayerLauncher._();

  /// 把 [mediaPaths] 的第一个文件交给系统打开。
  static Future<PlayResult> launch(
    List<String> mediaPaths, {
    ShellOpenHandler? open,
  }) async {
    if (mediaPaths.isEmpty) {
      return const PlayResult.failure('没有可播放的视频文件');
    }
    final String? error = await (open ?? ShellOpen.open)(mediaPaths.first);
    if (error != null) {
      return PlayResult.failure('交给系统打开失败：$error');
    }
    return PlayResult.success(null, 1, firstPlayedPath: mediaPaths.first);
  }
}
