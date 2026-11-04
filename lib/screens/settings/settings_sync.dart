import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/sync_snapshot.dart';
import '../../services/sync_store.dart';
import '../../services/sync_engine.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../state/sync_controller.dart';
import '../../theme/app_theme.dart';
import '../../widgets/control_slot.dart';
import '../../widgets/control_text_field.dart';
import 'settings_panel.dart';
import 'settings_switch_row.dart';
import 'sync_history_dialog.dart';

/// 设置页的 WebDAV 同步面板。
///
/// 放在整页最末：前面几块都是「本机这些设置」，同步是跨设备的一层，收口在最后。
/// 云端只存四项 (观看标记 / 收藏 / 标签知识 / 匹配规则)，媒体库与播放器这些
/// 「各设备不同」的东西一概不上传。
class SyncSection extends StatefulWidget {
  const SyncSection({super.key});

  @override
  State<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends State<SyncSection> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _folder = TextEditingController();

  bool _initialized = false;
  bool _testing = false;
  SyncProbeResult? _probe;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    _folder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final SyncConfig config = state.sync.config;
    if (!_initialized) {
      _url.text = config.baseUrl;
      _user.text = config.username;
      _password.text = config.password;
      // 子目录不预填默认值：没配置过时输入框留空、只显示示例，用户必须自己填
      // (默认目录 `local_media_center` 只作为旧配置 / 手改文件的兜底)。
      _folder.text = config.baseUrl.isEmpty ? '' : config.folder;
      _initialized = true;
    }

    return SettingsPanel(
      title: 'WebDAV 同步',
      icon: Icons.cloud_sync_rounded,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 标题行的动作与播放器面板的「验证」同档：裸文字 + 前置图标。
          TextButton.icon(
            onPressed: _testing ? null : () => _test(state),
            icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
            label: Text(_testing ? '正在连接. . .' : '测试连接'),
          ),
          const SizedBox(width: 6),
          TextButton.icon(
            onPressed: state.sync.syncing ? null : () => _syncNow(state),
            icon: const Icon(Icons.sync_rounded, size: 16),
            label: Text(state.sync.syncing ? '正在同步. . .' : '立即同步'),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '云端只保存观看标记、收藏、标签知识与匹配规则；'
            '媒体库、播放器与播放记录不同步。',
            style: TextStyle(
              fontSize: 13,
              height: 1.7,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          SettingsSwitchRow(
            title: '启用同步',
            description:
                '本地写入成功后自动上传 (3 秒内最多一轮)；'
                '启动与回到前台时自动拉取云端的最新内容。',
            value: config.enabled,
            switchKey: const ValueKey<String>('sync-enabled'),
            onChanged: (bool value) => _setEnabled(state, value),
          ),
          const Divider(height: 22),
          _field(
            '服务器地址',
            ControlTextField(
              fieldKey: const ValueKey<String>('sync-url'),
              controller: _url,
              decoration: const InputDecoration(
                hintText: '例如 https://dav.jianguoyun.com/dav/',
              ),
              // 下面那行「将写入：…」跟着地址变，所以要重建。
              onChanged: (String _) => setState(() {}),
            ),
          ),
          _field(
            '用户名',
            ControlTextField(
              fieldKey: const ValueKey<String>('sync-username'),
              controller: _user,
              onChanged: (String _) => setState(() {}),
            ),
          ),
          _field(
            '应用密码',
            ControlTextField(
              fieldKey: const ValueKey<String>('sync-password'),
              controller: _password,
              obscureText: true,
              onChanged: (String _) => setState(() {}),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: <Widget>[
                const SizedBox(
                  width: 76,
                  child: Text(
                    '云端子目录',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  child: ControlTextField(
                    fieldKey: const ValueKey<String>('sync-folder'),
                    controller: _folder,
                    decoration: const InputDecoration(
                      hintText: '例如 local_media_center',
                    ),
                    onChanged: (String _) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                ControlSlot(
                  child: FilledButton(
                    key: const ValueKey<String>('sync-apply'),
                    // 四个字段都填好才允许应用：地址、账号、应用密码、子目录缺一个
                    // 都连不上，也没有「留空用默认」的暗门。
                    onPressed: _canApply ? () => _apply(state) : null,
                    child: const Text(
                      '应用',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 76, top: 2),
            child: Text(
              _targetHint(),
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          if (_isCleartext()) ...<Widget>[
            const SizedBox(height: 6),
            _cleartextWarning(),
          ],
          const SizedBox(height: 12),
          _statusLine(state),
          if (_probe != null) ...<Widget>[
            const SizedBox(height: 8),
            _probeLine(state),
          ],
          const Divider(height: 22),
          const Text(
            '同步内容',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          for (final SyncCategory category in SyncCategory.values)
            SettingsSwitchRow(
              title: category.label,
              description: category.description,
              value: config.categories.contains(category),
              switchKey: ValueKey<String>('sync-category-${category.wireName}'),
              onChanged: (bool value) => _setCategory(state, category, value),
            ),
          const Divider(height: 22),
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  '云端保留最近 64 个版本；恢复会作为一个新版本上传，'
                  '所有已同步的设备都会变成那一版。',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.6,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              TextButton.icon(
                onPressed: config.isComplete
                    ? () => unawaited(showSyncHistoryDialog(context))
                    : null,
                icon: const Icon(Icons.history_rounded, size: 16),
                label: const Text('查看历史版本'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 四个输入框都有内容时才允许点「应用」。
  bool get _canApply =>
      _url.text.trim().isNotEmpty &&
      _user.text.trim().isNotEmpty &&
      _password.text.isNotEmpty &&
      _folder.text.trim().isNotEmpty;

  Widget _field(String label, Widget field) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          Expanded(child: field),
        ],
      ),
    );
  }

  Widget _statusLine(AppState state) {
    final _StatusLine status = _statusOf(state);
    return Row(
      // 图标与单行文字的视觉中心对齐 (文字行高 1.5 × 13 ≈ 19.5，图标 15)。
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Icon(status.icon, size: 15, color: status.color),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            status.text,
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
        ),
      ],
    );
  }

  Widget _probeLine(AppState state) {
    final SyncProbeResult probe = _probe!;
    final String? certificate = probe.certificateSha256;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Icon(
              probe.ok
                  ? Icons.check_circle_rounded
                  : Icons.warning_amber_rounded,
              size: 15,
              color: probe.ok ? AppTheme.okColor : AppTheme.accent,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                probe.message,
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
            ),
          ],
        ),
        if (!probe.ok && certificate != null)
          Padding(
            padding: const EdgeInsets.only(left: 24, top: 4),
            child: TextButton(
              onPressed: () => _trustCertificate(state, certificate),
              child: Text('信任这张证书 (${certificate.substring(0, 16)}. . .)'),
            ),
          ),
      ],
    );
  }

  _StatusLine _statusOf(AppState state) {
    final SyncConfig config = state.sync.config;
    if (!config.isConfigured) {
      return const _StatusLine(
        Icons.info_outline_rounded,
        AppTheme.textSecondary,
        '尚未配置：填好服务器地址、账号与应用密码后点「应用」。',
      );
    }
    if (!config.isComplete) {
      return const _StatusLine(
        Icons.warning_amber_rounded,
        AppTheme.accent,
        '还差账号或应用密码。',
      );
    }
    if (!config.enabled) {
      return const _StatusLine(
        Icons.pause_circle_outline_rounded,
        AppTheme.textSecondary,
        '同步已关闭，本地改动不会上传。',
      );
    }
    if (state.sync.syncing) {
      return const _StatusLine(
        Icons.sync_rounded,
        AppTheme.accent,
        '正在同步. . .',
      );
    }

    final DateTime? last = state.sync.lastSyncedAt;
    final SyncOutcome? outcome = state.sync.lastOutcome;
    final String time = last == null ? '' : ' · ${formatSyncTime(last)}';

    if (outcome != null && outcome.failed) {
      return _StatusLine(
        Icons.error_outline_rounded,
        AppTheme.accent,
        '${outcome.error}${last == null ? '' : ' (上次成功：${formatSyncTime(last)})'}',
      );
    }
    if (outcome == null) {
      return _StatusLine(
        Icons.cloud_queue_rounded,
        AppTheme.textSecondary,
        '等待首次同步$time',
      );
    }
    final String text = switch (outcome.status) {
      SyncStatus.noop => '已是最新$time',
      SyncStatus.uploaded => '已上传本地改动$time',
      SyncStatus.pulled => '${_diffText(outcome.localDiff, '已从云端更新')}$time',
      SyncStatus.merged =>
        '${_diffText(outcome.localDiff, '已合并')}'
            '${outcome.conflicts > 0 ? '，保留本地 ${outcome.conflicts} 项' : ''}$time',
      SyncStatus.disabled => '同步未启用',
      SyncStatus.failed => outcome.error ?? '同步失败',
    };
    return _StatusLine(Icons.check_circle_rounded, AppTheme.okColor, text);
  }

  String _diffText(SyncDiff diff, String prefix) {
    if (diff.isEmpty) {
      return '$prefix (内容无变化)';
    }
    return '$prefix：${diff.summary}';
  }

  String _targetHint() {
    final String base = SyncConfig.normalizeBaseUrl(_url.text);
    if (base.isEmpty) {
      return '填写服务器地址后显示完整路径。';
    }
    final String folder = SyncConfig.normalizeFolder(_folder.text);
    return '将写入：$base$folder/config.json';
  }

  /// 地址是不是明文 http。
  ///
  /// 认证走的是 Basic (账号密码只做 base64)，明文下同一网络里的人能直接读走；
  /// 地址栏没写协议时按 https 处理，所以只有显式写了 `http://` 才会亮这条警告。
  bool _isCleartext() =>
      Uri.tryParse(SyncConfig.normalizeBaseUrl(_url.text))?.scheme
          .toLowerCase() ==
      'http';

  Widget _cleartextWarning() {
    return Padding(
      key: const ValueKey<String>('sync-cleartext-warning'),
      padding: const EdgeInsets.only(left: 76),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.lock_open_rounded, size: 15, color: AppTheme.accent),
          const SizedBox(width: 9),
          const Expanded(
            child: Text(
              '这是 http 明文连接：账号与应用密码经网络时不加密，'
              '同一网络里的人能读走。能开 https 就把地址改成 https://。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: AppTheme.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _apply(AppState state) async {
    await state.sync.saveEndpoint(
      baseUrl: _url.text,
      username: _user.text,
      password: _password.text,
      folder: _folder.text,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _url.text = state.sync.config.baseUrl;
      _folder.text = state.sync.config.folder;
      _probe = null;
    });
  }

  void _setEnabled(AppState state, bool value) {
    unawaited(state.sync.setEnabled(value));
    setState(() => _probe = null);
  }

  void _setCategory(AppState state, SyncCategory category, bool value) {
    unawaited(state.sync.setCategory(category, value));
  }

  Future<void> _syncNow(AppState state) async {
    setState(() => _probe = null);
    await state.sync.syncNow();
  }

  Future<void> _test(AppState state) async {
    setState(() {
      _testing = true;
      _probe = null;
    });
    final SyncProbeResult result = await state.sync.testConnection(
      baseUrl: _url.text,
      username: _user.text,
      password: _password.text,
      folder: _folder.text,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _testing = false;
      _probe = result;
    });
  }

  Future<void> _trustCertificate(AppState state, String sha256) async {
    await state.sync.trustCertificate(sha256);
    if (!mounted) {
      return;
    }
    await _test(state);
  }
}

class _StatusLine {
  const _StatusLine(this.icon, this.color, this.text);

  final IconData icon;
  final Color color;
  final String text;
}
