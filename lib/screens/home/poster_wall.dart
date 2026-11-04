import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/media_entry.dart';
import '../../models/media_episode.dart';
import '../../models/resume_point.dart';
import '../../services/play_result.dart';
import '../../services/settings_store.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/poster_card.dart';
import '../detail_screen.dart';
import '../page_layout.dart';
import 'continue_watching.dart';

/// 海报墙上格子的宽度范围 (逻辑像素)，随窗口宽度自动增减列数时取这个区间。
///
/// [kPosterMaxTile] **不能超过** [AppTheme.posterWidth]：海报墙与详情页主视觉共用
/// 同一个封面解码宽度 (见 [AppTheme.coverCacheWidth])，格子一旦比详情页那张还宽，
/// 墙上的封面就会不够清晰。这条不变量由 test/transition_performance_test.dart 守着。
const double kPosterMinTile = 168;
const double kPosterMaxTile = 226;

/// 海报墙主体：可选的「继续观看」条 + 响应式海报网格。
class PosterWall extends StatelessWidget {
  const PosterWall({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final List<MediaSeries> series = state.catalog.visibleSeries;
    final List<RecentPlay> recent = state.player.recentPlays;

    if (series.isEmpty) {
      return _NoResultPane(
        query: state.catalog.query,
        onlyFavorites: state.catalog.onlyFavorites,
        // 扫描出错 (U 盘拔了、目录被删、权限被撤) 时不能只写「没有找到海报入口」——
        // 那像是在说库里真的没东西，而实际是这一轮根本没读成。
        scanFailed: state.library.scanError != null,
      );
    }

    // 续播点一次算完再分给各卡：逐张调 resumePointFor 等于一屏十几张海报把
    // watch_later 目录翻十几遍 (每轮都是同步 I/O)，见 [PlayerController.resumePointsFor]。
    final Map<String, ResumePoint?> resumes = state.player.resumePointsFor(
      series,
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 窗口极窄时也要保证列宽为正数。
        final double available = math.max(
          120,
          constraints.maxWidth - kPagePadding * 2,
        );
        // 目标海报宽度 [kPosterMinTile] ~ [kPosterMaxTile]，随窗口宽度自动增减列数。
        const double gap = 18;
        int columns = ((available + gap) / (kPosterMinTile + gap)).floor();
        columns = math.min(14, math.max(1, columns));
        double tile = (available - gap * (columns - 1)) / columns;
        if (tile > kPosterMaxTile) {
          tile = kPosterMaxTile;
        }

        // 海报 2:3，下方预留固定高度的文字区，保证每张卡片高度完全一致。
        const double textBlock = 66;
        final double mainAxisExtent = tile * 1.5 + textBlock;
        // 解码宽度由主题统一给出 (海报墙与详情页共用同一个值)，见 [AppTheme.coverCacheWidth]。
        final int cacheWidth = AppTheme.coverCacheWidth(context);

        return CustomScrollView(
          slivers: <Widget>[
            if (recent.isNotEmpty)
              SliverToBoxAdapter(child: ContinueWatching(entries: recent)),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                kPagePadding,
                16,
                kPagePadding,
                8,
              ),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 26,
                  crossAxisSpacing: gap,
                  mainAxisExtent: mainAxisExtent,
                ),
                delegate: SliverChildBuilderDelegate(
                  (BuildContext context, int index) => PosterCard(
                    key: ValueKey<String>('poster-${series[index].id}'),
                    series: series[index],
                    favorited: state.catalog.isFavorite(series[index].id),
                    // 一个入口目录的封面常常一集一张：墙上这张跟着续播点走，
                    // 与详情页进来时默认显示的那张是同一张 (Hero 起飞与落点一致)。
                    cover: series[index].coverForResume(
                      resumes[series[index].id],
                    ),
                    cacheWidth: cacheWidth,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            DetailScreen(seriesId: series[index].id),
                      ),
                    ),
                    onPlay: () => _playPreferred(context, state, series[index]),
                  ),
                  childCount: series.length,
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 28)),
          ],
        );
      },
    );
  }
}

/// 悬停播放按钮 (以及焦点在海报上按空格) 的行为：有续播点就从那一集接着看，
/// 否则从第一集开始。
///
/// 续播点由 [AppState.resumePointFor] 给出：连播播到第几集只有 mpv 的 watch_later
/// 知道，所以这里不能只看应用自己的播放记录 (它记的是起播那一集)。
Future<void> _playPreferred(
  BuildContext context,
  AppState state,
  MediaSeries series,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  final ResumePoint? resume = state.player.resumePointFor(series);
  if (resume != null) {
    final PlayResult resumed = await state.player.playFrom(series, resume);
    if (!context.mounted) {
      return;
    }
    if (!resumed.ok && resumed.message != null) {
      messenger.showSnackBar(SnackBar(content: Text(resumed.message!)));
    }
    return;
  }

  final MediaEntry primary = series.primary;
  final MediaEpisode? first = primary.episodes.isEmpty
      ? null
      : primary.episodes.first;
  if (first == null) {
    messenger.showSnackBar(const SnackBar(content: Text('该入口下没有找到视频文件')));
    return;
  }

  final PlayResult result = await state.player.play(series, <MediaEpisode>[
    first,
  ], episodeLabel: first.label);
  if (!context.mounted) {
    return;
  }
  if (!result.ok && result.message != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.message!)));
  }
}

class _NoResultPane extends StatelessWidget {
  const _NoResultPane({
    required this.query,
    this.onlyFavorites = false,
    this.scanFailed = false,
  });

  final String query;

  /// 「只看收藏」开着却没有收藏时的空态，文案与「搜不到」不同。
  final bool onlyFavorites;

  /// 最近一轮扫描有库没读成 (见 `LibraryController.scanError`)。
  final bool scanFailed;

  @override
  Widget build(BuildContext context) {
    final bool searching = query.trim().isNotEmpty;
    final bool emptyFavorites = onlyFavorites && !searching;
    final bool failed = scanFailed && !searching && !emptyFavorites;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            failed
                ? Icons.folder_off_rounded
                : emptyFavorites
                ? Icons.star_border_rounded
                : searching
                ? Icons.search_off_rounded
                : Icons.image_not_supported_outlined,
            size: 40,
            color: failed ? AppTheme.errorColor : AppTheme.textSecondary,
          ),
          const SizedBox(height: 16),
          Text(
            failed
                ? '媒体库现在读不了'
                : emptyFavorites
                ? '还没有收藏的作品'
                : searching
                ? '没有匹配「$query」的作品'
                : '没有找到任何海报入口',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: 420,
            child: Text(
              failed
                  ? '原因见上方提示。插好 U 盘 / SD 卡、恢复「所有文件访问」权限或把目录改回来，'
                        '然后点右上角的「重新扫描」(或切到别的应用再切回来) 即可。'
                  : emptyFavorites
                  ? '进详情页点「收藏」，收藏的作品会出现在这里。'
                  : '请确认媒体库目录下的子文件夹里直接含有 Thumbs 文件夹，且 Thumbs 下有 Cover 图片。',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                height: 1.6,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
