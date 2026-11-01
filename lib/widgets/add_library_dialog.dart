import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 「添加媒体库」选中的入口种类。
enum AddLibrarySource {
  /// 直接用一个具体目录 (快捷入口里点的那个)。
  directory,

  /// 交给系统选择器 (Android 是 SAF，Windows 是原生对话框)。
  systemPicker,

  /// 手动输入路径。
  manualInput,
}

/// [showAddLibraryDialog] 的选择结果。
class AddLibraryRequest {
  const AddLibraryRequest.directory(String this.path)
    : source = AddLibrarySource.directory;

  const AddLibraryRequest.systemPicker()
    : source = AddLibrarySource.systemPicker,
      path = null;

  const AddLibraryRequest.manualInput()
    : source = AddLibrarySource.manualInput,
      path = null;

  final AddLibrarySource source;

  /// [AddLibrarySource.directory] 时是要添加的目录。
  final String? path;
}

/// 添加媒体库的第一步：给几条不用在 SAF 里逐层点的路。
///
/// SAF 的选择器要从根目录一层层点进去，而用户想加的库往往就是整块存储或
/// 某个卷的根 —— 这些都是 `PlatformBridge.storageRoots()` 已经知道的路径，
/// 列在这里一点就加。系统选择器与手动输入仍然保留：前者能挑任意子目录，
/// 后者是换算不出真实路径时 (见 `ManualPathDialog`) 的出路。
///
/// [existingPaths] 里已有的目录画成不可点 + 「已添加」，省得用户点了才被告知
/// 「该文件夹已经在媒体库列表中」。
class AddLibraryDialog extends StatelessWidget {
  const AddLibraryDialog({
    super.key,
    required this.roots,
    this.existingPaths = const <String>[],
  });

  /// 快捷入口 (存储根目录)。空表时这一段整块不出现。
  final List<String> roots;

  final List<String> existingPaths;

  bool _added(String path) {
    return existingPaths.any(
      (String existing) => existing.toLowerCase() == path.toLowerCase(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('添加媒体库', style: TextStyle(fontSize: 17)),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                '媒体库可以指向整块存储，程序会自己在里面找含 Thumbs 的文件夹；'
                '扫描整个存储会比扫一个子目录慢一些。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (roots.isNotEmpty) ...<Widget>[
                const SizedBox(height: 14),
                _RowsLabel('快捷入口'),
                for (final String root in roots)
                  _ChoiceRow(
                    icon: Icons.sd_storage_rounded,
                    label: root,
                    hint: _added(root) ? '已添加' : null,
                    onPressed: _added(root)
                        ? null
                        : () =>
                              Navigator.of(context)
                                  .pop(AddLibraryRequest.directory(root)),
                  ),
              ],
              const SizedBox(height: 14),
              _RowsLabel('其它方式'),
              _ChoiceRow(
                icon: Icons.folder_open_rounded,
                label: '用系统选择器选择. . .',
                onPressed: () =>
                    Navigator.of(context)
                        .pop(const AddLibraryRequest.systemPicker()),
              ),
              _ChoiceRow(
                icon: Icons.keyboard_rounded,
                label: '手动输入路径. . .',
                onPressed: () =>
                    Navigator.of(context)
                        .pop(const AddLibraryRequest.manualInput()),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

/// 「快捷入口」「其它方式」这两行小标题。
class _RowsLabel extends StatelessWidget {
  const _RowsLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
      ),
    );
  }
}

/// 一行可点的入口：图标 + 文字 (+ 末尾的灰色说明)。
///
/// 用 [TextButton] 而不是裸 `GestureDetector` 是为了键盘：Tab 走得到、Enter 打得开
/// (与设置页那行「存在未收录的目录」同一个理由)。
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.hint,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// 末尾的灰色小字，例如「已添加」。
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null;
    final Color color = enabled ? AppTheme.textPrimary : AppTheme.textSecondary;
    return TextButton(
      style: TextButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        foregroundColor: color,
        overlayColor: AppTheme.accent.withValues(alpha: 0.08),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
      ),
      onPressed: onPressed,
      child: Row(
        children: <Widget>[
          Icon(
            icon,
            size: 18,
            color: enabled ? AppTheme.accent : AppTheme.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (hint != null) ...<Widget>[
            const SizedBox(width: 10),
            Text(
              hint!,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 弹出 [AddLibraryDialog]，取消时返回 null。
Future<AddLibraryRequest?> showAddLibraryDialog(
  BuildContext context, {
  required List<String> roots,
  List<String> existingPaths = const <String>[],
}) {
  return showDialog<AddLibraryRequest>(
    context: context,
    builder: (BuildContext dialogContext) =>
        AddLibraryDialog(roots: roots, existingPaths: existingPaths),
  );
}
