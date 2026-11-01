import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 统一高度的输入框。
///
/// 输入框的高度由「文字行高 + `contentPadding`」决定，而桌面端主题的
/// `VisualDensity.compact` 会再压掉 8 像素 —— 同一份 `contentPadding` 在 Android
/// 上得到 44、在 Windows 上得到 36，和旁边 `ControlSlot` 里的按钮对不齐。
/// 这里局部把密度钉成 [VisualDensity.standard]，配合 [AppTheme.inputTextStyle]
/// 的 20 行高与上下各 8 内边距，两端都正好是 [AppTheme.controlHeight]。
class ControlTextField extends StatelessWidget {
  const ControlTextField({
    super.key,
    this.fieldKey,
    this.controller,
    this.decoration,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.maxLines = 1,
  });

  final Key? fieldKey;
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(visualDensity: VisualDensity.standard),
      child: TextField(
        key: fieldKey,
        controller: controller,
        style: AppTheme.inputTextStyle,
        decoration: decoration,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        enabled: enabled,
        maxLines: maxLines,
      ),
    );
  }
}
