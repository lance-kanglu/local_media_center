import 'package:flutter/material.dart';

import '../../models/media_cover.dart';
import '../../models/media_entry.dart';
import '../../models/resume_point.dart';
import '../../services/settings_store.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/focus_ring.dart';
import '../../widgets/focusable_card.dart';
import '../../widgets/media_image.dart';
import '../detail_screen.dart';
import '../page_layout.dart';

/// 「继续观看」横条。
class ContinueWatching extends StatelessWidget {
  const ContinueWatching({super.key, required this.entries});

  final List<RecentPlay> entries;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    // 续播点一次算完 (逐条调 resumePointFor 是逐条一轮目录指纹，
    // 见 [PlayerController.resumePointsFor])。
    final Map<String, ResumePoint?> resumes = state.player.resumePointsFor(
      <MediaSeries>[
        for (final RecentPlay item in entries)
          ?state.catalog.seriesById(item.seriesKey),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 18, kPagePadding, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.history_rounded,
                size: 15,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 8),
              const Text(
                '继续观看',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton(
                onPressed: state.player.clearRecent,
                child: const Text('清空记录'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 78,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entries.length,
              separatorBuilder: (BuildContext context, int index) =>
                  const SizedBox(width: 10),
              itemBuilder: (BuildContext context, int index) {
                final RecentPlay item = entries[index];
                final MediaSeries? series = state.catalog.seriesById(
                  item.seriesKey,
                );
                // 封面与集名都跟「续播点」走 (与海报墙 / 详情页进来时同一张)：
                // watch_later 指向哪一集就用哪一集的封面与集名。播放记录只记得
                // 起播那一集，弹弹 play / 系统默认档没有 watch_later 时才轮到它。
                final ResumePoint? resume = resumes[series?.id];
                final MediaCover? cover =
                    series?.coverForResume(resume) ?? series?.cover;
                return _RecentCard(
                  entry: item,
                  episodeLabel: resume?.episode.label ?? item.episodeLabel,
                  coverPath: cover?.path,
                  coverAspectRatio: cover?.aspectRatio,
                  onRemove: () => state.player.removeRecent(item),
                  onTap: series == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DetailScreen(seriesId: series.id),
                          ),
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条「继续观看」记录：封面 + 作品名 + 续播那一集，右上角一颗悬停才露面的小叉。
class _RecentCard extends StatefulWidget {
  const _RecentCard({
    required this.entry,
    required this.episodeLabel,
    required this.coverPath,
    this.coverAspectRatio,
    this.onRemove,
    this.onTap,
  });

  final RecentPlay entry;

  /// 卡片上那一行集名：续播点所在的那一集 (见 [ResumePoint])，没有续播点时
  /// 退回播放记录里起播那一集。
  final String episodeLabel;
  final String? coverPath;

  /// 封面的宽高比，用来决定缩略图从哪一侧裁切 (见 [AppTheme.coverAlignment])。
  final double? coverAspectRatio;

  /// 单独删掉这一条记录 (右上角悬停出现的小叉)；为空时不画那颗叉。
  final VoidCallback? onRemove;

  final VoidCallback? onTap;

  @override
  State<_RecentCard> createState() => _RecentCardState();
}

class _RecentCardState extends State<_RecentCard> {
  /// 鼠标是否停在这张卡上，只用来决定右上角的小叉露不露面。
  ///
  /// 为什么不复用 [FocusableCard] 报上来的悬停：那一份只对「点得开」的记录上报
  /// (`FocusableActionDetector` 的 enabled)，而小叉得连僵尸记录也能用 —— 库被移除
  /// 或目录改名之后记录还在，那张卡既点不开也不亮，但必须让人能把它单独删掉。
  /// 卡片自己的底色高亮仍然跟着 `FocusableCard` 的悬停走，两者互不影响。
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    final VoidCallback? onRemove = widget.onRemove;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: FocusableCard(
        onActivate: widget.onTap,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        builder: (BuildContext context, bool hovered, bool focused) {
          // 焦点只由焦点环表达，卡片自身的底色与描边只跟着悬停走。
          final bool highlighted = enabled && hovered;
          return Stack(
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 130),
                width: 208,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: highlighted ? AppTheme.surfaceHigh : AppTheme.surface,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: highlighted
                        ? AppTheme.accent.withValues(alpha: 0.5)
                        : AppTheme.divider,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        width: 38,
                        height: 58,
                        child: MediaImage(
                          path: widget.coverPath,
                          label: widget.entry.title,
                          // 缩略图比海报更窄，横向封面这里也是右对齐，免得只看得到中间。
                          alignment: AppTheme.coverAlignment(
                            widget.coverAspectRatio,
                          ),
                          cacheWidth: AppTheme.recentThumbCacheWidth,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            widget.entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            widget.episodeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.accent,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (focused) Positioned.fill(child: FocusRing(radius: 8)),
              // 悬停才露出小叉：常态下这条横条与以前一模一样，鼠标停上来才有
              // 「这一条可以单独拿掉」的余地 (清空记录在标题行上，管的是全部)。
              if (_hovered && onRemove != null)
                Positioned(
                  top: 3,
                  right: 3,
                  child: _RemoveRecent(onTap: onRemove),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 卡片右上角那颗「拿掉这一条」的小叉。
///
/// 常态是次级灰 (它只是「这一条可以单独拿掉」的提示)，鼠标压到它身上才变红 ——
/// 这套配色里红只有一处来源 [AppTheme.errorColor]，含义是「这么按会丢东西」，
/// 与出错图标 / 原因文字共用同一支，别再手写一个十六进制。
///
/// 点击必须由它自己吃掉，别冒泡成「打开这部作品」：它与卡片本体在同一场指针竞技
/// 里，内层 [GestureDetector] 先到先得 (与 `TagChip` 的小叉同一条)。
class _RemoveRecent extends StatefulWidget {
  const _RemoveRecent({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_RemoveRecent> createState() => _RemoveRecentState();
}

class _RemoveRecentState extends State<_RemoveRecent> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '从「继续观看」里移除',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: _hovered
                  ? AppTheme.errorColor.withValues(alpha: 0.2)
                  : AppTheme.surfaceHover,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.close_rounded,
              size: 13,
              color: _hovered ? AppTheme.errorColor : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
