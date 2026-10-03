import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../services/cover_backdrop.dart';
import '../../theme/app_theme.dart';

/// 详情页背景：封面按 Mica 的做法处理过之后铺满，底部渐变回页面底色。
///
/// **算法换过一次**，两代的目的都是「用这张封面算出一层柔和的背景」，手段不同：
///
/// - 旧版：把封面按 64 像素宽解码、直接放大铺满，压暗画进图片自己的 alpha 里。
///   那时页面转场还会把整条路由同步光栅化成快照，整屏 `ImageFiltered` 的模糊要在
///   转场那一刻一次性付清 (最差一帧 67 ~ 100 ms)，所以用「降采样放大」替代模糊 ——
///   高斯模糊本就是对邻域求平均，降采样再线性放大做的是同一件事；
/// - 现在 (v1.13)：按参考实现 (WPF + GDI+ 的 `ImageHelper.cs`) 的 Mica 管线来做 ——
///   调对比度 → 加一层自上而下的黑遮罩 → 往封面的主色调上染一点 → 放大 2 倍后
///   高斯模糊。模糊改在 [CoverBackdropLoader] 里对一张 192 × 288 的小图**烘焙一次**，
///   与 widget 树无关，所以每帧的代价仍然只是一次纹理绘制，也没有 `ImageFiltered`
///   或 `Opacity` 图层。
///
/// 主色调只在这里用 (作为背景的染色)。参考把它交给窗口的强调色 (标题栏、按钮)，
/// 本应用没有那层 chrome，品牌强调色也统一是琥珀金，故不参与。
class DetailBackdrop extends StatefulWidget {
  const DetailBackdrop({super.key, required this.coverPath});

  final String? coverPath;

  @override
  State<DetailBackdrop> createState() => _DetailBackdropState();
}

class _DetailBackdropState extends State<DetailBackdrop> {
  CoverBackdrop? _backdrop;

  /// 最近一次请求的封面路径，用来丢掉过时的异步结果。
  String? _requested;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DetailBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverPath != widget.coverPath) {
      // 换封面时**不清空**旧图：清掉会让整页闪一下纯底色 (键盘扫过选集卡片时一张
      // 接一张地换，闪得最明显)，留住旧图等新的烤好再整张替换更干净。
      _load();
    }
  }

  Future<void> _load() async {
    final String? path = widget.coverPath;
    _requested = path;
    if (path == null || path.isEmpty) {
      if (mounted) {
        setState(() => _backdrop = null);
      }
      return;
    }
    final CoverBackdrop? backdrop = await CoverBackdropLoader.load(path);
    // 鼠标扫得快时会有多个请求在飞，只认最后一次那个的结果。
    if (!mounted || backdrop == null || _requested != path) {
      return;
    }
    setState(() => _backdrop = backdrop);
  }

  @override
  Widget build(BuildContext context) {
    final ui.Image? wash = _backdrop?.image;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const ColoredBox(color: AppTheme.background),
        // 背景没烤好之前只画页面底色：解码 96 像素的小图 + 烘焙一次模糊只要几毫秒，
        // 通常落在详情页淡入的头一两帧里，看不见「先空一下」。
        if (wash != null)
          RawImage(
            image: wash,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0x990A0C10),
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
