import 'package:flutter/material.dart';

import '../../models/media_entry.dart';
import '../../models/media_episode.dart';
import '../../theme/app_theme.dart';
import '../../widgets/focus_ring.dart';
import '../../widgets/focusable_card.dart';
import 'section_title.dart';

/// 选集区块的表头：集数与合计体积。
class EpisodeHeader extends StatelessWidget {
  const EpisodeHeader({super.key, required this.count, required this.entry});

  final int count;
  final MediaEntry entry;

  @override
  Widget build(BuildContext context) {
    final int totalBytes = entry.episodes.fold(
      0,
      (int sum, MediaEpisode episode) => sum + episode.sizeBytes,
    );
    return Row(
      children: <Widget>[
        const SectionTitle(icon: Icons.grid_view_rounded, text: '选集'),
        const SizedBox(width: 10),
        Text(
          '$count 集',
          style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
        ),
        const Spacer(),
        if (totalBytes > 0)
          Text(
            '合计 ${_humanSize(totalBytes)}',
            style: const TextStyle(
              fontSize: 11.5,
              color: AppTheme.textSecondary,
            ),
          ),
      ],
    );
  }

  static String _humanSize(int bytes) {
    const List<String> units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    double value = bytes.toDouble();
    int unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }
}

/// 单集卡片。
class EpisodeTile extends StatefulWidget {
  const EpisodeTile({
    super.key,
    required this.episode,
    required this.onTap,
    this.onHoverChanged,
    this.onFocusChanged,
    this.focusNode,
  });

  final MediaEpisode episode;
  final VoidCallback onTap;

  /// 悬停状态变化时上报：详情页据此把主视觉与整页背景换成这一集的封面。
  final ValueChanged<bool>? onHoverChanged;

  /// 键盘焦点变化时上报 (方向键移到这一集时主视觉也跟着换)。
  final ValueChanged<bool>? onFocusChanged;

  /// 这一集的焦点节点。详情页持有它，点封面缩略图时把焦点落到对应的那一集上。
  final FocusNode? focusNode;

  @override
  State<EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<EpisodeTile> {
  @override
  Widget build(BuildContext context) {
    final MediaEpisode episode = widget.episode;
    final List<String> details = <String>[
      if (episode.subtitle.isNotEmpty) episode.subtitle,
      if (episode.sizeText != null) episode.sizeText!,
    ];

    return FocusableCard(
      // 选集卡片上「确认」与「播放」是同一件事：Enter 与空格都播这一集。
      onActivate: widget.onTap,
      focusNode: widget.focusNode,
      onHoverChanged: widget.onHoverChanged,
      onFocusChanged: widget.onFocusChanged,
      builder: (BuildContext context, bool hovered, bool focused) {
        // 焦点只由最上层那圈焦点环表达，卡片自身的底色与描边只跟着悬停走。
        final bool highlighted = hovered;
        return Stack(
          children: <Widget>[
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: highlighted ? AppTheme.surfaceHigh : AppTheme.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: highlighted
                      ? AppTheme.accent.withValues(alpha: 0.65)
                      : AppTheme.divider,
                ),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: highlighted
                          ? AppTheme.accent.withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    // 没有集数时用场记板顶上：这里再画一次三角播放键，会和行尾那颗
                    // 播放图标重复，看不出这个位置在说什么。
                    child: episode.number == null
                        ? Icon(
                            Icons.movie_creation_rounded,
                            size: 18,
                            color: highlighted
                                ? AppTheme.accent
                                : AppTheme.textPrimary,
                          )
                        : Text(
                            episode.number!,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: highlighted
                                  ? AppTheme.accent
                                  : AppTheme.textPrimary,
                            ),
                          ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          episode.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, height: 1.2),
                        ),
                        if (details.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 3),
                          Text(
                            details.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  // 半透明的播放图标直接把 alpha 画进颜色里，不要用 `AnimatedOpacity`：
                  // 0.25 的不透明度会给这一行开一个离屏图层 (saveLayer)，一屏十几张卡片
                  // 就是十几个 —— 转场开头那次整屏快照要逐个合成它们。
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: highlighted ? 1 : 0),
                    duration: const Duration(milliseconds: 120),
                    builder: (BuildContext context, double t, Widget? child) =>
                        Icon(
                          Icons.play_circle_fill_rounded,
                          size: 19,
                          color: Color.lerp(
                            AppTheme.textSecondary.withValues(alpha: 0.25),
                            AppTheme.accent,
                            t,
                          ),
                        ),
                  ),
                ],
              ),
            ),
            if (focused) Positioned.fill(child: FocusRing(radius: 8)),
          ],
        );
      },
    );
  }
}
