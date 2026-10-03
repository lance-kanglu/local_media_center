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
///
/// 传了 [width] 就把宽度也钉死 —— 一行里并列的动作按钮文案长短不一 (例如
/// 「浏览. . .」与「应用」)，各自按内容撑开就会有近一倍的宽度差，钉成同一个宽度
/// 才像一对。
class ControlSlot extends StatelessWidget {
  const ControlSlot({super.key, required this.child, this.width});

  /// 钉死的宽度；留空表示只统一高度、宽度按内容撑开。
  final double? width;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: width, height: AppTheme.controlHeight, child: child);
  }
}
