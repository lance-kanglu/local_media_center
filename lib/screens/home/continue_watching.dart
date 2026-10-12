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

class _RecentCard extends StatefulWidget {
  const _RecentCard({
    required this.entry,
    required this.episodeLabel,
    required this.coverPath,
    this.coverAspectRatio,
    this.onTap,
  });

  final RecentPlay entry;

  /// 卡片上那一行集名：续播点所在的那一集 (见 [ResumePoint])，没有续播点时
  /// 退回播放记录里起播那一集。
  final String episodeLabel;
  final String? coverPath;

  /// 封面的宽高比，用来决定缩略图从哪一侧裁切 (见 [AppTheme.coverAlignment])。
  final double? coverAspectRatio;

  final VoidCallback? onTap;

  @override
  State<_RecentCard> createState() => _RecentCardState();
}

class _RecentCardState extends State<_RecentCard> {
  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    return FocusableCard(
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
                        cacheWidth: 120,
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
          ],
        );
      },
    );
  }
}
