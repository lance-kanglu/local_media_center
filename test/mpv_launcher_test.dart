import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/mpv_launcher.dart';

/// mpv 的命令行组装：全屏开关与字幕搜索目录。
///
/// 真实拉起 mpv 的用例在 `test_integration/`，这里只断言传出去的那串参数 —— 参数错了
/// 播放行为就错了，却不会有任何报错，只能靠逐字断言守着。
void main() {
  MpvPlayRequest request({
    bool fullscreen = false,
    List<String> subtitleDirs = const <String>[],
    String? title = '作品名',
    String? episodeTitle,
    String? watchLaterDir,
  }) {
    return MpvPlayRequest(
      executable: r'C:\tools\mpv.exe',
      title: title,
      episodeTitle: episodeTitle,
      subtitleDirs: subtitleDirs,
      fullscreen: fullscreen,
      watchLaterDir: watchLaterDir,
    );
  }

  List<String> argsFor(MpvPlayRequest value) =>
      MpvLauncher.buildArguments(value, <String>[r'D:\媒体库\作品\作品 [01].mkv']);

  group('buildArguments', () {
    test('默认开启续播、不传全屏参数，让 mpv 自己的配置生效', () {
      final List<String> args = argsFor(request());
      expect(args, contains('--save-position-on-quit=yes'));
      expect(args, contains('--keep-open=no'));
      expect(
        args.where((String a) => a.startsWith('--fullscreen')),
        isEmpty,
        reason: '关掉开关时不要传 --fullscreen=no，否则会覆盖用户 mpv.conf 里的设置',
      );
    });

    test('打开全屏开关时传 --fullscreen=yes', () {
      expect(argsFor(request(fullscreen: true)), contains('--fullscreen=yes'));
    });

    test('指定续播目录时同时要求 mpv 把文件名写进条目', () {
      final List<String> args = argsFor(
        request(
          watchLaterDir:
              r'C:\Users\me\AppData\Roaming\local_media_center\watch_later',
        ),
      );
      expect(
        args,
        contains(
          r'--watch-later-directory=C:\Users\me\AppData\Roaming\local_media_center\watch_later',
        ),
        reason: '续播记录要写进应用自己的目录，别混进用户的 mpv 配置目录',
      );
      expect(
        args,
        contains('--write-filename-in-watch-later-config=yes'),
        reason: '条目文件名是路径哈希，不写文件名注释就读不出对应哪一集',
      );
    });

    test('没指定续播目录时两个参数都不传，交给 mpv 自己的默认位置', () {
      final List<String> args = argsFor(request());
      expect(args.where((String a) => a.startsWith('--watch-later')), isEmpty);
      expect(
        args.where((String a) => a.startsWith('--write-filename')),
        isEmpty,
      );
    });

    test('每个字幕子目录一条 --sub-file-paths，空白项被跳过', () {
      final List<String> args = argsFor(
        request(subtitleDirs: <String>['Subs', '  ', 'Subtitles']),
      );
      expect(
        args.where((String a) => a.startsWith('--sub-file-paths')),
        <String>['--sub-file-paths=Subs', '--sub-file-paths=Subtitles'],
      );
    });

    test('单集播放把集数拼进标题，多集只显示作品名', () {
      // 标题只看「实际交给 mpv 的文件数」：多集连播时只显示作品名。
      final String single = MpvLauncher.buildArguments(
        request(episodeTitle: '第 01 集'),
        <String>[r'D:\媒体库\作品\作品 [01].mkv'],
      ).firstWhere((String a) => a.startsWith('--force-media-title'));
      expect(single, '--force-media-title=作品名 · 第 01 集');

      final String multi = MpvLauncher.buildArguments(
        request(episodeTitle: '第 01 集'),
        <String>[
          r'D:\媒体库\作品\作品 [01].mkv',
          r'D:\媒体库\作品\作品 [02].mkv',
          r'D:\媒体库\作品\作品 [03].mkv',
        ],
      ).firstWhere((String a) => a.startsWith('--force-media-title'));
      expect(multi, '--force-media-title=作品名');
    });

    test('视频路径排在所有选项之后，顺序即播放列表顺序', () {
      final List<String> paths = <String>[
        r'D:\媒体库\作品\作品 [01].mkv',
        r'D:\媒体库\作品\作品 [02].mkv',
      ];
      final List<String> args = MpvLauncher.buildArguments(request(), paths);
      final int firstOption = args.indexWhere((String a) => a.startsWith('--'));
      expect(firstOption, 0);
      expect(args.sublist(args.length - paths.length), paths);
    });
  });

  group('versionLine', () {
    /// 本机 mpv 0.41.0 的 `--version` 前两行，逐字节照抄 (版权符号是 UTF-8 的
    /// `C2 A9`，行尾是 CRLF)；`built on` 那行用来钉住「只取第一行」。
    List<int> mpvVersionBytes() => <int>[
      ...'mpv v0.41.0 Copyright '.codeUnits,
      0xC2, 0xA9, // UTF-8 的 ©
      ...' 2000-2025 mpv/MPlayer/mplayer2 projects\r\n'.codeUnits,
      ...' built on Dec 25 2025 15:27:46\r\n'.codeUnits,
    ];

    test('按 UTF-8 取第一行，版权符号是 © 而不是「漏」', () {
      expect(
        MpvLauncher.versionLine(mpvVersionBytes()),
        'mpv v0.41.0 Copyright © 2000-2025 mpv/MPlayer/mplayer2 projects',
      );
      // 修好之前这里按 `SystemEncoding` 解码：中文 Windows 上是 GBK，`C2 A9` 正好
      // 是「漏」的 GBK 编码，界面上显示的就是「Copyright 漏 2000-2025」。
      expect(MpvLauncher.versionLine(mpvVersionBytes()), isNot(contains('漏')));
    });

    test('首行为空时顺延到下一个非空行，全是空行给 null', () {
      expect(MpvLauncher.versionLine('\r\n foo \r\nbar'.codeUnits), 'foo');
      expect(MpvLauncher.versionLine('\r\n \r\n'.codeUnits), isNull);
      expect(MpvLauncher.versionLine(const <int>[]), isNull);
    });

    test('非法字节换成替换字符，不抛异常', () {
      // 半个汉字 (GBK 的「测」只有前一个字节 B2) 会让严格解码抛 FormatException，
      // 而验证弹窗只需要展示，不该因为一个坏字节就退化成「无法执行」。
      expect(
        MpvLauncher.versionLine(<int>[
          ...'mpv v'.codeUnits,
          0xB2,
          ...' ok'.codeUnits,
        ]),
        'mpv v\uFFFD ok',
      );
    });
  });

  group('subtitleDirsFor', () {
    test('关掉开关后一个字幕目录都不传', () {
      expect(
        MpvLauncher.subtitleDirsFor(
          autoLoad: false,
          folderName: 'Subs',
          detected: <String>['Subs', 'Subtitles'],
        ),
        isEmpty,
      );
    });

    test('打开开关时把配置的目录名与扫描到的目录并起来并去重', () {
      expect(
        MpvLauncher.subtitleDirsFor(
          autoLoad: true,
          folderName: 'Subtitles',
          detected: <String>['Subs', 'subtitles'],
        ),
        <String>['Subtitles', 'Subs'],
      );
    });

    test('空目录名被跳过', () {
      expect(
        MpvLauncher.subtitleDirsFor(
          autoLoad: true,
          folderName: '   ',
          detected: <String>['', 'Subs'],
        ),
        <String>['Subs'],
      );
    });
  });

  group('isConsoleSubsystem', () {
    /// 造一个最小 PE：MZ 头、0x3C 处的 e_lfanew 指向 PE 签名，签名起 0x5C 处是
    /// Subsystem 字段 (IMAGE_OPTIONAL_HEADER)。只做手写解析认的那几处。
    Uint8List peBytes({required int subsystem}) {
      final Uint8List bytes = Uint8List(0x100);
      final ByteData data = ByteData.sublistView(bytes);
      bytes[0] = 0x4D; // M
      bytes[1] = 0x5A; // Z
      data.setUint32(0x3C, 0x40, Endian.little);
      data.setUint32(0x40, 0x00004550, Endian.little); // 'PE\0\0'
      data.setUint16(0x40 + 0x5C, subsystem, Endian.little);
      return bytes;
    }

    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('lmc_pe_');
    });

    tearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });

    File writeTemp(String name, List<int> bytes) =>
        File('${dir.path}${Platform.pathSeparator}$name')
          ..writeAsBytesSync(bytes);

    test('Subsystem 为 3 (控制台) 判 true，为 2 (GUI) 判 false', () async {
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('cui.exe', peBytes(subsystem: 3)).path,
        ),
        isTrue,
        reason: '控制台版从图形界面启动会弹黑窗，设置页要提示',
      );
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('gui.exe', peBytes(subsystem: 2)).path,
        ),
        isFalse,
      );
    });

    test('不是 PE、头被截断、签名不对、文件不在都安静地判 false', () async {
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('empty.exe', const <int>[]).path,
        ),
        isFalse,
      );
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('text.exe', 'not a pe'.codeUnits).path,
        ),
        isFalse,
      );
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('stub.exe', <int>[0x4D, 0x5A, 0x00, 0x00]).path,
        ),
        isFalse,
        reason: 'e_lfanew 指向的位置读不出完整 PE 块',
      );
      final Uint8List truncated = peBytes(subsystem: 3).sublist(0, 0x50);
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('short.exe', truncated).path,
        ),
        isFalse,
      );
      final Uint8List badSignature = peBytes(subsystem: 3);
      badSignature[0x40] = 0x00;
      expect(
        await MpvLauncher.isConsoleSubsystem(
          writeTemp('badsig.exe', badSignature).path,
        ),
        isFalse,
      );
      expect(
        await MpvLauncher.isConsoleSubsystem(
          '${dir.path}${Platform.pathSeparator}missing.exe',
        ),
        isFalse,
      );
    });
  });

  /// `detect` 的四级回退：指定路径 → where mpv.exe → where mpv (`.com` 换 `.exe`)
  /// → 常见安装位置。四个注入缝让每条分支都能确定性成立，不必往真实磁盘上摆文件。
  group('detect', () {
    /// 装好三个注入缝并记录 where 的调用顺序；[exists] 决定哪些路径算「有文件」。
    List<String> installSeams({
      Set<String> exists = const <String>{},
      Map<String, String> where = const <String, String>{},
      List<String> candidates = const <String>[],
    }) {
      final Future<bool> Function(String) originalExists =
          MpvLauncher.debugFileExists;
      final Future<String?> Function(String) originalWhere =
          MpvLauncher.debugWhere;
      final List<String> Function() originalCandidates =
          MpvLauncher.debugCandidatePaths;
      addTearDown(() {
        MpvLauncher.debugFileExists = originalExists;
        MpvLauncher.debugWhere = originalWhere;
        MpvLauncher.debugCandidatePaths = originalCandidates;
      });

      final List<String> whereCalls = <String>[];
      MpvLauncher.debugFileExists = (String path) async =>
          exists.contains(path);
      MpvLauncher.debugWhere = (String name) async {
        whereCalls.add(name);
        return where[name];
      };
      MpvLauncher.debugCandidatePaths = () => candidates;
      return whereCalls;
    }

    test('指定路径存在时直接用它，不碰 where', () async {
      final List<String> whereCalls = installSeams(
        exists: <String>{r'D:	ools\mpv.exe'},
      );
      expect(
        await MpvLauncher.detect(preferred: r'D:	ools\mpv.exe'),
        r'D:	ools\mpv.exe',
      );
      expect(whereCalls, isEmpty, reason: '用户指定了就先用它');
    });

    test('指定路径不存在时退回 where', () async {
      final List<String> whereCalls = installSeams(
        exists: <String>{r'C:\PATH\mpv.exe'},
        where: <String, String>{'mpv.exe': r'C:\PATH\mpv.exe'},
      );
      expect(
        await MpvLauncher.detect(preferred: r'D:\不存在\mpv.exe'),
        r'C:\PATH\mpv.exe',
      );
      expect(whereCalls, <String>['mpv.exe'], reason: 'mpv.exe 命中就不必再找 mpv');
    });

    test('where 只找到 mpv.com 时换成同目录的 mpv.exe (GUI 版不闪黑窗)', () async {
      final List<String> whereCalls = installSeams(
        exists: <String>{r'C:\mpv\mpv.com', r'C:\mpv\mpv.exe'},
        where: <String, String>{'mpv': r'C:\mpv\mpv.com'},
      );
      expect(await MpvLauncher.detect(), r'C:\mpv\mpv.exe');
      expect(whereCalls, <String>['mpv.exe', 'mpv']);
    });

    test('where 都没有时按常见安装位置找，逐个试到命中为止', () async {
      final List<String> whereCalls = installSeams(
        exists: <String>{r'C:\Program Files\mpv\mpv.exe'},
        candidates: <String>[
          r'C:\ProgramData\chocolateyin\mpv.exe',
          r'C:\Program Files\mpv\mpv.exe',
        ],
      );
      expect(await MpvLauncher.detect(), r'C:\Program Files\mpv\mpv.exe');
      expect(whereCalls, <String>['mpv.exe', 'mpv']);
    });

    test('哪里都没有时返回 null，不抛异常', () async {
      installSeams(candidates: <String>[r'C:\Program Files\mpv\mpv.exe']);
      expect(await MpvLauncher.detect(), isNull);
    });

    test('where 给了一条不存在的路径时跳过它继续找', () async {
      installSeams(
        exists: <String>{r'C:\Program Files\mpv\mpv.exe'},
        where: <String, String>{'mpv.exe': r'C:\幽灵\mpv.exe'},
        candidates: <String>[r'C:\Program Files\mpv\mpv.exe'],
      );
      expect(await MpvLauncher.detect(), r'C:\Program Files\mpv\mpv.exe');
    });
  });

  group('whereExecutable', () {
    test('中文命中项按系统 ANSI 解码回来是原名，不是替换字符', () async {
      // where.exe 往管道里写的是系统 ANSI 代码页的字节 (本机 GBK)，按 UTF-8 解
      // 只会得到替换字符 —— 这条钉住解码口径。它与 versionLine 的 UTF-8 口径
      // 正好相反，两者不能「顺手统一」。
      final Directory dir = Directory.systemTemp.createTempSync(
        'lmc_where_测试程序_',
      );
      addTearDown(() {
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
        }
      });
      final File fake = File('${dir.path}${Platform.pathSeparator}mpv.exe')
        ..writeAsBytesSync(const <int>[]);
      final String parentPath = Platform.environment['PATH'] ?? '';
      final String? found = await MpvLauncher.whereExecutable(
        'mpv.exe',
        environment: <String, String>{'PATH': '${dir.path};$parentPath'},
      );
      expect(found, isNotNull);
      expect(
        found!.toLowerCase(),
        fake.path.toLowerCase(),
        reason: '解回来的路径要与原名逐字一致',
      );
      expect(found, contains('测试'));
      expect(found, isNot(contains('\uFFFD')));
    });
  });
}
