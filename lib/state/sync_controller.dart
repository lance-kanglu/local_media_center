import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/sync_snapshot.dart';
import '../services/dav_xml.dart';
import '../services/settings_store.dart';
import '../services/sync_engine.dart';
import '../services/sync_store.dart';
import '../services/webdav_client.dart';
import 'settings_controller.dart';

/// 一次「测试连接」的结果。
@immutable
class SyncProbeResult {
  const SyncProbeResult(
    this.ok,
    this.message, {
    this.certificateSha256,
    this.remoteMissing = false,
  });

  final bool ok;
  final String message;

  /// 服务器出示的证书指纹 (自签名时才有)，界面拿它给「信任新证书」用。
  final String? certificateSha256;

  /// 连上了，但云端目录还不存在 —— 首次同步会创建，不算错。
  final bool remoteMissing;
}

/// 恢复某个历史版本之前的预览。
@immutable
class SyncRestorePreview {
  const SyncRestorePreview({
    required this.snapshot,
    required this.diff,
    required this.createdAt,
  });

  final SyncSnapshot snapshot;
  final SyncDiff diff;

  /// 这个版本的上传时间。
  final DateTime? createdAt;
}

/// 同步的调度与界面状态。
///
/// 这一层只做「什么时候跑、跑完记什么、界面看到什么」；真正的协议流程在
/// [SyncEngine] 里。触发点有五个：本地写入成功 (3 秒尾部防抖)、启动、回前台、
/// 退后台、手动。
class SyncController extends ChangeNotifier {
  SyncController({
    required this._settings,
    SyncStore? store,
    DavTransport Function(SyncConfig config)? clientFactory,
    Duration debounce = const Duration(seconds: 3),
    this._pullCooldown = const Duration(seconds: 60),
    this._retryDelay = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _store = store ?? const SyncStore(),
       _clientFactory = clientFactory ?? _defaultClient,
       _debounceDelay = debounce,
       _now = now ?? DateTime.now;

  final SettingsController _settings;
  final SyncStore _store;
  final DavTransport Function(SyncConfig config) _clientFactory;
  final Duration _debounceDelay;
  final Duration _pullCooldown;
  final Duration _retryDelay;
  final DateTime Function() _now;

  SyncConfig _config = const SyncConfig();
  SyncState _state = const SyncState();
  SyncOutcome? _lastOutcome;

  bool _syncing = false;

  /// 正在把云端/合并结果写回本地配置：期间 [onLocalSaved] 一律忽略，
  /// 否则「下载 → 落盘 → 又上传」会自己撞自己。
  bool _applyingRemote = false;

  bool _running = false;
  bool _pending = false;
  bool _disposed = false;

  Timer? _debounce;
  Timer? _retry;

  DateTime? _lastCycleAt;
  DateTime? _blockedUntil;

  DavTransport? _client;
  SyncConfig? _clientConfig;

  /// 解析判据 (命名规则 / 标签知识) 被同步改过 —— 调用方要重新扫描。
  void Function(SyncOutcome outcome)? onApplied;

  SyncConfig get config => _config;

  SyncState get state => _state;

  SyncOutcome? get lastOutcome => _lastOutcome;

  bool get syncing => _syncing;

  /// 总开关打开、地址账号密码齐全、且至少选了一个分类。
  bool get active => _config.active;

  /// 上次成功同步的时间。
  DateTime? get lastSyncedAt => _state.lastSyncedAt;

  Future<void> load() async {
    _config = await _store.loadConfig();
    _state = await _store.loadState();
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 保存服务器地址、账号、密码与子目录。
  ///
  /// 换了云端位置 (地址 / 子目录 / 账号) 就把基准清掉：拿另一个地方的快照做
  /// 三路合并，会凭空删掉本地的记录。
  Future<void> saveEndpoint({
    required String baseUrl,
    required String username,
    required String password,
    required String folder,
  }) async {
    final SyncConfig next = _config.copyWith(
      baseUrl: SyncConfig.normalizeBaseUrl(baseUrl),
      username: username.trim(),
      password: password,
      folder: SyncConfig.normalizeFolder(folder),
      deviceId: _config.deviceId.isEmpty
          ? SyncConfig.generateDeviceId()
          : _config.deviceId,
    );
    final bool sameTarget = _config.sameTarget(next);
    _config = next;
    await _store.saveConfig(next);

    if (!sameTarget) {
      _state = const SyncState();
      await _store.clearState();
      _lastCycleAt = null;
      _blockedUntil = null;
      _dropClient();
    }
    if (!_disposed) {
      notifyListeners();
    }
    if (next.active) {
      unawaited(_cycle(manual: true));
    }
  }

  /// 打开 / 关闭同步。打开时立刻跑一轮 (云端空就上传，有数据就合并)。
  Future<void> setEnabled(bool value) async {
    if (_config.enabled == value) {
      return;
    }
    _config = _config.copyWith(enabled: value);
    await _store.saveConfig(_config);
    if (!value) {
      // 关掉之后不再重试、也不再补传：把两个定时器收掉，用户关掉同步就该安静。
      _debounce?.cancel();
      _debounce = null;
      _retry?.cancel();
      _retry = null;
      _blockedUntil = null;
    }
    if (!_disposed) {
      notifyListeners();
    }
    if (value) {
      unawaited(_cycle(manual: true));
    }
  }

  Future<void> setCategory(SyncCategory category, bool value) async {
    final Set<SyncCategory> categories = <SyncCategory>{
      for (final SyncCategory item in SyncCategory.values)
        if (item == category ? value : _config.categories.contains(item)) item,
    };
    _config = _config.copyWith(
      categories: Set<SyncCategory>.unmodifiable(categories),
    );
    await _store.saveConfig(_config);
    if (!_disposed) {
      notifyListeners();
    }
    if (_config.active) {
      unawaited(_cycle(manual: true));
    }
  }

  /// 本地配置落盘成功后调用：3 秒尾部防抖，发出时取当时最新的配置。
  void onLocalSaved() {
    if (_disposed || _applyingRemote || !_config.active) {
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () {
      _debounce = null;
      unawaited(_cycle(manual: false));
    });
  }

  /// 启动时跑一轮 (不挡首屏，调用方 `unawaited` 即可)。
  Future<void> startup() async {
    if (!_config.active) {
      return;
    }
    await _cycle(manual: true);
  }

  /// 回到前台：本地有未上传的改动就立刻同步，否则距上次成功超过冷却时间才拉。
  Future<void> onResumed() async {
    if (!_config.active) {
      return;
    }
    if (_isDirty()) {
      await _cycle(manual: false);
      return;
    }
    final DateTime? last = _lastCycleAt;
    if (last == null || _now().difference(last) >= _pullCooldown) {
      await _cycle(manual: false);
    }
  }

  /// 退到后台：把待上传的改动立刻冲出去，最多等 [timeout]。
  Future<void> flush({Duration timeout = const Duration(seconds: 5)}) async {
    _debounce?.cancel();
    _debounce = null;
    if (_disposed || !_config.active) {
      return;
    }
    await _cycle(manual: true).timeout(timeout, onTimeout: () {});
  }

  /// 手动「立即同步」：无视退避与冷却，但仍排在同一条串行队列里。
  Future<void> syncNow() => _cycle(manual: true);

  /// 只连一下，不写任何东西。
  ///
  /// 传了字段值就按「界面上现在填的」去连 —— 用户不必先点「应用」再点「测试」，
  /// 也就不会出现「测的是上一次保存的地址」这种误会。
  Future<SyncProbeResult> testConnection({
    String? baseUrl,
    String? username,
    String? password,
    String? folder,
  }) async {
    final SyncConfig candidate = _config.copyWith(
      baseUrl: SyncConfig.normalizeBaseUrl(baseUrl ?? _config.baseUrl),
      username: (username ?? _config.username).trim(),
      password: password ?? _config.password,
      folder: SyncConfig.normalizeFolder(folder ?? _config.folder),
      deviceId: _config.deviceId.isEmpty
          ? SyncConfig.generateDeviceId()
          : _config.deviceId,
    );
    if (!candidate.isComplete) {
      return const SyncProbeResult(false, '请先填写服务器地址、账号与应用密码');
    }
    final DavTransport client = _clientFactory(candidate);
    try {
      final bool exists = await client.exists(candidate.folder);
      final String? certificate = client is WebDavClient
          ? client.acceptedCertificateSha256
          : null;
      return SyncProbeResult(
        true,
        exists ? '连接成功' : '连接成功，云端目录会在首次同步时创建',
        certificateSha256: certificate,
        remoteMissing: !exists,
      );
    } on Object catch (error) {
      final String? certificate = client is WebDavClient
          ? client.presentedCertificateSha256
          : null;
      return SyncProbeResult(
        false,
        describeSyncError(error, baseUrl: candidate.baseUrl),
        certificateSha256: certificate,
      );
    } finally {
      client.close();
    }
  }

  /// 信任服务器当前出示的证书 (指纹不符时用户确认后调用)。
  Future<void> trustCertificate(String sha256) async {
    _config = _config.copyWith(certificateSha256: sha256);
    await _store.saveConfig(_config);
    _dropClient();
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 云端保留的版本列表，最新的在前。
  Future<List<DavEntry>> listVersions() async {
    if (!_config.isComplete) {
      throw const DavException('请先完成同步配置');
    }
    final List<DavEntry> entries = await _clientFor(_config)
        .list('${_config.folder}/versions');
    final List<DavEntry> versions = <DavEntry>[
      for (final DavEntry entry in entries)
        if (!entry.isCollection && entry.name.endsWith('.json')) entry,
    ]..sort((DavEntry a, DavEntry b) => b.name.compareTo(a.name));
    return versions;
  }

  /// 下载某个历史版本，算出它与当前本地的差异 (不应用)。
  Future<SyncRestorePreview> prepareRestore(DavEntry entry) async {
    final DavResponse? response = await _clientFor(_config)
        .get('${_config.folder}/versions/${entry.name}');
    if (response == null) {
      throw const DavException('这个版本已经不在云端了');
    }
    final SyncSnapshot snapshot = SyncSnapshot.decode(response.body);
    final SyncSnapshot local = SyncSnapshot.fromSettings(
      _settings.settings,
      _config.categories,
    );
    return SyncRestorePreview(
      snapshot: snapshot,
      diff: diffSnapshots(local, snapshot, _config.categories),
      createdAt: snapshot.updatedAt,
    );
  }

  /// 把选中的历史版本应用回本地，并作为一个新版本传上去。
  ///
  /// 不做「只在本机恢复」：那样下一次同步会被合并回去，用户只会觉得坏了。
  Future<void> restore(SyncRestorePreview preview) async {
    await _applyRemote(
      applySnapshot(_settings.settings, preview.snapshot, _config.categories),
    );
    _lastOutcome = null;
    if (!_disposed) {
      notifyListeners();
    }
    unawaited(_cycle(manual: true));
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _retry?.cancel();
    _dropClient();
    super.dispose();
  }

  Future<void> _cycle({required bool manual}) async {
    if (_disposed || !_config.active) {
      return;
    }
    if (_running) {
      _pending = true;
      return;
    }
    final DateTime? blockedUntil = _blockedUntil;
    if (!manual && blockedUntil != null && _now().isBefore(blockedUntil)) {
      _scheduleRetry();
      return;
    }

    _running = true;
    _syncing = true;
    if (!_disposed) {
      notifyListeners();
    }

    try {
      final SyncEngine engine = SyncEngine(
        config: _config,
        store: _store,
        dav: _clientFor(_config),
        readSettings: () => _settings.settings,
        applySettings: _applyRemote,
        now: _now,
      );
      final SyncOutcome outcome = await engine.run();
      _lastOutcome = outcome;
      final SyncState? next = outcome.state;
      if (next != null) {
        _state = next;
      }
      _lastCycleAt = _now();
      if (outcome.failed) {
        _blockedUntil = _now().add(_retryDelay);
        _scheduleRetry();
      } else {
        _blockedUntil = null;
        // 已销毁就不再回调：`onApplied` 会去触发一轮重扫，落在销毁窗口里时
        // 那次重扫只能对着已销毁的控制器通知 (见 LibraryController.rescan)。
        if (outcome.status != SyncStatus.disabled && !_disposed) {
          onApplied?.call(outcome);
        }
      }
    } on Object catch (error) {
      _lastOutcome = SyncOutcome(
        status: SyncStatus.failed,
        error: describeSyncError(error, baseUrl: _config.baseUrl),
      );
      _blockedUntil = _now().add(_retryDelay);
      _scheduleRetry();
    } finally {
      _running = false;
      _syncing = false;
      if (!_disposed) {
        notifyListeners();
      }
      if (_pending && !_disposed) {
        _pending = false;
        unawaited(_cycle(manual: false));
      }
    }
  }

  Future<void> _applyRemote(AppSettings next) async {
    _applyingRemote = true;
    try {
      await _settings.update((AppSettings _) => next);
    } finally {
      _applyingRemote = false;
    }
  }

  void _scheduleRetry() {
    if (_disposed || _retry != null || !_config.active) {
      return;
    }
    _retry = Timer(_retryDelay, () {
      _retry = null;
      unawaited(_cycle(manual: false));
    });
  }

  bool _isDirty() {
    final SyncSnapshot? base = _state.base;
    if (base == null) {
      return true;
    }
    final SyncSnapshot local = SyncSnapshot.fromSettings(
      _settings.settings,
      _config.categories,
    );
    return !sameContent(local, base, _config.categories);
  }

  DavTransport _clientFor(SyncConfig config) {
    final DavTransport? cached = _client;
    final SyncConfig? cachedConfig = _clientConfig;
    if (cached != null &&
        cachedConfig != null &&
        cachedConfig.sameTarget(config) &&
        cachedConfig.password == config.password &&
        cachedConfig.certificateSha256 == config.certificateSha256) {
      return cached;
    }
    _dropClient();
    final DavTransport created = _clientFactory(config);
    _client = created;
    _clientConfig = config;
    return created;
  }

  void _dropClient() {
    _client?.close();
    _client = null;
    _clientConfig = null;
  }

  static DavTransport _defaultClient(SyncConfig config) {
    return WebDavClient(
      baseUri: Uri.parse(config.baseUrl),
      username: config.username,
      password: config.password,
      pinnedCertificateSha256: config.certificateSha256,
    );
  }
}
