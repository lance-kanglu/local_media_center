import 'package:flutter/foundation.dart';

import '../models/player_kind.dart';
import '../services/settings_store.dart';
import '../utils/app_log.dart';

/// 配置的落盘通道：持有当前 [AppSettings]，把修改串成队列依次写入磁盘。
///
/// 这里只有「读配置 / 换配置 / 落盘」三件事；什么时候改、改什么由各领域控制器
/// (媒体库、浏览视图、播放) 自己决定，它们都通过 [update] 换出新配置。
class SettingsController extends ChangeNotifier {
  SettingsController({SettingsStore? store})
    : _store = store ?? const SettingsStore();

  final SettingsStore _store;

  AppSettings _settings = const AppSettings();
  String? _configNotice;
  Future<void> _persistQueue = Future<void>.value();

  /// 已经销毁：跨 await 的 [load] 收尾时不许再 [notifyListeners]。
  ///
  /// 对已销毁的 `ChangeNotifier` 通知会触发 debug 断言；应用退出 / 测试 teardown
  /// 时读配置恰好还在路上就是这条路径。
  bool _disposed = false;

  /// 当前配置快照。
  AppSettings get settings => _settings;

  /// 配置文件损坏时的说明 (已恢复或已按默认值启动)，正常时为 null。
  String? get configNotice => _configNotice;

  /// 落盘成功后的回调，供同步引擎触发上传。
  ///
  /// 放在这里而不是各个业务调用点，是为了让「以后新增一处写配置」自动带上同步；
  /// 同步侧自己会判断这次改动有没有碰到要同步的字段，碰不到就什么都不发。
  void Function(AppSettings settings)? onSaved;

  /// 读取配置。损坏恢复等意外情况记进 [configNotice]。
  Future<void> load() async {
    final SettingsLoadResult loaded = await _store.load();
    _settings = _normalize(loaded.settings);
    if (loaded.hasNotice) {
      _configNotice = loaded.notice;
    }
    if (loaded.tagKnowledgeReset) {
      // 丢掉旧版标签名单是一次性的迁移：立刻按新版本落盘，
      // 否则下次启动还会读到旧名单、再提示一遍。
      await _persist();
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 用 [mutate] 换出新配置，通知界面并落盘；返回的 Future 在落盘完成后结束。
  Future<void> update(AppSettings Function(AppSettings current) mutate) async {
    _settings = mutate(_settings);
    if (!_disposed) {
      notifyListeners();
    }
    await _persist();
  }

  /// 把配置收进当前平台支持的档位。
  ///
  /// `AppSettings` 的默认值写死是 mpv (Windows 的升级路径)，Android 上第一次
  /// 启动没有配置文件时也会读到它；不在这里收一次，播放会一直停在
  /// 「未找到 mpv」。配置里存的是别的平台的档位时同样按平台回落。
  static AppSettings _normalize(AppSettings settings) {
    if (PlayerKind.available.contains(settings.playerKind)) {
      return settings;
    }
    return settings.copyWith(playerKind: PlayerKind.fallback);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// 把保存动作串成队列，避免两次写入交叠出半个 JSON；
  /// 排在后面的保存拿到的总是最新快照。
  Future<void> _persist() {
    final Future<void> next = _persistQueue.then((_) async {
      final AppSettings snapshot = _settings;
      try {
        await _store.save(snapshot);
        // 同步回调不许把写入队列带崩：它自己出问题只是这一轮不上传。
        try {
          onSaved?.call(snapshot);
        } on Object catch (error) {
          AppLog.log('同步触发失败：$error');
        }
      } on Object catch (error) {
        AppLog.log('保存配置失败：$error');
      }
    });
    _persistQueue = next;
    return next;
  }
}
