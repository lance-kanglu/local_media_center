import 'package:flutter/material.dart';

import '../services/settings_store.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'page_layout.dart';
import 'settings/settings_scan_rules.dart';
import 'settings/settings_about_dialog.dart';
import 'settings/settings_home_stats.dart';
import 'settings/settings_libraries.dart';
import 'settings/settings_naming.dart';
import 'settings/settings_panel.dart';
import 'settings/settings_player.dart';
import 'settings/settings_sync.dart';
import 'settings/settings_tag_knowledge.dart';

/// 设置页：媒体库 + 首页统计 + 播放器 + 标签知识 + 命名规则 + 扫描规则 + 同步。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SettingsHeader(state: state),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                kPagePadding,
                22,
                kPagePadding,
                40,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (state.config.configNotice != null) ...<Widget>[
                        WarningText(text: state.config.configNotice!),
                        const SizedBox(height: 22),
                      ],
                      const LibrariesSection(),
                      const SizedBox(height: 22),
                      const HomeStatsSection(),
                      const SizedBox(height: 22),
                      const PlayerSection(),
                      const SizedBox(height: 22),
                      const TagKnowledgeSection(),
                      const SizedBox(height: 22),
                      const NamingRulesSection(),
                      const SizedBox(height: 22),
                      const ScanRulesSection(),
                      const SizedBox(height: 22),
                      // 同步放最后：前面几块都是「本机这些设置」，同步是跨设备的
                      // 一层，收口在这里。
                      const SyncSection(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 16, kPagePadding, 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: '返回海报墙',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 6),
          const Text(
            '设置',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              '配置路径：${SettingsStore().resolveFile().path}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          // 与各面板标题行的动作按钮 (「添加媒体库」/「验证」/「恢复默认」) 同一样式：
          // 裸文字 + 前置图标，不带描边 —— 设置页里只有主按钮 (「应用」/「移除」)
          // 才画底色与框。
          TextButton.icon(
            onPressed: state.library.scanning ? null : state.library.rescan,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(state.library.scanning ? '正在扫描. . .' : '重新扫描'),
          ),
          const SizedBox(width: 6),
          // 「关于」收在整行最右 (页面的右上角)，是同档里的静态信息入口：
          // 点击弹出软件名称与版本，见 AppInfo。
          TextButton.icon(
            onPressed: () => showAppAboutDialog(context),
            icon: const Icon(Icons.info_outline_rounded, size: 16),
            label: const Text('关于'),
          ),
        ],
      ),
    );
  }
}
