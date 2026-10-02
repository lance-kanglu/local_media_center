import 'package:flutter/material.dart';

import '../../models/media_entry.dart';
import '../../theme/app_theme.dart';
import '../../widgets/focus_ring.dart';
import '../../widgets/focusable_card.dart';
import 'section_title.dart';

/// 同一作品多个压制版本时的切换条。
class VersionSelector extends StatelessWidget {
  const VersionSelector({
    super.key,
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
        const SectionTitle(icon: Icons.layers_outlined, text: '版本'),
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
        // 焦点交给最上层那圈焦点环，这里只反映「选中」与「悬停」。
        return Stack(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.accent.withValues(alpha: 0.14)
                    : (hovered ? AppTheme.surfaceHigh : AppTheme.surface),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: active
                      ? AppTheme.accent
                      : (hovered
                            ? AppTheme.accent.withValues(alpha: 0.4)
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
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? AppTheme.accent : AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${widget.episodes} 集',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (focused) Positioned.fill(child: FocusRing(radius: 7)),
          ],
        );
      },
    );
  }
}
