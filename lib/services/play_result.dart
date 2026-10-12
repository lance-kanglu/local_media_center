/// 一次播放动作的结果。
///
/// 三个播放器 (mpv / 弹弹 play / 系统默认) 共用这一份结果：界面只关心「成没成、
/// 失败时说什么」，具体是谁拉起的只写进 [executable] 供诊断。
class PlayResult {
  const PlayResult.success(
    this.executable,
    this.playedCount, {
    this.firstPlayedPath,
  }) : ok = true,
       message = null;

  const PlayResult.failure(this.message)
    : ok = false,
      executable = null,
      playedCount = 0,
      firstPlayedPath = null;

  final bool ok;

  /// 失败原因 (成功时为 null)，界面直接拿去弹提示。
  final String? message;

  /// 真正被拉起的程序；走专用链或把文件交给系统时没有可执行文件，为 null。
  final String? executable;

  /// 这次真正交出去的文件数。
  final int playedCount;

  /// 实际起播的那一条路径 (交给播放器的第一条)。
  ///
  /// 请求里的第一集可能已被滤掉 (文件刚被删、扫描结果还没刷新)：播放记录必须记
  /// 这一条而不是请求的第一条，否则续播会指向一集已不在的文件，再被滤一次后
  /// 平白跳到下一集。
  final String? firstPlayedPath;
}
