import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/media_entry.dart';
import '../models/media_episode.dart';
import '../models/media_meta.dart';
import '../services/mpv_launcher.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/tag_search.dart';
import '../widgets/focusable_card.dart';
import '../widgets/media_image.dart';
import '../widgets/tag_chip.dart';

/// 详情页三个操作按钮 (播放全部 / 打开目录 / 复制路径) 共用的图标尺寸。
///
/// 按钮高度 = 「图标与文字里更高的那个」+ 同一份上下内边距，而 14 像素中文的行高
/// 只有 18；原先三个按钮的图标分别是 20 / 17 / 15，量出来就是 36 / 34 / 34 个逻辑
/// 像素，「播放全部」比旁边两个高出 2 像素。图标统一到 18 之后三者都不高于行高，
/// 高度只由同一份内边距与行高决定，永远相等。
const double _kHeroActionIconSize = 18;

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
            child: _Backdrop(coverPath: series.coverPath, title: series.title),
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
                    child: _Hero(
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
                      child: _VersionSelector(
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
                    child: _EpisodeHeader(count: episodes.length, entry: entry),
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
                        (BuildContext context, int i) => _EpisodeTile(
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

/// 背景：海报降采样放大后压暗，底部渐变回页面底色。
///
/// 这里刻意**不做高斯模糊**。原先的写法是 `ImageFiltered` + sigma 46 的整屏模糊，
/// 再套一层 `Opacity(0.5)`：一次转场里 Flutter 会把整条路由同步光栅化成一张快照
/// (Material 的 zoom 转场用 `SnapshotWidget`，内部是 `Layer.toImageSync`)，于是那次
/// 整屏模糊会以**一次性几十毫秒**的形式整块砸在光栅线程上 —— 本机 2560 × 1600 @
/// 165 Hz 实测，一次转场里最差的一帧光栅耗时 67 ~ 100 ms (平滑帧只有 1 ~ 2 ms)，
/// 人眼看到的就是「进详情页时顿一下」。
///
/// 把封面按 64 像素宽解码、再交给 GPU 放大，得到的同样是「只剩大片色块」的图：
/// 高斯模糊本来就是对邻域求平均，降采样再线性放大做的正是同一件事，观感几乎没差别，
/// 而绘制成本只剩一次纹理采样。
const int _kBackdropCacheWidth = 64;

/// 背景压暗的强度，与底部渐变叠加后得到的亮度与旧版 (模糊图叠 50% 不透明度) 一致。
const double _kBackdropOpacity = 0.5;

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.coverPath, required this.title});

  final String? coverPath;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const ColoredBox(color: AppTheme.background),
        if (coverPath != null)
          // 压暗直接画进这张图里 ([MediaImage.opacity])，不要再套 `Opacity` widget：
          // 后者会给整屏开一个离屏图层。
          MediaImage(
            path: coverPath,
            label: title,
            cacheWidth: _kBackdropCacheWidth,
            opacity: _kBackdropOpacity,
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0xB30A0C10),
                Color(0xE60A0C10),
                AppTheme.background,
                AppTheme.background,
              ],
              stops: <double>[0, 0.34, 0.66, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// 详情页那张大海报，也是 `Hero` 的子节点。
class _Poster extends StatelessWidget {
  const _Poster({required this.series, required this.meta});

  final MediaSeries series;
  final MediaMeta meta;

  @override
  Widget build(BuildContext context) {
    final Widget image = MediaImage(
      path: series.coverPath,
      label: series.title,
      subtitle: meta.premiereText,
      // 与海报墙用同一个解码宽度：这张图在墙上就已经解好了，
      // Hero 飞行时直接命中缓存，不会先空一下再补上。
      cacheWidth: AppTheme.coverCacheWidth(context),
    );
    return Container(
      width: AppTheme.posterWidth,
      height: AppTheme.posterHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.posterRadius),
        boxShadow: AppTheme.posterShadow(opacity: 0.65, blur: 30),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.posterRadius - 1),
        child: image,
      ),
    );
  }
}

/// 详情页主视觉：左侧海报，右侧标题、标签与操作。
class _Hero extends StatelessWidget {
  const _Hero({
    required this.series,
    required this.entry,
    required this.onPlayAll,
  });

  final MediaSeries series;
  final MediaEntry entry;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    final MediaMeta meta = entry.meta;
    final List<MediaTag> credits = <MediaTag>[
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.studio),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.group),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.unknown),
    ];
    final List<MediaTag> technical = <MediaTag>[
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.spec),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.language),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Hero(
          tag: 'poster-${series.id}',
          child: _Poster(series: series, meta: meta),
        ),
        const SizedBox(width: 34),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                series.title,
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 12),
              _MetaRow(series: series, entry: entry),
              if (credits.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final MediaTag tag in credits)
                      TagChip.of(
                        tag,
                        onTap: () => searchTagInWall(context, tag.text),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 22),
              Row(
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: entry.episodes.isEmpty ? null : onPlayAll,
                    icon: const Icon(
                      Icons.play_arrow_rounded,
                      size: _kHeroActionIconSize,
                    ),
                    label: const Text('播放全部'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => _openInExplorer(entry.dirPath),
                    icon: const Icon(
                      Icons.folder_open_rounded,
                      size: _kHeroActionIconSize,
                    ),
                    label: const Text('打开目录'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ScaffoldMessengerState messenger =
                          ScaffoldMessenger.of(context);
                      await Clipboard.setData(
                        ClipboardData(text: entry.dirPath),
                      );
                      messenger.showSnackBar(
                        const SnackBar(content: Text('已复制目录路径')),
                      );
                    },
                    icon: const Icon(
                      Icons.content_copy_rounded,
                      size: _kHeroActionIconSize,
                    ),
                    label: const Text('复制路径'),
                  ),
                ],
              ),
              if (technical.isNotEmpty) ...<Widget>[
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final MediaTag tag in technical)
                      TagChip.of(
                        tag,
                        onTap: () => searchTagInWall(context, tag.text),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              SelectableText(
                entry.dirPath,
                maxLines: 2,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.series, required this.entry});

  final MediaSeries series;
  final MediaEntry entry;

  @override
  Widget build(BuildContext context) {
    final List<String> parts = <String>[
      entry.meta.premiereText ?? '首播日期未知',
      '${entry.episodes.length} 集',
      if (entry.subtitleDirs.isNotEmpty)
        '外挂字幕 ${entry.subtitleDirs.join(' / ')}',
    ];
    return Row(
      children: <Widget>[
        for (int i = 0; i < parts.length; i++) ...<Widget>[
          if (i > 0)
            Container(
              width: 3,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              decoration: const BoxDecoration(
                color: AppTheme.textSecondary,
                shape: BoxShape.circle,
              ),
            ),
          Text(
            parts[i],
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.textSecondary,
              letterSpacing: 0.2,
            ),
          ),
        ],
        if (series.versionCount > 1) ...<Widget>[
          Container(
            width: 3,
            height: 3,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: AppTheme.textSecondary,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            '共 ${series.versionCount} 个版本',
            style: const TextStyle(fontSize: 13, color: AppTheme.accentCool),
          ),
        ],
      ],
    );
  }
}

/// 同一作品多个压制版本时的切换条。
class _VersionSelector extends StatelessWidget {
  const _VersionSelector({
    required this.series,
    required this.selected,
    required this.onSelect,
  });

  final MediaSeries series;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _SectionTitle(icon: Icons.layers_outlined, text: '版本'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            for (int i = 0; i < series.versions.length; i++)
              _VersionChip(
                key: ValueKey<String>('version-$i'),
                label: series.versions[i].versionLabel,
                episodes: series.versions[i].episodeCount,
                selected: i == selected,
                onTap: () => onSelect(i),
              ),
          ],
        ),
      ],
    );
  }
}

class _VersionChip extends StatefulWidget {
  const _VersionChip({
    super.key,
    required this.label,
    required this.episodes,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int episodes;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_VersionChip> createState() => _VersionChipState();
}

class _VersionChipState extends State<_VersionChip> {
  @override
  Widget build(BuildContext context) {
    return FocusableCard(
      onActivate: widget.onTap,
      builder: (BuildContext context, bool hovered, bool focused) {
        final bool active = widget.selected;
        final bool highlighted = hovered || focused;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: active
                ? AppTheme.accent.withValues(alpha: 0.14)
                : (highlighted ? AppTheme.surfaceHigh : AppTheme.surface),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? AppTheme.accent
                  : (highlighted
                        ? AppTheme.accent.withValues(alpha: focused ? 0.8 : 0.4)
                        : AppTheme.divider),
            ),
          ),
          child: Row(
            // 紧凑排布，让多个版本胶囊并排而不是各自撑满整行。
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                active ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 14,
                color: active ? AppTheme.accent : AppTheme.textSecondary,
              ),
              const SizedBox(width: 8),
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
              const SizedBox(width: 10),
              Text(
                '${widget.episodes} 集',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EpisodeHeader extends StatelessWidget {
  const _EpisodeHeader({required this.count, required this.entry});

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
        const _SectionTitle(icon: Icons.grid_view_rounded, text: '选集'),
        const SizedBox(width: 10),
        Text(
          '$count 集',
          style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        ),
        const Spacer(),
        if (totalBytes > 0)
          Text(
            '合计 ${_humanSize(totalBytes)}',
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 15, color: AppTheme.accent),
        const SizedBox(width: 8),
        Text(
          text,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }
}

/// 单集卡片。
class _EpisodeTile extends StatefulWidget {
  const _EpisodeTile({super.key, required this.episode, required this.onTap});

  final MediaEpisode episode;
  final VoidCallback onTap;

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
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
      builder: (BuildContext context, bool hovered, bool focused) {
        final bool highlighted = hovered || focused;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: highlighted ? AppTheme.surfaceHigh : AppTheme.surface,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: focused
                  ? AppTheme.accent
                  : (hovered
                        ? AppTheme.accent.withValues(alpha: 0.65)
                        : AppTheme.divider),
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
                child: episode.number == null
                    ? const Icon(Icons.play_arrow_rounded, size: 18)
                    : Text(
                        episode.number!,
                        style: TextStyle(
                          fontSize: 12.5,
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
                      style: const TextStyle(fontSize: 12.5, height: 1.2),
                    ),
                    if (details.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        details.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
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
        );
      },
    );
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

/// 打开入口目录时交给 `explorer.exe` 的参数。
///
/// 只把目录本身作为唯一参数，**不要**加 `/select,` 前缀。实测 (`Process.run`)：
///
/// - `/select,<目录>` 在目录**不含空格**时正常，含空格时只打开默认位置 (落在「文档」)；
/// - 只传目录本身时，含空格、方括号、`&` 与日文的目录名都能正确打开。
///
/// 差别就在空格：Dart 在 Windows 上会给含空格的参数整体加引号 (单独传目录时正是靠它
/// 才没被空格拆开)，而 explorer 认不出被引号包住的 `/select,` 开关。媒体库目录名里空格
/// 是常态，所以旧的写法等于从未生效；现在打开的正是入口目录本身，按钮也随之改名。
@visibleForTesting
List<String> explorerOpenArguments(String path) => <String>[path];

/// 在资源管理器里打开入口目录。
void _openInExplorer(String path) {
  if (!Platform.isWindows) {
    return;
  }
  Process.run('explorer.exe', explorerOpenArguments(path));
}
