import 'package:flutter/material.dart';

/// 只做淡入淡出的页面转场，挂在主题上给所有 [MaterialPageRoute] 用。
///
/// 为什么不用 Material 默认的 zoom 转场：它把进入 / 退出的两条路由**同步
/// 光栅化成快照**再缩放 (`SnapshotWidget` → `Layer.toImageSync`)，路由里任何
/// 离屏渲染都在这一刻一次性付清；而关掉快照继续缩放活树更糟 —— 每一帧都要按
/// 新的缩放比例把整条路由重光栅一遍 (本机实测比带快照还慢一倍，见
/// AGENTS.md「性能不变量」的对照数据)。
///
/// 淡入只动透明度：页面内容在自己的 `RepaintBoundary` 里录一次，转场期间
/// 每帧只做合成，`Hero` 负责封面的飞行。
class FadePageTransitionsBuilder extends PageTransitionsBuilder {
  const FadePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T>? route,
    BuildContext? context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOut,
        reverseCurve: Curves.easeIn,
      ),
      child: child,
    );
  }
}
