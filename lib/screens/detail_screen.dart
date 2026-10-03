import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/media_cover.dart';
import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/resume_point.dart';
import '../services/cover_backdrop.dart';
import '../services/image_decode_switch.dart';
import '../services/mpv_launcher.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'detail/detail_backdrop.dart';
import 'detail/detail_covers.dart';
import 'detail/detail_episodes.dart';
import 'detail/detail_hero.dart';
import 'detail/detail_versions.dart';

/// 作品详情页：背景用海报 (降采样放大后压暗) 铺满，前景是海报 + 元信息 + 选集列表。
///
/// 一个入口目录的封面常常一集一张 (见 `MediaEntry.covers`)，所以这一页有「当前封面」
/// 这个概念：悬停或键盘聚焦哪一集，左侧主视觉与整页背景就换成那一集的封面，封面条上
/// 对应的那张同时点亮。指针离开选集区就回到默认那张 —— 也就是续播点那一集，
/// 与海报墙上那张海报是同一张，`Hero` 起飞与落点因此对得上。
class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.seriesId});

  final String seriesId;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  /// 用户手动选过的版本；为空时跟随续播点 (没续播点就是第一个版本)。
  ///
  /// 用「没选过」而不是「默认 0」：上次看的是 HEVC 版时，进来就该停在 HEVC 版，
  /// 而不是每次都被重置回第一个版本。
  int? _pickedVersion;

  /// 鼠标正悬停的那张封面序号 (选集卡片与封面条共用)。
  int? _hoveredCover;

  /// 键盘焦点所在的那张封面序号。
  int? _focusedCover;

  /// 选集网格的 key：点封面条时靠它拿到 `RenderSliverGrid`，算要滚到哪一行。
  final GlobalKey _gridKey = GlobalKey();

  /// 已经预热过封面的版本 (`系列 id#版本序号`)。
  String? _prefetchedVersion;

  /// 页面滚动控制器，给「点封面条跳到对应集」用。
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final MediaSeries? series = state.seriesById(widget.seriesId);

    if (series == null) {
      return _MissingPane(onBack: () => Navigator.of(context).maybePop());
    }

    final ResumePoint? resume = state.resumePointFor(series);
    final int index = math.min(
      _pickedVersion ?? resume?.versionIndex ?? 0,
      series.versions.length - 1,
    );
    final MediaEntry entry = series.versions[index];
    final List<MediaEpisode> episodes = entry.episodes;
    // 续播点只对「它自己那个版本」有意义：用户切到别的版本后，那一版的续播点
    // 未必是它，此时主按钮回到「播放全部」。
    final ResumePoint? resumeHere =
        resume != null && resume.versionIndex == index ? resume : null;

    // 这一版默认显示哪一张封面：续播点那一集对应的那张，没有续播点就是第一张。
    final int defaultCover =
        entry.coverIndexForEpisode(_defaultEpisodeIndex(entry, resumeHere)) ??
        0;
    final int currentCover = _currentCoverIndex(entry, defaultCover);
    final MediaCover? cover = entry.covers.isEmpty
        ? null
        : entry.covers[currentCover];
    _prefetchCovers(series, index, entry);

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: <Widget>[
          Positioned.fill(child: DetailBackdrop(coverPath: cover?.path)),
          Positioned.fill(
            child: CustomScrollView(
              controller: _scrollController,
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
                      cover: cover,
                      onPlayAll: () =>
                          _play(context, state, series, episodes, null),
                      resume: resumeHere,
                      onResume: resumeHere == null
                          ? null
                          : () => _resume(context, state, series, resumeHere),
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
                        onSelect: (int value) => setState(() {
                          _pickedVersion = value;
                          // 换了版本，悬停 / 聚焦算出来的封面序号不再对应当前这一版。
                          _hoveredCover = null;
                          _focusedCover = null;
                        }),
                      ),
                    ),
                  ),
                if (entry.covers.length > 1)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
                      child: CoverStrip(
                        entry: entry,
                        activeIndex: currentCover,
                        onHover: (int? value) => _setHovered(value, true),
                        onTap: (int coverIndex) => _scrollToEpisode(
                          entry.firstEpisodeOfCover(coverIndex),
                        ),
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
                      key: _gridKey,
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
                          onHoverChanged: (bool hovered) => _setHovered(
                            entry.coverIndexForEpisode(i),
                            hovered,
                          ),
                          onFocusChanged: (bool focused) => _setFocused(
                            entry.coverIndexForEpisode(i),
                            focused,
                          ),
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

  /// 这一版默认停在第几集：续播点那一集，没有续播点就是第一集。
  static int _defaultEpisodeIndex(MediaEntry entry, ResumePoint? resumeHere) {
    final ResumePoint? resume = resumeHere;
    if (resume == null) {
      return 0;
    }
    final int index = entry.episodes.indexWhere(
      (MediaEpisode episode) => episode.path == resume.episode.path,
    );
    return index < 0 ? 0 : index;
  }

  /// 当前该显示第几张封面：悬停的 > 有键盘焦点的 > 默认那张。
  ///
  /// 悬停与焦点都要，是因为两种操作各有一套：鼠标进出一张卡片只改前一个，方向键把
  /// 焦点移过来只改后一个。指针离开选集区 (或焦点移走) 就回落到默认那张，于是按返回
  /// 时主视觉与海报墙上那张又是同一张，`Hero` 飞行不必中途换图。
  int _currentCoverIndex(MediaEntry entry, int defaultCover) {
    final int? wanted = _hoveredCover ?? _focusedCover;
    if (entry.covers.isEmpty) {
      return 0;
    }
    return (wanted ?? defaultCover).clamp(0, entry.covers.length - 1);
  }

  void _setHovered(int? coverIndex, bool on) {
    final int? next = on ? coverIndex : null;
    if (_hoveredCover == next) {
      return;
    }
    setState(() => _hoveredCover = next);
  }

  void _setFocused(int? coverIndex, bool on) {
    final int? next = on ? coverIndex : null;
    if (_focusedCover == next) {
      return;
    }
    setState(() => _focusedCover = next);
  }

  /// 把这一版的封面挨个预热好 (只做一次)：之后悬停哪一集切背景都直接命中缓存。
  ///
  /// 在 build 里起这一次副作用是故意的 —— 预热是幂等的后台 I/O，不参与绘制；
  /// 放进 `initState` 反而要在这里再算一遍「当前是哪一版」。
  ///
  /// **推迟到转场之后再烤**：详情页是淡入进来的，十来张封面各要读盘 + 解码 + 模糊，
  /// 正好压在转场那几帧上会白白抢主线程。晚 400 ms 开始，逐张串行烤，看得见的帧
  /// 已经画完了；真等到用户悬停时才烤也不会出错，只是那一下背景换得稍晚。
  void _prefetchCovers(MediaSeries series, int versionIndex, MediaEntry entry) {
    final String key = '${series.id}#$versionIndex';
    if (_prefetchedVersion == key) {
      return;
    }
    _prefetchedVersion = key;
    // 测试里关掉了图片解码 (`debugSkipMediaImageLoading`)，烤背景这件事整个不成立：
    // 连那个延时都不要挂 —— 测试结束时悬着的 Timer 会让整个 isolate 连同后面所有
    // 用例一起报 `did not complete`，与「不被等待的真实异步 I/O」是同一类坑。
    if (debugSkipMediaImageLoading || entry.covers.length < 2) {
      return;
    }
    final List<String> paths = <String>[
      for (final MediaCover item in entry.covers) item.path,
    ];
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        return CoverBackdropLoader.prefetchAll(paths);
      }),
    );
  }

  /// 点封面条上的某一张：把选集网格滚到它覆盖的第一集。
  ///
  /// 用网格自己的渲染对象算目标偏移，而不是给每张卡片挂 `GlobalKey` 再
  /// `Scrollable.ensureVisible`：网格是懒构建的，要跳的那一集多半还没上树
  /// (context 为 null)，`ensureVisible` 会静默不动。`precedingScrollExtent` 是这一行
  /// sliver 在滚动内容里的起点，行高与列数由网格自己的布局给出，与窗口宽度无关。
  void _scrollToEpisode(int? episodeIndex) {
    if (episodeIndex == null || !_scrollController.hasClients) {
      return;
    }
    final RenderObject? render = _gridKey.currentContext?.findRenderObject();
    if (render is! RenderSliverGrid) {
      return;
    }
    final SliverGridLayout layout = render.gridDelegate.getLayout(
      render.constraints,
    );
    if (layout is! SliverGridRegularTileLayout) {
      return;
    }
    final ScrollPosition position = _scrollController.position;
    final int row = episodeIndex ~/ layout.crossAxisCount;
    final double target =
        render.constraints.precedingScrollExtent + row * layout.mainAxisStride;
    _scrollController.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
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

  /// 「续播 第 N 集」：从续播点那一集起连播。
  Future<void> _resume(
    BuildContext context,
    AppState state,
    MediaSeries series,
    ResumePoint resume,
  ) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final MpvLaunchResult result = await state.playFrom(series, resume);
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
                fontSize: 13,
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
            const Text('找不到该作品，媒体库可能已重新扫描', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onBack, child: const Text('返回海报墙')),
          ],
        ),
      ),
    );
  }
}
