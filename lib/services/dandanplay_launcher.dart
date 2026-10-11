import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/detached_process.dart';
import 'play_result.dart';
import 'shell_open.dart';

/// 弹弹play 的探测结果。
@immutable
class DandanplayProbe {
  const DandanplayProbe({this.executable, this.protocolCommand});

  /// 用户指定且确实存在的 dandanplay.exe；没指定、或指定的路径不存在时为 null。
  final String? executable;

  /// `ddplay:` 专用链在注册表里关联到的命令；系统里没注册时为 null。
  final String? protocolCommand;

  /// 至少有一条路能拉起弹弹play。
  bool get ready => executable != null || protocolCommand != null;
}

/// 探测弹弹play 的函数签名，便于测试注入替身 (真实实现会跑 reg.exe)。
typedef DandanplayProbeHandler = Future<DandanplayProbe> Function(
  String preferredPath,
);

/// 弹弹play 的定位与调起。
///
/// 两条路，见 https://doc.dandanplay.com/open/client-protocol.html ：
///
/// - **命令行** ([executable] 非空)：文档里「如果是本机 app，建议通过命令行而不是
///   专用链的方式进行调用」。命令行方式一次可以把整批集数交给它，连播不断档；
/// - **专用链** ([executable] 为空)：`ddplay:` 前缀 + URI 编码后的文件路径，交给
///   系统按注册好的协议拉起弹弹play。专用链一次只带得动一个文件，所以这条路上
///   「播放全部」只会打开起播的那一集。
class DandanplayLauncher {
  const DandanplayLauncher._();

  /// 专用链前缀。注意后面**没有** `//`，文档里特意强调过。
  static const String schemePrefix = 'ddplay:';

  /// 组装专用链：`ddplay:` + 整条路径的 URI 编码。
  ///
  /// 文档说路径里可能带各种特殊字符，推荐整体编码后再拼 —— 弹弹play 两种都认，
  /// 编码后不必再操心空格、`|`、`#`、`%` 这些字符。
  @visibleForTesting
  static String buildUri(String mediaPath) =>
      '$schemePrefix${Uri.encodeComponent(mediaPath)}';

  /// 组装命令行参数：整批文件按顺序作为位置参数。
  @visibleForTesting
  static List<String> buildArguments(List<String> mediaPaths) =>
      List<String>.of(mediaPaths);

  /// 拉起弹弹play 播放 [mediaPaths]。
  ///
  /// [executable] 留空时走专用链，这时只会带 [mediaPaths] 的第一个文件。
  static Future<PlayResult> launch(
    String executable,
    List<String> mediaPaths, {
    ShellOpenHandler? open,
  }) async {
    if (mediaPaths.isEmpty) {
      return const PlayResult.failure('没有可播放的视频文件');
    }

    final String target = executable.trim();
    if (target.isEmpty) {
      final String? error = await (open ?? ShellOpen.open)(
        buildUri(mediaPaths.first),
      );
      if (error != null) {
        return PlayResult.failure('拉起弹弹play 失败：$error');
      }
      return const PlayResult.success(null, 1);
    }

    if (!await File(target).exists()) {
      return PlayResult.failure('找不到弹弹play：$target');
    }
    final String? error = await startDetached(
      target,
      buildArguments(mediaPaths),
      workingDirectory: File(mediaPaths.first).parent.path,
    );
    if (error != null) {
      return PlayResult.failure('启动弹弹play 失败：$error');
    }
    return PlayResult.success(target, mediaPaths.length);
  }

  /// 探测弹弹play：用户指定的可执行文件是不是真的在，以及专用链有没有注册。
  ///
  /// 两条都查是为了让设置页的「验证」能把现状一次说清；真正播放时优先命令行
  /// (它能带整批集数)。
  static Future<DandanplayProbe> probe(String preferredPath) async {
    final String path = preferredPath.trim();
    return DandanplayProbe(
      executable: path.isEmpty
          ? null
          : (await File(path).exists() ? path : null),
      protocolCommand: await protocolCommand(),
    );
  }

  /// 查 `ddplay:` 专用链在系统里注册到了哪个程序
  /// (`HKEY_CLASSES_ROOT\ddplay\shell\open\command` 的默认值)。
  ///
  /// 没注册时返回 null —— 这时点播放不会有任何反应，所以设置页要把这件事说出来。
  /// 输出按系统 ANSI 解码：`reg.exe` 与控制台程序一样按控制台代码页写管道，
  /// 与 `where.exe` 同一条路 (见 `MpvLauncher._where`)，与 mpv 的 UTF-8 输出相反。
  static Future<String?> protocolCommand() async {
    if (!Platform.isWindows) {
      return null;
    }
    try {
      final ProcessResult result = await Process.run(
        'reg.exe',
        <String>['query', r'HKCR\ddplay\shell\open\command', '/ve'],
        runInShell: false,
        stdoutEncoding: const SystemEncoding(),
        stderrEncoding: const SystemEncoding(),
      );
      if (result.exitCode != 0) {
        return null;
      }
      return parseRegCommand((result.stdout as String?) ?? '');
    } on Object {
      return null;
    }
  }

  /// 从 `reg query ... /ve` 的输出里取出默认值。
  ///
  /// 输出形如 `    (默认)    REG_SZ    "C:\dandanplay-x64\dandanplay.exe" "%1"`；
  /// 值本身可能含空格与引号，所以取 `REG_SZ` 之后的整段，不做分词。
  @visibleForTesting
  static String? parseRegCommand(String output) {
    for (final String line in output.split(RegExp(r'\r?\n'))) {
      final int index = line.indexOf('REG_SZ');
      if (index < 0) {
        continue;
      }
      final String value = line.substring(index + 'REG_SZ'.length).trim();
      if (value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }
}
