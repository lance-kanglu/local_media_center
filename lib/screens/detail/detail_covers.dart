import 'package:flutter/material.dart';

import '../../models/media_cover.dart';
import '../../models/media_entry.dart';
import '../../theme/app_theme.dart';
import '../../widgets/edge_crop.dart';
import '../../widgets/media_image.dart';
import 'section_title.dart';

/// 封面条一行的高度：缩略图 (2:3) + 间隔 + 一行 11.5 的集数范围 + 选中那圈描边。
const double _kStripHeight = 98;

/// 详情页的封面条：把入口目录里的封面一张张排开，每张下面标出它对应的集数。
///
/// 这是「封面 ↔ 单集」这条关系唯一能一眼看全的地方：素材本身在 `Thumbs` 里就是
/// 一集一张 (`Cover 01.jpg`、`Cover 02.jpg`…)，数量与集数不等时按比例均分。
///
/// 它与选集列表共用详情页的「当前封面」：点这里的一张，主视觉与背景就预览成那一张，
/// 并跳到它覆盖的第一集；键盘聚焦某张选集卡片则反过来点亮这里的对应项。悬停只把这一张
/// 的描边点亮 (与选集卡片同一套反馈)，不切换预览。只有一张封面的入口整条都不画 ——
/// 那没什么可说的一一对应。
class CoverStrip extends StatelessWidget {
  const CoverStrip({
    super.key,
    required this.entry,
    required this.activeIndex,
    required this.onTap,
  });

  final MediaEntry entry;

  /// 当前封面在 [MediaEntry.covers] 里的序号。
  final int activeIndex;

  /// 点某张缩略图：详情页把预览换成它，并跳到它覆盖的第一集。
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final List<MediaCover> covers = entry.covers;
    if (covers.length < 2) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const SectionTitle(icon: Icons.photo_library_rounded, text: '封面'),
            const SizedBox(width: 10),
            Text(
              covers.length == entry.episodes.length
                  ? '${covers.length} 张 · 每张对一集'
                  : '${covers.length} 张 · 按集数均分',
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const Spacer(),
            const Text(
              '点击预览 · 跳到对应集',
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: _kStripHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: covers.length,
            separatorBuilder: (BuildContext context, int index) =>
                const SizedBox(width: 10),
            itemBuilder: (BuildContext context, int index) => _CoverThumb(
              entry: entry,
              cover: covers[index],
              index: index,
              active: index == activeIndex,
              onTap: onTap,
            ),
          ),
        ),
      ],
    );
  }
}

class _CoverThumb extends StatefulWidget {
  const _CoverThumb({
    required this.entry,
    required this.cover,
    required this.index,
    required this.active,
    required this.onTap,
  });

  final MediaEntry entry;
  final MediaCover cover;
  final int index;
  final bool active;
  final ValueChanged<int> onTap;

  @override
  State<_CoverThumb> createState() => _CoverThumbState();
}

class _CoverThumbState extends State<_CoverThumb> {
  /// 指针是不是停在这一张上。
  ///
  /// 它**只**用来点亮这一张的描边，不参与「当前封面」的判定：切换预览只认点击与键盘
  /// 焦点 (v1.21 起)，鼠标扫过封面条不该连带换整页背景。
  bool _hovered = false;

  /// 这张封面覆盖的集数文本：一集是 `01`，跨多集是 `01-13`。
  ///
  /// 用集数**原文** (`01`、`02`) 而不是下标：与选集卡片角上那个号对得上，一眼就能
  /// 看出这张封面管哪几集。
  String get _rangeText {
    final int? first = widget.entry.firstEpisodeOfCover(widget.index);
    final int? last = widget.entry.lastEpisodeOfCover(widget.index);
    if (first == null || last == null || widget.entry.episodes.isEmpty) {
      return '${widget.index + 1}';
    }
    final String start = widget.entry.episodes[first].number ?? '${first + 1}';
    if (first == last) {
      return start;
    }
    final String end = widget.entry.episodes[last].number ?? '${last + 1}';
    return '$start-$end';
  }

  @override
  Widget build(BuildContext context) {
    final bool active = widget.active;
    // 描边三态：选中的是满强调色，悬停的那张压到 0.65 (与选集卡片悬停同值)，其余是
    // 分隔线色。宽度不跟着悬停变 (active 定死 2 / 1)，否则鼠标一进去整张缩略图会跳。
    final Color borderColor = active
        ? AppTheme.accent
        : _hovered
        ? AppTheme.accent.withValues(alpha: 0.65)
        : AppTheme.divider;
    // MouseRegion 管指针形状与悬停描边：悬停不切换预览 (v1.21 起)，切换只认点击与键盘焦点。
    //
    // **这一排刻意不进焦点系统** (与「标签知识」的标签胶囊同一个口径)：一版封面
    // 十来张缩略图，每张都当焦点停靠点会让 Tab / 方向键在选集区之前先横穿十来格，
    // 而它们覆盖的东西键盘本来就能到 —— 焦点落到选集卡片时预览跟着换、
    // 「点缩略图」那条路还会滚到对应行再落焦点 (见 `detail_screen.dart`)。
    // 这是产品决定，不是漏了焦点环。
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () => widget.onTap(widget.index),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: AppTheme.coverThumbWidth,
              height: AppTheme.coverThumbWidth * 1.5,
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: borderColor, width: active ? 2 : 1),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(active ? 5 : 6),
                child: EdgeCrop(
                  inset: AppTheme.posterEdgeCrop,
                  child: MediaImage(
                    path: widget.cover.path,
                    label: widget.entry.meta.title,
                    alignment: AppTheme.coverAlignment(
                      widget.cover.aspectRatio,
                    ),
                    // 缩略图按自己的小宽度解码，不与海报墙共用：见
                    // `AppTheme.coverThumbCacheWidth`。
                    cacheWidth: AppTheme.coverThumbCacheWidth(context),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _rangeText,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.2,
                color: active ? AppTheme.accent : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
