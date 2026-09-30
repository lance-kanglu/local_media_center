import 'package:flutter/material.dart';

import '../models/media_meta.dart';
import '../theme/app_theme.dart';

/// 目录名里某个标签的展示色。
Color tagColorOf(TagKind kind) {
  switch (kind) {
    case TagKind.studio:
      return AppTheme.accentCool;
    case TagKind.group:
      return const Color(0xFF6FCF97);
    case TagKind.spec:
      return const Color(0xFFB9C2CF);
    case TagKind.language:
      return const Color(0xFFB08BE8);
    case TagKind.other:
      return AppTheme.textSecondary;
  }
}

/// 标签胶囊。样式与海报墙、详情页统一。
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.text,
    required this.kind,
    this.dense = false,
  });

  /// 直接从解析出的标签构造。
  TagChip.of(MediaTag tag, {super.key, this.dense = false})
    : text = tag.text,
      kind = tag.kind;

  final String text;
  final TagKind kind;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final Color color = tagColorOf(kind);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 7 : 9,
        vertical: dense ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: dense ? 10.5 : 11.5,
          height: 1.25,
          color: color,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
