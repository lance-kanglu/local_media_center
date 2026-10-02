import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../widgets/media_image.dart';

/// 背景封面按 64 像素宽解码，再交给 GPU 放大。
const int _kBackdropCacheWidth = 64;

/// 背景压暗的强度，与底部渐变叠加后得到的亮度与旧版 (模糊图叠 50% 不透明度) 一致。
const double _kBackdropOpacity = 0.5;

/// 背景：海报降采样放大后压暗，底部渐变回页面底色。
///
/// 这里刻意**不做高斯模糊**。原先的写法是 `ImageFiltered` + sigma 46 的整屏模糊，
/// 再套一层 `Opacity(0.5)`：一次转场里 Flutter 会把整条路由同步光栅化成一张快照
/// (Material 的 zoom 转场用 `SnapshotWidget`，内部是 `Layer.toImageSync`)，于是那次
/// 整屏模糊会以**一次性几十毫秒**的形式整块砸在光栅线程上 —— 本机 2560 × 1600 @
/// 165 Hz 实测，一次转场里最差的一帧光栅耗时 67 ~ 100 ms (平滑帧只有 1 ~ 2 ms)，
/// 人眼看到的就是「进详情页时顿一下」。
///
/// 把封面按 64 像素宽解码、再交给 GPU 放大，得到的同样是「只剩大片色块」的图：
/// 高斯模糊本来就是对邻域求平均，降采样再线性放大做的正是同一件事，观感几乎没差别，
/// 而绘制成本只剩一次纹理采样。
class DetailBackdrop extends StatelessWidget {
  const DetailBackdrop({
    super.key,
    required this.coverPath,
    required this.title,
  });

  final String? coverPath;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const ColoredBox(color: AppTheme.background),
        if (coverPath != null)
          // 压暗直接画进这张图里 ([MediaImage.opacity])，不要再套 `Opacity` widget：
          // 后者会给整屏开一个离屏图层。
          MediaImage(
            path: coverPath,
            label: title,
            cacheWidth: _kBackdropCacheWidth,
            opacity: _kBackdropOpacity,
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0xB30A0C10),
                Color(0xE60A0C10),
                AppTheme.background,
                AppTheme.background,
              ],
              stops: <double>[0, 0.34, 0.66, 1],
            ),
          ),
        ),
      ],
    );
  }
}
