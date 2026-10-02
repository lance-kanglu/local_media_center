// 封面主色调提取与 Mica 背景的处理管线。
//
// 逐条移植自参考实现 (WPF + GDI+，`ImageHelper.cs` 的 `GetMajorColor` /
// `AdjustColor` / `AddMask` / `AdjustContrast`)，只做两处与平台有关的适配：
//
// - 参考里这些操作写在 `System.Drawing.Bitmap` 上；这里改成对 **RGBA 字节数组**
//   的纯函数，于是可以脱离 UI 单测，也不需要任何图像库；
// - 参考的模糊由 GDI+ 完成；这里把数值部分 (对比度 / 遮罩 / 染色) 与模糊拆开，
//   数值部分在 `micaWashPixels` 里算完，模糊交给 `CoverBackdropLoader` 用一次性
//   的离屏 `ImageFilter` 做 (小图上做一次，不进 widget 树，见那里的说明)。
//
// 参考实现给的参数本文件原样沿用：主色调的量化步长 16、过滤过黑过白的阈值 24 / 230、
// 权重里的亮度锚点 0.6 与系数 1.8；Mica 的对比度 (暗色 −1)、遮罩 alpha (暗色
// 150 → 180)、放大倍数 2。
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// 从 RGBA 像素里取主色调 (参考的 `GetMajorColor`)。
///
/// 过程：按 `skip` 跳着采样 → 颜色量化到 16 的倍数分桶 → 丢掉过黑 (均值 < 24) 与
/// 过白 (均值 > 230) 的像素 → 每个桶按 `数量 × 饱和度 × (1 − |亮度 − 0.6| × 1.8)`
/// 计权重 → 取权重最大的桶里那些像素的**均值**作为主色调。
///
/// 饱和度越高、亮度越接近 0.6，越可能是「这张图想表达的颜色」；加权而不是简单取
/// 出现最多的颜色，就是为了不让大片灰底把有颜色的主体压掉。
Color dominantColorOf(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0) {
    return const Color(0xFF808080); // 参考里的 Colors.Gray
  }
  final int skip = math.max(1, math.min(width, height) ~/ 100);

  final Map<int, _ColorBucket> buckets = <int, _ColorBucket>{};
  int pixelCount = 0;

  for (int y = 0; y < height; y += skip) {
    for (int x = 0; x < width; x += skip) {
      final int offset = (y * width + x) * 4;
      if (offset + 3 >= rgba.length) {
        continue;
      }
      final int r = rgba[offset];
      final int g = rgba[offset + 1];
      final int b = rgba[offset + 2];

      // 排除极端黑白色。
      final int average = (r + g + b) ~/ 3;
      if (average < 24 || average > 230) {
        continue;
      }

      // 量化颜色，减少相似颜色的数量。
      final int key =
          ((r ~/ 16 * 16) << 16) | ((g ~/ 16 * 16) << 8) | (b ~/ 16 * 16);
      buckets.putIfAbsent(key, () => _ColorBucket()).add(r, g, b);
      pixelCount++;
    }
  }

  if (pixelCount == 0 || buckets.isEmpty) {
    return const Color(0xFF808080);
  }

  Color? best;
  double bestWeight = double.negativeInfinity;
  for (final _ColorBucket bucket in buckets.values) {
    final double r = bucket.meanR / 255;
    final double g = bucket.meanG / 255;
    final double b = bucket.meanB / 255;
    final (double _, double s, double l) = rgbToHsl(r, g, b);

    // 颜色越饱和越有可能是主色调；过亮或过暗的颜色权重降低。
    final double weight = bucket.count * s * (1 - (l - 0.6).abs() * 1.8);
    if (weight > bestWeight) {
      bestWeight = weight;
      best = Color.fromARGB(255, bucket.meanR, bucket.meanG, bucket.meanB);
    }
  }
  return best ?? const Color(0xFF808080);
}

/// 把主色调微调成适合做界面强调色的颜色 (参考的 `AdjustColor`)。
///
/// 分四步：按明暗模式调亮度 → 分层调饱和度 → 对红 / 绿 / 蓝 / 黄四个色相区间做
/// 差异化处理 → 最后夹一次亮度。本应用恒为暗色，[darkMode] 传 true；亮色那一支
/// 一并移植过来，一是保持与参考逐行对应，二是方便单测两条分支。
Color adjustForUi(Color color, {required bool darkMode}) {
  final (double h, double s0, double l0) = rgbToHsl(color.r, color.g, color.b);
  double s = s0;
  double l = l0;

  final bool nearGrayscale = s < 0.15; // 判断是否接近灰度

  // 1. 基于 UI 模式进行初步亮度调整。
  if (darkMode) {
    // 暗色模式下避免颜色过暗，提高整体亮度。
    if (l < 0.5) {
      l = 0.3 + l * 0.5;
    }
    if (nearGrayscale) {
      l = math.max(l, 0.4);
    }
  } else {
    // 亮色模式下避免颜色过亮，降低整体亮度。
    if (l > 0.5) {
      l = 0.3 + l * 0.4;
    }
    if (nearGrayscale) {
      l = math.min(l, 0.6);
    }
  }

  // 2. 调整饱和度。
  if (!nearGrayscale) {
    if (s > 0.7) {
      // 高饱和度降低，但是暗色模式需要更鲜明的颜色。
      s = darkMode ? 0.7 - (s - 0.7) * 0.2 : 0.65 - (s - 0.7) * 0.4;
    } else if (s > 0.4) {
      s = darkMode ? s * 0.85 : s * 0.75;
    } else if (s > 0.1) {
      s = darkMode ? math.min(0.5, s * 1.5) : math.min(0.4, s * 1.3);
    }
  }

  // 3. 特殊色相区域的处理 (仅处理有明显色相的颜色)。
  if (!nearGrayscale) {
    if (h <= 0.08 || h >= 0.92) {
      // 红色区域。
      if (darkMode) {
        s = math.min(0.7, s * 1.1);
        l = math.min(0.8, l * 1.15);
      } else {
        s *= 0.8;
        l = math.max(0.4, l * 0.9);
      }
    } else if (h >= 0.25 && h <= 0.42) {
      // 绿色区域。
      if (darkMode) {
        s *= 0.85;
        l = math.min(0.7, l * 1.2);
      } else {
        s *= 0.75;
      }
    } else if (h >= 0.58 && h <= 0.75) {
      // 蓝色区域。
      if (darkMode) {
        s = math.min(0.85, s * 1.2);
        l = math.min(0.7, l * 1.25);
      } else {
        s = math.min(0.7, math.max(0.4, s));
      }
    } else if (h > 0.08 && h < 0.25) {
      // 黄色区域。
      if (darkMode) {
        s *= 0.8;
        l = math.min(0.75, l * 1.2);
      } else {
        s *= 0.7;
        l = math.max(0.5, l * 0.9);
      }
    }
  }

  // 4. 最终亮度修正：保证在各种 UI 模式下都有足够的对比度。
  if (darkMode && l < 0.3) {
    l = 0.3;
  }
  if (!darkMode && l > 0.7) {
    l = 0.7;
  }

  final (double r, double g, double b) = hslToRgb(h, s, l);
  return Color.fromARGB(
    255,
    (r * 255).round().clamp(0, 255),
    (g * 255).round().clamp(0, 255),
    (b * 255).round().clamp(0, 255),
  );
}

/// 把封面小图处理成 Mica 背景的像素：调对比度 → 加遮罩 → 往主色调上染一点。
///
/// 逐条对应参考的 `ApplyMicaEffect` 前两步 (`AdjustContrast` + `AddMask`)；
/// 第三步「放大 2× 再高斯模糊」由 `CoverBackdropLoader` 负责。最后的染色是本项目
/// 的适配：参考把主色调交给窗口强调色 (WPF 的标题栏 / 控件)，我们没有那层 chrome，
/// 于是按真实 Mica 的语义 (壁纸 + 强调色染色) 把它用在背景上，强度取 [_tintStrength]。
///
/// 输出是不透明的 RGBA (alpha 恒为 255)：将来要压暗就往背景色方向混，别去动 alpha，
/// 那样又得引一层离屏图层。
Uint8List micaWashPixels(
  Uint8List rgba,
  int width,
  int height, {
  required bool darkMode,
  required Color tint,
  double tintStrength = _tintStrength,
}) {
  final Uint8List out = Uint8List(rgba.length);
  // 参考：对比度 (100 + p) / 100 再平方；暗色 p = -1、亮色 p = -20。
  final double contrastPercent = darkMode ? -1 : -20;
  double contrast = (100 + contrastPercent) / 100;
  contrast *= contrast;

  final int maskAlphaFrom = darkMode ? 150 : 160;
  final int maskAlphaTo = darkMode ? 180 : 200;
  final double maskR = darkMode ? 0 : 1;
  final double maskG = darkMode ? 0 : 1;
  final double maskB = darkMode ? 0 : 1;
  final double tintR = tint.r;
  final double tintG = tint.g;
  final double tintB = tint.b;

  final double rows = math.max(1, height - 1);
  for (int y = 0; y < height; y++) {
    // 遮罩是自上而下的线性渐变。
    final double t = y / rows;
    final double maskAlpha =
        (maskAlphaFrom + (maskAlphaTo - maskAlphaFrom) * t) / 255;
    for (int x = 0; x < width; x++) {
      final int offset = (y * width + x) * 4;
      if (offset + 3 >= rgba.length) {
        continue;
      }
      double r = rgba[offset] / 255;
      double g = rgba[offset + 1] / 255;
      double b = rgba[offset + 2] / 255;

      // 1. 调对比度：在 HSL 里缩放「与中灰的距离」。
      final (double h, double s, double l) = rgbToHsl(r, g, b);
      final double adjusted = (l - 0.5) * contrast + 0.5;
      final (double ar, double ag, double ab) = hslToRgb(h, s, adjusted);
      r = ar;
      g = ag;
      b = ab;

      // 2. 遮罩 (参考里是用同样的渐变画一层黑 / 白，等价于按 alpha 混合)。
      r = r * (1 - maskAlpha) + maskR * maskAlpha;
      g = g * (1 - maskAlpha) + maskG * maskAlpha;
      b = b * (1 - maskAlpha) + maskB * maskAlpha;

      // 3. 往主色调上染一点，让背景带上这张封面的颜色身份。
      r = r + (tintR - r) * tintStrength;
      g = g + (tintG - g) * tintStrength;
      b = b + (tintB - b) * tintStrength;

      out[offset] = (r * 255).round().clamp(0, 255);
      out[offset + 1] = (g * 255).round().clamp(0, 255);
      out[offset + 2] = (b * 255).round().clamp(0, 255);
      out[offset + 3] = 255;
    }
  }
  return out;
}

/// 背景往主色调上染的比例。
///
/// 参考里背景不染色 (主色调只给强调色)，这里按真实 Mica 的语义补上。取 0.18：
/// 封面的色块分布仍然看得出来 (参考截图里左右两半的颜色差异就是这么来的)，同时
/// 整块背景明显带上主色调 —— 太大就成了纯色块，太小则与不染色没区别。
const double _tintStrength = 0.18;

/// RGB (0~1) → HSL (0~1)，参考 `RgbToHsl` 的逐行移植。
(double h, double s, double l) rgbToHsl(double r, double g, double b) {
  final double max = math.max(r, math.max(g, b));
  final double min = math.min(r, math.min(g, b));
  double l = (max + min) / 2;
  double h = 0;
  double s = 0;

  if (max == min) {
    // 无色调 (灰色)。
    return (h, s, l);
  }

  final double d = max - min;
  s = l > 0.5 ? d / (2 - max - min) : d / (max + min);

  if (max == r) {
    h = (g - b) / d + (g < b ? 6 : 0);
  } else if (max == g) {
    h = (b - r) / d + 2;
  } else {
    h = (r - g) / d + 4;
  }
  h /= 6;
  h = h.clamp(0.0, 1.0);
  return (h, s, l);
}

/// HSL (0~1) → RGB (0~1)，参考 `HslToRgb` 的逐行移植。
(double r, double g, double b) hslToRgb(double h, double s, double l) {
  h = ((h % 1) + 1) % 1;
  s = s.clamp(0.0, 1.0);
  l = l.clamp(0.0, 1.0);

  if (s == 0) {
    return (l, l, l);
  }
  final double q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  final double p = 2 * l - q;
  return (
    _hueToRgb(p, q, h + 1 / 3),
    _hueToRgb(p, q, h),
    _hueToRgb(p, q, h - 1 / 3),
  );
}

double _hueToRgb(double p, double q, double t) {
  t = ((t % 1) + 1) % 1;
  if (t < 1 / 6) {
    return p + (q - p) * 6 * t;
  }
  if (t < 1 / 2) {
    return q;
  }
  if (t < 2 / 3) {
    return p + (q - p) * (2 / 3 - t) * 6;
  }
  return p;
}

/// 一个量化桶：计数与三通道累加，用来取桶内像素的均值。
class _ColorBucket {
  int count = 0;
  int sumR = 0;
  int sumG = 0;
  int sumB = 0;

  void add(int r, int g, int b) {
    count++;
    sumR += r;
    sumG += g;
    sumB += b;
  }

  int get meanR => sumR ~/ count;
  int get meanG => sumG ~/ count;
  int get meanB => sumB ~/ count;
}
