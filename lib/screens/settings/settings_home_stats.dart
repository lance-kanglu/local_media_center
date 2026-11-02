import 'package:flutter/material.dart';

import '../../models/home_stat.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import 'settings_panel.dart';
import 'settings_switch_row.dart';

/// 设置页的「首页统计」面板：控制首页顶部工具条那行统计显示哪几项。
///
/// 四项的先后顺序由 [HomeStat.values] 固定，不能调整；四颗开关彼此独立，
/// 允许全开，也允许全关 (全关时首页那一行不画任何统计)。
class HomeStatsSection extends StatelessWidget {
  const HomeStatsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final Set<HomeStat> hidden = state.config.settings.hiddenHomeStats;

    return SettingsPanel(
      title: '首页统计',
      icon: Icons.analytics_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '控制首页顶部那行统计显示哪几项。顺序固定，不能调整。',
            style: TextStyle(
              fontSize: 13,
              height: 1.7,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          for (final HomeStat stat in HomeStat.values)
            SettingsSwitchRow(
              key: ValueKey<String>('home-stat-row-${stat.name}'),
              title: stat.label,
              description: _descriptionOf(stat),
              value: !hidden.contains(stat),
              switchKey: ValueKey<String>('home-stat-${stat.name}'),
              onChanged: (bool value) =>
                  state.catalog.setHomeStatVisible(stat, value),
            ),
        ],
      ),
    );
  }

  /// 每项统计的一句话解释，与首页那一行同一套口径。
  static String _descriptionOf(HomeStat stat) => switch (stat) {
    HomeStat.series => '当前搜索、媒体库与收藏筛选之后，墙上展示的作品数。',
    HomeStat.entries => '所有启用媒体库里直接含 Thumbs 文件夹的入口总数。',
    HomeStat.scanElapsed => '最近一次扫描从遍历目录到出报告花的时间。',
    HomeStat.newEntries => '这次扫描里新解析 (没有复用) 的入口数，也就是新增的入口。',
  };
}
