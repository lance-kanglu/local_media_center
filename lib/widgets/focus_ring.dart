import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 键盘焦点环：压在控件最上层的一圈强调色描边。
///
/// 全应用只保留这一种焦点表达 —— 谁拿到键盘焦点，谁就被这圈 2 像素的琥珀金环圈住；
/// 鼠标悬停仍旧走各控件自己的底色 / 描边变化，两种状态互不干扰。
///
/// **只在键盘操作时出现**。交给卡片 builder 的 `focused` 来自
/// `FocusableActionDetector.onShowFocusHighlight`，它受 `FocusManager.highlightMode`
/// 门控：鼠标一按下 (`PointerDownEvent`) 模式就切到 touch，环随之消失；之后按一下
/// 键盘又切回 traditional，环重新出现。因此这里不判断输入设备，只负责画。
///
/// 画在 `Stack` 最上层，而不是给控件本体加 `border`：本体边框画在子节点之下，
/// 一旦尺寸落在半个像素上 (悬停放大、小数网格) 就会从边缘渗出来 —— 海报卡片与
/// 详情页海报各踩过一次，见 `_PosterFrame` 与 `_Poster` 的注释。
class FocusRing extends StatelessWidget {
  const FocusRing({super.key, required this.radius, this.width = 2});

  /// 与控件本体的圆角一致 (通常比本体小 1)，环才贴着控件轮廓。
  final double radius;

  final double width;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: AppTheme.accent, width: width),
        ),
      ),
    );
  }
}
