import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/app_log.dart';
import 'package:local_media_center/utils/app_paths.dart';

/// 落盘日志：路径只走 `AppPaths`，测试把数据目录指到临时目录，不碰真实的
/// `%APPDATA%`。
void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('lmc_app_log_');
    AppPaths.debugSetDataDirectory(directory);
    AppLog.debugSetEnabled(true);
  });

  tearDown(() {
    AppLog.debugSetEnabled(false);
    AppPaths.debugSetDataDirectory(null);
    directory.deleteSync(recursive: true);
  });

  test('写进 <数据目录>/logs/app.log，一行一条', () {
    AppLog.log('扫描失败：权限不足');

    expect(
      AppLog.resolveDirectory().path,
      endsWith('${Platform.pathSeparator}logs'),
    );
    final List<String> written = AppLog.resolveFile().readAsLinesSync();
    expect(written, hasLength(1));
    expect(written.single, contains('扫描失败：权限不足'));
    expect(
      written.single,
      matches(RegExp(r'^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}\] ')),
    );
  });

  test('消息里的换行压成一行，日志的「行」仍然等于「条」', () {
    AppLog.log('第一行\n第二行\r\n第三行');

    final List<String> written = AppLog.resolveFile().readAsLinesSync();
    expect(written, hasLength(1));
    expect(written.single, contains('第一行 ⏎ 第二行 ⏎ 第三行'));
  });

  test('单条超过 4 KB 时按 UTF-8 字节截断', () {
    AppLog.log('x' * 5000);

    final String written = AppLog.resolveFile().readAsLinesSync().single;
    expect(written, contains('已截断'));
    // 行首是 27 字节的时间戳前缀，其余是截断后的正文。
    expect(
      utf8.encode(written).length,
      lessThanOrEqualTo(AppLog.maxEntryBytes + 32),
    );
  });

  test('关闭落盘时仍然转发 debugPrint，且不建文件', () {
    AppLog.debugSetEnabled(false);
    final List<String> printed = <String>[];
    final DebugPrintCallback original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) {
        printed.add(message);
      }
    };
    addTearDown(() => debugPrint = original);

    AppLog.log('只给控制台');

    expect(printed.single, contains('只给控制台'));
    expect(AppLog.resolveFile().existsSync(), isFalse);
  });
}
