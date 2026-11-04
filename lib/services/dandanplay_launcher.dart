import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/app_platform.dart';
import '../utils/detached_process.dart';
import 'play_result.dart';
import 'shell_open.dart';

/// 弹弹 play 的探测结果。
@immutable
class DandanplayProbe {
  const DandanplayProbe({
    this.executable,
    this.protocolCommand,
    this.preferredPath = '',
  });

  /// 用户在设置页手动指定的路径 (可能不存在)；空串表示按注册项自动识别。
  final String preferredPath;

  /// 实际会用到的 dandanplay.exe：手动指定的优先，没指定时是从专用链注册命令里解析
  /// 出来、且确实存在的那个 (见 [DandanplayLauncher.parseExecutable])。
  final String? executable;

  /// `ddplay:` 专用链在注册表里关联到的命令；系统里没注册时为 null。
  final String? protocolCommand;

  /// 手动指定的路径不存在 —— 要报出来，而不是悄悄换回注册项里那个。
  bool get preferredMissing => preferredPath.isNotEmpty && executable == null;

  /// 能不能播。手动指定错了就先不给播 (点「自动」即可回到注册项里的程序)；没手动
  /// 指定时，解析不出程序也还能走专用链本身。
  bool get ready {
    if (preferredPath.isNotEmpty) {
      return executable != null;
    }
    return protocolCommand != null;
  }
}

/// 探测弹弹 play 的函数签名，便于测试注入替身 (真实实现会跑 reg.exe)。
typedef DandanplayProbeHandler = Future<DandanplayProbe> Function(
  String preferredPath,
);

/// 弹弹 play 的定位与调起。
///
/// 见 https://doc.dandanplay.com/open/client-protocol.html ：注册表里的 `ddplay:`
/// 专用链既告诉我们「装没装」，也告诉我们它装在哪 —— 所以正常路径是**命令行**
/// (文档里「如果是本机 app，建议通过命令行而不是专用链的方式进行调用」)，命令行
/// 一次能把整批集数交给它，连播不断档；注册命令解析不出可执行文件时 (格式变了、
/// 程序挪了地方) 退回**专用链**：`ddplay:` 前缀 + URI 编码后的文件路径，交给系统
/// 按注册好的协议拉起。专用链一次只带得动一个文件，所以这条路上「播放全部」只会
/// 打开起播的那一集。
class DandanplayLauncher {
  const DandanplayLauncher._();

  /// 专用链前缀。注意后面**没有** `//`，文档里特意强调过。
  static const String schemePrefix = 'ddplay:';

  /// 组装专用链：`ddplay:` + 整条路径的 URI 编码。
  ///
  /// 文档说路径里可能带各种特殊字符，推荐整体编码后再拼 —— 弹弹 play 两种都认，
  /// 编码后不必再操心空格、`|`、`#`、`%` 这些字符。
  @visibleForTesting
  static String buildUri(String mediaPath) =>
      '$schemePrefix${Uri.encodeComponent(mediaPath)}';

  /// 组装命令行参数：整批文件按顺序作为位置参数。
  @visibleForTesting
  static List<String> buildArguments(List<String> mediaPaths) =>
      List<String>.of(mediaPaths);

  /// 拉起弹弹 play 播放 [mediaPaths]。
  ///
  /// [executable] 是 [DandanplayProbe.executable]；留空时走专用链，这时只会带
  /// [mediaPaths] 的第一个文件。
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
        return PlayResult.failure('拉起弹弹 play 失败：$error');
      }
      return PlayResult.success(null, 1, firstPlayedPath: mediaPaths.first);
    }

    if (!await File(target).exists()) {
      return PlayResult.failure('找不到弹弹 play：$target');
    }
    final String? error = await startDetached(
      target,
      buildArguments(mediaPaths),
      workingDirectory: File(mediaPaths.first).parent.path,
    );
    if (error != null) {
      return PlayResult.failure('启动弹弹 play 失败：$error');
    }
    return PlayResult.success(
      target,
      mediaPaths.length,
      firstPlayedPath: mediaPaths.first,
    );
  }

  /// 探测弹弹 play：专用链有没有注册，以及最终用哪个可执行文件。
  ///
  /// [preferredPath] 是用户在设置页手动指定的路径 (留空表示自动识别)：填了就用它，
  /// 用来指定**另一个**版本的弹弹 play；留空时才退回注册项里解析出来的那个。
  /// 两件事都查，是为了让设置页的「验证」能把现状一次说清。
  static Future<DandanplayProbe> probe([String preferredPath = '']) async {
    final String preferred = preferredPath.trim();
    final String? command = await protocolCommand();
    final String? fromRegistry = command == null
        ? null
        : parseExecutable(command);
    final String? resolved = resolveExecutable(
      preferredPath: preferred,
      preferredExists: preferred.isNotEmpty && await File(preferred).exists(),
      fromRegistry: fromRegistry != null && await File(fromRegistry).exists()
          ? fromRegistry
          : null,
    );
    return DandanplayProbe(
      preferredPath: preferred,
      executable: resolved,
      protocolCommand: command,
    );
  }

  /// 手动指定优先、且必须真的存在；没指定时才用注册项里解析出来的那个。
  ///
  /// 指定的路径不存在时返回 null (而不是悄悄换回注册项里的程序)：用户是想换一个
  /// 版本，静默换回去会让他以为在用自己指定的那个。
  @visibleForTesting
  static String? resolveExecutable({
    required String preferredPath,
    required bool preferredExists,
    required String? fromRegistry,
  }) {
    if (preferredPath.isNotEmpty) {
      return preferredExists ? preferredPath : null;
    }
    return fromRegistry;
  }

  /// 从专用链的注册命令里取出可执行文件路径。
  ///
  /// 实测本机注册值是 `"C:\Users\...\Programs\弹弹play\dandanplay.exe" "%1"`：
  /// 第一段带引号的程序路径，后面跟参数。
  ///
  /// 没加引号时取**第一个「后面紧跟分隔」的 `.exe`**，而不是第一个 `.exe` 就截：
  /// 目录名本身可能带 `.exe` (如 `C:\dir.exe\Programs\dandanplay.exe`)，直接按第一个
  /// 截会把路径截到目录名上 —— 解析结果过不了 `exists`，于是静默退回专用链，用户
  /// 看到的又是「播放全部只播一集」。程序路径总在参数之前，所以从左往右找第一个
  /// 真正的结尾即可 (参数里恰好出现 `.exe` 也不会被当成程序)。
  @visibleForTesting
  static String? parseExecutable(String command) {
    final String trimmed = command.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (trimmed.startsWith('"')) {
      final int end = trimmed.indexOf('"', 1);
      return end <= 1 ? null : trimmed.substring(1, end);
    }
    final String lower = trimmed.toLowerCase();
    int index = lower.indexOf('.exe');
    while (index >= 0) {
      final int after = index + 4;
      // `.exe` 后面是行尾、空白或参数引号：这才是可执行文件的结尾。
      final bool boundary =
          after >= lower.length ||
          lower[after] == ' ' ||
          lower[after] == '\t' ||
          lower[after] == '"';
      if (boundary) {
        return trimmed.substring(0, after);
      }
      index = lower.indexOf('.exe', after);
    }
    return null;
  }

  /// 查 `ddplay:` 专用链在系统里注册到了哪个程序
  /// (`HKEY_CLASSES_ROOT\ddplay\shell\open\command` 的默认值)。
  ///
  /// 没注册时返回 null —— 这时点播放不会有任何反应，所以设置页要把这件事说出来。
  /// 输出按系统 ANSI 解码：`reg.exe` 与控制台程序一样按控制台代码页写管道，
  /// 与 `where.exe` 同一条路 (见 `MpvLauncher._where`)，与 mpv 的 UTF-8 输出相反。
  static Future<String?> protocolCommand() async {
    if (!AppPlatform.isWindows) {
      return null;
    }
    try {
      final String? output = await debugRegQuery(<String>[
        'query',
        r'HKCR\ddplay\shell\open\command',
        '/ve',
      ]);
      return output == null ? null : parseRegCommand(output);
    } on Object {
      return null;
    }
  }

  /// 跑一次 `reg.exe query <arguments>` 并取回 stdout；非零退出与异常都算 null。
  ///
  /// **只给测试注入替身用** —— 真跑会启动 `reg.exe`。与 `detail_hero.dart` 的
  /// `debugExplorerRunner` 同一个口径：平台分支 (`AppPlatform.isWindows`) 因此
  /// 也能在测试里覆盖，断言「Android 上不碰 reg.exe」。
  @visibleForTesting
  static Future<String?> Function(List<String> arguments) debugRegQuery =
      _regQuery;

  /// 真跑注册表查询。输出按系统 ANSI 解码 (与 [protocolCommand] 上面那条注释
  /// 同一件事)：`reg.exe` 与控制台程序一样按控制台代码页写管道，与 `where.exe`
  /// 同一条路 (见 `MpvLauncher._where`)，与 mpv 的 UTF-8 输出相反。
  static Future<String?> _regQuery(List<String> arguments) async {
    final ProcessResult result = await Process.run(
      'reg.exe',
      arguments,
      runInShell: false,
      stdoutEncoding: const SystemEncoding(),
      stderrEncoding: const SystemEncoding(),
    );
    if (result.exitCode != 0) {
      return null;
    }
    return (result.stdout as String?) ?? '';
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
