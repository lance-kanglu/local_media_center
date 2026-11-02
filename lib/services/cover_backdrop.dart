import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'cover_palette.dart';
import 'image_decode_switch.dart';

/// 详情页背景所需的一件产物：已经处理好的小图 + 这张封面的主色调。
@immutable
class CoverBackdrop {
  const CoverBackdrop({required this.image, required this.dominantColor});

  /// 做过对比度 / 遮罩 / 染色与模糊的小图 (宽高是解码尺寸的 2 倍)。
  ///
  /// 它由 [CoverBackdropLoader] 一次性烘焙出来，绘制时只是把它 `BoxFit.cover` 铺满，
  /// 所以每帧的代价就是一次纹理绘制 —— widget 树里没有 `ImageFiltered`，也没有
  /// `Opacity` (压暗与遮罩都算进像素里了)。
  final ui.Image image;

  /// 这张封面的主色调 (已按暗色 UI 微调)，也一并染色进了 [image]。
  final Color dominantColor;
}

/// 生成详情页的 Mica 背景：解码封面小图 → 主色调 → Mica 处理 → 离屏模糊。
///
/// 对应参考实现的 `ApplyMicaEffect`，只是把「放大 2× 再高斯模糊」这一步换成 Flutter
/// 的等价做法：在一张 2 倍尺寸的小图上用一次性的 `ImageFilter` 画进 `PictureRecorder`，
/// 出来的图直接给 `RawImage` 用。这样模糊只在开详情页时算一次 (192 × 288 像素级别，
/// 可忽略)，而不是每帧在整屏上重新算 —— 项目里「详情页不许出现整屏 ImageFiltered」
/// 那条成本约定因此仍然成立。
class CoverBackdropLoader {
  const CoverBackdropLoader._();

  /// 解码宽度 (逻辑像素)：够算主色调 (参考最多采样 100 × 100)，也够当背景底图。
  static const int decodedWidth = 96;

  /// 模糊半径，作用在 2 倍尺寸的画布上。
  ///
  /// 参考用 80 (作用在 2 倍后的约 1000 像素宽图上，约 8% 宽)；这里按同一比例取
  /// 0.16 × (96 × 2) ≈ 30 —— 背景要的是「只剩大块颜色」，比值取大一点更稳。
  static const double blurSigma = 30;

  /// 缓存上限。一张背景图约 220 KB，16 张不到 4 MB。
  ///
  /// 上限从 8 提到 16，是因为详情页要在一部作品的十来张封面之间切换 —— 悬停哪一集
  /// 就换成哪一张 (真实媒体库是一集一张封面)。条数不够时边烤边丢，鼠标扫一遍选集
  /// 就等于每张都重新解码一次。
  ///
  /// 驱逐只把条目从表里摘掉，**不 dispose 那张图**：被摘掉的可能正被
  /// `DetailBackdrop` 的 `RawImage` 持有绘制 —— 进详情页先驻留当前封面，
  /// `prefetchAll` 烤完整版时它就是最早插入、最先被驱逐的那张 (集数一过
  /// [maxCacheEntries] 就是常态)，dispose 了下一帧就画一张已回收的图。释放交给
  /// `ui.Image` 的 GC 终结器，代价是显存回收推迟到没人持有为止，上限摆在这里、
  /// 堆积可控。
  static const int maxCacheEntries = 16;

  static final Map<String, CoverBackdrop> _cache = <String, CoverBackdrop>{};

  /// 同一张封面的在途烤图：并发 `load` 共用一份，别烤两次。
  ///
  /// 不合并的话两份都会 `_remember`，后写的把先写的从表里挤掉 —— 而先那张已经
  /// 返回给调用方 (可能正被 `RawImage` 画着)，既不能 dispose 又白占一份显存。
  static final Map<String, Future<CoverBackdrop?>> _inFlight =
      <String, Future<CoverBackdrop?>>{};

  /// 缓存代数：[clearCache] 时 +1，在途的烤图靠它认「我这一代还算不算数」。
  static int _generation = 0;

  /// 取这张封面的背景；解码失败、文件不在、或测试里关掉了图片解码时返回 null
  /// (调用方就只画页面底色)。
  static Future<CoverBackdrop?> load(String? path) async {
    if (path == null || path.isEmpty || debugSkipMediaImageLoading) {
      return null;
    }
    final CoverBackdrop? cached = _cache[path];
    if (cached != null) {
      // 命中重排：把「刚用过」挪到队尾，驱逐就变成按最久没用算 (见 [_remember])。
      _cache.remove(path);
      _cache[path] = cached;
      return cached;
    }
    return _inFlight.putIfAbsent(path, () => _bakeAndRemember(path));
  }

  /// 烤一张并进缓存；结果同时给所有等它的调用方。
  static Future<CoverBackdrop?> _bakeAndRemember(String path) async {
    final int generation = _generation;
    try {
      final CoverBackdrop backdrop = await _build(path);
      // 期间缓存被 [clearCache] 清过：这张图照常交给调用方，但不写回缓存。
      if (generation == _generation) {
        _remember(path, backdrop);
      }
      return backdrop;
    } on Object {
      // 封面读不动不是什么大事：没有背景图，页面底色照样能看。
      return null;
    } finally {
      // 只摘自己这一份：clearCache 清表之后新挂的同 key 烤图不能被旧收尾删掉，
      // 否则同一张封面会并行再烤一份。代数变了就说明表已经换过一轮。
      if (generation == _generation) {
        _inFlight.remove(path);
      }
    }
  }

  /// 提前把背景烤好 (例如点开海报的瞬间)，免得详情页先空一下再出现背景。
  static void prefetch(String? path) {
    unawaited(load(path));
  }

  /// 按顺序把一组封面都烤好：详情页打开时用它预热这一版的全部封面，
  /// 之后悬停哪一集切背景都能直接命中缓存，不会先闪一下旧图。
  ///
  /// 逐个 `await` 而不是一次全发出去：烤一张要读盘 + 解码 + 模糊，串着做每张之间
  /// 都会让出一次事件循环，帧该画还画。
  static Future<void> prefetchAll(Iterable<String> paths) async {
    for (final String path in paths) {
      await load(path);
    }
  }

  /// 测试缝：替换 [prefetchAll] 的实现。
  ///
  /// 详情页把「转场之后 400 ms 把整版封面预热一遍」这件事交给 [prefetchAll]；挂上
  /// 这个替身后延时照排、烤图换成调它，测试因此能断言预热的**时机与内容** (延时
  /// 被删掉、改成并发逐张烤、或对同一版重复预热，用例都会红)。延时里跑的只是替身，
  /// 没有真实文件 I/O，也就不会碰上「悬着的 Timer 拖死测试 isolate」那个坑。
  ///
  /// 详情页 (生产代码) 也要看它决定排不排延时，所以不加 `@visibleForTesting`，
  /// 与 [debugSkipMediaImageLoading] 同一个口径：debug 前缀 + 注释说明，
  /// 应用运行时恒为 null。
  static Future<void> Function(Iterable<String> paths)? debugPrefetchOverride;

  /// 清空缓存：把表与在途请求一起清掉，在途的烤图不再写回。
  ///
  /// 与驱逐同一条口径：**不 dispose 里头的图** —— 清的那一刻它们可能正被
  /// `DetailBackdrop` 的 `RawImage` 画着，释放交给 `ui.Image` 的 GC 终结器。
  @visibleForTesting
  static void clearCache() {
    _cache.clear();
    _inFlight.clear();
    _generation++;
  }

  static void _remember(String path, CoverBackdrop backdrop) {
    // 先摘再插：Map 对已有键的赋值不挪位置，不摘的话「刚用过」的条目还留在原地。
    _cache.remove(path);
    _cache[path] = backdrop;
    while (_cache.length > maxCacheEntries) {
      // 只摘表、不 dispose，理由见 [maxCacheEntries]。
      _cache.remove(_cache.keys.first);
    }
  }

  static Future<CoverBackdrop> _build(String path) async {
    final Uint8List bytes = await File(path).readAsBytes();
    // 解码器要显式释放：source / baked / blurred / picture 都有人管，唯独它没有
    // 持有者 —— 与「图被 widget 持有所以交给 GC」不是一回事。详情页连切封面时
    // 原生解码器会一个接一个堆着等终结器。
    final ui.Codec codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: decodedWidth,
    );
    final ui.Image source;
    try {
      final ui.FrameInfo frame = await codec.getNextFrame();
      source = frame.image;
    } finally {
      codec.dispose();
    }
    try {
      final int width = source.width;
      final int height = source.height;
      final ByteData? raw = await source.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (raw == null || width <= 0 || height <= 0) {
        throw StateError('封面解码不出像素');
      }
      final Uint8List rgba = raw.buffer.asUint8List(
        raw.offsetInBytes,
        raw.lengthInBytes,
      );

      // 1. 主色调：先按参考的加权规则取色，再按参考的 HSL 规则微调成适合暗色 UI 的值。
      final Color dominant = adjustForUi(
        dominantColorOf(rgba, width, height),
        darkMode: true,
      );

      // 2. Mica 的数值部分：调对比度 + 加黑遮罩 + 往主色调上染一点。
      final Uint8List wash = micaWashPixels(
        rgba,
        width,
        height,
        darkMode: true,
        tint: dominant,
      );

      // 3. 放大 2× 再模糊 (参考的 ScaleImage(2) + GaussianBlur)。
      final ui.Image baked = await _decode(wash, width, height);
      try {
        final ui.Image blurred = await _blur(baked);
        return CoverBackdrop(image: blurred, dominantColor: dominant);
      } finally {
        baked.dispose();
      }
    } finally {
      source.dispose();
    }
  }

  static Future<ui.Image> _decode(Uint8List rgba, int width, int height) {
    final Completer<ui.Image> completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  /// 把图放大 2 倍并模糊。
  ///
  /// `TileMode.clamp` 是为了别让边缘在模糊里被透明黑拉暗 (GDI+ 那边 `ExpandEdges`
  /// 传的是 false，边缘会轻微发暗；背景贴在屏幕最上沿，这里选更干净的做法)。
  static Future<ui.Image> _blur(ui.Image source) async {
    final int width = math.max(1, source.width * 2);
    final int height = math.max(1, source.height * 2);
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: TileMode.clamp,
        ),
    );
    final ui.Picture picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }
}
