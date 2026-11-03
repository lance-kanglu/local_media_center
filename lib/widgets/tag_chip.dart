import 'package:flutter/material.dart';

import '../models/media_meta.dart';
import '../theme/app_theme.dart';

/// 目录名里某个标签的展示色。
Color tagColorOf(TagKind kind) {
  switch (kind) {
    case TagKind.director:
      return AppTheme.accent;
    case TagKind.actor:
      return const Color(0xFFE08BB0);
    case TagKind.studio:
      return AppTheme.accentCool;
    case TagKind.group:
      return AppTheme.okColor;
    case TagKind.other:
      return AppTheme.textSecondary;
    case TagKind.spec:
      return const Color(0xFFB9C2CF);
    case TagKind.language:
      return const Color(0xFFB08BE8);
    case TagKind.unknown:
      return AppTheme.textSecondary;
  }
}

/// 标签胶囊。样式与海报墙、详情页统一。
///
/// 传了 [onTap] 就变成可点的：点一下等于在海报墙搜索这个标签 (见
/// `searchTagInWall`)。悬停时底色与边框一起亮一档，让「这个标签能点」看得见。
class TagChip extends StatefulWidget {
  const TagChip({
    super.key,
    required this.text,
    required this.kind,
    this.onTap,
  });

  /// 直接从解析出的标签构造。
  TagChip.of(MediaTag tag, {super.key, this.onTap})
    : text = tag.text,
      kind = tag.kind;

  final String text;
  final TagKind kind;

  /// 点击动作，为空时只是一枚静态标签。
  final VoidCallback? onTap;

  @override
  State<TagChip> createState() => _TagChipState();
}

class _TagChipState extends State<TagChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final Color color = tagColorOf(widget.kind);
    final bool clickable = widget.onTap != null;
    final bool highlight = clickable && _hovered;

    final Widget chip = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: highlight ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: color.withValues(alpha: highlight ? 0.75 : 0.3),
        ),
      ),
      child: Text(
        widget.text,
        style: TextStyle(
          fontSize: 11.5,
          height: 1.25,
          color: color,
          fontWeight: FontWeight.w500,
        ),
      ),
    );

    if (!clickable) {
      return chip;
    }

    return Tooltip(
      message: '在海报墙搜索「[${widget.text}]」',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(onTap: widget.onTap, child: chip),
      ),
    );
  }
}
