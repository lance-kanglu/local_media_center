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

    // 路径只从 AppPaths 派生：换了数据目录，日志跟着走。
    expect(
      AppLog.resolveDirectory().path,
      '${directory.path}${Platform.pathSeparator}logs',
    );
    expect(
      AppLog.resolveFile().path,
      endsWith('${Platform.pathSeparator}logs${Platform.pathSeparator}app.log'),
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
    // 几 KB 的正文没必要刷到测试控制台上。
    final DebugPrintCallback original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = original);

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

  test('超过 256 KB 滚一份 app.1.log，只留这一份历史', () {
    final DebugPrintCallback original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = original);

    AppLog.log('最早的一条');
    // 每条约 4 KB：70 条足以越过 256 KB 的上限。
    for (int i = 0; i < 70; i++) {
      AppLog.log('y' * 4000);
    }

    final File rolled = AppLog.resolveRolledFile();
    expect(rolled.existsSync(), isTrue, reason: '越过上限要滚一份');
    expect(rolled.readAsStringSync(), contains('最早的一条'));
    expect(
      AppLog.resolveFile().lengthSync(),
      lessThan(AppLog.maxFileBytes),
      reason: '滚动之后新的 app.log 从这次写入重新开始',
    );
    // 只留一份历史：目录里除了 app.log 与 app.1.log 不该再有 app.2.log。
    final Set<String> names = AppLog.resolveDirectory()
        .listSync()
        .map(
          (FileSystemEntity entity) =>
              entity.path.split(Platform.pathSeparator).last,
        )
        .toSet();
    expect(names, <String>{AppLog.fileName, AppLog.rolledFileName});
  });

  test('写盘失败不抛，同一个错误只报一次', () {
    // logs 本该是目录，这里占成一个文件，createSync 必然失败。
    File('${directory.path}${Platform.pathSeparator}logs')
        .writeAsStringSync('占位');
    final List<String> printed = <String>[];
    final DebugPrintCallback original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) {
        printed.add(message);
      }
    };
    addTearDown(() => debugPrint = original);

    expect(() => AppLog.log('第一次'), returnsNormally);
    expect(() => AppLog.log('第二次'), returnsNormally);
    expect(
      printed.where((String line) => line.contains('写日志失败')).length,
      1,
      reason: '日志坏了不该每次调用都刷屏',
    );
  });
}
