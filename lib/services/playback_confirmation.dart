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

  /// 待确认的记录，按发起顺序排队。
  ///
  /// 用队列而不是单槽：两次「交给系统播放」之间一次前台事件都没有时 (前一次的
  /// 确认还没到)，单槽会把前一条直接顶掉 —— 那条播放记录就永远不落盘，而且
  /// 无声无息。进后台时按顺序全部落盘 (同一部作品的第二条本来就由
  /// `RecentPlay.dedupeKey` 合并，不会出现两行)，回前台时整队丢弃。
  final List<Future<void> Function()> _pending = <Future<void> Function()>[];

  /// 是否有记录在等确认 (测试与诊断用)。
  bool get pending => _pending.isNotEmpty;

  /// 记下一条待确认的播放记录。
  ///
  /// 应用已经在后台时 (竞态) 立刻落盘；否则排队等 [enteredBackground]。
  Future<void> expect(Future<void> Function() record) async {
    if (!_foreground) {
      await record();
      return;
    }
    _pending.add(record);
  }

  /// 应用进入后台 (hidden / paused)：确认排着的记录。
  ///
  /// 按发起顺序逐条落盘：两条记录可能属于不同作品，落盘顺序决定
  /// 「继续观看」里谁更新，与用户实际点选的先后一致。
  Future<void> enteredBackground() async {
    _foreground = false;
    final List<Future<void> Function()> pending =
        List<Future<void> Function()>.of(_pending);
    _pending.clear();
    for (final Future<void> Function() record in pending) {
      await record();
    }
  }

  /// 应用回到前台 (resumed)：还挂着的记录说明播放器没起来，丢掉。
  void returnedToForeground() {
    _foreground = true;
    _pending.clear();
  }

  /// 关掉控制器时丢弃待确认的记录 (没落盘就是没记，宁缺毋滥)。
  void dispose() {
    _pending.clear();
  }
}
