import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'control_slot.dart';
import 'control_text_field.dart';

/// 手动输入媒体库路径。
///
/// Android 的 SAF 里有些位置根本换算不出真实文件路径 (「最近」「下载」这类文档
/// 提供器里的虚拟目录、`content://` 而不是 `/storage/...`) —— 系统选择器能选中
/// 它们，本程序却没法按路径扫描。系统对话框里没有「上一级」，这条兜底是唯一
/// 的出路：让用户把 `/storage/...` 直接打进来。
///
/// 校验在对话框里闭环：[submit] 就是 `LibraryController.addLibrary`，返回非 null
/// 的错误说明 (路径不存在 / 已经在列表里 / 受系统保护) 直接显示在输入框下面，
/// 用户改一改就能重试 —— 关掉对话框再从头点一遍是最差的体验。
class ManualPathDialog extends StatefulWidget {
  const ManualPathDialog({
    super.key,
    required this.submit,
    this.initialPath,
    this.reason,
  });

  /// 提交路径；返回 null 表示添加成功，非 null 是给用户看的错误说明。
  final Future<String?> Function(String path) submit;

  /// 输入框的初始内容 (通常是上一次选的目录)。
  final String? initialPath;

  /// 为什么走到手动输入这一步 (例如「这个位置换算不出文件路径」)。
  final String? reason;

  @override
  State<ManualPathDialog> createState() => _ManualPathDialogState();
}

class _ManualPathDialogState extends State<ManualPathDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialPath ?? '',
  );

  /// 正在提交：期间按钮停用，避免连点两次加两遍库。
  bool _busy = false;

  /// 上一次提交失败的原因，显示在输入框下面。
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final String path = _controller.text.trim();
    if (path.isEmpty) {
      setState(() => _error = '路径不能为空');
      return;
    }
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final String? error = await widget.submit(path);
    if (!mounted) {
      return;
    }
    if (error == null) {
      Navigator.of(context).pop(path);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('手动输入路径', style: TextStyle(fontSize: 17)),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (widget.reason != null) ...<Widget>[
              Text(
                widget.reason!,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
            ],
            const Text(
              '填媒体库文件夹在手机上的真实路径，例如 '
              '/storage/emulated/0/Movies。U 盘 / SD 卡填 '
              '/storage/<卷 id> 或它的实际挂载点都可以，程序会按卷 id 换算；'
              '媒体库可以指向整个存储，程序会自己在里面找含 Thumbs 的目录。',
              style: TextStyle(
                fontSize: 13,
                height: 1.7,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            ControlTextField(
              controller: _controller,
              decoration: const InputDecoration(
                hintText: '/storage/emulated/0',
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: AppTheme.errorColor,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ControlSlot(
          child: FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? '正在添加. . .' : '添加'),
          ),
        ),
      ],
    );
  }
}

/// 弹出 [ManualPathDialog]，返回添加成功的路径；取消返回 null。
Future<String?> showManualPathDialog(
  BuildContext context, {
  required Future<String?> Function(String path) submit,
  String? initialPath,
  String? reason,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext dialogContext) => ManualPathDialog(
      submit: submit,
      initialPath: initialPath,
      reason: reason,
    ),
  );
}
