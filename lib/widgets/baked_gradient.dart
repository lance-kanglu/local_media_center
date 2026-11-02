import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 把一条固定的 [LinearGradient] 烘焙成一张小图并缓存，给逐帧绘制的控件用。
///
/// **为什么需要它**：Windows 上跑的是 Impeller 的 OpenGLES 后端，`BoxDecoration`
/// 里的 `LinearGradient` 是**每一帧**在光栅线程上现算的。本机实测 (2278 × 1369 物理
/// 像素 / DPR 2 / 165 Hz)：海报墙一屏 15 张海报，每张底部那条渐隐 1.2 ms，滚动时每帧
/// 19.5 ms，帧率被压在 32 fps；把同一条渐变换成这里烘焙好的小图之后，同样滚动 1.5 ms
/// 一帧、117 fps。渐变是死的，没有理由每帧重算。
///
/// 判读方法与前后对照数据见 `tool/scroll_profile.dart`；海报墙与占位封面上不许再出现
/// 逐帧画的渐变，这条由 `test/scroll_performance_test.dart` 守着。
///
/// [width] / [height] 是小图的像素尺寸，不是目标框的尺寸：图会被目标框拉伸。
/// 竖向 / 横向的渐变给短边 1 就够 (那一个方向本来就没有细节)；斜向的要按目标框的
/// 宽高比给足两个方向，否则拉成别的比例时斜角会跟着变 —— 渐变本身是线性的，双线性
/// 放大能把它原样还原，所以只要比例对，放大十几倍也与原渐变逐像素相符。
ui.Image bakedGradient(
  LinearGradient gradient, {
  required int width,
  required int height,
}) {
  // 键用结构相等的三元组，不是 `Object.hash`：只拿 hashCode 当键时两组不同
  // 渐变撞上就互相串图 (画出来是别人那条渐隐，且取决于调用顺序、不可复现)。
  final (LinearGradient, int, int) key = (gradient, width, height);
  final ui.Image? cached = _cache[key];
  if (cached != null) {
    return cached;
  }
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  final Rect rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
  final ui.Picture picture = recorder.endRecording();
  // 同步出图：调用点都在 build 里，异步的话第一帧会缺这一层。
  final ui.Image image = picture.toImageSync(width, height);
  picture.dispose();
  _cache[key] = image;
  return image;
}

/// 烘焙出来的小图。取值只有几组 (海报底部渐隐一组、占位封面每组标题色一组)，
/// 一次烘焙，进程内一直留着 —— 每张只有几十到几百字节。
final Map<(LinearGradient, int, int), ui.Image> _cache =
    <(LinearGradient, int, int), ui.Image>{};
