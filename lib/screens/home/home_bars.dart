import 'package:flutter/material.dart';

import '../../models/media_library.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/focusable_card.dart';
import '../../widgets/picker_actions.dart';
import '../page_layout.dart';

/// 媒体库筛选栏，只在配置了多个媒体库时出现。
class LibraryBar extends StatelessWidget {
  const LibraryBar({super.key});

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

/// 扫描进行时的进度条。
class ScanBar extends StatelessWidget {
  const ScanBar({super.key});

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

/// 扫描错误、配置损坏这类整行提示。
class NoticeBar extends StatelessWidget {
  const NoticeBar({
    super.key,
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
