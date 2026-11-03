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
import '../services/play_result.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../state/watched_controller.dart';
import '../theme/app_theme.dart';
import '../utils/app_platform.dart';
import 'detail/detail_backdrop.dart';
import 'detail/detail_covers.dart';
import 'detail/detail_episodes.dart';
import 'detail/detail_hero.dart';
import 'detail/detail_versions.dart';

/// 作品详情页：背景用海报 (降采样放大后压暗) 铺满，前景是海报 + 元信息 + 选集列表。
///
/// 一个入口目录的封面常常一集一张 (见 `MediaEntry.covers`)，所以这一页有「当前封面」
/// 这个概念：点封面条上的缩略图或键盘聚焦哪一集，左侧主视觉与整页背景就换成那一集
/// 的封面，封面条上对应的那张同时点亮；悬停不参与切换。焦点离开后预览停在原处
/// (不回落)，没人点过也没聚焦过时才是默认那张 —— 也就是续播点那一集，与海报墙上
/// 那张海报是同一张，`Hero` 起飞与落点因此对得上。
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

  /// 预览停在哪一张封面：点击的缩略图或键盘焦点**最后指向**的那一张。
  ///
  /// **离开不回落**，这是刻意的：键盘焦点从一张选集卡片移到别处再回来，若中途回落
  /// 默认那张，预览就会闪 (默认 → 目标)。点击与焦点共用这一个字段，谁后动谁说了算；
  /// 悬停不参与切换 (v1.21 起) —— 光标扫过选集区不再连带换整页背景。
  int? _pointedCover;

  /// 当前封面绑定的那一集 (它覆盖的第一集)，用来给选集卡片画一圈选中态。
  ///
  /// 它和键盘焦点是两笔账：焦点环只在 `FocusManager.highlightMode` 为
  /// traditional 时画，Android 触摸端点封面条后 `requestFocus()` 虽然落上去了，
  /// 却没有任何可见反馈。这里显式记「当前封面 ↔ 哪一集」，双端画同一圈琥珀金；
  /// 键盘聚焦某一集时也同步过来，同一位置只画一圈。
  String? _selectedEpisodePath;

  /// 选集网格的 key：点封面条时靠它拿到 `RenderSliverGrid`，算要滚到哪一行。
  final GlobalKey _gridKey = GlobalKey();

  /// 每一集的焦点节点，按集身份 (文件路径) 持有。
  ///
  /// 点封面缩略图是「定位到这几集」：滚到位之后再把焦点落到那一集上，键盘接着从那儿走。
  /// 节点只增不减、页面销毁时统一 dispose —— 换版本时集数会变，若在 build 里销毁多余的
  /// 节点，那些还挂在旧卡片上的节点会在同一帧里被用到，抛「used after being disposed」。
  ///
  /// 按路径而不是下标：切版本后同一个下标是另一集，按下标接盘会把焦点与预览
  /// 接到不相干的集上 (v1.22 之前选集卡片的 key 也踩过同一形态)。
  final Map<String, FocusNode> _episodeFocusNodes = <String, FocusNode>{};

  /// 已经预热过封面的版本 (`系列 id#版本序号`)。
  String? _prefetchedVersion;

  /// 触摸端「长按标记已看完」的提示是否已经检查过。
  ///
  /// 只处理一次，避免每次 build 都排一个 post-frame 回调；它与配置里的
  /// `watchedHintShown` 是两笔账：后者决定「弹没弹过」，这里只保证本次详情页
  /// 不重复检查。
  bool _watchedHintChecked = false;

  /// 页面滚动控制器，给「点封面条跳到对应集」用。
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_handleHighlightMode);
  }

  /// 高亮模式切到触摸 (鼠标 / 手指按下) 时收走选集选中环。
  ///
  /// 与焦点环同一条时间线：用户一旦改用指针，上一次封面点击留下的选中环就不该
  /// 还亮着；点封面本身会先经过这里，再由 `onTap` 重新设回目标集。
  void _handleHighlightMode(FocusHighlightMode mode) {
    if (mode == FocusHighlightMode.touch) {
      _clearSelectedEpisode();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_handleHighlightMode);
    for (final FocusNode node in _episodeFocusNodes.values) {
      node.dispose();
    }
    _scrollController.dispose();
    super.dispose();
  }

  /// 触摸端第一次真正看到选集时，弹一次「长按可标记已看完」。
  ///
  /// 桌面端有右键与 E 键，不弹 (这条提示教的是触摸手势)。提示是否弹过记在配置
  /// 里，弹的当下就记账 —— 用户看完这条提示再进出详情页不会再看到第二次。
  /// 没有选集可长按的页面不弹也不记账，留给下一次真正有选集的详情页。
  void _maybeShowWatchedHint(AppState state, MediaSeries series) {
    if (_watchedHintChecked) {
      return;
    }
    if (!AppPlatform.isAndroid || state.watched.hintShown) {
      _watchedHintChecked = true;
      return;
    }
    if (series.versions.every((MediaEntry entry) => entry.episodes.isEmpty)) {
      return;
    }
    _watchedHintChecked = true;
    // 首帧后弹：这时 ScaffoldMessenger 才挂好，SnackBar 也有地方落。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(state.watched.markHintShown());
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('长按选集可标记「已看完」')));
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final MediaSeries? series = state.catalog.seriesById(widget.seriesId);

    if (series == null) {
      return _MissingPane(onBack: () => Navigator.of(context).maybePop());
    }

    final ResumePoint? resume = state.player.resumePointFor(series);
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
    // 这一版一张封面都没有时退回主版本的那张：Hero 海报 (DetailHero 里
    // `cover ?? series.cover`) 与背景必须同源，背景自己判空就会画出
    // 「海报有图、背景空着」的两截。
    final MediaCover? cover = entry.covers.isEmpty
        ? series.cover
        : entry.covers[currentCover];
    _prefetchCovers(series, index, entry);

    // 「已看完」标记：把这一版还没算过指纹的集数排进后台队列，算完通知重画。
    // 一条标记都没有时它直接返回，不读盘 —— 没用这个功能的用户零成本。
    state.watched.prefetch(episodes);

    _maybeShowWatchedHint(state, series);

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
                      isFavorite: state.catalog.isFavorite(series.id),
                      onToggleFavorite: () =>
                          state.catalog.toggleFavorite(series.id),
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
                          // 换了版本，指过的那张封面序号不再对应当前这一版。
                          _pointedCover = null;
                          _selectedEpisodePath = null;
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
                        // 点缩略图：先把预览换成这张 (点按不产生键盘焦点上报，要立刻换)，
                        // 再把「当前封面 ↔ 选集」的选中态落到它覆盖的第一集；随后滚过去
                        // 并请求焦点，键盘接着从那儿走。
                        onTap: (int coverIndex) {
                          final int? first = entry.firstEpisodeOfCover(
                            coverIndex,
                          );
                          if (first != null && first < episodes.length) {
                            _selectEpisode(coverIndex, episodes[first].path);
                          } else {
                            _pointAt(coverIndex);
                          }
                          _scrollToEpisode(episodes, first);
                        },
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
                          // 按集身份而不是下标：换版本后第 i 格是另一集，按下标
                          // 接盘会把悬停态、播放图标动画与焦点一起交给它。
                          key: ValueKey<String>(episodes[i].path),
                          episode: episodes[i],
                          watched: state.watched.isWatched(episodes[i]),
                          selected: _selectedEpisodePath == episodes[i].path,
                          onToggleWatched: () => _toggleWatched(
                            context,
                            state,
                            series,
                            episodes[i],
                          ),
                          focusNode: _focusNodeFor(episodes[i]),
                          onFocusChanged: (bool focused) {
                            // 没有封面的入口给 null：保持现状就好，不换预览。
                            final int? coverIndex = entry.coverIndexForEpisode(
                              i,
                            );
                            if (focused && coverIndex != null) {
                              // 键盘聚焦哪一集，选中态也跟着走，两圈环落在同一处。
                              _selectEpisode(coverIndex, episodes[i].path);
                            }
                          },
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

  /// 当前该显示第几张封面：最后指向的那一张，没人指过就是本版的默认那张。
  int _currentCoverIndex(MediaEntry entry, int defaultCover) {
    if (entry.covers.isEmpty) {
      return 0;
    }
    return (_pointedCover ?? defaultCover).clamp(0, entry.covers.length - 1);
  }

  /// 把预览指到某一张封面：点封面条缩略图、或键盘焦点落到某一集时调用。
  void _pointAt(int coverIndex) {
    if (_pointedCover == coverIndex) {
      return;
    }
    setState(() => _pointedCover = coverIndex);
  }

  /// 收走选集选中环；没有选中态时不重建。
  void _clearSelectedEpisode() {
    if (_selectedEpisodePath == null) {
      return;
    }
    setState(() => _selectedEpisodePath = null);
  }

  /// 同时更新「当前封面」与它绑定的选集选中态。
  ///
  /// [coverIndex] 为空表示这一版没有封面，只更新选集；两笔账都没变就不 setState。
  /// 封面条点击与键盘焦点都走这里，保证预览、封面条高亮与选集选中环始终指同一处。
  void _selectEpisode(int? coverIndex, String episodePath) {
    if ((coverIndex == null || coverIndex == _pointedCover) &&
        _selectedEpisodePath == episodePath) {
      return;
    }
    setState(() {
      if (coverIndex != null) {
        _pointedCover = coverIndex;
      }
      _selectedEpisodePath = episodePath;
    });
  }

  /// 把这一版的封面挨个预热好 (只做一次)：之后点缩略图 / 聚焦选集切背景都直接命中缓存。
  ///
  /// 在 build 里起这一次副作用是故意的 —— 预热是幂等的后台 I/O，不参与绘制；
  /// 放进 `initState` 反而要在这里再算一遍「当前是哪一版」。
  ///
  /// **推迟到转场之后再烤**：详情页是淡入进来的，十来张封面各要读盘 + 解码 + 模糊，
  /// 正好压在转场那几帧上会白白抢主线程。晚 400 ms 开始，逐张串行烤，看得见的帧
  /// 已经画完了；真等到用户点击时才烤也不会出错，只是那一下背景换得稍晚。
  void _prefetchCovers(MediaSeries series, int versionIndex, MediaEntry entry) {
    final String key = '${series.id}#$versionIndex';
    if (_prefetchedVersion == key) {
      return;
    }
    _prefetchedVersion = key;
    final Future<void> Function(Iterable<String> paths)? prefetchOverride =
        CoverBackdropLoader.debugPrefetchOverride;
    // 测试里关掉了图片解码 (`debugSkipMediaImageLoading`)，烤背景这件事整个不成立：
    // 连那个延时都不要挂 —— 测试结束时悬着的 Timer 会让整个 isolate 连同后面所有
    // 用例一起报 `did not complete`，与「不被等待的真实异步文件 I/O」是同一类坑。
    // 例外是测试挂了 [CoverBackdropLoader.debugPrefetchOverride]：延时里跑的只是
    // 替身，没有真实 I/O。
    if (entry.covers.length < 2 ||
        (debugSkipMediaImageLoading && prefetchOverride == null)) {
      return;
    }
    final List<String> paths = <String>[
      for (final MediaCover item in entry.covers) item.path,
    ];
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), () async {
        // 这 400 ms 里用户已经退出详情页：预热是为这一页做的，页面没了就别烤。
        if (!mounted) {
          return;
        }
        if (prefetchOverride != null) {
          await prefetchOverride(paths);
        } else {
          await CoverBackdropLoader.prefetchAll(paths);
        }
      }),
    );
  }

  /// 点封面条上的某一张：把选集网格滚到它覆盖的第一集，并把焦点落到那一集上。
  ///
  /// 「哪一集」由 `MediaEntry.firstEpisodeOfCover` 给出：一集一张时就是它自己，
  /// 按比例均分时是那一段区间的第一集。
  ///
  /// 滚动的目标偏移用网格自己的渲染对象算，而不是给每张卡片挂 `GlobalKey` 再
  /// `Scrollable.ensureVisible`：网格是懒构建的，要跳的那一集多半还没上树
  /// (context 为 null)，`ensureVisible` 会静默不动。`precedingScrollExtent` 是这一行
  /// sliver 在滚动内容里的起点，行高与列数由网格自己的布局给出，与窗口宽度无关。
  ///
  /// 焦点要等滚到位再落：没上树的 `FocusNode` 收不到 `requestFocus` (它那时还没有
  /// manager)。[episodes] 是当前这一版的集列表，第 [episodeIndex] 集由它的路径认。
  Future<void> _scrollToEpisode(
    List<MediaEpisode> episodes,
    int? episodeIndex,
  ) async {
    if (episodeIndex == null || episodeIndex >= episodes.length) {
      return;
    }
    await _scrollToRow(episodeIndex);
    if (!mounted) {
      return;
    }
    // 鼠标点过之后不画那圈琥珀金 (焦点环只认键盘操作，见 AGENTS 的「焦点只有一种表达」)，
    // 但焦点是真的落上去了：接着按方向键或 Enter 就从这一集走。
    _focusNodeFor(episodes[episodeIndex]).requestFocus();
  }

  /// 取这一集的焦点节点，没有就现建一个。
  FocusNode _focusNodeFor(MediaEpisode episode) =>
      _episodeFocusNodes.putIfAbsent(
        episode.path,
        () => FocusNode(debugLabel: 'episode:${episode.path}'),
      );

  Future<void> _scrollToRow(int episodeIndex) async {
    if (!_scrollController.hasClients) {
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
    await _scrollController.animateTo(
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
    final PlayResult result = await state.player.play(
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
    final PlayResult result = await state.player.playFrom(series, resume);
    if (!result.ok && result.message != null) {
      messenger.showSnackBar(SnackBar(content: Text(result.message!)));
    }
  }

  /// 切换这一集的「已看完」。
  ///
  /// 标记与续播互不干涉：这里不碰播放记录，也不动播放器的续播点；成功时不弹提示
  /// (卡片自己会变色)，只有文件读不出来 (被删 / 被占用) 才说一句。
  Future<void> _toggleWatched(
    BuildContext context,
    AppState state,
    MediaSeries series,
    MediaEpisode episode,
  ) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final WatchedToggleResult result = await state.watched.toggle(
      episode,
      label: '${series.title} · ${episode.label}',
    );
    if (result == WatchedToggleResult.unreadable) {
      messenger.showSnackBar(
        const SnackBar(content: Text('读不出这个视频文件，无法标记已看完')),
      );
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
