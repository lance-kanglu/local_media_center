import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models/media_library.dart';
import '../utils/app_platform.dart';
import '../utils/detached_process.dart';
import 'play_result.dart';

/// 交给 mpv 的一次调用：可执行文件 + 那几个只属于 mpv 的旋钮。
///
/// 要播放哪些文件由调用方 ([MpvLauncher.launch] 的第二个参数) 给出 —— 那些文件是
/// 不是还在，也在更外面一层 ([PlayerLauncher.play]) 确认过了。
@immutable
class MpvPlayRequest {
  const MpvPlayRequest({
    required this.executable,
    this.title,
    this.episodeTitle,
    this.subtitleDirs = const <String>[],
    this.fullscreen = false,
    this.watchLaterDir,
  });

  /// mpv 可执行文件的绝对路径。
  final String executable;

  /// 写进 mpv 窗口标题与 OSD 的作品名。
  final String? title;

  /// 单集播放时附加到标题后面的集数名。
  final String? episodeTitle;

  /// 相对视频目录的字幕子目录名，会作为 `--sub-file-paths` 传给 mpv。
  final List<String> subtitleDirs;

  /// 让 mpv 全屏播放 (`--fullscreen=yes`)。
  final bool fullscreen;

  /// 交给 mpv 的续播记录目录 (`--watch-later-directory`)。
  ///
  /// 指到应用自己的数据目录里，并让 mpv 把文件名写进条目 (`--write-filename-in-
  /// watch-later-config=yes`)：这样「上次看到第几集」应用自己也读得到，见
  /// `WatchLaterStore`。为空时不传这两个参数，mpv 用自己的默认位置。
  final String? watchLaterDir;
}

/// 探测 mpv 路径的函数签名，便于测试注入替身。
typedef MpvDetectHandler = Future<String?> Function(String preferredPath);

/// 控制台子系统检查的函数签名。真实实现读 PE 头且运行在 isolate 里，
/// widget 测试必须注入同步替身——FakeAsync 区里 isolate 的回复永远不会
/// 到达，await 它会让测试无限等待 (见 test/test_helpers.dart 顶部说明)。
typedef MpvConsoleCheckHandler = Future<bool> Function(String executablePath);

/// 「验证」时跑 `mpv --version` 取版本行的函数签名。
///
/// 真实现要起一个进程；widget 测试必须注入替身，否则测试里会真的拉起 mpv
/// (FakeAsync 里那条 Future 也等不到)。设置页的「验证」经控制器走这个通道，
/// 与弹弹 play 的「验证」对称。
typedef MpvVersionHandler = Future<String?> Function(String executablePath);

/// mpv 的定位与调起。本应用自身不具备任何播放能力，所有播放都交给外部播放器。
class MpvLauncher {
  const MpvLauncher._();

  /// 自动探测 mpv 可执行文件，返回绝对路径；找不到时返回 null。
  ///
  /// 顺序：用户指定 → `where mpv.exe` → `where mpv` (若是 `.com` 则换成同目录的 `.exe`)
  /// → 常见安装位置。优先返回 `mpv.exe`，它是 GUI 子系统程序，启动时不会闪出控制台窗口。
  static Future<String?> detect({String preferred = ''}) async {
    final String trimmed = preferred.trim();
    if (trimmed.isNotEmpty) {
      final String? resolved = await _resolveCandidate(trimmed);
      if (resolved != null) {
        return resolved;
      }
    }

    for (final String name in <String>['mpv.exe', 'mpv']) {
      final String? fromPath = await debugWhere(name);
      if (fromPath == null) {
        continue;
      }
      final String? resolved = await _resolveCandidate(fromPath);
      if (resolved != null) {
        return resolved;
      }
    }

    for (final String candidate in debugCandidatePaths()) {
      final String? resolved = await _resolveCandidate(candidate);
      if (resolved != null) {
        return resolved;
      }
    }
    return null;
  }

  /// 「这个路径上有没有可执行文件」的判定。**只给测试注入替身用** ——
  /// [detect] 的每条分支 (指定路径优先 / where / `.com` 换 `.exe` / 常见位置)
  /// 都要靠它确定性成立，不然测试得往真实磁盘上摆文件。
  @visibleForTesting
  static Future<bool> Function(String path) debugFileExists = _fileExists;

  static Future<bool> _fileExists(String path) => File(path).exists();

  /// `where.exe` 的查找入口。**只给测试注入替身用** —— 真跑会启动进程。
  @visibleForTesting
  static Future<String?> Function(String name) debugWhere = whereExecutable;

  /// 常见安装位置 (读 `%ProgramData%` 等环境变量)。**只给测试注入替身用** ——
  /// 换掉它才能验「where 都没命中时按常见位置找」这条分支。
  @visibleForTesting
  static List<String> Function() debugCandidatePaths = _candidatePaths;

  /// 该可执行文件是否为控制台子系统程序。
  ///
  /// 控制台版 (`mpv.com` 或控制台构建的 `mpv.exe`) 从图形界面启动时会弹出黑窗口，
  /// 所以设置页要给出提示。PE 头的读取放在 isolate 里，不占用 UI 线程。
  static Future<bool> isConsoleSubsystem(String path) async {
    if (!AppPlatform.isWindows) {
      return false;
    }
    return Isolate.run(() => _readSubsystem(path));
  }

  /// 读 PE 头的 Subsystem 字段，只能是同步实现，调用方负责隔离。
  static bool _readSubsystem(String path) {
    try {
      final RandomAccessFile file = File(path).openSync();
      try {
        final Uint8List header = file.readSync(0x40);
        if (header.length < 0x40 || header[0] != 0x4D || header[1] != 0x5A) {
          return false;
        }
        final ByteData data = ByteData.sublistView(header);
        final int peOffset = data.getUint32(0x3C, Endian.little);
        file.setPositionSync(peOffset);
        final Uint8List pe = file.readSync(0x60);
        if (pe.length < 0x5E) {
          return false;
        }
        final ByteData peData = ByteData.sublistView(pe);
        if (peData.getUint32(0, Endian.little) != 0x00004550) {
          return false;
        }
        // IMAGE_OPTIONAL_HEADER 的 Subsystem 字段在 PE 签名 + 0x5C 处。
        final int subsystem = peData.getUint16(0x5C, Endian.little);
        return subsystem == 3; // IMAGE_SUBSYSTEM_WINDOWS_CUI
      } finally {
        file.closeSync();
      }
    } on Object {
      return false;
    }
  }

  /// 计算交给 mpv 的字幕搜索目录 (`--sub-file-paths`)。
  ///
  /// [autoLoad] 为 false 时一个都不传 —— mpv 便只会在视频同目录里找字幕；
  /// 为 true 时把用户配置的字幕文件夹名与扫描到的字幕子目录并起来，
  /// 去重 (不分大小写) 并保持稳定顺序。真实媒体库常把字幕统一放在 `Subs\`
  /// 下，而 mpv 默认不会去子目录找，所以这个目录名必须显式传给它。
  static List<String> subtitleDirsFor({
    required bool autoLoad,
    required String folderName,
    List<String> detected = const <String>[],
  }) {
    if (!autoLoad) {
      return const <String>[];
    }
    final List<String> dirs = <String>[];
    for (final String candidate in <String>[folderName, ...detected]) {
      final String trimmed = candidate.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final bool seen = dirs.any(
        (String dir) => dir.toLowerCase() == trimmed.toLowerCase(),
      );
      if (!seen) {
        dirs.add(trimmed);
      }
    }
    return dirs;
  }

  /// 组装 mpv 的命令行参数。
  ///
  /// 抽成纯函数是为了能在单元测试里逐字断言参数 —— 真实播放必须拉起进程，
  /// 不适合放进 `flutter test`。
  @visibleForTesting
  static List<String> buildArguments(
    MpvPlayRequest request,
    List<String> mediaPaths,
  ) {
    return <String>[
      '--save-position-on-quit=yes',
      '--keep-open=no',
      // 续播记录写进应用自己的目录，并带上文件名注释 —— 前者让记录不混进用户的
      // mpv 配置目录，后者让应用读得出「上次看的是哪一集」 (见 WatchLaterStore)。
      if (request.watchLaterDir != null &&
          request.watchLaterDir!.trim().isNotEmpty) ...<String>[
        '--watch-later-directory=${request.watchLaterDir!.trim()}',
        '--write-filename-in-watch-later-config=yes',
      ],
      // 全屏与否交给用户决定：关掉时不传 --fullscreen，mpv 自己的配置仍然生效。
      if (request.fullscreen) '--fullscreen=yes',
      // 外挂字幕可能放在子目录里，逐个目录加进 mpv 的搜索路径。
      for (final String dir in request.subtitleDirs)
        if (dir.trim().isNotEmpty) '--sub-file-paths=${dir.trim()}',
      if (request.title != null && request.title!.trim().isNotEmpty)
        '--force-media-title='
            '${_composeMediaTitle(request.title!, request.episodeTitle, mediaPaths.length)}',
      ...mediaPaths,
    ];
  }

  /// 用 mpv 播放 [mediaPaths] 这几个文件，播放列表顺序与传入顺序一致。
  ///
  /// 文件是否还在由调用方 ([PlayerLauncher.play]) 先确认过，这里只负责把参数拼好、
  /// 把续播目录建出来、把进程拉起来。作品名会写进 mpv 的窗口标题与 OSD
  /// (`--force-media-title`)；同时开启 `--save-position-on-quit`，由 mpv 自己记住
  /// 播放进度并在下次续播。
  static Future<PlayResult> launch(
    MpvPlayRequest request,
    List<String> mediaPaths,
  ) async {
    final String executable = request.executable;

    if (mediaPaths.isEmpty) {
      return const PlayResult.failure('没有可播放的视频文件');
    }
    if (!await File(executable).exists()) {
      return PlayResult.failure('找不到 mpv：$executable');
    }

    final List<String> args = buildArguments(request, mediaPaths);

    // mpv 不会创建还不存在的续播目录 (实测：目录不在时它只是不写记录)，先建好；
    // 建不出来也不拦播放，续播会退回应用自己的播放记录。
    final String? watchLaterDir = request.watchLaterDir?.trim();
    if (watchLaterDir != null && watchLaterDir.isNotEmpty) {
      try {
        await Directory(watchLaterDir).create(recursive: true);
      } on Object {
        // 建不出来就交给 mpv 自己决定，播放本身不受影响。
      }
    }

    final String? error = await startDetached(
      executable,
      args,
      workingDirectory: File(mediaPaths.first).parent.path,
    );
    if (error != null) {
      return PlayResult.failure('启动 mpv 失败：$error');
    }
    return PlayResult.success(
      executable,
      mediaPaths.length,
      firstPlayedPath: mediaPaths.first,
    );
  }

  /// 单集播放时把集数拼进标题，多集播放时只显示系列名。
  static String _composeMediaTitle(
    String title,
    String? episodeTitle,
    int count,
  ) {
    if (count == 1 && episodeTitle != null && episodeTitle.trim().isNotEmpty) {
      return '$title · $episodeTitle';
    }
    return title;
  }

  /// 探测用的常见安装位置。
  static List<String> _candidatePaths() {
    final Map<String, String> env = Platform.environment;
    final List<String> candidates = <String>[];
    void add(String? root, String relative) {
      if (root == null || root.trim().isEmpty) {
        return;
      }
      candidates.add('$root$relative');
    }

    add(env['ProgramData'], r'\chocolatey\lib\mpvio.install\tools\mpv.exe');
    add(env['ProgramData'], r'\chocolatey\bin\mpv.exe');
    add(env['ProgramFiles'], r'\mpv\mpv.exe');
    add(env['ProgramFiles(x86)'], r'\mpv\mpv.exe');
    add(env['LOCALAPPDATA'], r'\Programs\mpv\mpv.exe');
    add(env['LOCALAPPDATA'], r'\Microsoft\WinGet\Links\mpv.exe');
    add(env['USERPROFILE'], r'\scoop\shims\mpv.exe');
    add(env['USERPROFILE'], r'\scoop\apps\mpv\current\mpv.exe');
    return candidates;
  }

  /// 校验候选路径，并在指向 `mpv.com` 时优先换成同目录的 `mpv.exe`。
  static Future<String?> _resolveCandidate(String path) async {
    if (path.isEmpty) {
      return null;
    }
    if (!await debugFileExists(path)) {
      return null;
    }
    if (path.toLowerCase().endsWith('.com')) {
      final String swapped = '${path.substring(0, path.length - 4)}.exe';
      if (await debugFileExists(swapped)) {
        return swapped;
      }
    }
    return path;
  }

  /// 调用 `where.exe` 在 PATH 里查找，取第一条命中。
  ///
  /// 这里的 `SystemEncoding` 是对的、别跟着 [versionLine] 一起改成 UTF-8：实测
  /// `where.exe` 往管道里写的是**系统 ANSI 代码页**的字节 (本机中文 Windows 下
  /// 一个名为 `测试程序.exe` 的命中项字节是 `B2 E2 CA D4 ...`，按 UTF-8 解出来是
  /// 一堆替换字符，按 ANSI 解才是原名)，与 mpv 的 UTF-8 输出正好相反。
  ///
  /// [environment] 只给测试用：往 PATH 前面临时塞一个中文目录，断言解回来的路径
  /// 不是替换字符 —— 改回 UTF-8 解码时这条会红。
  @visibleForTesting
  static Future<String?> whereExecutable(
    String name, {
    Map<String, String>? environment,
  }) async {
    try {
      final ProcessResult result = await Process.run(
        'where.exe',
        <String>[name],
        runInShell: false,
        environment: environment,
        stdoutEncoding: const SystemEncoding(),
        stderrEncoding: const SystemEncoding(),
      );
      if (result.exitCode != 0) {
        return null;
      }
      final String output = (result.stdout as String?) ?? '';
      for (final String line in output.split(RegExp(r'\r?\n'))) {
        final String candidate = line.trim();
        if (candidate.isNotEmpty && await File(candidate).exists()) {
          return candidate;
        }
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// 设置页展示用的友好名称。
  static String describe(String? executable) {
    if (executable == null || executable.isEmpty) {
      return '未找到';
    }
    return baseNameOf(executable);
  }

  /// 跑一次 `mpv --version` 取首行，用于设置页验证指定的程序确实可用。
  static Future<String?> version(String executable) async {
    if (!await File(executable).exists()) {
      return null;
    }
    try {
      final ProcessResult result = await Process.run(
        executable,
        <String>['--version'],
        runInShell: false,
        // 原始字节自己解，不交给 `SystemEncoding` —— 原因见 [versionLine]。
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      if (result.exitCode != 0) {
        return null;
      }
      return versionLine((result.stdout as List<int>?) ?? const <int>[]);
    } on Object {
      return null;
    }
  }

  /// 从 `mpv --version` 的原始输出字节里取出要展示的那一行 (第一行非空内容)。
  ///
  /// **必须按 UTF-8 解码，不能用 `SystemEncoding`**：mpv 的版本行里带版权符号
  /// (`mpv v0.41.0 Copyright © 2000-2025 mpv/MPlayer/mplayer2 projects`)，它按
  /// UTF-8 写出 `©` (逐字节实测 `C2 A9`)，而 `SystemEncoding` 在中文 Windows 上
  /// 是 GBK —— `C2 A9` 正好是「漏」的 GBK 编码，于是设置页「验证」弹出来的那一行
  /// 成了「Copyright 漏 2000-2025」。mpv 从这个管道里出去的字节一直是 UTF-8，
  /// 与系统的 ANSI 代码页无关，错的只是这边选了解码方式。
  ///
  /// **别把这里改成 `SystemEncoding` 去迁就别的外部程序**：同一个项目里 `where.exe`
  /// 的输出恰好相反 (实测它按 ANSI 写中文路径，见 `_where`)，两者不能共用一种解码。
  ///
  /// 坏字节交给 `allowMalformed` 兜住 (换成替换字符)：mpv 的输出里出现个别非法
  /// 字节时，验证结果仍然可用，不会连第一行都读不出来。
  @visibleForTesting
  static String? versionLine(List<int> bytes) {
    final String output = utf8.decode(bytes, allowMalformed: true);
    for (final String line in output.split(RegExp(r'\r?\n'))) {
      final String trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        return trimmed;
      }
    }
    return null;
  }
}
