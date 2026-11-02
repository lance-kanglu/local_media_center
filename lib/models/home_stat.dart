/// 首页顶部工具条里的统计项。
///
/// 枚举的声明顺序就是首页那一行的显示顺序，也是设置页「首页统计」卡片里开关的
/// 排列顺序 —— 这个顺序刻意不可调整，两边都以 [values] 为准，别再各写一份顺序。
enum HomeStat {
  series('作品数'),
  entries('海报入口'),
  scanElapsed('扫描用时'),
  newEntries('新增入口');

  const HomeStat(this.label);

  /// 设置页里这一项的开关标题。
  final String label;
}
