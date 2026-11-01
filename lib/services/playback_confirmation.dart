/// 「交给系统播放」的播放记录确认门。
///
/// Android 上把视频交给系统只保证 Intent 发出去了：系统常先弹一个「打开方式」
/// 选择器，用户取消时壳依然拿到成功 —— 于是「继续观看」会记下一次根本没发生的
/// 播放 (v1.40 在真机上复现：取消选择器后详情页的按钮变成「续播 第 01 集」)。
///
/// 判据是**应用有没有真的退到后台**。2026-11-01 在 TB371FC (Android 14) 上逐条
/// 记过生命周期：
///
/// - 弹出选择器：只有 `inactive`；取消 (返回键) 之后直接 `resumed`；
/// - 选中播放器 (VLC)：`inactive` → `hidden` → `paused`。
///
/// 所以记录先挂在这里 —— 进后台就落盘 (播放器真的盖上来)，回前台就丢弃 (选择器
/// 被取消)。不用超时定时器：用户可能把选择器晾在那儿很久才决定，超时会把真播放
/// 误杀，而「回前台」本身就是「没播」的确凿信号。
///
/// 有一处竞态要处理：平台通道的回复可能晚于 `paused` 事件 (播放器起得比回复快)。
/// [expect] 会检查当前是否已经在后台，是就立刻落盘，而不是挂一条永远等不到确认的
/// 记录。
class PlaybackConfirmation {
  /// 当前是否在前台。默认乐观：应用刚起来时就是前台。
  bool _foreground = true;

  /// 待确认的那条记录；null 表示没有挂着的东西。
  Future<void> Function()? _pending;

  /// 是否有记录在等确认 (测试与诊断用)。
  bool get pending => _pending != null;

  /// 记下一条待确认的播放记录。
  ///
  /// 应用已经在后台时 (竞态) 立刻落盘；否则等到 [enteredBackground]。
  Future<void> expect(Future<void> Function() record) async {
    if (!_foreground) {
      await record();
      return;
    }
    _pending = record;
  }

  /// 应用进入后台 (hidden / paused)：确认那条记录。
  Future<void> enteredBackground() async {
    _foreground = false;
    final Future<void> Function()? pending = _pending;
    _pending = null;
    if (pending != null) {
      await pending();
    }
  }

  /// 应用回到前台 (resumed)：还挂着的记录说明播放器没起来，丢掉。
  void returnedToForeground() {
    _foreground = true;
    _pending = null;
  }

  /// 关掉控制器时丢弃待确认的记录 (没落盘就是没记，宁缺毋滥)。
  void dispose() {
    _pending = null;
  }
}
