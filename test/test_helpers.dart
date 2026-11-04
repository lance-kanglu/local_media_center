import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/services/dandanplay_launcher.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/screens/detail/detail_episodes.dart';
import 'package:local_media_center/services/android_player_launcher.dart';
import 'package:local_media_center/services/library_scanner.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/storage_access.dart';
import 'package:local_media_center/services/sync_store.dart';
import 'package:local_media_center/services/webdav_client.dart';
import 'package:local_media_center/services/video_fingerprint.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/widgets/media_image.dart';

/// 一段**只有文件头**的 PNG 字节 (签名 + IHDR)，用来造已知尺寸的测试封面。
///
/// 扫描时只读图片文件头拿尺寸 (见 `ImageHeader`)，所以这些用例不需要真实像素数据；
/// 需要真图的用例 (见 `test/image_header_test.dart`) 另用引擎编一张出来。
Uint8List pngHeaderBytes(int width, int height) => Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG 签名
  0x00, 0x00, 0x00, 0x0D, // IHDR 长度
  0x49, 0x48, 0x44, 0x52, // "IHDR"
  (width >> 24) & 0xFF,
  (width >> 16) & 0xFF,
  (width >> 8) & 0xFF,
  width & 0xFF,
  (height >> 24) & 0xFF,
  (height >> 16) & 0xFF,
  (height >> 8) & 0xFF,
  height & 0xFF,
  0x08, 0x02, 0x00, 0x00, 0x00, // 位深 8 / 真彩色 / 压缩 / 滤波 / 隔行
]);

/// 在 widget 测试的 `setUp` 里调用：关闭真实图片解码。
///
/// `Image.file` 的异步文件读取在 FakeAsync 区里永远不会完成，悬挂的 I/O 会让
/// 测试 isolate 静默退出。详见 [debugSkipMediaImageLoading]。
void disableRealImageLoading() {
  debugSkipMediaImageLoading = true;
}

/// 在 widget 测试的 `tearDown` 里调用：恢复真实图片解码。
void enableRealImageLoading() {
  debugSkipMediaImageLoading = false;
}

/// 找详情页选集网格里文件名是 [fileName] 的那张卡片。
///
/// 卡片的 key 是集身份 (文件路径) 而不是下标 —— 切版本时不能让上一版第 i 集的
/// Element 状态 (悬停态、播放图标动画、焦点节点) 接盘给这一版的第 i 集。
/// 用例通常只认「哪一集」，按文件名找不依赖目录路径。
Finder episodeTileNamed(String fileName) => find.byWidgetPredicate(
  (Widget widget) =>
      widget is EpisodeTile && widget.episode.fileName == fileName,
);

/// 内存版配置仓库，widget 测试用它彻底避开真实文件系统。
///
/// **为什么必须这样**：在 `testWidgets` 里发起「不被等待的真实异步文件 I/O」，
/// 会让测试 isolate 静默退出 —— 后续用例全部报 `did not complete`，
/// 日志里没有任何报错。踩过一次 (AppState 保存播放记录时未 await 的写盘)，
/// 因此 widget 测试里任何 `Future` 形式的文件操作都不允许存在。
/// 只读的同步文件操作 (`listSync`、`statSync`) 不受影响，可以照常使用。
///
/// 同一条约束适用于扫描缓存：构造 `AppState` / `LibraryController` 时必须传
/// [NullScanCacheStore] 或 [InMemoryScanCacheStore]，否则 `FileScanCacheStore`
/// 会去读写 `%APPDATA%` 下的真实文件，测试照样悬挂。
/// 内存版同步配置与状态仓库。
///
/// 与 [InMemorySettingsStore] 同理：真实的 [SyncStore] 会在 widget 测试里发起
/// 不被等待的文件 I/O，让测试 isolate 静默退出。默认给一份「同步关闭」的配置，
/// 于是 `SyncController` 不建定时器、不发任何请求。
class InMemorySyncStore extends SyncStore {
  InMemorySyncStore({SyncConfig? config, SyncState? state})
    : _config = config ?? const SyncConfig(deviceId: 'testdev'),
      _state = state ?? const SyncState();

  SyncConfig _config;
  SyncState _state;

  SyncConfig get config => _config;

  SyncState get state => _state;

  @override
  Future<SyncConfig> loadConfig() async => _config;

  @override
  Future<void> saveConfig(SyncConfig config) async {
    _config = config;
  }

  @override
  Future<SyncState> loadState() async => _state;

  @override
  Future<void> saveState(SyncState state) async {
    _state = state;
  }

  @override
  Future<void> clearState() async {
    _state = const SyncState();
  }
}

class InMemorySettingsStore extends SettingsStore {
  InMemorySettingsStore(this._settings, {this.loadResult});

  AppSettings _settings;

  /// 需要模拟「配置损坏」等异常读取结果时提供，优先于 [_settings] 返回。
  final SettingsLoadResult? loadResult;

  /// `save` 被调用的次数，用来断言「确实落盘过」。
  int saveCount = 0;

  /// 当前内存里的配置。
  AppSettings get settings => _settings;

  @override
  Future<SettingsLoadResult> load() async =>
      loadResult ?? SettingsLoadResult(settings: _settings);

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
    saveCount++;
  }
}

/// 内存版扫描缓存：按真实语义比对指纹 (context 对不上就当没有缓存)，
/// 并记下载入 / 写入次数与当时的指纹，供用例断言「启动先出墙、扫完再落盘」。
class InMemoryScanCacheStore implements ScanCacheStore {
  InMemoryScanCacheStore({this.cached, this.cachedContext});

  /// 预置的缓存内容与它的指纹。
  ScanReport? cached;
  String? cachedContext;

  int loadCount = 0;
  int saveCount = 0;
  String? lastLoadedContext;
  String? lastSavedContext;

  @override
  Future<ScanReport?> load(String context) async {
    loadCount++;
    lastLoadedContext = context;
    if (cached == null || cachedContext != context) {
      return null;
    }
    return cached;
  }

  @override
  Future<void> save(String context, ScanReport report) async {
    saveCount++;
    lastSavedContext = context;
    cached = report;
    cachedContext = context;
  }
}

/// 项目根目录 (含 `pubspec.yaml` 的那一层)。
///
/// 源码扫描型用例 (`app_theme_test` 扫 `lib/`、`app_info_test` 读 `pubspec.yaml`)
/// 以前直接写相对路径，靠的只是「`flutter test` 的 CWD 恰好是包根」—— 换个入口
/// (从子目录跑、被别的工具调用) 就会静默扫到空目录而假绿。这里从 CWD 往上找，
/// 找不到时退回 CWD (至少判据与原行为一致)。
Directory projectRoot() {
  Directory dir = Directory.current;
  for (int i = 0; i < 8; i++) {
    if (File('${dir.path}${Platform.pathSeparator}pubspec.yaml').existsSync()) {
      return dir;
    }
    final Directory parent = dir.parent;
    if (parent.path == dir.path) {
      break;
    }
    dir = parent;
  }
  return Directory.current;
}

/// 取输入框 / 下拉真正**画出来**的高度。
///
/// `InputDecorator` 自己的盒子只能看出「被外层撑成了多少」 (36 也是外层撑的)，
/// 画底色与边框的是它内部那个 `CustomPaint`，高度按内容算。四个套件以前各抄一份，
/// 口径稍有出入就是「同一个控件在 A 套件量 36、在 B 套件量 28」。
double paintedFieldHeight(WidgetTester tester, Finder field) {
  final Finder paint = find.descendant(
    of: field,
    matching: find.byType(CustomPaint),
  );
  expect(paint, findsOneWidget, reason: '常态下输入框里只应有一个画底色与边框的 CustomPaint');
  return tester.getSize(paint).height;
}

/// 按钮里真正画底色与边框的那层 `Material`。
///
/// `FilledButton` / `OutlinedButton` 最外层是 `_InputPadding` 撑出来的点击热区
/// (桌面端至少 40 高)，量最外层永远看不出与输入框的差 —— 要量里面那一层。
Finder buttonMaterial(Finder button) {
  final Finder material = find.descendant(
    of: button,
    matching: find.byType(Material),
  );
  expect(material, findsOneWidget, reason: '一个按钮里只应有一层画底色与边框的 Material');
  return material;
}

/// 按钮真正**画出来**的高度 (与输入框对照用)。
double paintedButtonHeight(WidgetTester tester, Finder button) =>
    tester.getSize(buttonMaterial(button)).height;

/// 按钮真正**画出来**的宽度 (并列的两个按钮等宽用)。
double paintedButtonWidth(WidgetTester tester, Finder button) =>
    tester.getSize(buttonMaterial(button)).width;

/// 把测试视口设置成指定的逻辑尺寸。
///
/// 只放大 `physicalSize`、保持默认的 `devicePixelRatio`：改动 DPR 会让渲染树
/// 重建，实测更容易引入不必要的干扰。
void useLogicalViewSize(WidgetTester tester, Size logicalSize) {
  final double dpr = tester.view.devicePixelRatio;
  tester.view.physicalSize = Size(
    logicalSize.width * dpr,
    logicalSize.height * dpr,
  );
  addTearDown(tester.view.resetPhysicalSize);
}

/// 不经过 isolate 的扫描动作，让 widget 测试的时序完全由测试自己掌握。
///
/// 扫描本身只做同步文件读取，走这条通道不产生任何悬挂的异步 I/O。
Future<ScanReport> scanWithoutIsolate(
  List<LibraryConfig> libraries, {
  void Function(int index, LibraryScanResult result)? onProgress,
  TagKnowledge? knowledge,
  NamingRules? rules,
  ScanReport? previous,
}) async {
  return LibraryScanner.scanSync(
    libraries,
    onProgress: onProgress,
    knowledge: knowledge,
    rules: rules,
    previous: previous,
  );
}

/// 只回一份固定快照的 watch_later 替身：真实现要同步枚举 `%APPDATA%` 下的目录，
/// 在测试里属「巧合稳健」(靠路径不匹配保证确定性)。要断言降级提示等行为时
/// 传自己的 [WatchLaterSnapshot]。
class FakeWatchLaterStore extends WatchLaterStore {
  FakeWatchLaterStore([this.snapshot = const WatchLaterSnapshot()]);

  final WatchLaterSnapshot snapshot;

  @override
  String signatureSync() => 'fake:${snapshot.unreadableCount}';

  @override
  WatchLaterSnapshot readSnapshotSync() => snapshot;
}

/// 播放动作替身：把 [PlayRequest] 记进 [log] 后报成功，绝不拉起真实播放器。
PlayHandler fakePlay([List<PlayRequest>? log]) => (PlayRequest request) async {
  log?.add(request);
  return PlayResult.success(request.executable, request.episodes.length);
};

/// mpv 探测替身：回 [executable] (null 表示「没找到 mpv」)。
MpvDetectHandler fakeMpvDetect([String? executable = r'C:\fake\mpv.exe']) =>
    (String preferred) async => executable;

/// 视频取样指纹替身：真实现要读视频文件，widget 测试里一律走它。
VideoFingerprintHandler fakeFingerprint() =>
    (String path) async => 'fake-fingerprint:$path';

/// 九个注入点全部给出安全默认值的 [AppState] 组装器。
///
/// **为什么要有它**：漏配的后果不对称且很难查 —— 漏 `detectHandler` /
/// `dandanplayProbeHandler` 会真跑 `where.exe` / `reg.exe` (悬挂，还会被
/// `utils/test.py` 判成环境抖动)；漏 `androidPlayerProbeHandler` 会真发平台
/// 通道 (FakeAsync 区里等不到回复)；漏 `playHandler` 会真拉起播放器；
/// 漏 `watchLaterStore` 会同步枚举开发者真实的 watch_later 目录；漏
/// `cacheStore` 会读写 `%APPDATA%`。新用例一律从这里拿 `AppState`，
/// 别再手写九行样板。
///
/// 默认值：假 mpv 路径、控制台检查不弹窗、弹弹 play 探测为空 (不跑 reg.exe)、
/// Android 播放器 (概念版 / MX 专业版) 都按没装处理、「验证 mpv」返回一行假版本、扫描走
/// [scanWithoutIsolate]、扫描缓存走 [NullScanCacheStore]、watch_later 是
/// [FakeWatchLaterStore]、指纹走 [fakeFingerprint]、播放记进 [playLog] 并报成功、
/// 同步默认关闭 (配置走 [InMemorySyncStore]，不建定时器也不发请求)。
/// 要哪个行为特殊就传哪个参数。
AppState testAppState({
  SettingsStore? store,
  AppSettings? settings,
  SettingsLoadResult? loadResult,
  String? mpvExecutable = r'C:\fake\mpv.exe',
  bool mpvIsConsole = false,
  DandanplayProbe dandanplayProbe = const DandanplayProbe(),
  void Function(String preferred)? onDandanplayProbe,
  Set<PlayerKind> installedAndroidPlayers = const <PlayerKind>{},
  LibraryScanHandler? scanHandler,
  ScanCacheStore? cacheStore,
  WatchLaterStore? watchLaterStore,
  VideoFingerprintHandler? fingerprintHandler,
  List<PlayRequest>? playLog,
  PlayHandler? playHandler,
  StorageAccess? storageAccess,
  MpvVersionHandler? versionHandler,
  SyncStore? syncStore,
  DavTransport Function(SyncConfig config)? syncClientFactory,
}) {
  return AppState(
    store:
        store ??
        InMemorySettingsStore(
          settings ?? const AppSettings(),
          loadResult: loadResult,
        ),
    playHandler: playHandler ?? fakePlay(playLog),
    detectHandler: fakeMpvDetect(mpvExecutable),
    consoleCheckHandler: (String path) async => mpvIsConsole,
    // 「验证」默认给一行假版本：真实现会起一个 mpv 进程，FakeAsync 里等不到。
    versionHandler:
        versionHandler ?? (String path) async => 'mpv v0.0.0-test ($path)',
    dandanplayProbeHandler: (String preferred) async {
      onDandanplayProbe?.call(preferred);
      return dandanplayProbe;
    },
    // Android 播放器的安装探测走平台通道，FakeAsync 区里等不到；默认按没装。
    androidPlayerProbeHandler: (String package) async {
      for (final AndroidPlayer player in androidPlayers) {
        if (player.packageName == package) {
          return installedAndroidPlayers.contains(player.kind);
        }
      }
      return false;
    },
    scanHandler: scanHandler ?? scanWithoutIsolate,
    watchLaterStore: watchLaterStore ?? FakeWatchLaterStore(),
    cacheStore: cacheStore ?? const NullScanCacheStore(),
    fingerprintHandler: fingerprintHandler ?? fakeFingerprint(),
    // 权限状态在 widget 测试里恒为已授权：默认实现会发平台通道，在 FakeAsync
    // 区里等不到回复 (Android 平台覆盖的用例尤其会挂住)。
    storageAccess: storageAccess ?? StorageAccess(hasAccess: () async => true),
    // 同步默认关闭：不建定时器、不发请求，用例要用就自己传一份打开的配置。
    syncStore: syncStore ?? InMemorySyncStore(),
    syncClientFactory: syncClientFactory,
  );
}
