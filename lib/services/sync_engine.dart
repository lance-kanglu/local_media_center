import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/sync_snapshot.dart';
import '../utils/app_log.dart';
import 'dav_xml.dart';
import 'settings_store.dart';
import 'sync_store.dart';
import 'webdav_client.dart';

/// 一轮同步的结局。
enum SyncStatus {
  /// 开关没开、配置不全，或一个分类都没选。
  disabled('未启用同步'),

  /// 两边都没动。
  noop('已是最新'),

  /// 云端变了，本地没动：只把云端应用下来。
  pulled('已从云端更新'),

  /// 本地变了，云端没动：只上传。
  uploaded('已上传'),

  /// 两边都变了：合并后本地应用并上传。
  merged('已合并'),

  failed('同步失败');

  const SyncStatus(this.label);

  final String label;
}

/// 一次同步的完整结果，界面直接拿它拼状态行。
@immutable
class SyncOutcome {
  const SyncOutcome({
    required this.status,
    this.localDiff = const SyncDiff(),
    this.conflicts = 0,
    this.parsingChanged = false,
    this.error,
    this.state,
  });

  final SyncStatus status;

  /// 本地配置被改动了多少 (只有 [SyncStatus.pulled] / `merged` 会有值)。
  final SyncDiff localDiff;

  /// 合并时保留了本地值的键数。
  final int conflicts;

  /// 命名规则或标签知识变了 —— 调用方要重新扫描，否则墙还是按旧判据画出来的。
  final bool parsingChanged;

  /// [SyncStatus.failed] 时的说明。
  final String? error;

  /// 同步之后的进度 (基准快照、ETag)，调用方拿去更新界面。
  final SyncState? state;

  bool get failed => status == SyncStatus.failed;
}

/// 一次同步周期：拉取 → 三路合并 → 应用到本地 → 上传 → 剪枝。
///
/// 引擎本身不持有状态：每轮开始时从 [store] 读 `base` 与 ETag，结束时写回去。
/// 这样「本轮中途失败」不会留下半截进度，下一轮自然重来。所有输入都构造注入，
/// 测试里可以完全脱离网络与磁盘。
class SyncEngine {
  SyncEngine({
    required this.config,
    required this.store,
    required this.dav,
    required this.readSettings,
    required this.applySettings,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SyncConfig config;
  final SyncStore store;
  final DavTransport dav;

  /// 读当前配置 (每轮现读，拿到的永远是最新的一份)。
  final AppSettings Function() readSettings;

  /// 把合并结果写回配置 (会落盘并通知界面)。
  final Future<void> Function(AppSettings) applySettings;

  final DateTime Function() _now;

  /// 云端保留的历史版本数。
  static const int maxVersions = 64;

  /// 一轮里最多删几个旧版本：被限流的服务器 (比如坚果云) 最恨一串 DELETE。
  static const int _maxPrunePerRun = 8;

  /// 跑一轮。`412` (别的设备刚写过) 会整轮重来一次，最多一次。
  Future<SyncOutcome> run() async {
    if (!config.active) {
      return const SyncOutcome(status: SyncStatus.disabled);
    }
    try {
      return await _runOnce();
    } on _Conflict {
      try {
        return await _runOnce();
      } on _Conflict {
        return const SyncOutcome(
          status: SyncStatus.failed,
          error: '云端刚被别的设备改过，稍后会自动重试',
        );
      } on Object catch (error) {
        return SyncOutcome(
          status: SyncStatus.failed,
          error: describeSyncError(error, baseUrl: config.baseUrl),
        );
      }
    } on Object catch (error) {
      return SyncOutcome(
        status: SyncStatus.failed,
        error: describeSyncError(error, baseUrl: config.baseUrl),
      );
    }
  }

  Future<SyncOutcome> _runOnce() async {
    final SyncState state = await store.loadState();
    final AppSettings settings = readSettings();
    final SyncSnapshot local = SyncSnapshot.fromSettings(
      settings,
      config.categories,
    );
    final String configPath = '${config.folder}/config.json';

    final DavResponse? remoteResponse = await dav.get(configPath);
    if (remoteResponse == null) {
      // 云端还没有这份配置：直接建。
      final SyncState next = await _push(state, local, ifNoneMatch: '*');
      return SyncOutcome(status: SyncStatus.uploaded, state: next);
    }

    final SyncSnapshot remote = SyncSnapshot.decode(remoteResponse.body);
    final SyncSnapshot? base = state.base;
    final String etag = remoteResponse.etag ?? '';

    final bool localClean =
        base != null && sameContent(local, base, config.categories);
    final bool remoteClean =
        base != null && sameContent(remote, base, config.categories);

    if (localClean && remoteClean) {
      final SyncState next = SyncState(
        etag: etag,
        revision: _maxOf(state.revision, remote.revision),
        lastSyncedAt: _now(),
        base: state.base,
      );
      await store.saveState(next);
      return SyncOutcome(status: SyncStatus.noop, state: next);
    }

    final SyncSnapshot target;
    final bool needUpload;
    int conflicts = 0;

    if (localClean) {
      // 本地没动、云端变了：快进，就是用户要的「启动时覆盖本地」。
      target = remote;
      needUpload = false;
    } else if (remoteClean) {
      // 云端没动、本地变了：只上传。关掉的分类要把云端那份原样带上，否则
      // 一次上传就会把它从云端抹掉。
      target = _withPassThrough(local: local, remote: remote);
      needUpload = true;
    } else {
      final SyncMergeResult merge = mergeSnapshots(
        base: base,
        local: local,
        remote: remote,
        categories: config.categories,
      );
      target = merge.snapshot;
      conflicts = merge.conflicts;
      needUpload = !sameContent(target, remote, config.categories);
    }

    final AppSettings applied = applySnapshot(
      settings,
      target,
      config.categories,
    );
    final bool parsingChanged =
        applied.namingRules != settings.namingRules ||
        applied.tagKnowledge != settings.tagKnowledge;
    final SyncDiff diff = diffSnapshots(local, target, config.categories);
    if (!diff.isEmpty) {
      await applySettings(applied);
    }

    if (!needUpload) {
      final SyncState next = SyncState(
        etag: etag,
        revision: _maxOf(state.revision, target.revision),
        lastSyncedAt: _now(),
        base: target,
      );
      await store.saveState(next);
      return SyncOutcome(
        status: diff.isEmpty ? SyncStatus.noop : SyncStatus.pulled,
        localDiff: diff,
        conflicts: conflicts,
        parsingChanged: parsingChanged,
        state: next,
      );
    }

    final SyncState next = await _push(
      state.copyWith(revision: _maxOf(state.revision, remote.revision)),
      target,
      ifMatch: etag.isEmpty ? null : etag,
    );
    return SyncOutcome(
      status: diff.isEmpty ? SyncStatus.uploaded : SyncStatus.merged,
      localDiff: diff,
      conflicts: conflicts,
      parsingChanged: parsingChanged,
      state: next,
    );
  }

  /// 写历史版本 + 写主文件 + 剪枝，返回新的进度。
  Future<SyncState> _push(
    SyncState state,
    SyncSnapshot snapshot, {
    String? ifMatch,
    String? ifNoneMatch,
  }) async {
    final DateTime now = _now();
    final int revision = _maxOf(state.revision, snapshot.revision) + 1;
    final SyncSnapshot stamped = snapshot.stamped(
      revision: revision,
      at: now,
      device: config.deviceId,
    );
    final String body = stamped.encode();

    await dav.ensureCollection(config.folder);
    await dav.ensureCollection('${config.folder}/versions');

    // 先落历史：主文件写成功而历史写失败时，至少主文件是对的，历史缺一条
    // 不影响任何设备的正确性。
    final String versionPath =
        '${config.folder}/versions/${_versionName(now, revision)}';
    try {
      await dav.put(versionPath, body);
    } on Object catch (error) {
      AppLog.log('写历史版本失败：$error');
    }

    final DavResponse response = await dav.put(
      '${config.folder}/config.json',
      body,
      ifMatch: ifMatch,
      ifNoneMatch: ifNoneMatch,
    );
    if (response.conflict) {
      throw const _Conflict();
    }
    if (!response.ok) {
      throw DavException(
        describeDavStatus(response.status, action: '上传'),
        status: response.status,
      );
    }

    await _prune();

    final SyncState next = SyncState(
      // 坚果云实测 PUT 应答不带 ETag；带不带都无所谓 —— 下一轮开头一定会 GET，
      // 那一刻的 ETag 才是准确的。这里留空比留一个过期的更安全。
      etag: response.etag ?? '',
      revision: revision,
      lastSyncedAt: now,
      base: stamped,
    );
    await store.saveState(next);
    return next;
  }

  /// 删掉超出上限的旧版本。一轮最多删 [_maxPrunePerRun] 个；DELETE 被拒
  /// (只读挂载、配额) 就停手，不影响本轮同步的成功。
  Future<void> _prune() async {
    try {
      final List<DavEntry> entries = await dav.list(
        '${config.folder}/versions',
      );
      final List<String> names = <String>[
        for (final DavEntry entry in entries)
          if (!entry.isCollection && entry.name.endsWith('.json')) entry.name,
      ]..sort();
      if (names.length <= maxVersions) {
        return;
      }
      final int excess = names.length - maxVersions;
      for (int i = 0; i < excess && i < _maxPrunePerRun; i++) {
        await dav.delete('${config.folder}/versions/${names[i]}');
      }
    } on Object catch (error) {
      AppLog.log('清理历史版本失败：$error');
    }
  }

  /// 把云端已有、但本地关掉的分类原样挂回待上传的快照。
  ///
  /// 「关掉某个分类」只表示这台设备不管它，不表示「把它从云端删掉」。
  SyncSnapshot _withPassThrough({
    required SyncSnapshot local,
    required SyncSnapshot remote,
  }) {
    final Set<SyncCategory> extra = remote.categories.difference(
      config.categories,
    );
    if (extra.isEmpty) {
      return local;
    }
    return SyncSnapshot(
      categories: Set<SyncCategory>.unmodifiable(<SyncCategory>{
        ...local.categories,
        ...extra,
      }),
      watched: local.has(SyncCategory.watched) ? local.watched : remote.watched,
      favorites: local.has(SyncCategory.favorites)
          ? local.favorites
          : remote.favorites,
      tagKnowledge: local.has(SyncCategory.tagKnowledge)
          ? local.tagKnowledge
          : remote.tagKnowledge,
      namingRules: local.has(SyncCategory.namingRules)
          ? local.namingRules
          : remote.namingRules,
      revision: local.revision,
    );
  }

  /// 版本文件名：UTC 时间在前 (按名字排就是时间序)，再补版本号与设备 id。
  String _versionName(DateTime at, int revision) {
    final DateTime utc = at.toUtc();
    String two(int value) => value.toString().padLeft(2, '0');
    final String stamp =
        '${utc.year}${two(utc.month)}${two(utc.day)}T'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
    return '$stamp-${revision.toString().padLeft(6, '0')}-${config.deviceId}.json';
  }

  static int _maxOf(int a, int b) => a > b ? a : b;
}

/// 把同步过程中遇到的异常翻译成一句能给用户看的话。
///
/// [baseUrl] 是这次同步的服务器地址。异常自己带地址 / HTTP 状态时用它们，否则退回
/// 地址 —— 面板上只留一句「同步失败」，用户分不清是自己填错了地址、路径不对，还是
/// 服务器那边出了事，作者也拿不到任何现场。
///
/// 地址里如果带 `user:pass@` (有人直接把凭据写在地址栏里) 会先被剥掉再显示：
/// 同步状态行在设置页上明摆着，一张截图就把密码带出去了。凭据只从 `sync.json`
/// 读，显示层不需要它。
String describeSyncError(Object error, {String? baseUrl}) {
  final String message = _syncErrorMessage(error);
  final int? status = error is DavException ? error.status : null;
  final Uri? uri = error is DavException
      ? error.uri
      : (error is DavFormatException ? error.uri : null);

  final String address = _withoutUserInfo(baseUrl?.trim() ?? '');
  final List<String> locators = <String>[
    if (status != null) 'HTTP $status',
    if (uri != null)
      _withoutUserInfo(uri.path.isEmpty ? uri.toString() : uri.path)
    else if (address.isNotEmpty)
      address,
  ];
  if (locators.isEmpty) {
    return message;
  }
  return '$message · ${locators.join(' · ')}';
}

/// 剥掉显示用地址里的 `user:pass@`；本来没有凭据时原样返回。
///
/// 不走 `Uri.parse`：凭据写在地址栏里时常带着没转义的 `@` 与 `:` (如
/// `https://me@example.com:pw@host/dav/`)，那种串解析不出来，而它恰恰是要遮的。
/// 只在 authority 段里找最后一个 `@` —— 路径里的 `@` 不算。
String _withoutUserInfo(String value) {
  final int scheme = value.indexOf('://');
  if (scheme < 0) {
    return value;
  }
  final int authorityStart = scheme + 3;
  final int pathStart = value.indexOf(RegExp(r'[/?#]'), authorityStart);
  final int authorityEnd = pathStart < 0 ? value.length : pathStart;
  final int at = value.lastIndexOf('@', authorityEnd - 1);
  if (at < authorityStart) {
    return value;
  }
  return value.substring(0, authorityStart) + value.substring(at + 1);
}

String _syncErrorMessage(Object error) {
  if (error is DavException) {
    return error.message;
  }
  if (error is SyncFormatException) {
    return error.message;
  }
  if (error is DavFormatException) {
    return error.message;
  }
  if (error is SocketException) {
    return '连不上服务器 (${error.osError?.message ?? error.message})';
  }
  if (error is TimeoutException) {
    return '同步超时';
  }
  if (error is HandshakeException) {
    return '证书校验失败';
  }
  return '同步失败：$error';
}

/// `If-Match` 撞上别的设备刚写过的版本。
class _Conflict implements Exception {
  const _Conflict();
}
