import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/services/android_player_launcher.dart';
import 'package:local_media_center/services/dandanplay_launcher.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/system_player_launcher.dart';

/// 播放分发与「弹弹 play / 系统默认」两条路：真拉起进程的部分进不了单元测试
/// (会真的弹出播放窗口)，这里只断言交给它们的那串参数与失败措辞 —— 参数错了行为
/// 就错了却不会有任何报错，只能靠逐字断言守着 (与 `mpv_launcher_test` 同一条理由)。
void main() {
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('lmc_player_launcher_');
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  /// 造一个真实存在的视频文件，返回它的路径。
  String videoFile(String name) {
    final File file = File('${sandbox.path}${Platform.pathSeparator}$name');
    file.writeAsStringSync('x');
    return file.path;
  }

  MediaEpisode episodeOf(String path) => MediaEpisode(
    path: path,
    fileName: baseNameOf(path),
    displayName: baseNameOf(path),
    number: '01',
    numberValue: 1,
  );

  group('ddplay 专用链', () {
    test('整条路径按 URI 编码后拼在 ddplay: 后面，没有 //', () {
      expect(
        DandanplayLauncher.buildUri(r'D:\视频\test.mp4'),
        'ddplay:D%3A%5C%E8%A7%86%E9%A2%91%5Ctest.mp4',
      );
      // 空格、方括号与 & 都必须被编码：专用链是交给系统再转给弹弹 play 的，
      // 原样留着这些字符在 URL 里会被截断或误解。
      expect(
        DandanplayLauncher.buildUri(r'D:\a b\[FLsnow&SumiSora] 01.mp4'),
        r'ddplay:D%3A%5Ca%20b%5C%5BFLsnow%26SumiSora%5D%2001.mp4',
      );
      expect(
        DandanplayLauncher.buildUri('D:\\视频\\01.mp4'),
        startsWith('ddplay:D'),
      );
      expect(
        DandanplayLauncher.buildUri('D:\\视频\\01.mp4'),
        isNot(contains('ddplay://')),
      );
    });

    test('命令行方式把整批集数按顺序作为位置参数', () {
      expect(
        DandanplayLauncher.buildArguments(<String>[r'D:\a.mp4', r'D:\b.mp4']),
        <String>[r'D:\a.mp4', r'D:\b.mp4'],
      );
    });

    test('没指定可执行文件时走专用链，只带起播那一集', () async {
      final String first = videoFile('片名 [01].mp4');
      final String second = videoFile('片名 [02].mp4');
      final List<String> opened = <String>[];

      final PlayResult result = await DandanplayLauncher.launch(
        '',
        <String>[first, second],
        open: (String target) async {
          opened.add(target);
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(result.playedCount, 1, reason: '专用链一次只带得动一个文件');
      expect(opened, <String>[DandanplayLauncher.buildUri(first)]);
    });

    test('专用链拉不起来时把系统给的原因带出来', () async {
      final PlayResult result = await DandanplayLauncher.launch('  ', <String>[
        videoFile('片名 [01].mp4'),
      ], open: (String target) async => '系统里没有能打开它的程序');

      expect(result.ok, isFalse);
      expect(result.message, contains('系统里没有能打开它的程序'));
    });

    test('指定的可执行文件不存在就报找不到，不去启动', () async {
      final PlayResult result = await DandanplayLauncher.launch(
        r'C:\tools\不存在\dandanplay.exe',
        <String>[videoFile('片名 [01].mp4')],
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('找不到弹弹 play'));
    });
  });

  group('注册表查询结果', () {
    test('取出默认值那一行 REG_SZ 之后的整段', () {
      const String output =
          '\r\nHKEY_CLASSES_ROOT\\ddplay\\shell\\open\\command\r\n'
          '    (默认)    REG_SZ    "C:\\dandanplay-x64\\dandanplay.exe" "%1"\r\n\r\n';
      expect(
        DandanplayLauncher.parseRegCommand(output),
        '"C:\\dandanplay-x64\\dandanplay.exe" "%1"',
      );
    });

    test('没有 REG_SZ 那一行 (没注册) 时给 null', () {
      expect(DandanplayLauncher.parseRegCommand(''), isNull);
      expect(
        DandanplayLauncher.parseRegCommand('错误: 系统找不到指定的注册表项或项值。'),
        isNull,
      );
      // 有键但默认值是空的：同样算「没关联到任何程序」。
      expect(
        DandanplayLauncher.parseRegCommand('    (默认)    REG_SZ    '),
        isNull,
      );
    });

    test('从注册命令里取出带引号的程序路径', () {
      // 本机实测值 (装弹弹 play 后 HKCR\\ddplay\\shell\\open\\command 的默认值)。
      expect(
        DandanplayLauncher.parseExecutable(
          r'"C:\Users\User\AppData\Local\Programs\弹弹play\dandanplay.exe" "%1"',
        ),
        r'C:\Users\User\AppData\Local\Programs\弹弹play\dandanplay.exe',
      );
      // 没加引号的那种 (路径里也没有空格)：按「后面紧跟分隔的最后一个 .exe」截断。
      expect(
        DandanplayLauncher.parseExecutable(r'C:\tools\dandanplay.exe %1'),
        r'C:\tools\dandanplay.exe',
      );
      // 大小写不同的扩展名同样认。
      expect(
        DandanplayLauncher.parseExecutable(r'C:\tools\DandanPlay.EXE %1'),
        r'C:\tools\DandanPlay.EXE',
      );
      // 目录名里带 .exe：按第一个截会截到目录上，解析结果过不了 exists 检查，
      // 于是静默退回专用链 —— 表现是「播放全部只播一集」。
      expect(
        DandanplayLauncher.parseExecutable(
          r'C:\dir.exe\Programs\dandanplay.exe "%1"',
        ),
        r'C:\dir.exe\Programs\dandanplay.exe',
      );
      // 参数里恰好出现 .exe 时，别把它当成程序。
      expect(
        DandanplayLauncher.parseExecutable(r'dandanplay.exe C:\clips\a.exe'),
        'dandanplay.exe',
      );
      // .exe 后面紧跟反斜杠说明它只是路径里的一段，整条没有程序路径。
      expect(DandanplayLauncher.parseExecutable(r'C:\a.exe\b'), isNull);
    });

    test('手动指定的优先，且必须真的存在；没指定才用注册项里的', () {
      // 手动指定且存在：用它 (装了另一个版本时就是这么换的)。
      expect(
        DandanplayLauncher.resolveExecutable(
          preferredPath: r'D:\另一个版本\dandanplay.exe',
          preferredExists: true,
          fromRegistry: r'C:\dandanplay-x64\dandanplay.exe',
        ),
        r'D:\另一个版本\dandanplay.exe',
      );
      // 手动指定但不存在：给 null，不悄悄换回注册项里那个。
      expect(
        DandanplayLauncher.resolveExecutable(
          preferredPath: r'D:\写错了\dandanplay.exe',
          preferredExists: false,
          fromRegistry: r'C:\dandanplay-x64\dandanplay.exe',
        ),
        isNull,
      );
      // 没手动指定：用注册项解析出来的那个。
      expect(
        DandanplayLauncher.resolveExecutable(
          preferredPath: '',
          preferredExists: false,
          fromRegistry: r'C:\dandanplay-x64\dandanplay.exe',
        ),
        r'C:\dandanplay-x64\dandanplay.exe',
      );
      // 两边都没有：null (调用方会退回专用链或报未找到)。
      expect(
        DandanplayLauncher.resolveExecutable(
          preferredPath: '',
          preferredExists: false,
          fromRegistry: null,
        ),
        isNull,
      );
    });

    test('ready 的口径：填错了不给播，没填还能走专用链', () {
      const String command = r'"C:\dandanplay-x64\dandanplay.exe" "%1"';
      // 手动指定且解析成功。
      expect(
        const DandanplayProbe(
          preferredPath: r'D:\另一个版本\dandanplay.exe',
          executable: r'D:\另一个版本\dandanplay.exe',
          protocolCommand: command,
        ).ready,
        isTrue,
      );
      // 手动指定但没解析出程序：不给播，并标记「指定错了」。
      const DandanplayProbe typo = DandanplayProbe(
        preferredPath: r'D:\写错了\dandanplay.exe',
        protocolCommand: command,
      );
      expect(typo.ready, isFalse);
      expect(typo.preferredMissing, isTrue);
      // 没手动指定：解析不出程序也还能走专用链本身。
      expect(const DandanplayProbe(protocolCommand: command).ready, isTrue);
      // 什么都没探到。
      expect(const DandanplayProbe().ready, isFalse);
      expect(const DandanplayProbe().preferredMissing, isFalse);
    });

    test('解析不出程序路径时给 null (调用方退回专用链)', () {
      expect(DandanplayLauncher.parseExecutable(''), isNull);
      expect(DandanplayLauncher.parseExecutable('   '), isNull);
      expect(DandanplayLauncher.parseExecutable('"" "%1"'), isNull);
      expect(
        DandanplayLauncher.parseExecutable(
              'rundll32.exe some.dll,DdPlay "%1"',
            ) ==
            'rundll32.exe',
        isTrue,
        reason: '这种命令不是弹弹 play 本体，但解析结果仍会被 exists 检查筛掉',
      );
      expect(DandanplayLauncher.parseExecutable('没有扩展名 %1'), isNull);
    });
  });

  group('交给系统打开', () {
    test('只打开起播那一集，不给系统丢一整批文件', () async {
      final String first = videoFile('片名 [01].mp4');
      final List<String> opened = <String>[];

      final PlayResult result = await SystemPlayerLauncher.launch(
        <String>[first, videoFile('片名 [02].mp4')],
        open: (String target) async {
          opened.add(target);
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(result.playedCount, 1);
      expect(opened, <String>[first]);
    });

    test('系统拒绝打开时把原因带出来', () async {
      final PlayResult result = await SystemPlayerLauncher.launch(<String>[
        videoFile('片名 [01].mp4'),
      ], open: (String target) async => '系统里没有能打开它的程序');

      expect(result.ok, isFalse);
      expect(result.message, contains('系统里没有能打开它的程序'));
    });

    test('一集都没有时连系统都不碰', () async {
      bool opened = false;
      final PlayResult result = await SystemPlayerLauncher.launch(
        const <String>[],
        open: (String target) async {
          opened = true;
          return null;
        },
      );

      expect(result.ok, isFalse);
      expect(opened, isFalse);
    });
  });

  group('PlayerLauncher 分发', () {
    test('一集都没有时直接失败，不落到任何一个播放器', () async {
      final PlayResult result = await PlayerLauncher.play(
        const PlayRequest(kind: PlayerKind.system, episodes: <MediaEpisode>[]),
      );
      expect(result.ok, isFalse);
      expect(result.message, '没有可播放的视频文件');
    });

    test('文件都不在了时给同一句提示，不落到任何一个播放器', () async {
      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.system,
          episodes: <MediaEpisode>[episodeOf(r'C:\不存在\片名 [01].mp4')],
        ),
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('视频文件已不存在'));
    });

    test('第一集不在了就滤掉，结果里带回实际起播的那一条', () async {
      final List<String> opened = <String>[];
      final String second = videoFile('片名 [02].mp4');

      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.system,
          episodes: <MediaEpisode>[
            episodeOf(r'C:\不存在\片名 [01].mp4'),
            episodeOf(second),
          ],
        ),
        open: (String target) async {
          opened.add(target);
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(opened, <String>[second]);
      expect(
        result.firstPlayedPath,
        second,
        reason: '播放记录必须记这一条，记请求的第一集会指向死文件',
      );
    });

    test('系统默认这一档把第一个文件交给系统，请求里没有可执行文件', () async {
      final List<String> opened = <String>[];
      final String first = videoFile('片名 [01].mp4');

      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.system,
          episodes: <MediaEpisode>[episodeOf(first)],
        ),
        open: (String target) async {
          opened.add(target);
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(opened, <String>[first]);
      expect(result.executable, isNull, reason: '交给系统时没有「本程序拉起的可执行文件」');
    });

    test('弹弹 play 留空可执行文件时走专用链', () async {
      final List<String> opened = <String>[];
      final String first = videoFile('片名 [01].mp4');

      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.dandanplay,
          episodes: <MediaEpisode>[episodeOf(first)],
        ),
        open: (String target) async {
          opened.add(target);
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(opened, <String>[DandanplayLauncher.buildUri(first)]);
    });

    test('mpv 那一档把作品名与字幕目录原样带过去', () async {
      final String first = videoFile('片名 [01].mp4');
      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.mpv,
          episodes: <MediaEpisode>[episodeOf(first)],
          // 故意指向不存在的 mpv：走到「找不到 mpv」这一步就说明它确实进了 mpv 那一档，
          // 也说明文件还在的检查已经过了。
          executable: r'C:\tools\不存在\mpv.exe',
          title: '片名',
          subtitleDirs: <String>['Subs'],
        ),
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('找不到 mpv'));
    });

    test('弹弹 play 概念版那一档按包名交给它，只带起播那一集', () async {
      final List<(String, String)> opened = <(String, String)>[];
      final String first = videoFile('片名 [01].mp4');

      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.dandanplayAndroid,
          episodes: <MediaEpisode>[episodeOf(first)],
        ),
        openInPackage: (String path, String package) async {
          opened.add((path, package));
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(opened.single.$1, first);
      expect(opened.single.$2, dandanplayAndroidPlayer.packageName);
    });

    test('MX 专业版那一档同样按包名交给它，包名是它自己的', () async {
      final List<(String, String)> opened = <(String, String)>[];
      final String first = videoFile('片名 [01].mp4');

      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.mxPlayerPro,
          episodes: <MediaEpisode>[episodeOf(first)],
        ),
        openInPackage: (String path, String package) async {
          opened.add((path, package));
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(opened.single.$1, first);
      expect(opened.single.$2, 'com.mxtech.videoplayer.pro');
    });

    test('VLC 那一档按它自己的包名交给它', () async {
      final List<(String, String)> opened = <(String, String)>[];
      final String first = videoFile('片名 [01].mp4');

      final PlayResult result = await PlayerLauncher.play(
        PlayRequest(
          kind: PlayerKind.vlcAndroid,
          episodes: <MediaEpisode>[episodeOf(first)],
        ),
        openInPackage: (String path, String package) async {
          opened.add((path, package));
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(opened.single.$1, first);
      expect(opened.single.$2, 'org.videolan.vlc');
    });
  });

  group('Android 包名播放器', () {
    test('只把起播那一集按包名交给它', () async {
      final String first = videoFile('片名 [01].mp4');
      final String second = videoFile('片名 [02].mp4');
      final List<(String, String)> opened = <(String, String)>[];

      final PlayResult result = await AndroidPlayerLauncher.launch(
        dandanplayAndroidPlayer,
        <String>[first, second],
        open: (String path, String package) async {
          opened.add((path, package));
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(result.playedCount, 1, reason: '外部播放入口一次只收一个文件');
      expect(result.firstPlayedPath, first);
      expect(opened.single.$1, first);
      expect(opened.single.$2, 'com.xyoye.dandanplay');
    });

    test('MX 专业版走同一条路，只换包名与文案', () async {
      final String first = videoFile('片名 [01].mp4');
      final List<(String, String)> opened = <(String, String)>[];

      final PlayResult result = await AndroidPlayerLauncher.launch(
        mxPlayerPlayer,
        <String>[first, videoFile('片名 [02].mp4')],
        open: (String path, String package) async {
          opened.add((path, package));
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(result.playedCount, 1);
      expect(opened.single.$1, first);
      expect(opened.single.$2, 'com.mxtech.videoplayer.pro');
    });

    test('壳拒绝时把原因带出来', () async {
      final PlayResult result = await AndroidPlayerLauncher.launch(
        dandanplayAndroidPlayer,
        <String>[videoFile('片名 [01].mp4')],
        open: (String path, String package) async => '没有安装这个应用',
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('弹弹 play 概念版'));
      expect(result.message, contains('没有安装这个应用'));
    });

    test('MX 专业版被拒时的提示带上它自己的名字', () async {
      final PlayResult result = await AndroidPlayerLauncher.launch(
        mxPlayerPlayer,
        <String>[videoFile('片名 [01].mp4')],
        open: (String path, String package) async => '没有安装这个应用',
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('MX 播放器专业版'));
    });

    test('VLC 走同一条路，只换包名与文案', () async {
      final String first = videoFile('片名 [01].mp4');
      final List<(String, String)> opened = <(String, String)>[];

      final PlayResult result = await AndroidPlayerLauncher.launch(
        vlcPlayer,
        <String>[first],
        open: (String path, String package) async {
          opened.add((path, package));
          return null;
        },
      );

      expect(result.ok, isTrue);
      expect(result.playedCount, 1);
      expect(opened.single.$2, 'org.videolan.vlc');

      final PlayResult rejected = await AndroidPlayerLauncher.launch(
        vlcPlayer,
        <String>[first],
        open: (String path, String package) async => '没有安装这个应用',
      );
      expect(rejected.ok, isFalse);
      expect(rejected.message, contains('VLC'));
    });

    test('空列表不碰目标应用，直接报没有可播的文件', () async {
      bool called = false;
      final PlayResult result = await AndroidPlayerLauncher.launch(
        mxPlayerPlayer,
        const <String>[],
        open: (String path, String package) async {
          called = true;
          return null;
        },
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('没有可播放'));
      expect(called, isFalse);
    });
  });
}
