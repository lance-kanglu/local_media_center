// 海报墙滚动性能测量台 (仅用于本地性能分析，不参与打包)。
//
// 用法 (必须用 profile 模式跑，debug 模式的数字没有意义)：
//
//   flutter build windows --profile -t tool/scroll_profile.dart
//   build\windows\x64\runner\Profile\local_media_center.exe --windowed
//
// 报告写 build\scroll_profile_report.txt。
//
// 它回答一个问题：**滚动「不平滑」到底是不平滑在哪一段**。
//
// 滚轮走的是 `Scrollable` 的指针信号通路 (`_receivedPointerSignal` →
// `ScrollPosition.pointerScroll`)，它在当前 Flutter 上是一步到位的 `forcePixels`
// (见 scroll_position_with_single_context.dart)，不是动画：一个滚轮格子 = 一次
// 53 逻辑像素的瞬移。所以「平不平滑」有两个互不相干的量：
//
//   1. **位移分布**：位移是集中在少数几帧上瞬移 (每格 53 px)，还是摊在中间那些帧上
//      (每帧几像素)。前者就是「看着一顿一顿的」；
//   2. **每帧耗时**：滚动时每一帧要花多少毫秒光栅化。这里必须按帧把「位移」与
//      「耗时」对起来看：没动的帧 (只剩滚动条淡出) 便宜，动了的帧才是滚动成本。
//
// 因此每轮跑四组，互为对照：
//
//   wheel     真的往树上打 `PointerScrollEvent` (delta 默认 53 逻辑像素)，事件之间
//             隔 `--interval` 毫秒 —— 完全复刻滚轮那条路径；
//   drive     按同样的平均速度逐帧 `jumpTo`，即「如果滚动是动画」的参照组。
//             它每一帧都在动，中位光栅就是平滑滚动能不能跑满刷新率的上限；
//   driveSnap 同速，但落点对齐到设备像素 —— 用来分辨「逐帧重画」是不是小数位移
//             让光栅缓存失效造成的 (实测不是：20.2 ms 对 20.5 ms)；
//   driveSlow 四分之一速度 —— 用来分辨成本是「新露出来的那一条」还是「每帧重画
//             全部格子」(实测是后者：1/4 速度下每帧仍要 18.9 ms)。
//
// 本批靠它定位到的 root cause：滚动时**每一帧都要重画整面墙**，而当时每张海报底部
// 那条 `LinearGradient` 渐隐每帧要在光栅线程上现算一次 (1.2 ms/张，一屏 15 张 =
// 19.5 ms/帧，165 Hz 下只有 32 fps)。把渐变换成烘焙好的小图之后，同样滚动的移动帧
// 中位光栅 19.5 → 1.4 ms、32 → 109 fps；同一台机器上「整张海报换成纯色块」的对照是
// 1.1 ms，即滚动这一帧的成本几乎只剩那条渐变。测量方法见 AGENTS.md 的「滚动性能
// 测量台」，细则与不变量的说明见 `lib/widgets/baked_gradient.dart` 与
// `test/scroll_performance_test.dart`。
//
// 它只读配置、**绝不写盘** (`%APPDATA%\local_media_center\config.json` 不会被改动)。
//
// 参数：
//   --interval=<毫秒>   两个滚轮事件之间的间隔 (默认 50 ms)
//   --events=<个数>     每个阶段打多少个滚轮事件 (默认 40 个)
//   --rounds=<轮数>     重复几轮 (默认 3 轮)
//   --delta=<逻辑像素>  一个滚轮事件的位移 (默认 53，Windows 嵌入层的换算值)
//   --skip-images       把封面换成占位图 (走 `debugSkipMediaImageLoading`)。占位封面
//                       自己带一条底色渐变，所以这一档同时是「另一条逐帧渐变」的对照
//   --library=<路径>    用这一条媒体库替换配置里的媒体库列表 (可重复)
import 'dart:async';
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/image_decode_switch.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

/// 一帧的耗时样本。
class _Frame {
  _Frame(FrameTiming timing)
    : build = timing.buildDuration.inMicroseconds,
      raster = timing.rasterDuration.inMicroseconds,
      vsyncUs = timing.timestampInMicroseconds(ui.FramePhase.vsyncStart);

  final int build;
  final int raster;
  final int vsyncUs;
}

/// 某一帧画完之后采样到的滚动偏移。
///
/// `vsyncUs` 取 `SchedulerBinding.currentFrameTimeStamp`，与 [FrameTiming] 的
/// vsync 时间戳是同一个值 —— 有了这个键，才能把「这一帧走了多少像素」与
/// 「这一帧花了多少毫秒」对起来 (只看各自的中位数分不出「移动的帧」与「没动的帧」)。
class _Offset {
  _Offset(this.phase, this.pixels, this.vsyncUs, this.atMs);

  final String phase;
  final double pixels;
  final int vsyncUs;
  final double atMs;
}

/// 一帧的完整样本：位移 + 耗时。
class _Sample {
  _Sample({
    required this.phase,
    required this.deltaPx,
    required this.gapMs,
    required this.build,
    required this.raster,
  });

  final String phase;
  final double deltaPx;
  final double gapMs;
  final int build;
  final int raster;
}

final List<_Frame> _frames = <_Frame>[];
final List<_Offset> _offsets = <_Offset>[];
final Stopwatch _clock = Stopwatch()..start();
String _phase = 'boot';

/// 只读配置仓库：读真实配置，但绝不落盘。
class _ReadOnlyStore extends SettingsStore {
  const _ReadOnlyStore({this.libraryOverride});

  final List<String>? libraryOverride;

  @override
  Future<SettingsLoadResult> load() async {
    final SettingsLoadResult result = await super.load();
    final List<String>? override = libraryOverride;
    if (override == null || override.isEmpty) {
      return result;
    }
    return SettingsLoadResult(
      settings: result.settings.copyWith(
        libraries: <LibraryConfig>[
          for (final String path in override) LibraryConfig(path: path),
        ],
      ),
      recoveredFromBackup: result.recoveredFromBackup,
      fellBackToDefaults: result.fellBackToDefaults,
      tagKnowledgeReset: result.tagKnowledgeReset,
      detail: result.detail,
    );
  }

  @override
  Future<void> save(AppSettings settings) async {}
}

String? _argValue(List<String> args, String name) {
  final String prefix = '--$name=';
  for (final String arg in args) {
    if (arg.startsWith(prefix)) {
      final String value = arg.substring(prefix.length).trim();
      if (value.isNotEmpty) {
        return value;
      }
    }
  }
  return null;
}

List<String> _argValues(List<String> args, String name) {
  final String prefix = '--$name=';
  return <String>[
    for (final String arg in args)
      if (arg.startsWith(prefix) &&
          arg.substring(prefix.length).trim().isNotEmpty)
        arg.substring(prefix.length).trim(),
  ];
}

double _argDouble(List<String> args, String name, double fallback) =>
    double.tryParse(_argValue(args, name) ?? '') ?? fallback;

int _argInt(List<String> args, String name, int fallback) =>
    int.tryParse(_argValue(args, name) ?? '') ?? fallback;

/// 在树上找海报墙那条**竖向**的滚动位姿。
///
/// 首页上还有「继续观看」的横向 `ListView`，所以不能只找第一个 `Scrollable`。
ScrollPosition? _findVerticalPosition() {
  ScrollPosition? found;
  void visitor(Element element) {
    if (found != null) {
      return;
    }
    if (element is StatefulElement && element.state is ScrollableState) {
      final ScrollPosition position =
          (element.state as ScrollableState).position;
      if (position.axis == Axis.vertical) {
        found = position;
        return;
      }
    }
    element.visitChildren(visitor);
  }

  final Element? root = WidgetsBinding.instance.rootElement;
  root?.visitChildren(visitor);
  return found;
}

/// 逐帧采样滚动偏移。滚动位姿只在有帧的时候才会变，所以这里必须在每帧之后重挂。
void _sampleOffsets(ScrollPosition position) {
  SchedulerBinding.instance.addPostFrameCallback((_) {
    final Duration stamp = SchedulerBinding.instance.currentFrameTimeStamp;
    _offsets.add(
      _Offset(
        _phase,
        position.pixels,
        stamp.inMicroseconds,
        _clock.elapsedMilliseconds.toDouble(),
      ),
    );
    _sampleOffsets(position);
  });
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final double intervalMs = _argDouble(args, 'interval', 50);
  final int events = _argInt(args, 'events', 40);
  final int rounds = _argInt(args, 'rounds', 3);
  final double delta = _argDouble(args, 'delta', 53);
  final bool skipImages = args.contains('--skip-images');
  final List<String> libraryOverride = _argValues(args, 'library');
  debugSkipMediaImageLoading = skipImages;

  FlutterError.onError = (FlutterErrorDetails details) {
    stderr.writeln(
      'SCROLL: FlutterError: ${details.exceptionAsString()}\n${details.stack}',
    );
  };
  ui.PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    stderr.writeln('SCROLL: 未捕获异常: $error\n$stack');
    return true;
  };

  final AppState state = AppState(
    store: _ReadOnlyStore(
      libraryOverride: libraryOverride.isEmpty ? null : libraryOverride,
    ),
    // 测量台承诺绝不写盘：缓存也不读不写，量的是真实扫描路径。
    cacheStore: const NullScanCacheStore(),
  );

  SchedulerBinding.instance.addTimingsCallback((List<FrameTiming> batch) {
    for (final FrameTiming timing in batch) {
      _frames.add(_Frame(timing));
    }
  });

  runApp(
    AppScope(
      state: state,
      child: MaterialApp(
        title: '本地媒体中心 (滚动性能测量)',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: const HomeScreen(),
      ),
    ),
  );

  stdout.writeln('SCROLL: 开始读取配置并扫描媒体库...');
  await state.bootstrap();
  await _waitUntil(
    () => !state.booting && !state.library.scanning,
    const Duration(seconds: 120),
    '扫描完成',
  );
  final int seriesCount = state.catalog.visibleSeries.length;
  stdout.writeln('SCROLL: 扫描到 $seriesCount 部作品');
  if (seriesCount == 0) {
    stderr.writeln('SCROLL: 媒体库里一部作品都没有，无法测量');
    exit(2);
  }

  // 封面解码完再开始，免得把首帧开销算进滚动里。
  _phase = 'settle';
  await Future<void>.delayed(const Duration(seconds: 5));

  final ScrollPosition? position = _findVerticalPosition();
  if (position == null) {
    stderr.writeln('SCROLL: 找不到海报墙的竖向滚动位姿');
    exit(3);
  }
  stdout.writeln(
    'SCROLL: 滚动范围 = ${position.minScrollExtent.toStringAsFixed(0)} ~ '
    '${position.maxScrollExtent.toStringAsFixed(0)}，'
    '视口 = ${position.viewportDimension.toStringAsFixed(0)}',
  );
  final Offset wheelPoint = _wheelPoint();
  stdout.writeln('SCROLL: 滚轮事件落点 = (${wheelPoint.dx}, ${wheelPoint.dy})');
  _sampleOffsets(position);

  // 每段开始前回到墙顶，各段的起点一致；`_phase` 在复位与静置**之后**才切换，
  // 免得把复位那些帧算进这一段。
  for (int round = 1; round <= rounds; round++) {
    final Duration window = Duration(
      microseconds: (events * intervalMs * 1000).round(),
    );
    final double speed = delta / intervalMs;

    await _reset(position);
    _phase = 'wheel$round';
    stdout.writeln(
      'SCROLL: 第 $round 轮 wheel '
      '(每 ${intervalMs.toStringAsFixed(0)} ms 一格，共 $events 格)',
    );
    await stdout.flush();
    for (int i = 0; i < events; i++) {
      _dispatchWheel(wheelPoint, delta);
      await Future<void>.delayed(
        Duration(microseconds: (intervalMs * 1000).round()),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));

    await _reset(position);
    _phase = 'drive$round';
    stdout.writeln('SCROLL: 第 $round 轮 drive (同样速度逐帧推进)');
    await stdout.flush();
    await _driveSmooth(position, speed, window);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // 对照组一：同样速度，但每一帧的落点都取整到设备像素。
    // 若「滚动时每帧都要重画」是小数位移造成的，这一步会把成本打下来。
    await _reset(position);
    _phase = 'driveSnap$round';
    stdout.writeln('SCROLL: 第 $round 轮 driveSnap (落点对齐到设备像素)');
    await stdout.flush();
    await _driveSmooth(
      position,
      speed,
      window,
      snapLogical: 1 / _devicePixelRatio(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // 对照组二：四分之一速度。每帧只走 1 ~ 2 逻辑像素。
    // 成本若主要来自「新露出来的那一条」，这里会明显变便宜；若来自「每帧重画全部
    // 格子」，速度再低也一样贵。
    await _reset(position);
    _phase = 'driveSlow$round';
    stdout.writeln('SCROLL: 第 $round 轮 driveSlow (四分之一速度)');
    await stdout.flush();
    await _driveSmooth(position, speed / 4, window);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  _phase = 'done';
  await Future<void>.delayed(const Duration(milliseconds: 500));
  final String report = _buildReport(
    _Identity(
      viewport: _viewportLine(),
      seriesCount: seriesCount,
      intervalMs: intervalMs,
      events: events,
      rounds: rounds,
      delta: delta,
      skipImages: skipImages,
      libraryOverride: libraryOverride,
      startedAt: DateTime.now(),
    ),
  );
  stdout.writeln(report);
  File('build/scroll_profile_report.txt').writeAsStringSync(report);
  await stdout.flush();
  exit(0);
}

/// 回到墙顶并静置，让上一段的收尾 (滚动条淡出、弹道动画) 结束。
Future<void> _reset(ScrollPosition position) async {
  position.jumpTo(position.minScrollExtent);
  await Future<void>.delayed(const Duration(milliseconds: 700));
}

/// 滚轮事件落在海报墙中间偏下 —— 避开顶部工具条与「继续观看」横条。
Offset _wheelPoint() {
  final ui.FlutterView? view =
      WidgetsBinding.instance.platformDispatcher.implicitView;
  final Size size = view == null
      ? const Size(1280, 800)
      : view.physicalSize / view.devicePixelRatio;
  return Offset(size.width * 0.5, size.height * 0.65);
}

void _dispatchWheel(Offset at, double delta) {
  GestureBinding.instance.handlePointerEvent(
    PointerScrollEvent(position: at, scrollDelta: Offset(0, delta)),
  );
}

/// 按固定速度逐帧推进滚动位姿，作为「滚动是动画」的参照组。
///
/// [snapLogical] 非空时，每一帧的落点都取整到这个逻辑像素网格的整数倍
/// (设备像素对齐就是 `1 / DPR`)。
Future<void> _driveSmooth(
  ScrollPosition position,
  double pixelsPerMs,
  Duration duration, {
  double? snapLogical,
}) {
  final Completer<void> done = Completer<void>();
  final Stopwatch watch = Stopwatch()..start();
  double? lastMs;

  void tick(Duration _) {
    final double nowMs = watch.elapsedMicroseconds / 1000;
    // 第一帧没有上一帧，dt 取 0：不取 0 的话首帧那个「从等待到现在」的大间隔
    // 会变成一次上百像素的瞬移 (实测把 drive1 的位移最大值顶到 116 px)。
    final double dt = lastMs == null ? 0 : nowMs - lastMs!;
    lastMs = nowMs;
    double target = (position.pixels + pixelsPerMs * dt).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (snapLogical != null) {
      target = (target / snapLogical).roundToDouble() * snapLogical;
    }
    position.jumpTo(target);
    if (watch.elapsed < duration) {
      SchedulerBinding.instance.scheduleFrameCallback(tick);
    } else {
      done.complete();
    }
  }

  SchedulerBinding.instance.scheduleFrameCallback(tick);
  return done.future;
}

double _devicePixelRatio() =>
    WidgetsBinding.instance.platformDispatcher.implicitView?.devicePixelRatio ??
    1;

@immutable
class _Identity {
  const _Identity({
    required this.viewport,
    required this.seriesCount,
    required this.intervalMs,
    required this.events,
    required this.rounds,
    required this.delta,
    required this.skipImages,
    required this.libraryOverride,
    required this.startedAt,
  });

  final String viewport;
  final int seriesCount;
  final double intervalMs;
  final int events;
  final int rounds;
  final double delta;
  final bool skipImages;
  final List<String> libraryOverride;
  final DateTime startedAt;

  String header() {
    final StringBuffer out = StringBuffer();
    out.writeln('=== 本次测量 ===');
    out.writeln('时间 = ${_formatTime(startedAt)}');
    out.writeln('环境 = $viewport');
    out.writeln('扫描到 = $seriesCount 部作品');
    out.writeln('封面 = ${skipImages ? '占位图 (--skip-images)' : '真实封面'}');
    if (libraryOverride.isNotEmpty) {
      out.writeln('媒体库 = 命令行指定 ${libraryOverride.join(' ; ')}');
    }
    out.writeln(
      '测量协议 = $rounds 轮，每轮四组：wheel (滚轮事件) / drive (同速逐帧推进) / '
      'driveSnap (同速但对齐设备像素) / driveSlow (四分之一速度)；'
      'wheel 组 $events 个滚轮格子，格子间隔 ${intervalMs.toStringAsFixed(0)} ms，'
      '一格 ${delta.toStringAsFixed(0)} 逻辑像素',
    );
    return out.toString();
  }
}

String _formatTime(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}

String _viewportLine() {
  final ui.FlutterView? view =
      WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view == null) {
    return '视口未知';
  }
  return '${view.physicalSize.width} x ${view.physicalSize.height} 物理像素, '
      'DPR ${view.devicePixelRatio}, 刷新率 ${view.display.refreshRate} Hz';
}

String _buildReport(_Identity identity) {
  final List<String> phases = _phases(identity.rounds);
  final Map<String, List<_Sample>> samples = _joinByPhase(phases);
  final StringBuffer out = StringBuffer();
  out.writeln('');
  out.write(identity.header());
  out.writeln('');
  out.writeln('=== 每帧耗时 (时间单位 ms) ===');
  out.writeln('组          帧数  移动帧  fps   移动帧中位  全体中位   p95   最差  中位 build');
  for (final String phase in phases) {
    final List<_Sample> all = samples[phase] ?? <_Sample>[];
    if (all.isEmpty) {
      continue;
    }
    final List<_Sample> moving = all
        .where((_Sample s) => s.deltaPx != 0)
        .toList();
    final List<int> rasters = all.map((_Sample s) => s.raster).toList()..sort();
    final List<int> builds = all.map((_Sample s) => s.build).toList()..sort();
    final List<int> movingRasters = moving.map((_Sample s) => s.raster).toList()
      ..sort();
    // 这一段的帧率：拿这一段第一帧与最后一帧的墙上时间算，与耗时回调的时钟无关。
    final double spanMs = all.length < 2
        ? 0
        : all.fold<double>(0, (double a, _Sample s) => a + s.gapMs);
    final String fps = spanMs <= 0
        ? '-'
        : (all.length * 1000 / spanMs).toStringAsFixed(0);
    out.writeln(
      '${_pad(phase, 10)}  ${_pad('${all.length}', 4)}  '
      '${_pad('${moving.length}', 5)}  '
      '${_pad(fps, 4)}  '
      '${_pad(movingRasters.isEmpty ? '-' : _ms(movingRasters[movingRasters.length ~/ 2]), 9)}  '
      '${_pad(_ms(rasters[rasters.length ~/ 2]), 7)}  '
      '${_pad(_ms(rasters[((rasters.length - 1) * 0.95).round()]), 5)}  '
      '${_pad(_ms(rasters.last), 5)}  '
      '${_pad(_ms(builds[builds.length ~/ 2]), 8)}',
    );
  }
  out.writeln(
    '按尾部对齐的帧数 = $_pairedFrames '
    '(位移采样 ${_offsets.length} 帧，耗时回调 ${_frames.length} 帧)',
  );

  out.writeln('');
  out.writeln('=== 位移分布 (每帧前进多少逻辑像素) ===');
  out.writeln('组          移动帧  位移中位  位移最大  静止占比');
  for (final String phase in phases) {
    final List<_Sample> all = samples[phase] ?? <_Sample>[];
    final List<double> steps = <double>[
      for (final _Sample s in all)
        if (s.deltaPx != 0) s.deltaPx,
    ]..sort();
    if (all.isEmpty) {
      continue;
    }
    final int still = all.where((_Sample s) => s.deltaPx == 0).length;
    out.writeln(
      '${_pad(phase, 10)}  ${_pad('${steps.length}', 5)}  '
      '${_pad(steps.isEmpty ? '-' : steps[steps.length ~/ 2].toStringAsFixed(1), 7)}  '
      '${_pad(steps.isEmpty ? '-' : steps.last.toStringAsFixed(1), 7)}  '
      '${_pad('${(still * 100 / all.length).toStringAsFixed(0)}%', 7)}',
    );
  }

  out.writeln('');
  out.writeln('=== 逐帧 (前 30 帧，时间单位 ms) ===');
  for (final String phase in phases) {
    final List<_Sample> all = samples[phase] ?? <_Sample>[];
    if (all.isEmpty) {
      continue;
    }
    out.writeln('$phase:');
    final StringBuffer line = StringBuffer();
    for (final _Sample s in all.take(30)) {
      line.write(
        'Δ${s.gapMs.toStringAsFixed(0)}ms/'
        '${s.deltaPx.toStringAsFixed(0)}px/'
        'b${_ms(s.build)}/r${_ms(s.raster)}  ',
      );
    }
    out.writeln('  $line');
  }
  out.writeln('');
  return out.toString();
}

/// 把耗时帧与位移帧对起来，并给出每个阶段的样本。
///
/// 两边的时间戳不同源 (`FrameTiming` 用引擎原始时钟，`currentFrameTimeStamp`
/// 减掉了 epoch 起点)，差的那个常量在长时间运行里还会漂，用「猜一个常量偏移」
/// 的办法对不准 (实测 324 个采样只对上 69 个)。
///
/// 改成**按尾部对齐**：两份记录都是按时序追加的，而位移采样是从开测那一刻起逐帧
/// 记的，所以「倒数第 i 个耗时帧」就是「倒数第 i 个位移采样」。这样每个耗时帧都能
/// 拿到准确的阶段与位移，且完全不依赖时钟换算。报告里的「位移中位」同时充当校验：
/// wheel 组应该稳定在 53 px、drive 组在几像素到几十像素之间。
Map<String, List<_Sample>> _joinByPhase(List<String> phases) {
  final Map<String, List<_Sample>> result = <String, List<_Sample>>{
    for (final String phase in phases) phase: <_Sample>[],
  };
  final List<_Offset> sorted = List<_Offset>.of(_offsets)
    ..sort((_Offset a, _Offset b) => a.vsyncUs.compareTo(b.vsyncUs));
  final int pairs = math.min(sorted.length, _frames.length);
  for (int i = 0; i < pairs; i++) {
    final _Offset offset = sorted[sorted.length - 1 - i];
    final _Frame frame = _frames[_frames.length - 1 - i];
    if (!result.containsKey(offset.phase)) {
      continue;
    }
    // 位移取「这一帧的偏移」减「它前面那一帧的偏移」；前一份采样在对齐后的下一位。
    final int nextIndex = sorted.length - 1 - i - 1;
    final double previous = nextIndex >= 0
        ? sorted[nextIndex].pixels
        : offset.pixels;
    final double previousAtMs = nextIndex >= 0
        ? sorted[nextIndex].atMs
        : offset.atMs;
    result[offset.phase]!.add(
      _Sample(
        phase: offset.phase,
        deltaPx: offset.pixels - previous,
        gapMs: offset.atMs - previousAtMs,
        build: frame.build,
        raster: frame.raster,
      ),
    );
  }
  for (final String phase in phases) {
    // 采样是按尾部倒着填的，报告里按时间顺序读更顺。
    result[phase] = result[phase]!.reversed.toList();
  }
  _pairedFrames = pairs;
  return result;
}

int _pairedFrames = 0;

List<String> _phases(int rounds) => <String>[
  for (int round = 1; round <= rounds; round++) ...<String>[
    'wheel$round',
    'drive$round',
    'driveSnap$round',
    'driveSlow$round',
  ],
];

String _pad(String value, int width) =>
    value.length >= width ? value : value.padLeft(width);

String _ms(int micros) => (micros / 1000).toStringAsFixed(1);

Future<void> _waitUntil(
  bool Function() ready,
  Duration timeout,
  String what,
) async {
  final Stopwatch watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > timeout) {
      stderr.writeln('SCROLL: 等待「$what」超时 (${timeout.inSeconds} 秒)');
      exit(3);
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  stdout.writeln('SCROLL: $what 用时 ${watch.elapsedMilliseconds} ms');
}
