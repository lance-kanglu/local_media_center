import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/services/mpv_launcher.dart';

/// mpv 的命令行组装：全屏开关与字幕搜索目录。
///
/// 真实拉起 mpv 的用例在 `test_integration/`，这里只断言传出去的那串参数 —— 参数错了
/// 播放行为就错了，却不会有任何报错，只能靠逐字断言守着。
void main() {
  MediaEpisode episode(String name) => MediaEpisode(
    path: 'D:\\媒体库\\作品\\$name',
    fileName: name,
    displayName: name,
    number: '01',
    numberValue: 1,
  );

  MpvPlayRequest request({
    bool fullscreen = false,
    List<String> subtitleDirs = const <String>[],
    String? title = '作品名',
    String? episodeTitle,
    int episodeCount = 1,
    String? watchLaterDir,
  }) {
    return MpvPlayRequest(
      executable: r'C:\tools\mpv.exe',
      episodes: <MediaEpisode>[
        for (int i = 1; i <= episodeCount; i++) episode('作品 [$i].mkv'),
      ],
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
        request(episodeTitle: '第 01 集', episodeCount: 3),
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
}
