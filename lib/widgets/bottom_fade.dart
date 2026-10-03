import 'package:flutter/material.dart';

import 'baked_gradient.dart';

/// 一张海报底部的渐隐层 (顶端透明 → 底端 [color])。
///
/// 画的是 [bakedGradient] 烘焙好的小图，不是 `LinearGradient` —— 原因与实测数据
/// (每张海报每帧 1.2 ms，一屏 15 张就是 19.5 ms / 32 fps) 见那个函数的说明。
class BottomFade extends StatelessWidget {
  const BottomFade({
    super.key,
    this.color = const Color(0xCC000000),
    this.start = 0.5,
  });

  /// 底端的颜色；顶端是它的全透明版本。
  final Color color;

  /// 从这一比例 (0 ~ 1) 的高度开始渐隐 —— 0.5 即「上半段全透明，下半段渐到 [color]」。
  final double start;

  @override
  Widget build(BuildContext context) {
    return RawImage(
      image: bakedGradient(
        LinearGradient(
          begin: Alignment(0, start * 2 - 1),
          end: Alignment.bottomCenter,
          colors: <Color>[color.withValues(alpha: 0), color],
        ),
        // 竖向渐变的横向没有细节，一个像素宽就够；高度给 128 级台阶，拉到海报高度
        // (物理像素约 600) 后一行约 5 个物理像素，双线性插值下看不出台阶。
        width: 1,
        height: 128,
      ),
      fit: BoxFit.fill,
      filterQuality: FilterQuality.low,
    );
  }
}
