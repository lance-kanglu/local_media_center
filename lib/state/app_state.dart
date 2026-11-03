import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/dandanplay_android_launcher.dart';
import '../services/dandanplay_launcher.dart';
import '../services/mpv_launcher.dart';
import '../services/player_launcher.dart';
import '../services/scan_cache.dart';
import '../services/settings_store.dart';
import '../services/storage_access.dart';
import '../services/sync_engine.dart';
import '../services/sync_store.dart';
import '../services/video_fingerprint.dart';
import '../services/webdav_client.dart';
import '../services/watch_later_store.dart';
import 'catalog_controller.dart';
import 'library_controller.dart';
import 'player_controller.dart';
import 'settings_controller.dart';
import 'sync_controller.dart';
import 'watched_controller.dart';

export 'library_controller.dart' show LibraryScanHandler;

/// 组合根：按注入的通道组装六个领域控制器，负责启动编排与跨领域规则。
///
/// 领域的查询与命令都在 [config] / [library] / [catalog] / [player] / [watched] /
/// [sync] 上，
/// 界面直接找对应的控制器，这里不再转发它们的 API —— 转发只是把耦合换个地方集中。
/// 留在这里的只有三件跨领域的事：[bootstrap] 的启动编排、[removeLibrary] 的
/// 「先撤选中再删库」守卫、以及 [dispose] 的统一收摊。
class AppState extends ChangeNotifier {
  factory AppState({
    SettingsStore? store,
    PlayHandler? playHandler,
    MpvDetectHandler? detectHandler,
    MpvConsoleCheckHandler? consoleCheckHandler,
    MpvVersionHandler? versionHandler,
    DandanplayProbeHandler? dandanplayProbeHandler,
    DandanplayAndroidProbeHandler? dandanplayAndroidProbeHandler,
    LibraryScanHandler? scanHandler,
    WatchLaterStore? watchLaterStore,
    ScanCacheStore? cacheStore,
    VideoFingerprintHandler? fingerprintHandler,
    StorageAccess? storageAccess,
    SyncStore? syncStore,
    DavTransport Function(SyncConfig config)? syncClientFactory,
  }) {
    final SettingsController config = SettingsController(store: store);
    final StorageAccess storage = storageAccess ?? StorageAccess();
    final LibraryController library = LibraryController(
      config,
      scanHandler: scanHandler,
      cacheStore: cacheStore,
    );
    final SyncController sync = SyncController(
      settings: config,
      store: syncStore,
      clientFactory: syncClientFactory,
    );
    return AppState._(
      config,
      library,
      CatalogController(library, config),
      PlayerController(
        config,
        playHandler: playHandler,
        detectHandler: detectHandler,
        consoleCheckHandler: consoleCheckHandler,
        versionHandler: versionHandler,
        dandanplayProbeHandler: dandanplayProbeHandler,
        dandanplayAndroidProbeHandler: dandanplayAndroidProbeHandler,
        watchLater: watchLaterStore,
      ),
      WatchedController(config, fingerprint: fingerprintHandler),
      storage,
      sync,
    );
  }

  AppState._(
    this.config,
    this.library,
    this.catalog,
    this.player,
    this.watched,
    this.storage,
    this.sync,
  ) {
    // 落盘成功 → 触发一轮同步；同步改了解析判据 → 重新扫描。
    config.onSaved = (AppSettings _) => sync.onLocalSaved();
    sync.onApplied = _handleSyncApplied;

    for (final ChangeNotifier controller in <ChangeNotifier>[
      config,
      library,
      catalog,
      player,
      watched,
      storage,
      sync,
    ]) {
      controller.addListener(notifyListeners);
    }
  }

  /// 任一领域控制器变化时把整棵树标脏。
  ///
  /// 顺带让续播快照重新对一次 watch_later 目录的指纹：一轮界面重建会读好几遍
  /// (续播提示、海报墙、继续观看)，读盘只该付一次，但两次通知之间必须重新对
  /// 指纹 —— mpv 退出写完条目后，正是下一次重建这一刻要看到新数据。
  @override
  void notifyListeners() {
    player.invalidateWatchLaterSnapshot();
    super.notifyListeners();
  }

  /// 配置域：读配置 / 换配置 / 落盘。
  final SettingsController config;

  /// 媒体库域：库清单、全量扫描与扫描诊断。
  final LibraryController library;

  /// 浏览域：搜索 / 选库 / 排序后的海报墙视图。
  final CatalogController catalog;

  /// 播放域：播放器探测、拉起、续播。
  final PlayerController player;

  /// 标记域：分集的「已看完」标记 (纯用户行为，与续播无关)。
  final WatchedController watched;

  /// 存储域：Android 的「所有文件访问」权限状态；其它平台恒为已授权。
  final StorageAccess storage;

  /// 同步域：WebDAV 的配置、调度与状态。
  final SyncController sync;

  bool _booting = true;

  /// 启动编排 (读配置 / 探测播放器) 还没跑完。扫描不算在内：墙先出来，扫描随后刷新。
  bool get booting => _booting;

  /// 读取配置、探测播放器、按需自动扫描。
  ///
  /// [openTarget] 来自启动参数：可以是一个海报入口目录的路径，也可以是一段标题关键字，
  /// 扫描完成后由首页取出并直接打开对应作品。
  Future<void> bootstrap({String? openTarget}) async {
    _booting = true;
    notifyListeners();

    await config.load();
    // 同步配置与应用数据目录一样是本地小文件，读得很快；放在扫描之前读，
    // 状态行首帧就有内容。真正的网络请求在下面 unawaited，不挡首屏。
    await sync.load();
    // 先把上次选中的媒体库与排序方式接回来，再扫描 —— 首次画出来的墙就是用户
    // 上次离开时的样子，不会先闪一下「全部媒体库」再切成某个库。
    catalog.restoreStoredSelection();
    // 权限状态要在扫描之前知道：没拿到「所有文件访问」时扫描只会报一串
    // Permission denied，界面先按未授权处理并引导用户去开。
    await storage.refresh();
    // 缓存里的墙先上屏，扫描在下面慢慢刷：首帧不用等全量遍历。
    await library.loadCache();
    await player.detect();
    _booting = false;
    notifyListeners();

    // 没拿到「所有文件访问」时不扫：这一轮只会把每个库都记成「权限不足」，
    // 还会用一份 0 入口的结果覆盖掉扫描缓存。授权后回来由 [onResumed] 补扫。
    if (storage.granted && config.settings.libraries.isNotEmpty) {
      await library.rescan();
    }

    // 启动时拉一次云端：不挡首屏，拿到结果再热应用 (会通知界面重建)。
    unawaited(sync.startup());

    final String target = (openTarget ?? '').trim();
    if (target.isNotEmpty) {
      catalog.openTarget(target);
    }
  }

  /// 从后台回到前台时调用：权限从无到有就补一轮扫描，并结算待确认的播放记录。
  ///
  /// 用户在「所有文件访问」的开关页里点完回来，应用拿不到任何回调，只能靠
  /// 生命周期事件重新检查一次。
  Future<void> onResumed() async {
    // 回到前台 = 播放器没起来 (「打开方式」被取消)：丢掉待写的播放记录。
    player.noteAppForeground();
    final bool before = storage.granted;
    // 上一轮有库没读成 (U 盘拔了 / 目录被删 / 权限被撤) 时，回前台也补一轮：
    // 外置卷的挂载广播在部分 ROM 上收不到，「拔了再插、切回应用」这条最常见的
    // 动作就靠这里兜住。没有错误时不动，免得每次切前台都白扫一遍大库。
    final bool retryFailedScan = library.scanError != null;
    // 同步单独跑：本地有未上传改动就立刻推，否则按冷却时间拉一次。
    unawaited(sync.onResumed());
    await storage.refresh();
    if (config.settings.libraries.isNotEmpty &&
        ((!before && storage.granted) || retryFailedScan)) {
      await library.rescan();
    }
  }

  /// 应用退到后台时调用 (hidden / paused)。
  ///
  /// Android 上「交给系统播放」之后只有这里能证明播放器真的盖了上来 —— 播放记录
  /// 在此时才落盘，见 `PlaybackConfirmation`。反复进出后台时是幂等的。
  Future<void> onBackground() async {
    // 先把待上传的改动冲出去 (最多等几秒)，再结算待确认的播放记录：Android 上
    // 进程随时可能被回收，错过这次就要等下次启动才补传。
    await sync.flush();
    await player.noteAppBackground();
  }

  /// 移除媒体库并立即扫描。
  ///
  /// 跨领域守卫：被删的库若正被选中，要先撤掉选择，否则重扫的每一帧都会按已不
  /// 存在的路径过滤出空墙。
  Future<void> removeLibrary(String path) async {
    if (catalog.activeLibraryPath == path) {
      await catalog.setActiveLibrary(null);
    }
    await library.removeLibrary(path);
  }

  @override
  void dispose() {
    for (final ChangeNotifier controller in <ChangeNotifier>[
      config,
      library,
      catalog,
      player,
      watched,
      storage,
      sync,
    ]) {
      controller.removeListener(notifyListeners);
      controller.dispose();
    }
    super.dispose();
  }

  /// 同步把云端内容合进来之后：判据变了就重扫，否则墙还是按旧规则画的。
  void _handleSyncApplied(SyncOutcome outcome) {
    if (!outcome.parsingChanged) {
      return;
    }
    if (!storage.granted || config.settings.libraries.isEmpty) {
      return;
    }
    unawaited(library.rescan());
  }
}
