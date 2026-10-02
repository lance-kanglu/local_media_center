import 'package:flutter/material.dart';

/// 把子节点按比例放大一点点、再让外层的圆角裁剪切掉最外一圈。
///
/// 用来干掉海报源图**自带的**那圈亮边：扫描 / 抓来的封面常常在最外一行或一列压着
/// 一条比邻近像素亮两三倍的细线 (本机实测「全修。」那张 1080 × 1527 的封面，第 0 行
/// 均值 (93, 63, 66)、第 1 行 (41, 10, 14)；最后一行 (106, 125, 165)、倒数第二行
/// (30, 51, 96))。`BoxFit.cover` 只在源图比 2:3 更「窄高」时才裁上下，这张更宽，
/// 于是那两行被原样画在海报的上下边缘，看着就像镶了一圈描边 —— 在应用侧去掉边框
/// 也没用，因为线是图里带的。
///
/// 裁掉的量取 1 个逻辑像素：缩放后约等于源图的 2 ~ 5 行 (1080 宽的封面缩到 232 逻辑
/// 像素时，1 逻辑像素 ≈ 4.6 源像素)，足够把那条线连同降采样时被它污染的第一行一起
/// 切掉，而整张图只放大千分之几，肉眼与像素都看不出差别。
///
/// 代价只有一层 `OverflowBox`：不产生 `saveLayer`，也不额外解码 (解码宽度已经把这个
/// 放大量算进去了，见 [AppTheme.coverCacheWidth])。
class EdgeCrop extends StatelessWidget {
  const EdgeCrop({super.key, required this.inset, required this.child});

  /// 四边各切掉多少逻辑像素；非正数时原样返回 [child]。
  final double inset;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (inset <= 0) {
      return child;
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth + inset * 2;
        final double height = constraints.maxHeight + inset * 2;
        return OverflowBox(
          alignment: Alignment.center,
          minWidth: width,
          maxWidth: width,
          minHeight: height,
          maxHeight: height,
          child: SizedBox(width: width, height: height, child: child),
        );
      },
    );
  }
}
