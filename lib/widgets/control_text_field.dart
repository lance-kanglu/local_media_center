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
    this.onTapOutside,
    this.enabled = true,
    this.maxLines = 1,
    this.obscureText = false,
  });

  final Key? fieldKey;
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// 点到输入框外面时的回调。
  ///
  /// 桌面端 Flutter 默认会失焦，移动端默认什么都不做 (``EditableText`` 的
  /// `onTapOutside` 在移动端是空实现)。海报墙上这条是刚需：键盘一弹，墙只剩
  /// 一行，点空白处收不起键盘就只能去按返回键。需要这条语义的调用方自己传
  /// 「失焦」进来 (见 `home_top_bar.dart` 的搜索框)。
  final TapRegionCallback? onTapOutside;

  final bool enabled;
  final int? maxLines;

  /// 密码框用；默认明文。
  final bool obscureText;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(visualDensity: VisualDensity.standard),
      child: TextField(
        key: fieldKey,
        controller: controller,
        style: AppTheme.inputTextStyle,
        // **必须给一份非空 decoration**：当前 Flutter 版本里 `TextField` 只在
        // `decoration != null` 时才建 `InputDecorator` (框架 `text_field.dart` 的
        // `if (widget.decoration != null)`)，不传就是一条没有边框、没有底色、
        // 没有最小高度的裸输入行 (实测高 20，旁边的 36 高地槽对不齐)。
        decoration: decoration ?? const InputDecoration(),
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        onTapOutside: onTapOutside,
        enabled: enabled,
        maxLines: maxLines,
        obscureText: obscureText,
      ),
    );
  }
}
