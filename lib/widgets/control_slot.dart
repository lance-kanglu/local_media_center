import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 把控件钉到统一高度的槽里，让同一行的输入框与按钮真正等高。
///
/// 输入框按主题画出来正好是 [AppTheme.controlHeight]，Material 按钮却只画到 32：
/// 它的 `minimumSize` (64 × 40) 与 `padding` 都要再减掉桌面端密度的 8 像素
/// (`VisualDensity.compact` 的 `baseSizeAdjustment.dy`)，于是带边框 / 带底色的按钮
/// 比旁边的输入框矮 4 像素，看着像缩在输入框里。外面套一层固定高度的槽，紧约束会
/// 把按钮本体 (`ConstrainedBox` → `Material`) 一起撑满，两者就齐平了。
///
/// 只在「按钮旁边就是输入框」的行里用：别处按钮自带的高度已经是对的，
/// 无事可做的槽只会让下一个人以为这里藏着什么玄机。
class ControlSlot extends StatelessWidget {
  const ControlSlot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(height: AppTheme.controlHeight, child: child);
  }
}
