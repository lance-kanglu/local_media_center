import 'package:flutter/material.dart';

import '../../models/media_cover.dart';
import '../../models/media_entry.dart';
import '../../theme/app_theme.dart';
import '../../widgets/edge_crop.dart';
import '../../widgets/media_image.dart';
import 'section_title.dart';

/// 封面条一行的高度：缩略图 (2:3) + 间隔 + 一行 11.5 的集数范围 + 悬停/选中那圈描边。
const double _kStripHeight = 98;

/// 详情页的封面条：把入口目录里的封面一张张排开，每张下面标出它对应的集数。
///
/// 这是「封面 ↔ 单集」这条关系唯一能一眼看全的地方：素材本身在 `Thumbs` 里就是
/// 一集一张 (`Cover 01.jpg`、`Cover 02.jpg`…)，数量与集数不等时按比例均分。
///
/// 它与选集列表共用详情页的「当前封面」：悬停这里的一张会把主视觉与背景预览成那一张，
/// 悬停 (或键盘聚焦) 某张选集卡片则反过来点亮这里的对应项，点一下跳到它覆盖的第一集。
/// 只有一张封面的入口整条都不画 —— 那没什么可说的一一对应。
class CoverStrip extends StatelessWidget {
  const CoverStrip({
    super.key,
    required this.entry,
    required this.activeIndex,
    required this.onHover,
    required this.onTap,
  });

  final MediaEntry entry;

  /// 当前封面在 [MediaEntry.covers] 里的序号。
  final int activeIndex;

  /// 悬停某张缩略图：进入传序号，离开传 null。
  final ValueChanged<int?> onHover;

  /// 点某张缩略图：跳到它覆盖的第一集。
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
              '悬停预览 · 点击跳到对应集',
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
              onHover: onHover,
              onTap: onTap,
            ),
          ),
        ),
      ],
    );
  }
}

class _CoverThumb extends StatelessWidget {
  const _CoverThumb({
    required this.entry,
    required this.cover,
    required this.index,
    required this.active,
    required this.onHover,
    required this.onTap,
  });

  final MediaEntry entry;
  final MediaCover cover;
  final int index;
  final bool active;
  final ValueChanged<int?> onHover;
  final ValueChanged<int> onTap;

  /// 这张封面覆盖的集数文本：一集是 `01`，跨多集是 `01-13`。
  ///
  /// 用集数**原文** (`01`、`02`) 而不是下标：与选集卡片角上那个号对得上，一眼就能
  /// 看出这张封面管哪几集。
  String get _rangeText {
    final int? first = entry.firstEpisodeOfCover(index);
    final int? last = entry.lastEpisodeOfCover(index);
    if (first == null || last == null || entry.episodes.isEmpty) {
      return '${index + 1}';
    }
    final String start = entry.episodes[first].number ?? '${first + 1}';
    if (first == last) {
      return start;
    }
    final String end = entry.episodes[last].number ?? '${last + 1}';
    return '$start-$end';
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(index),
      onExit: (_) => onHover(null),
      child: GestureDetector(
        onTap: () => onTap(index),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: AppTheme.coverThumbWidth,
              height: AppTheme.coverThumbWidth * 1.5,
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(7),
                // 选中那圈用强调色，未选中的用分隔线：这套界面里琥珀金专表「在用」。
                border: Border.all(
                  color: active ? AppTheme.accent : AppTheme.divider,
                  width: active ? 2 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(active ? 5 : 6),
                child: EdgeCrop(
                  inset: AppTheme.posterEdgeCrop,
                  child: MediaImage(
                    path: cover.path,
                    label: entry.meta.title,
                    alignment: AppTheme.coverAlignment(cover.aspectRatio),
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
