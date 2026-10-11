/// 播放视频用哪个播放器。
///
/// 三个档位对应三种完全不同的调起方式，见 `PlayerLauncher`：
/// [mpv] 走命令行 (也只有它会把续播位置留给应用读)，[dandanplay] 优先命令行、
/// 留空可执行文件时退回 `ddplay:` 专用链，[system] 把文件直接交给系统的关联程序。
enum PlayerKind {
  mpv('mpv'),
  dandanplay('弹弹 play'),
  system('系统默认');

  const PlayerKind(this.label);

  /// 设置页下拉里显示的名字。
  final String label;

  /// 从配置里读回来 (落盘用的是 [name])；认不出时退回 [PlayerKind.mpv]。
  ///
  /// 旧配置里没有这个键，退回 mpv 正好等于升级前的行为 (那时候播放一律交给 mpv)，
  /// 不会因为多了一个字段就换掉用户正在用的播放器。
  static PlayerKind fromName(String? name) {
    for (final PlayerKind kind in PlayerKind.values) {
      if (kind.name == name) {
        return kind;
      }
    }
    return PlayerKind.mpv;
  }
}
