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
//   3. 打印统计：报告开头先自述身份 (时间 / 环境 / 扫描到的作品数 / 目标作品 /
//      测量协议)，然后是每轮最差的光栅耗时、全体帧的光栅耗时中位数 (中位帧) 与
//      p95、超过 16.7 ms 的帧数 (以及它分布在几轮里)，再把超过 10 ms 的帧逐帧列出来。
//
// **看数字的顺序**：先看「中位帧」比较方案，再看慢帧落在第几毫秒 —— 首帧开销总在
// +0 ~ +30 ms 这一段，随机分布的慢帧是外部停滞 (同一配置连跑多次，中位最差能在
// 10 ~ 31 ms 之间跳，中位帧却稳定在 7 ms 上下)。报告里出现「这批最差帧由偶发停滞
// 主导」那行时，这一组的最差值不能用来下结论。详见 AGENTS.md 的「转场性能测量台」。
//
// 加 `--capture` 参数时会多跑一轮：停在详情页并把它截图到 build/profile_detail.png
// (走 RepaintBoundary.toImage，取的是 Flutter 自己画的像素，不受窗口遮挡影响)。
//
// 另有三个参数，都是为了「同一组数字能复现」：
//
//   --series=<标题关键字>   测哪一部作品 (标题含关键字的第一个，匹配不到时退回第一部)；
//                           不传时是排序里的第一部。要复现某一部作品的数字就点名它。
//   --library=<路径>        用这一条媒体库替换配置里的媒体库列表 (可重复)。
//                           配置仍然只读、不写盘；给没有真实媒体库的机器用一份合成
//                           媒体库复核同一组数字。
//   --list                  只打印扫描到的作品 (标题 + 集数) 就退出，用来先挑关键字。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/scan_cache.dart';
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
  const _ReadOnlyStore({this.libraryOverride});

  /// `--library=<路径>` 给出的媒体库列表，为空时用配置里那一份。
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

/// 取 `--名字=值` 形式的参数值，没给或值为空时返回 null。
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

/// 取 `--名字=值` 形式的全部参数值 (可重复的参数用)。
List<String> _argValues(List<String> args, String name) {
  final String prefix = '--$name=';
  return <String>[
    for (final String arg in args)
      if (arg.startsWith(prefix) &&
          arg.substring(prefix.length).trim().isNotEmpty)
        arg.substring(prefix.length).trim(),
  ];
}

/// 按标题关键字挑作品：匹配不到时退回第一部，并把这件事说出来。
MediaSeries _pickSeries(List<MediaSeries> series, String? keyword) {
  if (keyword == null) {
    return series.first;
  }
  final String needle = keyword.toLowerCase();
  for (final MediaSeries item in series) {
    if (item.title.toLowerCase().contains(needle)) {
      return item;
    }
  }
  stdout.writeln('PROFILE: 没有标题含「$keyword」的作品，退回第一部');
  return series.first;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final bool capture = args.contains('--capture');
  final bool listOnly = args.contains('--list');
  final String? seriesKeyword = _argValue(args, 'series');
  final List<String> libraryOverride = _argValues(args, 'library');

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
  final AppState state = AppState(
    store: _ReadOnlyStore(
      libraryOverride: libraryOverride.isEmpty ? null : libraryOverride,
    ),
    // 测量台承诺绝不写盘：缓存也不读不写，量的是真实扫描路径。
    cacheStore: const NullScanCacheStore(),
  );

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
    () => !state.booting && !state.library.scanning,
    const Duration(seconds: 120),
    '扫描完成',
  );

  final List<MediaSeries> series = state.catalog.visibleSeries;
  stdout.writeln('PROFILE: 扫描到 ${series.length} 部作品');
  if (series.isEmpty) {
    stderr.writeln('PROFILE: 媒体库里一部作品都没有，无法测量');
    exit(2);
  }
  if (listOnly) {
    for (final MediaSeries item in series) {
      stdout.writeln('  ${item.title}  ${item.episodeCount} 集');
    }
    await stdout.flush();
    exit(0);
  }
  final MediaSeries target = _pickSeries(series, seriesKeyword);

  final _Identity identity = _Identity(
    viewport: _viewportLine(),
    seriesCount: series.length,
    target:
        '${target.title} (${target.episodeCount} 集, ${target.versionCount} 个版本)',
    libraryOverride: libraryOverride,
    startedAt: DateTime.now(),
  );
  stdout.writeln('PROFILE: 视口 = ${identity.viewport}');
  stdout.writeln('PROFILE: 目标作品 = ${identity.target}');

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
  final String report = _buildReport(identity);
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

/// 这一次测量的身份：报告开头要自述「什么时候、在什么环境、测的哪一部作品」。
///
/// 报告是会被留档、几份混着看的 (实测复核上一版结论时，旧报告里没有这几个字段，
/// 只能靠同一时间留下的 stdout 日志去对时间与作品，差点把两部作品的数字当成同一份)，
/// 所以环境与目标作品必须写进**报告文件本身**，不能只打在控制台上。
@immutable
class _Identity {
  const _Identity({
    required this.viewport,
    required this.seriesCount,
    required this.target,
    required this.libraryOverride,
    required this.startedAt,
  });

  /// 视口 / DPR / 刷新率。
  final String viewport;

  /// 扫描到的作品总数。
  final int seriesCount;

  /// 目标作品，形如 `福音战士基准 (26 集, 1 个版本)`。
  final String target;

  /// 命令行 `--library=` 指定的媒体库 (为空表示用的是配置里那一份)。
  final List<String> libraryOverride;

  final DateTime startedAt;

  /// 报告开头的那几行。
  String header() {
    final StringBuffer out = StringBuffer();
    out.writeln('=== 本次测量 ===');
    out.writeln('时间 = ${_formatTime(startedAt)}');
    out.writeln('环境 = $viewport');
    out.writeln('扫描到 = $seriesCount 部作品');
    out.writeln('目标作品 = $target');
    if (libraryOverride.isNotEmpty) {
      // 只读测量台可以用 --library 临时替掉配置里的媒体库，报告里要写明换了什么。
      out.writeln('媒体库 = 命令行指定 ${libraryOverride.join(' ; ')}');
    }
    out.writeln(
      '测量协议 = $_rounds 轮 push / pop，每段观察 ${_phaseWindow.inMilliseconds} ms',
    );
    return out.toString();
  }
}

String _formatTime(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}

/// 视口 / DPR / 刷新率，拿不到视口时说明一下而不是留空。
String _viewportLine() {
  final ui.FlutterView? view =
      WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view == null) {
    return '视口未知';
  }
  return '${view.physicalSize.width} x ${view.physicalSize.height} 物理像素, '
      'DPR ${view.devicePixelRatio}, 刷新率 ${view.display.refreshRate} Hz';
}

/// 统计并汇总：按轮次看最差光栅耗时与掉帧数。
///
/// **看哪几个数字**：`中位帧` 是这一组里所有帧的光栅耗时中位数 (平滑帧 ~2 ms，
/// 与页面内容基本无关地稳定)，用来比较方案；`每轮最差 / 中位最差` 用来抓「首帧」
/// 这类每轮一次的开销，但它同样会把**偶发停滞**算进来 —— 本机实测同一个配置连跑
/// 8 次，中位最差能在 10 ~ 28 ms 之间跳，而中位帧几乎不动 (见 AGENTS.md 的
/// 「转场性能测量台」)。所以报告末尾会点出「停滞帧」有多少、落在几轮里：停滞帧
/// 占比很低时，别拿最差帧去下结论。
String _buildReport(_Identity identity) {
  final StringBuffer out = StringBuffer();
  out.writeln('');
  out.write(identity.header());
  out.writeln('');
  out.writeln('=== 汇总 (时间单位 ms) ===');

  for (final String direction in <String>['push', 'pop']) {
    final List<int> perRoundMax = <int>[];
    final List<int> perRoundBuildMax = <int>[];
    final List<int> allRasters = <int>[];
    int over16 = 0;
    int over33 = 0;
    int count = 0;
    int roundsWithStall = 0;
    for (int round = 1; round <= _rounds; round++) {
      final List<_Frame> samples = _frames
          .where((_Frame frame) => frame.phase == '$direction$round')
          .toList();
      if (samples.isEmpty) {
        continue;
      }
      count += samples.length;
      allRasters.addAll(samples.map((_Frame f) => f.raster));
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
      // 一帧光栅超过 16.7 ms 就算这一轮「有停滞」。停滞帧是中位帧的十倍量级、
      // 而页面内容并没有变，所以它落在几轮里比它有多快更值得看。
      if (samples.any((_Frame f) => f.raster > 16700)) {
        roundsWithStall++;
      }
    }
    if (perRoundMax.isEmpty) {
      continue;
    }
    final List<int> sortedMax = List<int>.of(perRoundMax)..sort();
    final List<int> sortedBuild = List<int>.of(perRoundBuildMax)..sort();
    final List<int> sortedAll = List<int>.of(allRasters)..sort();
    final int medianFrame = sortedAll[sortedAll.length ~/ 2];
    final int p95Frame =
        sortedAll[((sortedAll.length - 1) * 0.95).round().clamp(
          0,
          sortedAll.length - 1,
        )];
    out.writeln(
      '$direction: 每轮最差光栅 = ${perRoundMax.map((int v) => _ms(v)).join(' / ')}',
    );
    out.writeln(
      '      中位最差 = ${_ms(sortedMax[sortedMax.length ~/ 2])} ms   '
      '中位帧 = ${_ms(medianFrame)} ms   p95 帧 = ${_ms(p95Frame)} ms   '
      '中位 build 峰值 = ${_ms(sortedBuild[sortedBuild.length ~/ 2])} ms',
    );
    out.writeln(
      '      帧数 $count   >16.7ms $over16 (分布在 $roundsWithStall/${perRoundMax.length} 轮)   '
      '>33.3ms $over33',
    );
    // 停滞帧远高于中位帧时给一句提示：这一组数字里「最差帧」不是页面画得慢，
    // 而是外部停了一下，拿它跟别的方案比会得出错误结论。安静的一轮里最差帧只有
    // 中位帧的 1.5 倍上下 (首帧那次)，停滞帧是它的四倍以上，2 倍这条线两边都留足余量。
    if (over16 > 0 && medianFrame * 2 < sortedMax[sortedMax.length ~/ 2]) {
      out.writeln(
        '      注意：最差帧是中位帧的 ${(sortedMax[sortedMax.length ~/ 2] / medianFrame).toStringAsFixed(1)} 倍，'
        '这批「最差帧」由偶发停滞主导 (与页面内容无关)，比较方案请看中位帧。',
      );
    }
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
      // 上面只列前 16 帧 (165 Hz 下才 60 ~ 100 ms)，而「最差的那一帧」经常在此之后
      // (例如背景图解码完成后烘焙的那一帧)，所以把超过 10 ms 的帧单独列一遍 ——
      // 归因时先看它落在第几毫秒，比只看一个最差值有用得多。
      final String spikes = samples
          .where((_Frame f) => f.raster > 10000 || f.build > 10000)
          .map(
            (_Frame f) =>
                '+${((f.atUs - originUs) ~/ 1000)}ms '
                'build ${_ms(f.build)} / raster ${_ms(f.raster)}',
          )
          .join('  ');
      if (spikes.isNotEmpty) {
        out.writeln('  超过 10 ms 的帧: $spikes');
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
