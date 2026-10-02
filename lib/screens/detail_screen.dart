import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../services/mpv_launcher.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'detail/detail_backdrop.dart';
import 'detail/detail_episodes.dart';
import 'detail/detail_hero.dart';
import 'detail/detail_versions.dart';

/// 作品详情页：背景用海报 (降采样放大后压暗) 铺满，前景是海报 + 元信息 + 选集列表。
class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.seriesId});

  final String seriesId;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  int _versionIndex = 0;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final MediaSeries? series = state.seriesById(widget.seriesId);

    if (series == null) {
      return _MissingPane(onBack: () => Navigator.of(context).maybePop());
    }

    final int index = math.min(_versionIndex, series.versions.length - 1);
    final MediaEntry entry = series.versions[index];
    final List<MediaEpisode> episodes = entry.episodes;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: DetailBackdrop(
              coverPath: series.coverPath,
              title: series.title,
            ),
          ),
          Positioned.fill(
            child: CustomScrollView(
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                    child: Row(
                      children: <Widget>[
                        _CircleButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: '返回海报墙',
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
                    child: DetailHero(
                      series: series,
                      entry: entry,
                      onPlayAll: () =>
                          _play(context, state, series, episodes, null),
                    ),
                  ),
                ),
                if (series.versionCount > 1)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
                      child: VersionSelector(
                        series: series,
                        selected: index,
                        onSelect: (int value) =>
                            setState(() => _versionIndex = value),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 30, 28, 12),
                    child: EpisodeHeader(count: episodes.length, entry: entry),
                  ),
                ),
                if (episodes.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(28, 4, 28, 0),
                      child: _InlineNotice(text: '这个入口目录下没有找到可播放的视频文件。'),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 40),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 268,
                            mainAxisExtent: 58,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 10,
                          ),
                      delegate: SliverChildBuilderDelegate(
                        (BuildContext context, int i) => EpisodeTile(
                          key: ValueKey<String>('episode-$i'),
                          episode: episodes[i],
                          onTap: () => _play(
                            context,
                            state,
                            series,
                            <MediaEpisode>[episodes[i]],
                            episodes[i].label,
                          ),
                        ),
                        childCount: episodes.length,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _play(
    BuildContext context,
    AppState state,
    MediaSeries series,
    List<MediaEpisode> episodes,
    String? label,
  ) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final MpvLaunchResult result = await state.play(
      series,
      episodes,
      episodeLabel: label,
    );
    if (!result.ok && result.message != null) {
      messenger.showSnackBar(SnackBar(content: Text(result.message!)));
    }
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.35),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(icon, size: 19, color: AppTheme.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: AppTheme.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MissingPane extends StatelessWidget {
  const _MissingPane({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(
              Icons.search_off_rounded,
              size: 36,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(height: 14),
            const Text('找不到该作品，媒体库可能已重新扫描', style: TextStyle(fontSize: 13.5)),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onBack, child: const Text('返回海报墙')),
          ],
        ),
      ),
    );
  }
}
