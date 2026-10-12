import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/detached_process.dart';

/// 拉起播放器的那一步：detached 优先，环境不支持时怎么退。
///
/// 退回去的那一档最要紧的是**别用 normal 模式** —— 它把子进程的 stdout / stderr
/// 接成管道，这里没人读，管道一满播放器就卡死。替身只记下传进来的启动模式，
/// 不真拉起任何外部程序。
void main() {
  late ProcessStarter realStarter;
  late List<ProcessStartMode> modes;

  setUp(() {
    realStarter = debugProcessStarter;
    modes = <ProcessStartMode>[];
  });

  tearDown(() {
    debugProcessStarter = realStarter;
  });

  void stub({required bool detachedSupported}) {
    debugProcessStarter =
        (
          String executable,
          List<String> arguments, {
          String? workingDirectory,
          required ProcessStartMode mode,
        }) async {
          modes.add(mode);
          if (mode == ProcessStartMode.detached && !detachedSupported) {
            throw const ProcessException('mpv', <String>[], '不支持 detached');
          }
        };
  }

  test('detached 可用时就用它，不再试第二种模式', () async {
    stub(detachedSupported: true);
    final String? error = await startDetached('mpv', const <String>[
      '--fs',
    ], workingDirectory: r'D:\动画');

    expect(error, isNull);
    expect(modes, <ProcessStartMode>[ProcessStartMode.detached]);
  });

  test('detached 不被支持时退回启动，但 stdio 要继承而不是管道', () async {
    stub(detachedSupported: false);
    final String? error = await startDetached('mpv', const <String>[
      '--fs',
    ], workingDirectory: r'D:\动画');

    expect(error, isNull);
    expect(modes, <ProcessStartMode>[
      ProcessStartMode.detached,
      ProcessStartMode.inheritStdio,
    ]);
    expect(
      modes,
      isNot(contains(ProcessStartMode.normal)),
      reason: 'normal 会把 stdio 接成没人读的管道，子进程会被堵死',
    );
  });

  test('两种模式都起不来时把原因带回去', () async {
    debugProcessStarter =
        (
          String executable,
          List<String> arguments, {
          String? workingDirectory,
          required ProcessStartMode mode,
        }) async {
          throw const ProcessException('mpv', <String>[], '找不到文件');
        };

    final String? error = await startDetached(
      'mpv',
      const <String>[],
      workingDirectory: r'D:\动画',
    );

    expect(error, contains('找不到文件'));
  });
}
