import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/sync_snapshot.dart';
import '../utils/app_log.dart';
import '../utils/app_paths.dart';

/// WebDAV 同步的端点、凭据与开关。
///
/// 落在应用数据目录的 `sync.json` 里，**明文**、**不同步**、**不进 config.json**。
/// 单独一个文件的理由：设置页顶栏会把 `config.json` 的路径显示出来，用户报问题时
/// 常常整份贴出去；凭据不该在里面。
@immutable
class SyncConfig {
  const SyncConfig({
    this.deviceId = '',
    this.enabled = false,
    this.baseUrl = '',
    this.username = '',
    this.password = '',
    this.folder = defaultFolder,
    this.categories = defaultCategories,
    this.certificateSha256 = '',
  });

  /// 云端子目录的默认名。所有文件都写在这个目录下面，**不碰服务器根目录**。
  static const String defaultFolder = 'local_media_center';

  /// 默认同步这四个分类 (全开)。
  static const Set<SyncCategory> defaultCategories = <SyncCategory>{
    SyncCategory.watched,
    SyncCategory.favorites,
    SyncCategory.tagKnowledge,
    SyncCategory.namingRules,
  };

  /// 首次运行生成的 6 位十六进制短 id，写进快照与版本文件名。
  final String deviceId;

  final bool enabled;
  final String baseUrl;
  final String username;
  final String password;
  final String folder;
  final Set<SyncCategory> categories;

  /// 上次信任的自签名证书指纹 (SHA-256)，空串表示还没信任过。
  final String certificateSha256;

  /// 填了地址就算配置过。
  bool get isConfigured => baseUrl.trim().isNotEmpty;

  /// 地址、账号、密码都齐了，可以真的连。
  bool get isComplete =>
      isConfigured &&
      username.trim().isNotEmpty &&
      password.isNotEmpty &&
      Uri.tryParse(baseUrl)?.host.isNotEmpty == true;

  /// 总开关打开、配置齐全、且至少选了一个分类，才算「正在同步」。
  bool get active => enabled && isComplete && categories.isNotEmpty;

  /// 两份配置指向的是不是同一个云端位置。
  ///
  /// 地址、子目录或账号变了就是另一个地方：`base` 必须清空，否则会拿别处的快照
  /// 做三路合并，凭空删掉本地的记录。
  bool sameTarget(SyncConfig other) =>
      baseUrl == other.baseUrl &&
      folder == other.folder &&
      username == other.username;

  SyncConfig copyWith({
    String? deviceId,
    bool? enabled,
    String? baseUrl,
    String? username,
    String? password,
    String? folder,
    Set<SyncCategory>? categories,
    String? certificateSha256,
  }) {
    return SyncConfig(
      deviceId: deviceId ?? this.deviceId,
      enabled: enabled ?? this.enabled,
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      folder: folder ?? this.folder,
      categories: categories ?? this.categories,
      certificateSha256: certificateSha256 ?? this.certificateSha256,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'version': 1,
      'device': deviceId,
      'enabled': enabled,
      'baseUrl': baseUrl,
      'username': username,
      'password': password,
      'folder': folder,
      // 按枚举顺序写，手看 JSON 时与界面顺序一致。
      'categories': <String>[
        for (final SyncCategory category in SyncCategory.values)
          if (categories.contains(category)) category.wireName,
      ],
      if (certificateSha256.isNotEmpty) 'certificateSha256': certificateSha256,
    };
  }

  /// 容错读取：坏的字段按默认值处理，**不整份丢掉** —— 至少让用户还能看到
  /// 自己的地址与账号，改一个密码就恢复了。
  static SyncConfig fromJson(Map<String, dynamic> json) {
    final Object? rawCategories = json['categories'];
    final Set<SyncCategory> categories = <SyncCategory>{};
    if (rawCategories is List) {
      for (final Object? item in rawCategories) {
        if (item is String) {
          final SyncCategory? category = SyncCategory.fromWire(item);
          if (category != null) {
            categories.add(category);
          }
        }
      }
    }

    final Object? rawDevice = json['device'];
    final Object? rawEnabled = json['enabled'];
    final Object? rawUrl = json['baseUrl'];
    final Object? rawUser = json['username'];
    final Object? rawPassword = json['password'];
    final Object? rawFolder = json['folder'];
    final Object? rawCertificate = json['certificateSha256'];

    return SyncConfig(
      deviceId: rawDevice is String ? rawDevice : '',
      enabled: rawEnabled is bool && rawEnabled,
      baseUrl: normalizeBaseUrl(rawUrl is String ? rawUrl : ''),
      username: rawUser is String ? rawUser : '',
      password: rawPassword is String ? rawPassword : '',
      // 缺这个键 (早期文件) 时按默认目录；写了空串则说明用户清空了，也回默认。
      folder: normalizeFolder(rawFolder is String ? rawFolder : ''),
      // 缺这个键 = 还没选过，默认全开；写了空列表 = 用户全关了。
      categories: rawCategories is List
          ? Set<SyncCategory>.unmodifiable(categories)
          : defaultCategories,
      certificateSha256: rawCertificate is String ? rawCertificate : '',
    );
  }

  /// 调试打印时把密码遮掉。
  ///
  /// `toJson()` 必须写全 (那是持久化)，但 `toString()` 会出现在异常、日志与
  /// 调试输出里 —— 那里不该带凭据。
  @override
  String toString() =>
      'SyncConfig(device: $deviceId, enabled: $enabled, baseUrl: $baseUrl, '
      'username: $username, password: ${password.isEmpty ? 'empty' : '***'}, '
      'folder: $folder, categories: ${categories.length})';

  /// 规范服务器地址：去空白、没写协议就当 https、补上结尾的 `/`。
  static String normalizeBaseUrl(String value) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final String withScheme = trimmed.contains('://')
        ? trimmed
        : 'https://$trimmed';
    final Uri? uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) {
      return trimmed;
    }
    final String path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return uri.replace(path: path).toString();
  }

  /// 规范云端子目录：统一分隔符、丢掉空段与 `..`，空了就回默认目录。
  static String normalizeFolder(String value) {
    final List<String> segments = value
        .trim()
        .replaceAll('\\', '/')
        .split('/')
        .where(
          (String segment) =>
              segment.isNotEmpty && segment != '.' && segment != '..',
        )
        .toList(growable: false);
    return segments.isEmpty ? defaultFolder : segments.join('/');
  }

  /// 生成设备短 id。只用于区分「哪个版本是谁传的」，不需要密码学强度。
  static String generateDeviceId() {
    final Random random = Random();
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < 6; i++) {
      buffer.write(random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }
}

/// 上次同步的进度：`base` 是三路合并的另一只脚。
@immutable
class SyncState {
  const SyncState({
    this.etag = '',
    this.revision = 0,
    this.lastSyncedAt,
    this.base,
  });

  /// 最近一次 GET 拿到的 ETag，写云端时用 `If-Match` 回传。
  final String etag;

  /// 最近一次成功同步的版本号，只用于展示与版本文件名。
  final int revision;

  final DateTime? lastSyncedAt;

  /// 上次成功同步时的完整快照；为空表示「从未同步 / 基准丢了」。
  ///
  /// 丢了不是错误：合并会退化成并集，什么都不会删。
  final SyncSnapshot? base;

  SyncState copyWith({
    String? etag,
    int? revision,
    DateTime? lastSyncedAt,
    SyncSnapshot? base,
  }) {
    return SyncState(
      etag: etag ?? this.etag,
      revision: revision ?? this.revision,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      base: base ?? this.base,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'version': 1,
      if (etag.isNotEmpty) 'etag': etag,
      'revision': revision,
      if (lastSyncedAt != null)
        'lastSyncedAt': lastSyncedAt!.millisecondsSinceEpoch,
      if (base != null) 'base': base!.toJson(),
    };
  }

  static SyncState fromJson(Map<String, dynamic> json) {
    final Object? rawEtag = json['etag'];
    final Object? rawRevision = json['revision'];
    final Object? rawSyncedAt = json['lastSyncedAt'];
    final Object? rawBase = json['base'];

    SyncSnapshot? base;
    if (rawBase is Map) {
      try {
        base = SyncSnapshot.fromJson(Map<String, dynamic>.from(rawBase));
      } on Object catch (error) {
        // 基准读不出来就当作没有：合并退化成并集，安全的一侧。
        AppLog.log('同步基准损坏，按「从未同步」处理：$error');
        base = null;
      }
    }

    return SyncState(
      etag: rawEtag is String ? rawEtag : '',
      revision: rawRevision is num ? rawRevision.toInt() : 0,
      lastSyncedAt: rawSyncedAt is num
          ? DateTime.fromMillisecondsSinceEpoch(rawSyncedAt.toInt())
          : null,
      base: base,
    );
  }
}

/// `sync.json` 与 `sync_state.json` 的读写。
///
/// 写入流程与配置那份一致 (tmp → bak → rename)，读取按主文件 → 备份，
/// 两边都读不出来时按默认值继续 —— 同步配置坏掉不该让应用起不来。
class SyncStore {
  const SyncStore({this.overrideDirectory});

  /// 仅测试使用：指定目录，留空时用应用数据目录。
  final Directory? overrideDirectory;

  static const String configFileName = 'sync.json';
  static const String stateFileName = 'sync_state.json';

  Directory resolveDirectory() =>
      overrideDirectory ?? resolveAppDataDirectory();

  File resolveConfigFile() => File(
    '${resolveDirectory().path}${Platform.pathSeparator}$configFileName',
  );

  File resolveStateFile() =>
      File('${resolveDirectory().path}${Platform.pathSeparator}$stateFileName');

  Future<SyncConfig> loadConfig() async {
    final Map<String, dynamic>? json = await _read(resolveConfigFile());
    final SyncConfig config = json == null
        ? const SyncConfig()
        : SyncConfig.fromJson(json);
    if (config.deviceId.isNotEmpty) {
      return config;
    }
    // 设备 id 只影响版本文件名，本次会话内先给一个稳定的值；用户保存端点时
    // 会连它一起落盘。
    return config.copyWith(deviceId: SyncConfig.generateDeviceId());
  }

  Future<void> saveConfig(SyncConfig config) async {
    final SyncConfig prepared = config.deviceId.isEmpty
        ? config.copyWith(deviceId: SyncConfig.generateDeviceId())
        : config;
    await _write(resolveConfigFile(), prepared.toJson());
  }

  Future<SyncState> loadState() async {
    final Map<String, dynamic>? json = await _read(resolveStateFile());
    if (json == null) {
      return const SyncState();
    }
    return SyncState.fromJson(json);
  }

  Future<void> saveState(SyncState state) async {
    await _write(resolveStateFile(), state.toJson());
  }

  /// 换云端位置时把基准清掉 (留一个新文件，不删旧的，省得碰到半写状态)。
  Future<void> clearState() => saveState(const SyncState());

  /// 读一个文件：主文件 → 备份 → 临时文件。
  ///
  /// 临时文件排在最后：写盘走到一半时它才有内容，主文件与备份都读不出时它往往
  /// 就是最后一次保存的那份。
  Future<Map<String, dynamic>?> _read(File file) async {
    final File backup = File('${file.path}.bak');
    final File temp = File('${file.path}.tmp');
    for (final File candidate in <File>[file, backup, temp]) {
      try {
        if (!await candidate.exists()) {
          continue;
        }
        final String text = await candidate.readAsString();
        if (text.trim().isEmpty) {
          continue;
        }
        final Object? decoded = jsonDecode(text);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } on Object catch (error) {
        AppLog.log('读取 ${candidate.path} 失败：$error');
      }
    }
    return null;
  }

  /// 原子写：临时文件 → 旧文件改名进备份位 → 临时文件顶上主文件。
  ///
  /// 顺序与 [SettingsStore.save] 一致，理由也一致：先删旧备份再挪主文件的话，
  /// 中间任何一步失败都可能让主文件与备份尽失，而「删主文件再改名」的兜底
  /// 再失手就把最后一次保存丢在 .tmp 里没人认领。
  Future<void> _write(File file, Map<String, dynamic> json) async {
    final File backup = File('${file.path}.bak');
    final File temp = File('${file.path}.tmp');

    try {
      await file.parent.create(recursive: true);
      await temp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(json),
        flush: true,
      );
    } on Object catch (error) {
      AppLog.log('写入 ${temp.path} 失败：$error');
      return;
    }

    if (await file.exists()) {
      try {
        await file.rename(backup.path);
      } on Object catch (error) {
        AppLog.log('保存 ${file.path} 失败 (旧文件挪不进备份位)：$error');
        return;
      }
    }

    try {
      await temp.rename(file.path);
    } on Object catch (error) {
      AppLog.log('保存 ${file.path} 失败：$error');
      try {
        await backup.rename(file.path);
      } on Object {
        // 备份仍在原处，读取端照样能从它恢复。
      }
    }
  }
}
