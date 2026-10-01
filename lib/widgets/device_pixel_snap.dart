import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 把子节点对齐到整数设备像素后再画，并可围绕中心整体缩放。
///
/// **为什么需要它**：海报卡的尺寸由网格算出来，常常落在半个设备像素上 —— 本机实测是
/// 188.5 × 282.75 逻辑像素 (DPR 2 即 377 × 565.5 物理像素)，滚动位置也可能带小数。
/// 这时海报最外一圈像素只有部分覆盖率，会被抗锯齿混成一条比周围亮 (或暗) 的细线；而
/// 卡片底部又压着一层渐隐，渐隐在那一行同样是半覆盖，两者叠加就让这条线格外显眼。
/// 悬停放大到 1.035 会得到另一组小数，于是同一条细线会在另一些海报上冒出来 ——
/// 「有的海报悬停才有、有的常态就有」正是这么来的。
///
/// 这里**只改绘制、不动布局**：把子节点缩放后的落点与尺寸都取整到设备像素，再把子节点
/// 重新映射到这个对齐后的矩形上。边缘那一行因此是满覆盖，不会再被抗锯齿混出细线，而
/// 卡片尺寸、位置与命中区域与对齐前完全一致。
class DevicePixelSnap extends SingleChildRenderObjectWidget {
  const DevicePixelSnap({
    super.key,
    this.scale = 1,
    required this.devicePixelRatio,
    super.child,
  });

  /// 缩放倍数，围绕子节点中心放大，用于海报的悬停放大动画。
  final double scale;

  /// 当前设备像素比，传 `MediaQuery.devicePixelRatioOf(context)`。
  final double devicePixelRatio;

  @override
  RenderDevicePixelSnap createRenderObject(BuildContext context) =>
      RenderDevicePixelSnap(scale: scale, devicePixelRatio: devicePixelRatio);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderDevicePixelSnap renderObject,
  ) {
    renderObject
      ..scale = scale
      ..devicePixelRatio = devicePixelRatio;
  }
}

/// [DevicePixelSnap] 的渲染对象，见其文档。
class RenderDevicePixelSnap extends RenderProxyBox {
  RenderDevicePixelSnap({
    required double scale,
    required double devicePixelRatio,
  }) {
    _scale = scale;
    _devicePixelRatio = devicePixelRatio;
  }

  double _scale = 1;
  double get scale => _scale;
  set scale(double value) {
    if (value == _scale) {
      return;
    }
    _scale = value;
    markNeedsPaint();
  }

  double _devicePixelRatio = 1;
  double get devicePixelRatio => _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) {
      return;
    }
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  /// 取整到最近的设备像素：结果一定是 1 / devicePixelRatio 的整数倍。
  double _snap(double logical) =>
      (logical * _devicePixelRatio).roundToDouble() / _devicePixelRatio;

  @override
  void paint(PaintingContext context, Offset offset) {
    final Size natural = size;
    final Size scaled = Size(
      _snap(natural.width * _scale),
      _snap(natural.height * _scale),
    );
    final Offset topLeft =
        natural.center(Offset.zero) -
        Offset(scaled.width / 2, scaled.height / 2);
    // 对齐的是「屏幕上的落点」而不是局部坐标，所以要先取全局位置再回推修正量。
    final Offset globalTopLeft = localToGlobal(topLeft);
    final Offset correction = Offset(
      _snap(globalTopLeft.dx) - globalTopLeft.dx,
      _snap(globalTopLeft.dy) - globalTopLeft.dy,
    );

    if (_scale == 1 && scaled == natural && correction == Offset.zero) {
      super.paint(context, offset);
      return;
    }

    final Matrix4 transform = Matrix4.identity()
      ..translateByDouble(correction.dx, correction.dy, 0, 1)
      ..translateByDouble(topLeft.dx, topLeft.dy, 0, 1)
      ..scaleByDouble(
        scaled.width / natural.width,
        scaled.height / natural.height,
        1,
        1,
      );
    context.pushTransform(
      needsCompositing,
      offset,
      transform,
      (PaintingContext ctx, Offset childOffset) =>
          super.paint(ctx, childOffset),
    );
  }
}
