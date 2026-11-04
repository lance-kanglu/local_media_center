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
    final List<LibraryConfig> libraries = state.library.libraries;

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
                entryCount: state.library.entryCountOf(libraries[i].path),
                skippedVideoDirCount: state.library.skippedVideoDirCountOf(
                  libraries[i].path,
                ),
                unreadableDirCount: state.library.unreadableDirCountOf(
                  libraries[i].path,
                ),
                tooDeepDirCount: state.library.tooDeepDirCountOf(
                  libraries[i].path,
                ),
                skippedVideoDirs: state.library.skippedVideoDirsOf(
                  libraries[i].path,
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({
    required this.library,
    required this.entryCount,
    required this.skippedVideoDirCount,
    required this.skippedVideoDirs,
    required this.unreadableDirCount,
    required this.tooDeepDirCount,
  });

  final LibraryConfig library;
  final int entryCount;

  /// 含视频但没有 Thumbs 的目录：这是「明明有视频却不在海报墙上」的答案，
  /// 大于 0 时在这行下面给出可点开的说明。
  final int skippedVideoDirCount;

  /// 上述目录的路径样本 (数量给全，路径封顶)，见 [LibraryScanResult.skippedVideoDirs]。
  final List<String> skippedVideoDirs;

  /// 扫描途中读不了的目录数：结果可能不完整，在这行里顺带说一句
  /// (完整说明在首页的状态条里，见 `LibraryController.scanError`)。
  final int unreadableDirCount;

  /// 嵌套超过扫描深度上限、这一轮没下探的目录数：也是「墙上少了作品」的一种，
  /// 与「读不了」分开说 —— 它不是错误，是入口埋得太深。
  final int tooDeepDirCount;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final String? error = _errorOf(state, library.path);
    // 停用的媒体库不参与扫描，图标跟着去色：这套配色里琥珀金专表「在用」，
    // 灰 (次级文字色) 专表「不生效」，与标签知识里僵尸标签的灰是同一个意思。
    // 出错是红色 (图标与原因文字共用一份，别让两处红色各走各的)。
    final Color iconColor = error != null
        ? AppTheme.errorColor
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
                    error ?? _countText(),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: error == null
                          ? AppTheme.textSecondary
                          : AppTheme.errorColor,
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
              if (error == null && skippedVideoDirCount > 0) ...<Widget>[
                const SizedBox(height: 4),
                _SkippedDirsLink(
                  count: skippedVideoDirCount,
                  samples: skippedVideoDirs,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        Tooltip(
          message: library.enabled ? '停用 (不参与扫描)' : '启用',
          child: Switch(
            value: library.enabled,
            onChanged: (_) => state.library.toggleLibrary(library.path),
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

  /// 「N 个海报入口」；读不了的目录数顺带在后缀里说一句。
  String _countText() {
    final List<String> parts = <String>['$entryCount 个海报入口'];
    if (unreadableDirCount > 0) {
      parts.add('$unreadableDirCount 个目录读不了');
    }
    if (tooDeepDirCount > 0) {
      parts.add('$tooDeepDirCount 个目录嵌套过深未扫');
    }
    return parts.join(' · ');
  }

  static String? _errorOf(AppState state, String path) {
    final ScanReport? report = state.library.report;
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

/// 媒体库行里「存在未收录的目录」那行提示，点开列出样本路径。
///
/// 看着是一行文字，骨子里是 `TextButton`：没有底色与悬停高亮，内边距为零，
/// 左缘与上面的名字、路径齐平 (按钮自带的 6 像素内边距会把它顶进去 6 像素)。
/// 不用裸 `GestureDetector` 就是为了键盘：Tab 走得到它、Enter 打得开弹窗。
/// 文字用琥珀金 `AppTheme.accent`，一眼看出可点。
class _SkippedDirsLink extends StatelessWidget {
  const _SkippedDirsLink({required this.count, required this.samples});

  /// 未收录目录的总数 —— 弹窗里列不全时用它算出「其余 N 个」。
  final int count;

  final List<String> samples;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: AppTheme.accent,
          overlayColor: Colors.transparent,
          padding: EdgeInsets.zero,
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          alignment: Alignment.centerLeft,
        ),
        onPressed: () => _showSkippedDirsDialog(context),
        child: const Text(
          '存在未收录的目录',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5),
        ),
      ),
    );
  }

  Future<void> _showSkippedDirsDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('未收录的目录', style: TextStyle(fontSize: 17)),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                '这些目录里有视频文件，但目录下没有直接的 Thumbs 文件夹，'
                '所以不是海报入口。把封面放进目录下的 Thumbs 文件夹，'
                '重新扫描即可收录。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (final String path in samples) ...<Widget>[
                        SelectableText(
                          path,
                          style: const TextStyle(fontSize: 11.5, height: 1.6),
                        ),
                      ],
                      if (count > samples.length)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '…… 其余 ${count - samples.length} 个未列出',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}
