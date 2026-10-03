import 'package:flutter/material.dart';

import '../../models/media_library.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/picker_actions.dart';
import 'settings_panel.dart';

/// 设置页的媒体库管理面板。
class LibrariesSection extends StatelessWidget {
  const LibrariesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final List<LibraryConfig> libraries = state.libraries;

    return SettingsPanel(
      title: '媒体库',
      icon: Icons.video_library_outlined,
      trailing: TextButton.icon(
        onPressed: () => pickAndAddLibrary(context),
        icon: const Icon(Icons.add_rounded, size: 16),
        label: const Text('添加媒体库'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (libraries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '还没有媒体库。添加一个本地文件夹，程序会在其中寻找含 Thumbs 文件夹的目录作为海报入口。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: AppTheme.textSecondary,
                ),
              ),
            )
          else
            for (int i = 0; i < libraries.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 20),
              _LibraryRow(
                library: libraries[i],
                entryCount: state.entryCountOf(libraries[i].path),
              ),
            ],
        ],
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.library, required this.entryCount});

  final LibraryConfig library;
  final int entryCount;

  /// 扫描出错时的警示色 (图标与原因文字共用一份，别让两处红色各走各的)。
  static const Color _errorColor = Color(0xFFE06C75);

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final String? error = _errorOf(state, library.path);
    // 停用的媒体库不参与扫描，图标跟着去色：这套配色里琥珀金专表「在用」，
    // 灰 (次级文字色) 专表「不生效」，与标签知识里僵尸标签的灰是同一个意思。
    final Color iconColor = error != null
        ? _errorColor
        : (library.enabled ? AppTheme.accent : AppTheme.textSecondary);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Icon(
          error == null ? Icons.folder_rounded : Icons.folder_off_rounded,
          size: 18,
          color: iconColor,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(
                    library.displayName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    error ?? '$entryCount 个海报入口',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: error == null
                          ? AppTheme.textSecondary
                          : _errorColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SelectableText(
                library.path,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Tooltip(
          message: library.enabled ? '停用 (不参与扫描)' : '启用',
          child: Switch(
            value: library.enabled,
            onChanged: (_) => state.toggleLibrary(library.path),
          ),
        ),
        IconButton(
          tooltip: '从媒体库列表移除 (不会删除磁盘上的文件)',
          onPressed: () => _confirmRemove(context, state, library),
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
        ),
      ],
    );
  }

  static String? _errorOf(AppState state, String path) {
    final ScanReport? report = state.report;
    if (report == null) {
      return null;
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == path && !result.ok) {
        return result.error;
      }
    }
    return null;
  }

  static Future<void> _confirmRemove(
    BuildContext context,
    AppState state,
    LibraryConfig library,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('移除媒体库', style: TextStyle(fontSize: 17)),
        content: Text(
          '将「${library.displayName}」从媒体库列表移除？\n'
          '磁盘上的文件不会被删除，只影响本程序的索引。',
          style: const TextStyle(fontSize: 13, height: 1.7),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await state.removeLibrary(library.path);
    }
  }
}
