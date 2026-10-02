// 海报墙 ⇄ 详情页 转场性能测量台 (仅用于本地性能分析，不参与打包)。
//
// 用法 (必须用 profile 模式跑，debug 模式的数字没有意义)：
//
//   flutter run -d windows --profile -t tool/transition_profile.dart --dart-entrypoint-args=--windowed
//
// 它做三件事：
//   1. 用真实配置 (%APPDATA%\local_media_center\config.json) 扫描真实的媒体库
//      (配置只读，不会写盘)；
//   2. 等海报墙上的封面解码完成后，反复「按下海报进详情页 → 返回」若干轮，
//      期间用 SchedulerBinding.addTimingsCallback 收集每一帧的 build / raster 耗时；
//   3. 按轮次打印统计：每轮最差的光栅耗时、以及超过 16.7 ms 的掉帧数。
//
// 加 `--capture` 参数时会多跑一轮：停在详情页并把它截图到 build/profile_detail.png
// (走 RepaintBoundary.toImage，取的是 Flutter 自己画的像素，不受窗口遮挡影响)。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

/// 每一轮 push / pop 都测这么多轮。
const int _rounds = 8;

/// 一轮 push 或 pop 观察多久 (MaterialPageRoute 的转场时长是 300 ms)。
const Duration _phaseWindow = Duration(milliseconds: 800);

/// 一帧的耗时样本。
class _Frame {
  _Frame(this.phase, FrameTiming timing)
    : build = timing.buildDuration.inMicroseconds,
      raster = timing.rasterDuration.inMicroseconds,
      total = timing.totalSpan.inMicroseconds,
      atUs = timing.timestampInMicroseconds(ui.FramePhase.vsyncStart);

  final String phase;
  final int build;
  final int raster;
  final int total;

  /// 这一帧的 vsync 时间戳 (引擎时钟)。耗时回调是**成批**送达的，回调到达时间
  /// 根本分不出帧的先后，只有这个字段能排时间轴。
  final int atUs;
}

final List<_Frame> _frames = <_Frame>[];
final Stopwatch _clock = Stopwatch()..start();
String _phase = 'boot';
final Map<String, int> _phaseStarts = <String, int>{};

/// 只读配置仓库：读真实配置，但绝不落盘 (测量台不该动用户的配置)。
class _ReadOnlyStore extends SettingsStore {
  const _ReadOnlyStore();

  @override
  Future<void> save(AppSettings settings) async {}
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final bool capture = args.contains('--capture');

  // 崩溃 / 异常都要留下痕迹：profile 模式下没有断言，出错不打印就只剩「连接断开」。
  FlutterError.onError = (FlutterErrorDetails details) {
    stderr.writeln(
      'PROFILE: FlutterError: ${details.exceptionAsString()}\n${details.stack}',
    );
  };
  final ui.PlatformDispatcher dispatcher = ui.PlatformDispatcher.instance;
  dispatcher.onError = (Object error, StackTrace stack) {
    stderr.writeln('PROFILE: 未捕获异常: $error\n$stack');
    return true;
  };

  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey captureKey = GlobalKey();
  final AppState state = AppState(store: const _ReadOnlyStore());

  SchedulerBinding.instance.addTimingsCallback((List<FrameTiming> batch) {
    for (final FrameTiming timing in batch) {
      _frames.add(_Frame(_phase, timing));
    }
  });

  final Widget app = AppScope(
    state: state,
    child: MaterialApp(
      title: '本地媒体中心 (性能测量)',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: AppTheme.dark(),
      home: const HomeScreen(),
    ),
  );

  runApp(capture ? RepaintBoundary(key: captureKey, child: app) : app);

  stdout.writeln('PROFILE: 开始读取配置并扫描媒体库...');
  await state.bootstrap();
  await _waitUntil(
    () => !state.booting && !state.scanning,
    const Duration(seconds: 120),
    '扫描完成',
  );

  final List<MediaSeries> series = state.visibleSeries;
  stdout.writeln('PROFILE: 扫描到 ${series.length} 部作品');
  if (series.isEmpty) {
    stderr.writeln('PROFILE: 媒体库里一部作品都没有，无法测量');
    exit(2);
  }
  final MediaSeries target = series.first;

  _logEnvironment();
  stdout.writeln('PROFILE: 目标作品 = ${target.title} (${target.episodeCount} 集)');

  // 让海报墙上的封面解码完、悬停动画停下来，再开始测量。
  _setPhase('idle');
  await Future<void>.delayed(const Duration(seconds: 6));

  for (int round = 1; round <= _rounds; round++) {
    stdout.writeln('PROFILE: 第 $round 轮 push');
    await stdout.flush();
    _setPhase('push$round');
    navigatorKey.currentState!.push(_detailRoute(target.id));
    await Future<void>.delayed(_phaseWindow);

    stdout.writeln('PROFILE: 第 $round 轮 pop');
    await stdout.flush();
    _setPhase('pop$round');
    navigatorKey.currentState!.pop();
    await Future<void>.delayed(_phaseWindow);
  }

  _setPhase('done');
  await Future<void>.delayed(const Duration(milliseconds: 500));
  final String report = _buildReport();
  stdout.writeln(report);
  File('build/profile_report.txt').writeAsStringSync(report);
  // 报告是一口气写出来的：进程直接 exit 会把它丢在缓冲里，必须显式冲一次。
  await stdout.flush();

  if (capture) {
    navigatorKey.currentState!.push(_detailRoute(target.id));
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await _saveScreenshot(captureKey);
  }

  await Future<void>.delayed(const Duration(milliseconds: 300));
  exit(0);
}

/// 与正式代码走同一条路由：转场由主题上的 FadePageTransitionsBuilder 决定。
Route<void> _detailRoute(String seriesId) =>
    MaterialPageRoute<void>(builder: (_) => DetailScreen(seriesId: seriesId));

void _setPhase(String phase) {
  _phase = phase;
  _phaseStarts[phase] = _clock.elapsedMilliseconds;
}

void _logEnvironment() {
  final ui.FlutterView? view =
      WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view == null) {
    return;
  }
  stdout.writeln(
    'PROFILE: 视口 = ${view.physicalSize.width} x ${view.physicalSize.height} 物理像素, '
    'DPR ${view.devicePixelRatio}, 刷新率 ${view.display.refreshRate} Hz',
  );
}

/// 统计并汇总：按轮次看最差光栅耗时与掉帧数。
String _buildReport() {
  final StringBuffer out = StringBuffer();
  out.writeln('');
  out.writeln('=== 汇总 (时间单位 ms) ===');

  // 单次测量里「某一轮最差的一帧」受系统噪声影响很大，所以按方向把每一轮的
  // 最差值都列出来，再给出中位数 —— 比较方案好坏时看中位数，别只看最大值。
  for (final String direction in <String>['push', 'pop']) {
    final List<int> perRoundMax = <int>[];
    final List<int> perRoundBuildMax = <int>[];
    int over16 = 0;
    int over33 = 0;
    int count = 0;
    for (int round = 1; round <= _rounds; round++) {
      final List<_Frame> samples = _frames
          .where((_Frame frame) => frame.phase == '$direction$round')
          .toList();
      if (samples.isEmpty) {
        continue;
      }
      count += samples.length;
      perRoundMax.add(
        samples
            .map((_Frame f) => f.raster)
            .reduce((int a, int b) => a > b ? a : b),
      );
      perRoundBuildMax.add(
        samples
            .map((_Frame f) => f.build)
            .reduce((int a, int b) => a > b ? a : b),
      );
      over16 += samples
          .where((_Frame f) => f.raster > 16700 || f.build > 16700)
          .length;
      over33 += samples
          .where((_Frame f) => f.raster > 33300 || f.build > 33300)
          .length;
    }
    if (perRoundMax.isEmpty) {
      continue;
    }
    final List<int> sortedMax = List<int>.of(perRoundMax)..sort();
    final List<int> sortedBuild = List<int>.of(perRoundBuildMax)..sort();
    out.writeln(
      '$direction: 每轮最差光栅 = ${perRoundMax.map((int v) => _ms(v)).join(' / ')}',
    );
    out.writeln(
      '      中位最差 = ${_ms(sortedMax[sortedMax.length ~/ 2])} ms   '
      '中位 build 峰值 = ${_ms(sortedBuild[sortedBuild.length ~/ 2])} ms   '
      '帧数 $count   >16.7ms $over16   >33.3ms $over33',
    );
  }

  out.writeln('');
  out.writeln('=== 逐轮逐帧 (相对本段起点的 ms) ===');
  for (int round = 1; round <= _rounds; round++) {
    for (final String direction in <String>['push', 'pop']) {
      final String phase = '$direction$round';
      final List<_Frame> samples = _frames
          .where((_Frame frame) => frame.phase == phase)
          .toList();
      if (samples.isEmpty) {
        continue;
      }
      out.writeln('$phase:');
      final int originUs = samples.first.atUs;
      for (final _Frame frame in samples.take(16)) {
        out.writeln(
          '  +${((frame.atUs - originUs) ~/ 1000).toString().padLeft(4)} ms  '
          'build ${_ms(frame.build).padLeft(6)}  raster ${_ms(frame.raster).padLeft(6)}',
        );
      }
    }
  }
  out.writeln('');
  return out.toString();
}

String _ms(int micros) => (micros / 1000).toStringAsFixed(1);

Future<void> _saveScreenshot(GlobalKey key) async {
  final BuildContext? context = key.currentContext;
  if (context == null) {
    stderr.writeln('PROFILE: 截图失败，找不到 RepaintBoundary');
    return;
  }
  final RenderRepaintBoundary boundary =
      context.findRenderObject()! as RenderRepaintBoundary;
  final ui.Image image = await boundary.toImage(pixelRatio: 1);
  final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (data == null) {
    stderr.writeln('PROFILE: 截图失败，拿不到 PNG 数据');
    return;
  }
  final File file = File('build/profile_detail.png');
  file.writeAsBytesSync(data.buffer.asUint8List());
  stdout.writeln('PROFILE: 截图已保存到 ${file.absolute.path}');
}

Future<void> _waitUntil(
  bool Function() ready,
  Duration timeout,
  String what,
) async {
  final Stopwatch watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > timeout) {
      stderr.writeln('PROFILE: 等待「$what」超时 (${timeout.inSeconds} 秒)');
      exit(3);
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  stdout.writeln('PROFILE: $what 用时 ${watch.elapsedMilliseconds} ms');
}
