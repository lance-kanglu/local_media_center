import 'package:flutter/material.dart';

import '../utils/app_platform.dart';

/// Android 平板的 UI 基准宽度 (逻辑像素)。
///
/// Windows 版在 1280 × 800 的逻辑视口里正好是用户认可的密度；Android 平板常见
/// 1385 × 866 (340 dpi / 2.125)，同样的逻辑尺寸会显得偏小，海报墙还会多出一列。
/// 用这个基准把 Android 的整个界面等比放大到 1280 宽的视口，文字、卡片、按钮
/// 的相对大小与 Windows 对齐。
const double kUiReferenceWidth = 1280;

/// Android 上整界面缩放系数；其它平台恒为 1。
///
/// 小于基准宽度 (手机 / 小窗口) 不缩小，超过 1.3 也不再放大，避免超高分辨率
/// 平板上元素大到不可用。
double uiScaleFor(Size size, {required bool isAndroid}) {
  if (!isAndroid) {
    return 1;
  }
  return (size.width / kUiReferenceWidth).clamp(1.0, 1.3).toDouble();
}

/// 把整个应用等比缩放到 [kUiReferenceWidth] 的逻辑视口。
///
/// 只改 `MediaQuery.size` 不够 —— 布局会变小但绘制仍是原尺寸；这里同时用
/// `Transform.scale` 把画布放大，二者配合才是真正的「UI 缩放」。`devicePixelRatio`
/// 同步放大，图片解码宽度与设备像素对齐仍按物理像素算。
class AppUiScale extends StatelessWidget {
  const AppUiScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData media = MediaQuery.of(context);
    final double scale = uiScaleFor(
      media.size,
      isAndroid: AppPlatform.isAndroid,
    );
    if (scale == 1) {
      return child;
    }

    final Size logicalSize = media.size / scale;
    return MediaQuery(
      data: media.copyWith(
        size: logicalSize,
        padding: media.padding / scale,
        viewInsets: media.viewInsets / scale,
        viewPadding: media.viewPadding / scale,
        devicePixelRatio: media.devicePixelRatio * scale,
      ),
      // 不能用 Transform.scale 直接包 SizedBox：MaterialApp 的根约束是紧的，
      // SizedBox 会被强制撑回整屏，缩放后右侧/底部越界。FittedBox 先给子节点
      // 松约束、再按父尺寸缩放，逻辑视口才会真正变成 1280 宽。
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: logicalSize.width,
          height: logicalSize.height,
          child: child,
        ),
      ),
    );
  }
}
