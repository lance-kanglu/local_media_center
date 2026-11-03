import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
class EpisodeTile extends StatelessWidget {
  const EpisodeTile({
    super.key,
    required this.episode,
    required this.onTap,
    this.watched = false,
    this.selected = false,
    this.onToggleWatched,
    this.onFocusChanged,
    this.focusNode,
  });

  final MediaEpisode episode;
  final VoidCallback onTap;

  /// 当前封面绑定的那一集 (见 `DetailScreen._selectedEpisodePath`)。
  ///
  /// 它与键盘焦点分开：焦点环只在键盘模式下画，Android 触摸端点封面条后
  /// `requestFocus()` 是真实焦点但没有可见反馈。这里让「当前封面 ↔ 选集」
  /// 也有同一圈琥珀金，双端看到的是同一件事。
  final bool selected;

  /// 用户是不是把这一集标成了「已看完」。
  ///
  /// 它只影响这一张卡片的样子 (常态压暗、序号换对勾)，不参与「该从哪一集续播」
  /// 的计算 —— 标记与续播是两条互不相交的路。
  final bool watched;

  /// 切换「已看完」 (右键 / E 键 / 长按)；为空时三种操作都不接。
  final VoidCallback? onToggleWatched;

  /// 键盘焦点变化时上报 (方向键移到这一集时主视觉也跟着换)。
  ///
  /// 悬停不上报：详情页的封面预览只认点击缩略图与键盘焦点，悬停只点亮卡片自己。
  final ValueChanged<bool>? onFocusChanged;

  /// 这一集的焦点节点。详情页持有它，点封面缩略图时把焦点落到对应的那一集上。
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final List<String> details = <String>[
      if (episode.subtitle.isNotEmpty) episode.subtitle,
      if (episode.sizeText != null) episode.sizeText!,
    ];

    return FocusableCard(
      // 选集卡片上「确认」与「播放」是同一件事：Enter 与空格都播这一集。
      onActivate: onTap,
      // 右键、E 键与长按是同一件事：切换「已看完」。触摸端没有右键，长按是
      // 它唯一的入口；那一下轻触觉是手势被识别到的即时反馈 (桌面端是空操作)。
      onToggle: onToggleWatched,
      onSecondaryActivate: onToggleWatched,
      onLongPress: onToggleWatched == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onToggleWatched!();
            },
      focusNode: focusNode,
      onFocusChanged: onFocusChanged,
      builder: (BuildContext context, bool hovered, bool focused) {
        // 焦点只由最上层那圈焦点环表达，卡片自身的底色与描边只跟着悬停走。
        final bool highlighted = hovered;
        // 已看完：**常态整体压暗**，悬停照常提亮 (压暗与提亮都画进颜色里，
        // 不开 Opacity 图层 —— 详情页一屏十几张卡片，每个 saveLayer 都是真金白银)。
        final bool dimmed = watched && !highlighted;
        final Color titleColor = dimmed
            ? AppTheme.textSecondary
            : AppTheme.textPrimary;
        final Color detailColor = dimmed
            ? AppTheme.textSecondary.withValues(alpha: 0.5)
            : AppTheme.textSecondary;
        return Stack(
          children: <Widget>[
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: highlighted
                    ? AppTheme.surfaceHigh
                    : (dimmed ? AppTheme.background : AppTheme.surface),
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
                          : Colors.white.withValues(
                              alpha: dimmed ? 0.03 : 0.05,
                            ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    // 没有集数时用场记板顶上：这里再画一次三角播放键，会和行尾那颗
                    // 播放图标重复，看不出这个位置在说什么。
                    // 已看完的换成对勾：压暗只是「暗」，说不出暗的原因，一个明确的
                    // 符号才让人一眼看出这是「已看完」而不是「不可用」。
                    child: _buildBadge(episode, highlighted),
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
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            color: titleColor,
                          ),
                        ),
                        if (details.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 3),
                          Text(
                            details.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: detailColor,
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
                            AppTheme.textSecondary.withValues(
                              alpha: watched ? 0.12 : 0.25,
                            ),
                            AppTheme.accent,
                            t,
                          ),
                        ),
                  ),
                ],
              ),
            ),
            if (focused || selected)
              Positioned.fill(child: FocusRing(radius: 8)),
          ],
        );
      },
    );
  }

  /// 左侧徽章：普通集数 / 场记板 / 已看完的对勾。
  Widget _buildBadge(MediaEpisode episode, bool highlighted) {
    if (watched) {
      return Icon(
        Icons.check_rounded,
        size: 18,
        color: highlighted
            ? AppTheme.accent
            : AppTheme.textSecondary.withValues(alpha: 0.7),
      );
    }
    final Color color = highlighted ? AppTheme.accent : AppTheme.textPrimary;
    if (episode.number == null) {
      return Icon(Icons.movie_creation_rounded, size: 18, color: color);
    }
    return Text(
      episode.number!,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
    );
  }
}
