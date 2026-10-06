import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 把控件钉到统一高度的槽里，让需要等高的控件真正等高。
///
/// 输入框按主题画出来正好是 [AppTheme.controlHeight]，Material 按钮却只画到 32：
/// 它的 `minimumSize` (64 × 40) 与 `padding` 都要再减掉桌面端密度的 8 像素
/// (`VisualDensity.compact` 的 `baseSizeAdjustment.dy`)，于是带边框 / 带底色的按钮
/// 比旁边的输入框矮 4 像素，看着像缩在输入框里。外面套一层固定高度的槽，紧约束会
/// 把按钮本体 (`ConstrainedBox` → `Material`) 一起撑满，两者就齐平了。
///
/// **凡是要求与 [AppTheme.controlHeight] 齐平的按钮都要套上它，旁边有没有输入框
/// 都一样**：Material 按钮的自然高度是「一行文字 + 上下各 8 的桌面端内边距」
/// (真实字体下约 34、测试字体下 32)，本身就够不到 36。设置页里几个同名的「应用」
/// 按钮就因为「旁边没有输入框，不需要凑」而差过 2 ~ 4 像素 (v1.26 修) —— 别按
/// 「旁边有没有输入框」来决定套不套，按「它要不要和 36 的控件对齐」来决定。
///
/// 传了 [width] 就把宽度也钉死 —— 一行里并列的动作按钮文案长短不一 (例如
/// 「浏览. . .」与「应用」) 时可以钉成同一个宽度；宽度默认不钉，各按自己的文案
/// 撑开 (见 v1.25 里 mpv 路径行改回自然宽度的那一次)。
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
