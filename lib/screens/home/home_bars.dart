import 'package:flutter/material.dart';

import '../../models/media_library.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/focus_ring.dart';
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
                    count: state.library.totalEntryCount,
                    selected: state.catalog.activeLibraryPath == null,
                    onTap: () => state.catalog.setActiveLibrary(null),
                  ),
                  for (final LibraryConfig library in state.library.libraries)
                    _LibraryChip(
                      label: library.displayName,
                      count: state.library.entryCountOf(library.path),
                      selected: state.catalog.activeLibraryPath == library.path,
                      dimmed: !library.enabled,
                      // 停用的库不参与扫描，点它只会造出 catalog_controller
                      // 一启动就清掉的「过期选择」，所以不给回调。
                      onTap: library.enabled
                          ? () => state.catalog.setActiveLibrary(
                              state.catalog.activeLibraryPath == library.path
                                  ? null
                                  : library.path,
                            )
                          : null,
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

/// 「所有文件访问」未开启时的提示条。
///
/// Android 11+ 读共享存储要有这枚特殊权限；它不在运行时权限弹窗里，只能把用户送去
/// 系统设置，所以这里常驻一条，直到用户开完回来。
class StoragePermissionBar extends StatelessWidget {
  const StoragePermissionBar({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 8, kPagePadding, 8),
      decoration: const BoxDecoration(
        color: Color(0x14E5A00D),
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.folder_off_rounded,
            size: 16,
            color: AppTheme.accent,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              '需要「所有文件访问」权限才能读取媒体库',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          ),
          TextButton.icon(
            onPressed: state.storage.request,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('去开启'),
          ),
        ],
      ),
    );
  }
}

class _LibraryChip extends StatelessWidget {
  const _LibraryChip({
    required this.label,
    required this.count,
    required this.selected,
    this.onTap,
    this.dimmed = false,
  });

  final String label;
  final int count;
  final bool selected;
  final bool dimmed;

  /// 停用的媒体库传 null：胶囊只展示、不可点选，也不进焦点系统。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FocusableCard(
        onActivate: onTap,
        mouseCursor: onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        builder: (BuildContext context, bool hovered, bool focused) {
          // 停用 = 灰，琥珀金只表「在用」：停用的胶囊即便还挂着选中标记
          // (设置里停掉一个正在选中的库就会这样)，整颗也走灰色。
          final bool active = selected && !dimmed;
          // 焦点不再改描边与字重，改由最上层那圈焦点环表达 (全应用统一)；
          // 这里的描边只反映「选中」与「悬停」两种状态。
          final Color border = active
              ? AppTheme.accent
              : (hovered
                    ? AppTheme.accent.withValues(alpha: 0.45)
                    : AppTheme.divider);
          return Stack(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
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
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: dimmed
                            ? AppTheme.textSecondary
                            : (active ? AppTheme.accent : AppTheme.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$count',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              // 焦点环画在最上层。停用的胶囊没有回调，根本进不了焦点系统。
              if (focused) Positioned.fill(child: FocusRing(radius: 6)),
            ],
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
            state.library.scanStatus ?? '正在扫描. . .',
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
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
              style: TextStyle(fontSize: 13, color: color, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
