import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_paths.dart';

/// 落盘的应用日志。
///
/// release 版是 GUI 子系统、没有控制台，`debugPrint` 打在虚空里 —— 扫描不到、
/// 同步不上时作者拿不到任何现场。这里把行日志写进
/// `AppPaths.dataDirectory/logs/app.log`：UTF-8、一行一条，单条最多 4 KB，
/// 整份超过 256 KB 时滚成一份 `app.1.log` (只留这一份历史)。
///
/// **默认不落盘**：`main` 启动时打开；测试不打开就只转发 [debugPrint] ——
/// 否则每个走到异常分支的用例都会往用户真实的 `%APPDATA%` 里写文件。
class AppLog {
  const AppLog._();

  static const String fileName = 'app.log';
  static const String rolledFileName = 'app.1.log';

  /// 单条日志的上限 (字节，含截断标记)。
  static const int maxEntryBytes = 4 * 1024;

  /// app.log 的上限 (字节)，超过就滚一份。
  static const int maxFileBytes = 256 * 1024;

  static bool _enabled = false;

  /// 上一次写盘失败的原因：同一个错误只报一次，免得日志坏了以后每次调用都刷屏。
  static String? _lastWriteError;

  /// 打开落盘。只由 `main` 在启动时调用一次。
  static void enable() {
    _enabled = true;
  }

  @visibleForTesting
  static void debugSetEnabled(bool value) {
    _enabled = value;
    _lastWriteError = null;
  }

  /// 日志目录：`<数据目录>/logs`。
  static Directory resolveDirectory() =>
      Directory('${AppPaths.dataDirectory.path}${Platform.pathSeparator}logs');

  static File resolveFile() =>
      File('${resolveDirectory().path}${Platform.pathSeparator}$fileName');

  static File resolveRolledFile() => File(
    '${resolveDirectory().path}${Platform.pathSeparator}$rolledFileName',
  );

  /// 记一条。写盘失败只吞掉并报一次 —— 日志坏了不该让调用点跟着崩。
  static void log(String message) {
    final String line =
        '[${_stamp(DateTime.now())}] ${_oneLine(_truncate(message))}';
    // 转发给 debugPrint：控制台 (开发机) 与测试的捕获都还能看到同一份内容。
    debugPrint(line);
    if (!_enabled) {
      return;
    }
    try {
      _append(line);
    } on Object catch (error) {
      _reportWriteError(error);
    }
  }

  static void _append(String line) {
    final Directory directory = resolveDirectory();
    directory.createSync(recursive: true);
    final File file = resolveFile();
    final List<int> bytes = utf8.encode('$line\n');
    if (file.existsSync() && file.lengthSync() + bytes.length > maxFileBytes) {
      _roll();
    }
    file.writeAsBytesSync(bytes, mode: FileMode.append, flush: true);
  }

  /// 把当前 app.log 挪成 app.1.log (旧的那份直接删掉，只留一份历史)。
  static void _roll() {
    final File rolled = resolveRolledFile();
    if (rolled.existsSync()) {
      rolled.deleteSync();
    }
    final File file = resolveFile();
    if (file.existsSync()) {
      file.renameSync(rolled.path);
    }
  }

  static void _reportWriteError(Object error) {
    final String text = '$error';
    if (_lastWriteError == text) {
      return;
    }
    _lastWriteError = text;
    // 不能再回到 log()：写盘已经失败，免得无限递归。
    debugPrint('写日志失败：$text');
  }

  static String _stamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.'
        '${time.millisecond.toString().padLeft(3, '0')}';
  }

  /// 一行一条：异常里带换行时压成 ` ⏎ `，否则日志的「行」不再是「条」。
  static String _oneLine(String message) =>
      message.replaceAll(RegExp(r'\r\n|\r|\n'), ' ⏎ ');

  /// 单条截断到 [maxEntryBytes] 字节 (按 UTF-8 计，不是 UTF-16 码元) ——
  /// 一个超长的异常信息不该把整份日志挤爆。
  static String _truncate(String message) {
    if (utf8.encode(message).length <= maxEntryBytes) {
      return message;
    }
    const String marker = '…(已截断)';
    final int budget = maxEntryBytes - utf8.encode(marker).length;
    int used = 0;
    final StringBuffer buffer = StringBuffer();
    for (final int rune in message.runes) {
      final int size = _utf8Length(rune);
      if (used + size > budget) {
        break;
      }
      buffer.writeCharCode(rune);
      used += size;
    }
    return '$buffer$marker';
  }

  static int _utf8Length(int rune) {
    if (rune <= 0x7F) {
      return 1;
    }
    if (rune <= 0x7FF) {
      return 2;
    }
    if (rune <= 0xFFFF) {
      return 3;
    }
    return 4;
  }
}
