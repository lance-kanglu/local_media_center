import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/dav_xml.dart';
import '../../services/sync_engine.dart';
import '../../state/app_scope.dart';
import '../../state/sync_controller.dart';
import '../../theme/app_theme.dart';

/// 同步状态行与版本列表共用的时间格式，按本地时区显示到分钟。
String formatSyncTime(DateTime time) {
  final DateTime local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// 云端历史版本对话框：按时间倒序列出，可以恢复到某一版。
///
/// 恢复不做「只在本机生效」—— 下一次同步会被合并回去，用户只会觉得坏了。所以
/// 确认框里明写「所有已同步的设备都会变成这一版」。
Future<void> showSyncHistoryDialog(BuildContext context) {
  final SyncController sync = AppScope.of(context).sync;
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => _SyncHistoryDialog(sync: sync),
  );
}

class _SyncHistoryDialog extends StatefulWidget {
  const _SyncHistoryDialog({required this.sync});

  final SyncController sync;

  @override
  State<_SyncHistoryDialog> createState() => _SyncHistoryDialogState();
}

class _SyncHistoryDialogState extends State<_SyncHistoryDialog> {
  List<DavEntry>? _versions;
  String? _error;
  bool _loading = true;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<DavEntry> versions = await widget.sync.listVersions();
      if (!mounted) {
        return;
      }
      setState(() {
        _versions = versions;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = describeSyncError(error, baseUrl: widget.sync.config.baseUrl);
        _loading = false;
      });
    }
  }

  Future<void> _restore(DavEntry entry) async {
    setState(() {
      _restoring = true;
      _error = null;
    });
    try {
      final SyncRestorePreview preview = await widget.sync.prepareRestore(
        entry,
      );
      if (!mounted) {
        return;
      }
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('恢复到这个版本？', style: TextStyle(fontSize: 17)),
          content: Text(
            '将新增 ${preview.diff.added} 项，删除 ${preview.diff.removed} 项，'
            '修改 ${preview.diff.changed} 项。\n\n'
            '恢复会作为一个新版本上传，所有已同步的设备都会变成这一版。',
            style: const TextStyle(fontSize: 13, height: 1.7),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true) {
        return;
      }
      await widget.sync.restore(preview);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(
        () => _error = describeSyncError(
          error,
          baseUrl: widget.sync.config.baseUrl,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _restoring = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('历史版本', style: TextStyle(fontSize: 17)),
      content: SizedBox(width: 520, height: 380, child: _content()),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Widget _content() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final String? error = _error;
    final List<DavEntry>? versions = _versions;
    if (versions == null) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            error ?? '读不出历史版本',
            style: const TextStyle(fontSize: 13, height: 1.6),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          TextButton(onPressed: _load, child: const Text('重试')),
        ],
      );
    }
    if (versions.isEmpty) {
      return const Center(
        child: Text(
          '云端还没有历史版本。\n每次上传都会留下一个版本，最多保留 64 个。',
          style: TextStyle(
            fontSize: 13,
            height: 1.8,
            color: AppTheme.textSecondary,
          ),
          textAlign: TextAlign.center,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (error != null) ...<Widget>[
          Text(
            error,
            style: const TextStyle(fontSize: 13, color: AppTheme.accent),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: ListView.separated(
            itemCount: versions.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (BuildContext context, int index) {
              return _row(versions[index]);
            },
          ),
        ),
      ],
    );
  }

  Widget _row(DavEntry entry) {
    final _VersionStamp stamp = _VersionStamp.parse(entry.name);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  stamp.time == null ? entry.name : formatSyncTime(stamp.time!),
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  _subtitle(entry, stamp),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _restoring ? null : () => _restore(entry),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
  }

  String _subtitle(DavEntry entry, _VersionStamp stamp) {
    final List<String> parts = <String>[
      if (entry.contentLength != null) _size(entry.contentLength!),
      if (stamp.device.isNotEmpty) '设备 ${stamp.device}',
      if (stamp.revision != null) '第 ${stamp.revision} 版',
    ];
    return parts.isEmpty ? entry.name : parts.join(' · ');
  }

  String _size(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// 从 `20261103T040506Z-000001-dev001.json` 里拆出时间、版本号与设备 id。
class _VersionStamp {
  const _VersionStamp({this.time, this.revision, this.device = ''});

  final DateTime? time;
  final int? revision;
  final String device;

  static _VersionStamp parse(String name) {
    final String base = name.endsWith('.json')
        ? name.substring(0, name.length - 5)
        : name;
    final List<String> parts = base.split('-');
    if (parts.length < 3) {
      return _VersionStamp(time: null);
    }
    return _VersionStamp(
      time: _parseStamp(parts.first),
      revision: int.tryParse(parts[1]),
      device: parts.sublist(2).join('-'),
    );
  }

  /// `yyyyMMddTHHmmssZ`，全部按 UTC 解析，显示时再转本地。
  static DateTime? _parseStamp(String value) {
    if (value.length != 16 || value[8] != 'T' || value[15] != 'Z') {
      return null;
    }
    final int? year = int.tryParse(value.substring(0, 4));
    final int? month = int.tryParse(value.substring(4, 6));
    final int? day = int.tryParse(value.substring(6, 8));
    final int? hour = int.tryParse(value.substring(9, 11));
    final int? minute = int.tryParse(value.substring(11, 13));
    final int? second = int.tryParse(value.substring(13, 15));
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    return DateTime.utc(year, month, day, hour, minute, second);
  }
}
