import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/picker_actions.dart';
import '../page_layout.dart';
import '../settings_screen.dart';

/// 引导页两个动作按钮共用的图标尺寸。
///
/// 与详情页那三个操作按钮同一条教训：按钮高度 =「图标与文字里更高的那个」+ 同一份
/// 上下内边距，「选择文件夹」的图标原本是 18、「打开设置」是 17，两个按钮并排就高矮
/// 差 1 个逻辑像素。统一到 18 之后两个图标都不高于文字行高，高度只由同一份内边距与
/// 行高决定，永远相等 (见 `detail_hero.dart` 的 `_kHeroActionIconSize`)。
const double _kWelcomeActionIconSize = 18;

/// 还没配置媒体库时的引导页。
class WelcomePane extends StatelessWidget {
  const WelcomePane({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final bool mpvReady = state.player.mpvExecutable != null;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(kPagePadding),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.all(30),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.video_library_rounded,
                        color: AppTheme.accent,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Text(
                        '添加你的第一个媒体库',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  '指定一个本地文件夹，程序会遍历它下面的所有子文件夹，'
                  '把「直接含有 Thumbs 文件夹」的目录当作一个海报入口，'
                  '海报取该 Thumbs 文件夹里的 Cover 图片，视频取同目录下的视频文件。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.75,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
                const _RuleLine(
                  icon: Icons.image_outlined,
                  text: r'封面：<入口目录>\Thumbs\Cover.jpg (找不到 Cover 时退回其它图片)',
                ),
                const _RuleLine(
                  icon: Icons.play_circle_outline_rounded,
                  text: r'视频：<入口目录>\*.mkv / *.mp4 ... (再下探一层子目录)',
                ),
                const _RuleLine(
                  icon: Icons.label_outline_rounded,
                  text: r'元数据：从目录名推断，如 [1995.10] 标题 [制作组][规格][语言]',
                ),
                const SizedBox(height: 22),
                Row(
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: () => pickAndAddLibrary(context),
                      icon: const Icon(
                        Icons.add_rounded,
                        size: _kWelcomeActionIconSize,
                      ),
                      label: const Text('选择文件夹'),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      ),
                      icon: const Icon(
                        Icons.settings_outlined,
                        size: _kWelcomeActionIconSize,
                      ),
                      label: const Text('打开设置'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    Icon(
                      mpvReady
                          ? Icons.check_circle_rounded
                          : Icons.warning_amber_rounded,
                      size: 15,
                      color: mpvReady
                          ? const Color(0xFF6FCF97)
                          : AppTheme.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        mpvReady
                            ? '已找到 mpv：${state.player.mpvExecutable}'
                            : '未找到 mpv，播放前请在设置里指定 mpv.exe 的路径',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RuleLine extends StatelessWidget {
  const _RuleLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 15, color: AppTheme.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
