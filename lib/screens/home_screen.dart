import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/media_library.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/focusable_card.dart';
import '../widgets/media_image.dart';
import '../widgets/picker_actions.dart';
import '../widgets/poster_card.dart';
import 'detail_screen.dart';
import 'settings_screen.dart';

/// 页面统一的左右留白，标题栏、媒体库栏与海报墙共用，保证外缘对齐。
const double kPagePadding = 24;

/// 顶部工具条里输入框与按钮共用的高度，保证它们等高。
const double _kTopBarControlHeight = 36;

/// 海报墙上格子的宽度范围 (逻辑像素)，随窗口宽度自动增减列数时取这个区间。
///
/// [kPosterMaxTile] **不能超过** [AppTheme.posterWidth]：海报墙与详情页主视觉共用
/// 同一个封面解码宽度 (见 [AppTheme.coverCacheWidth])，格子一旦比详情页那张还宽，
/// 墙上的封面就会不够清晰。这条不变量由 test/transition_performance_test.dart 守着。
const double kPosterMinTile = 168;
const double kPosterMaxTile = 226;

/// 顶部工具条里排序按钮的圆角。
///
/// 按钮本体的圆角与它内部 InkWell 的圆角必须一致，见 [_SortButton]。
const double _kTopBarControlRadius = 8;

/// 海报墙首页。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    _openPendingSeriesIfNeeded(context, state);

    if (state.booting) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              SizedBox(height: 18),
              Text(
                '正在加载配置. . .',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    final bool hasLibraries = state.hasLibraries;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const _TopBar(),
          if (hasLibraries && state.libraries.length > 1)
            const _LibraryBar(key: ValueKey<String>('library-bar')),
          if (state.scanning) const _ScanBar(),
          if (state.scanError != null)
            _NoticeBar(
              icon: Icons.error_outline_rounded,
              color: const Color(0xFFE06C75),
              message: state.scanError!,
            ),
          if (state.configNotice != null)
            _NoticeBar(
              icon: Icons.warning_amber_rounded,
              color: AppTheme.accent,
              message: state.configNotice!,
            ),
          Expanded(
            child: hasLibraries ? const _PosterWall() : const _WelcomePane(),
          ),
        ],
      ),
    );
  }

  /// 启动参数指定的作品要等扫描完成后才能定位，因此在首帧之后再跳转。
  void _openPendingSeriesIfNeeded(BuildContext context, AppState state) {
    if (state.booting || state.scanning || state.pendingOpenSeriesId == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final String? seriesId = state.consumePendingOpen();
      if (seriesId == null || !mounted) {
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DetailScreen(seriesId: seriesId),
        ),
      );
    });
  }
}

/// 顶部工具条：应用名、统计、搜索、排序、刷新、设置。
class _TopBar extends StatefulWidget {
  const _TopBar();

  @override
  State<_TopBar> createState() => _TopBarState();
}

class _TopBarState extends State<_TopBar> {
  final TextEditingController _controller = TextEditingController();
  AppState? _state;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppState state = AppScope.of(context);
    if (identical(state, _state)) {
      return;
    }
    _state?.removeListener(_syncQueryFromState);
    _state = state;
    state.addListener(_syncQueryFromState);
    _syncQueryFromState();
  }

  @override
  void dispose() {
    _state?.removeListener(_syncQueryFromState);
    _controller.dispose();
    super.dispose();
  }

  /// 搜索词也可能由别的页面写入 —— 详情页与设置页里点标签就是「在海报墙搜索它」，
  /// 那条路径不经过输入框，所以这里要把输入框跟到状态后面，
  /// 用户回到海报墙才看得到自己刚才点的是什么。
  void _syncQueryFromState() {
    final String query = _state?.query ?? '';
    if (_controller.text == query) {
      return;
    }
    _controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final Duration? elapsed = state.lastScanElapsed;

    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 14, kPagePadding, 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.movie_filter_rounded,
            color: AppTheme.accent,
            size: 22,
          ),
          const SizedBox(width: 10),
          const Text(
            '本地媒体中心',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: _StatsText(state: state, elapsed: elapsed),
          ),
          const SizedBox(width: 16),
          _SearchField(controller: _controller, state: state),
          const SizedBox(width: 10),
          const _SortButton(),
          const SizedBox(width: 6),
          IconButton(
            tooltip: state.scanning ? '正在扫描' : '重新扫描媒体库',
            onPressed: state.scanning || !state.hasLibraries
                ? null
                : state.rescan,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
    );
  }
}

class _StatsText extends StatelessWidget {
  const _StatsText({required this.state, required this.elapsed});

  final AppState state;
  final Duration? elapsed;

  @override
  Widget build(BuildContext context) {
    if (!state.hasLibraries) {
      return const Text(
        '尚未添加媒体库',
        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      );
    }
    final List<String> parts = <String>[
      '${state.visibleSeries.length} 部作品',
      '${state.totalEntryCount} 个海报入口',
    ];
    if (elapsed != null) {
      parts.add('扫描用时 ${elapsed!.inMilliseconds} ms');
    }
    return Text(
      parts.join('  ·  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.state});

  final TextEditingController controller;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 250,
      height: _kTopBarControlHeight,
      child: TextField(
        controller: controller,
        onChanged: state.setQuery,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          hintText: '搜索标题 / 标签 / 文件名',
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          prefixIcon: const Icon(Icons.search_rounded, size: 17),
          // InputDecorator 只按「内容高度」画底色与边框：它自己的盒子被外层
          // SizedBox 撑到 36，画出来的框却只有内容那么高；桌面端主题的
          // VisualDensity.compact 又把内容高度压掉 8 像素 (baseSizeAdjustment.dy)，
          // 于是常态下只看得到一个 28 高的框，比旁边 36 高的排序按钮矮一截。
          // 把前缀图标的盒子撑到控件高度，内容高度就不会低于 36，边框正好填满插槽。
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: _kTopBarControlHeight,
          ),
          suffixIcon: state.query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 15),
                  tooltip: '清空',
                  onPressed: () {
                    controller.clear();
                    state.setQuery('');
                  },
                ),
          suffixIconConstraints: const BoxConstraints(minWidth: 28),
        ),
      ),
    );
  }
}

class _SortButton extends StatefulWidget {
  const _SortButton();

  @override
  State<_SortButton> createState() => _SortButtonState();
}

class _SortButtonState extends State<_SortButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return PopupMenuButton<SortMode>(
      tooltip: '排序方式',
      onSelected: state.setSortMode,
      position: PopupMenuPosition.under,
      color: AppTheme.surfaceHigh,
      // PopupMenuButton 的 child 会被它内部的 InkWell 包住，水波纹 (splash) 与按下高亮
      // (highlight) 都画在 Material 的 ink 层上，也就是按钮本体底下：一旦 ink 的裁剪形状
      // 与按钮圆角不一致 (不传 borderRadius 时它按整个矩形裁剪)，圆角处那四块矩形边角
      // 就会从按钮外面露出来。传进与按钮本体相同的圆角，ink 才会被裁进按钮自己的形状里。
      borderRadius: BorderRadius.circular(_kTopBarControlRadius),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<SortMode>>[
        for (final SortMode mode in SortMode.values)
          PopupMenuItem<SortMode>(
            value: mode,
            height: 38,
            child: Row(
              children: <Widget>[
                Icon(
                  state.sortMode == mode
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 15,
                  color: state.sortMode == mode
                      ? AppTheme.accent
                      : AppTheme.textSecondary,
                ),
                const SizedBox(width: 10),
                Text(mode.label, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
      ],
      // 悬停高亮只能靠自己改底色：按钮本体是一层不透明的 Container，ink 层的悬停高亮
      // 被它整个盖住，看不见 (与按下高亮露出方角是同一个成因)。旁边图标按钮的悬停高亮
      // 就是一层 8% 白，这里用同一强度的 [AppTheme.surfaceHover] 提亮底色。
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: _kTopBarControlHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hovered ? AppTheme.surfaceHover : AppTheme.surfaceHigh,
            borderRadius: BorderRadius.circular(_kTopBarControlRadius),
            border: Border.all(
              color: _hovered
                  ? AppTheme.accent.withValues(alpha: 0.45)
                  : AppTheme.divider,
            ),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.sort_rounded, size: 16),
              const SizedBox(width: 8),
              Text(
                state.sortMode.label,
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.expand_more_rounded, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}

/// 媒体库筛选栏，只在配置了多个媒体库时出现。
class _LibraryBar extends StatelessWidget {
  const _LibraryBar({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 10, kPagePadding, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  _LibraryChip(
                    label: '全部媒体库',
                    count: state.totalEntryCount,
                    selected: state.activeLibraryPath == null,
                    onTap: () => state.setActiveLibrary(null),
                  ),
                  for (final LibraryConfig library in state.libraries)
                    _LibraryChip(
                      label: library.displayName,
                      count: state.entryCountOf(library.path),
                      selected: state.activeLibraryPath == library.path,
                      dimmed: !library.enabled,
                      onTap: () => state.setActiveLibrary(
                        state.activeLibraryPath == library.path
                            ? null
                            : library.path,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          TextButton.icon(
            onPressed: () => pickAndAddLibrary(context),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('添加媒体库'),
          ),
        ],
      ),
    );
  }
}

class _LibraryChip extends StatefulWidget {
  const _LibraryChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.dimmed = false,
  });

  final String label;
  final int count;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  State<_LibraryChip> createState() => _LibraryChipState();
}

class _LibraryChipState extends State<_LibraryChip> {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FocusableCard(
        onActivate: widget.onTap,
        builder: (BuildContext context, bool hovered, bool focused) {
          final bool active = widget.selected;
          final Color border = active || focused
              ? AppTheme.accent
              : (hovered
                    ? AppTheme.accent.withValues(alpha: 0.45)
                    : AppTheme.divider);
          return Opacity(
            opacity: widget.dimmed && !active ? 0.5 : 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.accent.withValues(alpha: 0.14)
                    : AppTheme.surface,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: border),
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active || focused
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: active ? AppTheme.accent : AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${widget.count}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ScanBar extends StatelessWidget {
  const _ScanBar();

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 10, kPagePadding, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Text(
            state.scanStatus ?? '正在扫描. . .',
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(width: 16),
          const Expanded(
            child: LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: AppTheme.surfaceHigh,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeBar extends StatelessWidget {
  const _NoticeBar({
    required this.icon,
    required this.color,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 10, kPagePadding, 10),
      color: color.withValues(alpha: 0.09),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: color, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// 海报墙主体：可选的「继续观看」条 + 响应式海报网格。
class _PosterWall extends StatelessWidget {
  const _PosterWall();

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final List<MediaSeries> series = state.visibleSeries;
    final List<RecentPlay> recent = state.recentPlays;

    if (series.isEmpty) {
      return _NoResultPane(query: state.query);
    }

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
              SliverToBoxAdapter(child: _ContinueWatching(entries: recent)),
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

/// 悬停播放按钮的行为：有播放记录就续播那一集，否则播第一集。
Future<void> _playPreferred(
  BuildContext context,
  AppState state,
  MediaSeries series,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  RecentPlay? lastWatched;
  for (final RecentPlay item in state.recentPlays) {
    if (item.seriesKey == series.id) {
      lastWatched = item;
      break;
    }
  }

  MediaEpisode? target;
  if (lastWatched != null) {
    for (final MediaEntry version in series.versions) {
      for (final MediaEpisode episode in version.episodes) {
        if (episode.path == lastWatched.episodePath) {
          target = episode;
          break;
        }
      }
      if (target != null) {
        break;
      }
    }
  }

  final MediaEntry primary = series.primary;
  target ??= primary.episodes.isEmpty ? null : primary.episodes.first;

  if (target == null) {
    messenger.showSnackBar(const SnackBar(content: Text('该入口下没有找到视频文件')));
    return;
  }

  final MpvLaunchResult result = await state.play(series, <MediaEpisode>[
    target,
  ], episodeLabel: target.label);
  if (!result.ok && result.message != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.message!)));
  }
}

/// 「继续观看」横条。
class _ContinueWatching extends StatelessWidget {
  const _ContinueWatching({required this.entries});

  final List<RecentPlay> entries;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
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
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton(
                onPressed: state.clearRecent,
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
                final MediaSeries? series = state.seriesById(item.seriesKey);
                return _RecentCard(
                  entry: item,
                  coverPath: series?.coverPath,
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
  const _RecentCard({required this.entry, required this.coverPath, this.onTap});

  final RecentPlay entry;
  final String? coverPath;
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
        final bool highlighted = enabled && (hovered || focused);
        return AnimatedContainer(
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
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      widget.entry.episodeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.accent,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 还没配置媒体库时的引导页。
class _WelcomePane extends StatelessWidget {
  const _WelcomePane();

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final bool mpvReady = state.mpvExecutable != null;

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
                          fontSize: 18,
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
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('选择文件夹'),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.settings_outlined, size: 17),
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
                            ? '已找到 mpv：${state.mpvExecutable}'
                            : '未找到 mpv，播放前请在设置里指定 mpv.exe 的路径',
                        style: const TextStyle(
                          fontSize: 12,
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
                fontSize: 12,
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

class _NoResultPane extends StatelessWidget {
  const _NoResultPane({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final bool searching = query.trim().isNotEmpty;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            searching
                ? Icons.search_off_rounded
                : Icons.image_not_supported_outlined,
            size: 40,
            color: AppTheme.textSecondary,
          ),
          const SizedBox(height: 16),
          Text(
            searching ? '没有匹配「$query」的作品' : '没有找到任何海报入口',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const SizedBox(
            width: 420,
            child: Text(
              '请确认媒体库目录下的子文件夹里直接含有 Thumbs 文件夹，且 Thumbs 下有 Cover 图片。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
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
