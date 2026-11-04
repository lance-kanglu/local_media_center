import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/library_scanner.dart';
import 'package:local_media_center/utils/app_platform.dart';

import 'test_helpers.dart';

/// 按真实媒体库的目录形态搭一棵临时目录树，验证扫描规则。
void main() {
  late Directory root;

  /// 统一分隔符，避免断言依赖 Windows 路径写法。
  String norm(String path) => path.replaceAll(r'\', '/');

  void writeFile(String relative, [String content = 'x']) {
    final File file = File('${root.path}${Platform.pathSeparator}$relative');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('lmc_scan_');

    // 动画库：两个同名不同规格的入口，外加一个没有 Thumbs 的存目目录。
    const String anime = '动画';
    writeFile(
      '$anime/[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
      '[BDRip 1080p AVC-8bit AAC][zh-Hans]/Thumbs/Cover.jpg',
    );
    writeFile(
      '$anime/[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
      '[BDRip 1080p AVC-8bit AAC][zh-Hans]/SSSS.古立特 [01] 响裕太.mp4',
    );
    writeFile(
      '$anime/[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
      '[BDRip 1080p AVC-8bit AAC][zh-Hans]/SSSS.古立特 [02] 安奇.mp4',
    );
    writeFile(
      '$anime/[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
      '[BDRip 1080p HEVC-10bit FLAC][zh-Hans]/Thumbs/Cover.jpg',
    );
    writeFile(
      '$anime/[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
      '[BDRip 1080p HEVC-10bit FLAC][zh-Hans]/SSSS.古立特 [01].mkv',
    );
    // 没有 Thumbs 的目录不是海报入口。
    writeFile('$anime/[存目] 败犬女主太多了！/README.txt');

    // 影视库：字幕单独放在 Subs 子目录里。
    const String movie = '影视';
    const String rider =
        '[2022.10] 假面骑士黑日 [MagicStar][WebRip 1080p AVC-8bit EAC3][zh-Hans]';
    writeFile('$movie/$rider/Thumbs/Cover.jpg');
    writeFile('$movie/$rider/假面骑士黑日 [01].mkv');
    writeFile('$movie/$rider/Subs/假面骑士黑日 [01].zh-Hans.srt');
  });

  tearDown(() {
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  test('只把直接含 Thumbs 的目录当作海报入口', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
    ]);

    final List<MediaEntry> entries = report.libraries.single.entries;
    expect(entries.length, 2);
    expect(entries.every((MediaEntry e) => e.meta.title == 'SSSS.古立特'), isTrue);
    expect(
      entries.any((MediaEntry e) => e.folderName.contains('败犬女主')),
      isFalse,
      reason: '没有 Thumbs 的目录不应成为海报入口',
    );
  });

  test('封面取自 Thumbs 下的 Cover', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
    ]);

    for (final MediaEntry entry in report.libraries.single.entries) {
      expect(entry.coverPath, isNotNull);
      expect(norm(entry.coverPath!), endsWith('Thumbs/Cover.jpg'));
      expect(entry.episodes, isNotEmpty);
    }
  });

  test('从媒体库根目录递归到各层子目录', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: root.path),
    ]);

    expect(report.totalEntries, 3);
    expect(report.libraries.single.scannedDirectories, greaterThan(3));
  });

  test('Subs 子目录被记录为外挂字幕搜索路径', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}影视'),
    ]);

    final MediaEntry entry = report.libraries.single.entries.single;
    expect(entry.meta.title, '假面骑士黑日');
    expect(entry.subtitleDirs, <String>['Subs']);
    expect(entry.episodeCount, 1);
  });

  test('同一入口下的视频按集数排序、带体积，并认出单集名称', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
    ]);

    final MediaEntry multi = report.libraries.single.entries.firstWhere(
      (MediaEntry e) => e.episodeCount == 2,
    );
    expect(multi.episodes.map((dynamic e) => e.number).toList(), <String>[
      '01',
      '02',
    ]);
    expect(multi.episodes.every((dynamic e) => e.sizeBytes > 0), isTrue);
    // 作品名由目录名解析、再交给集数解析：同名的那段是作品名，剩下的是单集名称。
    expect(multi.episodes.map((dynamic e) => e.label).toList(), <String>[
      '响裕太',
      '安奇',
    ]);
  });

  test('媒体库路径不存在时给出错误而不是抛异常', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}不存在的目录'),
    ]);

    final LibraryScanResult result = report.libraries.single;
    expect(result.ok, isFalse);
    expect(result.error, isNotNull);
    expect(result.entries, isEmpty);
  });

  test('同名不同规格的入口归并为同一系列的两个版本', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
    ]);

    final List<MediaSeries> series = groupIntoSeries(report.allEntries);
    expect(series.length, 1);
    expect(series.single.versionCount, 2);
    expect(
      series.single.versions.map((MediaEntry e) => e.versionLabel).toList(),
      <String>['BDRip 1080p AVC-8bit AAC', 'BDRip 1080p HEVC-10bit FLAC'],
    );
    // 主版本取集数最多的那个。
    expect(series.single.primary.episodeCount, 2);
  });

  test('停用的媒体库不参与扫描', () async {
    final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: root.path, enabled: false),
    ]);
    expect(report.totalEntries, 0);
  });

  test('设置里的标签名单会传进扫描 (isolate) 并影响归类', () async {
    // 不传名单时，非规格 / 非语言的片段一律算「未知」。
    final ScanReport plain = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
    ]);
    for (final MediaEntry entry in plain.libraries.single.entries) {
      expect(entry.meta.textsOf(TagKind.group), isEmpty);
      expect(entry.meta.textsOf(TagKind.unknown), contains('VCB-Studio'));
      expect(entry.meta.textsOf(TagKind.unknown), contains('XKsub'));
    }

    // 把 VCB-Studio 归进压制组名单后，同一批入口的归类随之改变。
    final ScanReport withKnowledge = await LibraryScanner.scan(<LibraryConfig>[
      LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
    ], knowledge: const TagKnowledge(groups: <String>['VCB-Studio']));
    for (final MediaEntry entry in withKnowledge.libraries.single.entries) {
      expect(entry.meta.textsOf(TagKind.group), <String>['VCB-Studio']);
      expect(
        entry.meta.textsOf(TagKind.unknown),
        isNot(contains('VCB-Studio')),
      );
      // 没归类的字幕组留在「未知」里等着。
      expect(entry.meta.textsOf(TagKind.unknown), contains('XKsub'));
    }
  });

  test('扫描时读出封面尺寸：横向与竖向各一张，读不出的算 null', () {
    // 光盘包装那类横向封面 (真实媒体库实测 800×538)，以及正常的 2:3 竖版。
    final Directory library = Directory(
      '${root.path}${Platform.pathSeparator}封面尺寸',
    )..createSync();
    void writeCover(String folder, List<int> bytes) {
      final File file = File(
        '${library.path}${Platform.pathSeparator}$folder'
        '${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
      );
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes);
    }

    writeCover('[2026.10] 光盘包装 [Tag]', pngHeaderBytes(800, 538));
    writeCover('[2026.10] 正常海报 [Tag]', pngHeaderBytes(800, 1200));
    // 不是图片的头 (扫描器只看扩展名)，解析不出尺寸。
    writeCover('[2026.10] 坏封面 [Tag]', 'not an image'.codeUnits);

    final LibraryScanResult result = LibraryScanner.scanSync(<LibraryConfig>[
      LibraryConfig(path: library.path),
    ]).libraries.single;

    final MediaEntry wide = result.entries.firstWhere(
      (MediaEntry e) => e.meta.title == '光盘包装',
    );
    final MediaEntry tall = result.entries.firstWhere(
      (MediaEntry e) => e.meta.title == '正常海报',
    );
    final MediaEntry broken = result.entries.firstWhere(
      (MediaEntry e) => e.meta.title == '坏封面',
    );

    expect(wide.coverAspectRatio, closeTo(800 / 538, 0.001));
    expect(tall.coverAspectRatio, closeTo(800 / 1200, 0.001));
    expect(broken.coverPath, isNotNull, reason: '扩展名像图片就算封面');
    expect(broken.coverAspectRatio, isNull, reason: '读不出尺寸时按居中处理');
  });

  /// 一个入口目录里的多张封面 —— 真实媒体库是一集一张 (`Cover 01.jpg` 对第 1 集)。
  ///
  /// 这些用例自己建目录，且放在文件最后：前面的用例断言过「扫根目录共 3 个入口」，
  /// 往根目录里加东西会打乱那个数字 (测试按声明顺序跑)。
  group('多张封面', () {
    late Directory covers;

    setUp(() {
      covers = Directory('${root.path}${Platform.pathSeparator}多封面')
        ..createSync();
    });

    test('扩展名优先级表覆盖全部认可的封面格式', () {
      // `_coverExtRank` 只认 `coverExtensionOrder`：表里漏一种格式，它就会在
      // 「同号多张」的取舍里静默排到最后 (等于加了格式却用不上)。
      expect(
        LibraryScanner.imageExtensions,
        LibraryScanner.coverExtensionOrder.toSet(),
        reason: 'imageExtensions 由 coverExtensionOrder 派生，两者必须一致',
      );
    });

    void writeThere(String entry, String name, [List<int>? bytes]) {
      final File file = File(
        '${covers.path}${Platform.pathSeparator}$entry'
        '${Platform.pathSeparator}$name',
      );
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes ?? pngHeaderBytes(800, 1200));
    }

    void writeCover(String entry, String name, [List<int>? bytes]) =>
        writeThere('$entry${Platform.pathSeparator}Thumbs', name, bytes);

    MediaEntry entryOf(String title) =>
        LibraryScanner.scanSync(<LibraryConfig>[
              LibraryConfig(path: covers.path),
            ]).libraries.single.entries
            .firstWhere((MediaEntry e) => e.meta.title == title);

    List<String> namesOf(MediaEntry entry) => <String>[
      for (final dynamic cover in entry.covers)
        baseNameOf(cover.path as String),
    ];

    test('编号封面整组收齐，并与分集一一对应', () {
      for (int i = 1; i <= 3; i++) {
        writeCover('作品甲', 'Cover ${i.toString().padLeft(2, '0')}.jpg');
        writeThere('作品甲', '作品甲 [$i].mp4', <int>[0]);
      }

      final MediaEntry entry = entryOf('作品甲');
      expect(namesOf(entry), <String>[
        'Cover 01.jpg',
        'Cover 02.jpg',
        'Cover 03.jpg',
      ]);
      expect(entry.episodes.length, 3);
      for (int i = 0; i < 3; i++) {
        expect(entry.coverIndexForEpisode(i), i);
        expect(entry.coverAt(i)!.path, entry.covers[i].path);
      }
      expect(entry.coverPath, endsWith('Cover 01.jpg'), reason: '主封面仍是第一张');
    });

    test('封面名里的序号按数字排，Cover 2 在 Cover 10 之前', () {
      for (final String name in <String>['Cover 10.jpg', 'Cover 2.jpg']) {
        writeCover('作品乙', name);
      }
      writeThere('作品乙', '作品乙 [01].mp4', <int>[0]);

      expect(namesOf(entryOf('作品乙')), <String>['Cover 2.jpg', 'Cover 10.jpg']);
    });

    test('有编号的封面组优先，不带编号的图不混进来', () {
      writeCover('作品丙', 'Cover 01.jpg');
      writeCover('作品丙', 'fanart.jpg');
      writeThere('作品丙', '作品丙 [01].mp4', <int>[0]);

      expect(namesOf(entryOf('作品丙')), <String>['Cover 01.jpg']);
    });

    test('孤立的编号文件不劫持整组选图：常见封面名照样赢', () {
      // 判据收紧前：Thumbs 里只要有一个末尾带数字的图就走「编号组」分支，
      // 正牌 Cover.jpg 被丢弃、海报墙上挂的是截图。
      writeCover('作品丙二', 'Cover.jpg');
      writeCover('作品丙二', 'screenshot_2024.jpg');
      writeThere('作品丙二', '作品丙二 [01].mp4', <int>[0]);

      expect(namesOf(entryOf('作品丙二')), <String>['Cover.jpg']);
    });

    test('同号双扩展名只留一张，不破坏一集一张的映射', () {
      writeCover('作品丙三', 'Cover 01.png');
      writeCover('作品丙三', 'Cover 01.jpg');
      writeThere('作品丙三', '作品丙三 [01].mp4', <int>[0]);

      expect(namesOf(entryOf('作品丙三')), <String>['Cover 01.jpg']);
    });

    test('编号够成组时杂散的带数字图片不混进来', () {
      writeCover('作品丙四', 'Cover 01.jpg');
      writeCover('作品丙四', 'Cover 02.jpg');
      writeCover('作品丙四', 'screenshot_2024.jpg');
      writeThere('作品丙四', '作品丙四 [01].mp4', <int>[0]);

      expect(namesOf(entryOf('作品丙四')), <String>[
        'Cover 01.jpg',
        'Cover 02.jpg',
      ]);
    });

    test('一个编号都没有时，仍按常见封面名挑一张', () {
      writeCover('作品丁', 'fanart.jpg');
      writeCover('作品丁', 'Cover.jpg');
      writeThere('作品丁', '作品丁 [01].mp4', <int>[0]);

      expect(namesOf(entryOf('作品丁')), <String>['Cover.jpg']);
    });

    test('每张封面各读自己的宽高比', () {
      writeCover('作品戊', 'Cover 01.jpg', pngHeaderBytes(800, 538));
      writeCover('作品戊', 'Cover 02.jpg', pngHeaderBytes(800, 1200));
      writeThere('作品戊', '作品戊 [01].mp4', <int>[0]);

      final MediaEntry entry = entryOf('作品戊');
      expect(entry.covers[0].aspectRatio, closeTo(800 / 538, 0.001));
      expect(entry.covers[1].aspectRatio, closeTo(800 / 1200, 0.001));
      expect(entry.coverAspectRatio, closeTo(800 / 538, 0.001));
    });
  });

  group('未收录目录的诊断', () {
    /// 「这个目录为什么不在墙上」要说得出口：扫描顺手数出含视频但没有
    /// 直接 Thumbs 的目录，计数给全、路径留样本 (封顶
    /// [LibraryScanner.maxSkippedVideoDirSamples] 个)。
    Future<LibraryScanResult> scanAnime() async {
      final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
        LibraryConfig(path: '${root.path}${Platform.pathSeparator}动画'),
      ]);
      return report.libraries.single;
    }

    test('含视频但没有 Thumbs 的目录被记下；入口与没有视频的目录不算', () async {
      writeFile('动画/[存目] 孤独摇滚！/孤独摇滚！ [01].mkv');
      Directory(
        '${root.path}${Platform.pathSeparator}动画'
        '${Platform.pathSeparator}什么都没有',
      ).createSync();

      final LibraryScanResult result = await scanAnime();
      expect(result.entries.length, 2);
      expect(result.skippedVideoDirCount, 1);
      expect(result.skippedVideoDirs.single.endsWith('孤独摇滚！'), isTrue);
    });

    test('入口目录内部不再下探，SP 子目录不会误报', () async {
      writeFile(
        '影视/[2022.10] 假面骑士黑日 [MagicStar][WebRip 1080p AVC-8bit EAC3][zh-Hans]/SP/SP [01].mp4',
      );

      final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
        LibraryConfig(path: '${root.path}${Platform.pathSeparator}影视'),
      ]);
      final LibraryScanResult result = report.libraries.single;
      expect(result.entries.length, 1);
      expect(result.skippedVideoDirCount, 0);
    });

    test('库根目录散落的视频把根目录自己记进去', () async {
      writeFile('动画/杂项 [01].mp4');

      final LibraryScanResult result = await scanAnime();
      expect(result.skippedVideoDirCount, 1);
      expect(
        result.skippedVideoDirs.single,
        '${root.path}${Platform.pathSeparator}动画',
      );
    });

    test('样本封顶但计数给全', () async {
      final int total = LibraryScanner.maxSkippedVideoDirSamples + 5;
      for (int i = 1; i <= total; i++) {
        writeFile('动画/散装 $i/散装 $i.mp4');
      }

      final LibraryScanResult result = await scanAnime();
      expect(result.skippedVideoDirCount, total);
      expect(
        result.skippedVideoDirs.length,
        LibraryScanner.maxSkippedVideoDirSamples,
      );
    });
  });

  group('深度上限诊断', () {
    Future<LibraryScanResult> scanDeep() async {
      final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
        LibraryConfig(path: '${root.path}${Platform.pathSeparator}深库'),
      ]);
      return report.libraries.single;
    }

    test('超过深度上限的子树不再下探，但会计入「过深未扫」', () async {
      // 入口埋在比 maxDepth 更深的一层：这一轮收不到，但界面上要能看见原因。
      final StringBuffer deep = StringBuffer('深库');
      for (int i = 0; i <= LibraryScanner.maxDepth; i++) {
        deep.write('${Platform.pathSeparator}层 $i');
      }
      writeFile('$deep/Thumbs/Cover.jpg');
      writeFile('$deep/深作 [01].mp4');
      // 正常深度的入口不受影响。
      writeFile('深库/浅层入口/Thumbs/Cover.jpg');
      writeFile('深库/浅层入口/浅作 [01].mp4');

      final LibraryScanResult result = await scanDeep();

      expect(result.entries.length, 1, reason: '只有浅层那个入口收得到');
      expect(result.entries.single.folderName, '浅层入口');
      expect(result.tooDeepDirCount, 1);
      expect(
        result.tooDeepDirs.single,
        endsWith('层 ${LibraryScanner.maxDepth}'),
      );
    });

    test('没有过深的目录时计数为 0，不误报', () async {
      writeFile('深库/正常入口/Thumbs/Cover.jpg');
      writeFile('深库/正常入口/正常 [01].mp4');

      final LibraryScanResult result = await scanDeep();

      expect(result.tooDeepDirCount, 0);
      expect(result.tooDeepDirs, isEmpty);
    });
  });

  group('系统目录跳过', () {
    /// 把整个内部存储当媒体库时，根下的系统目录不该被扫进去：`Android/data`、
    /// `Android/obb` 在 Android 11+ 对第三方应用一律不可读 (进去只会拿到
    /// `EACCES` 并堆一串诊断)，`LOST.DIR` 是 FAT 外置卡上的回收站。
    ///
    /// 判据分两层：[LibraryScanner.isSystemDirectoryPath] 按**位置**认 Android 的
    /// 系统目录 (用户自己的媒体库里名叫 `Android` 的目录要照常扫)，
    /// [LibraryScanner.skippedDirectoryNames] 按名字认回收站一类。
    test('共享存储根下的 Android 目录按位置判定', () {
      const List<String> skipped = <String>[
        '/storage/emulated/0/Android',
        '/storage/emulated/0/Android/',
        '/storage/emulated/0/Android/data',
        '/storage/emulated/0/Android/obb/com.example',
        '/storage/1234-ABCD/Android',
        '/storage/self/primary/Android/data',
        '/sdcard/Android/obb',
        '/SDCARD/Android',
      ];
      for (final String path in skipped) {
        expect(
          LibraryScanner.isSystemDirectoryPath(path),
          isTrue,
          reason: '$path 应当跳过',
        );
      }

      const List<String> kept = <String>[
        '/storage/emulated/0/Movies/Android',
        '/storage/emulated/0/Android备份',
        '/storage/emulated/0/MyAndroid',
        r'C:\Media\Android',
        r'D:\动画\Android\Thumbs',
        '/storage/emulated/0/动画',
      ];
      for (final String path in kept) {
        expect(
          LibraryScanner.isSystemDirectoryPath(path),
          isFalse,
          reason: '$path 不该跳过',
        );
      }
    });

    test('LOST.DIR 与隐藏目录里的入口不算，也不进未收录诊断', () async {
      writeFile('系统库/LOST.DIR/作品甲/Thumbs/Cover.jpg');
      writeFile('系统库/LOST.DIR/作品甲/作品甲 [01].mp4');
      writeFile('系统库/.thumbnails/作品乙/Thumbs/Cover.jpg');
      writeFile('系统库/.thumbnails/作品乙/作品乙 [01].mp4');
      writeFile('系统库/作品丙/Thumbs/Cover.jpg');
      writeFile('系统库/作品丙/作品丙 [01].mp4');

      final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
        LibraryConfig(path: '${root.path}${Platform.pathSeparator}系统库'),
      ]);
      final LibraryScanResult result = report.libraries.single;
      expect(result.entries.map((MediaEntry e) => e.meta.title), <String>[
        '作品丙',
      ]);
      expect(
        result.skippedVideoDirCount,
        0,
        reason: '被跳过的系统目录连「含视频」都不该数，否则诊断里全是噪音',
      );
    });

    test('用户媒体库里名叫 Android 的目录照常收录', () async {
      writeFile('Android库/Android/Thumbs/Cover.jpg');
      writeFile('Android库/Android/Android [01].mp4');

      final ScanReport report = await LibraryScanner.scan(<LibraryConfig>[
        LibraryConfig(path: '${root.path}${Platform.pathSeparator}Android库'),
      ]);
      expect(report.libraries.single.entries.single.folderName, 'Android');
    });
  });

  group('不可读目录的诊断', () {
    /// 「一个入口都没有」要说得清是哪一类：权限不足要去开权限，目录不存在是路径
    /// 写错，其它是 I/O 问题 (例如被别的进程锁着)。Windows 上造不出 EACCES
    /// (要改 ACL、还会污染临时目录)，所以这里用
    /// [LibraryScanner.debugSetDirectoryLister] 换一个按路径抛
    /// `FileSystemException` 的列举函数 —— 判据只看 `osError` 的码，与真实异常
    /// 同一套。
    ///
    /// 这些用例走 [LibraryScanner.scanSync]：`scan` 把活儿送进独立 isolate，
    /// 隔离线程拿不到这里换上的替身。
    setUp(() => LibraryScanner.debugSetDirectoryLister(null));

    tearDown(() => LibraryScanner.debugSetDirectoryLister(null));

    /// 让名字以 [suffix] 结尾的目录列举时抛 `code` 号错误。
    ///
    /// 默认 5 是 Windows 的 `ERROR_ACCESS_DENIED`：判读走
    /// `ScanIssueKind.fromOsErrorCode`，它按平台分两张表 (POSIX 的 13 在 Windows 上
    /// 是 `ERROR_INVALID_DATA`，不是权限问题)。
    void failListing(String suffix, [int code = 5]) {
      final List<FileSystemEntity> Function(Directory) fallback =
          LibraryScanner.listDirectory;
      LibraryScanner.debugSetDirectoryLister((Directory dir) {
        if (dir.path.endsWith(suffix)) {
          throw FileSystemException(
            'Cannot open directory',
            dir.path,
            OSError('Permission denied', code),
          );
        }
        return fallback(dir);
      });
    }

    ScanReport scanLibrary(String path) {
      return LibraryScanner.scanSync(<LibraryConfig>[
        LibraryConfig(path: path),
      ]);
    }

    test('子目录读不了时继续扫，并记下类别与路径', () async {
      writeFile('部分可读/可读作品/Thumbs/Cover.jpg');
      writeFile('部分可读/可读作品/可读作品 [01].mp4');
      Directory(
        '${root.path}${Platform.pathSeparator}部分可读'
        '${Platform.pathSeparator}锁着的',
      ).createSync(recursive: true);
      failListing('锁着的');

      final LibraryScanResult result = scanLibrary(
        '${root.path}${Platform.pathSeparator}部分可读',
      ).libraries.single;

      expect(result.ok, isTrue, reason: '一个子目录读不了不该让整库失败');
      expect(result.entries.single.folderName, '可读作品');
      expect(result.unreadableDirCount, 1);
      expect(result.unreadableDirs.single.kind, ScanIssueKind.permissionDenied);
      expect(result.unreadableDirs.single.path, endsWith('锁着的'));
    });

    test('库根读不了时整库失败，并说清是权限不足', () {
      final String library = '${root.path}${Platform.pathSeparator}锁库';
      Directory(library).createSync();
      failListing('锁库');

      final LibraryScanResult result = scanLibrary(library).libraries.single;

      expect(result.ok, isFalse);
      expect(result.error, contains('权限不足'));
      expect(result.unreadableDirCount, 0, reason: '库根算整库失败，不是「部分读不了」');
    });

    test('其它 I/O 错误把原始信息带出来', () {
      final String library = '${root.path}${Platform.pathSeparator}怪库';
      Directory(library).createSync();
      failListing('怪库', 32);

      final LibraryScanResult result = scanLibrary(library).libraries.single;

      expect(result.ok, isFalse);
      expect(result.error, contains('读不了这个目录'));
    });

    test('Thumbs 读不了时封面为空，但入口照常收录', () {
      writeFile('坏封面/作品/Thumbs/Cover.jpg');
      writeFile('坏封面/作品/作品 [01].mp4');
      failListing('Thumbs');

      final LibraryScanResult result = scanLibrary(
        '${root.path}${Platform.pathSeparator}坏封面',
      ).libraries.single;

      final MediaEntry entry = result.entries.single;
      expect(entry.covers, isEmpty);
      expect(entry.episodes.length, 1);
      expect(result.unreadableDirs.single.kind, ScanIssueKind.permissionDenied);
    });

    test('扫到一半被打断时，已攒的入口与诊断一起带出来', () {
      // 扫到一半中断 (此处用 stat 抛 FileSystemException 模拟意外 I/O 失败)
      // 时，旧实现只带 entries 与 error：指纹表与「跳过 / 读不了」全回落空值，
      // 下一轮重扫于是丢掉增量信息，界面上那些入口像是凭空消失。
      writeFile('半途/A 入口/Thumbs/Cover.jpg');
      writeFile('半途/A 入口/A 入口 [01].mp4');
      writeFile('半途/B 散装/B 散装 [01].mp4');
      writeFile('半途/Z 入口/Thumbs/Cover.jpg');
      writeFile('半途/Z 入口/Z 入口 [01].mp4');

      final String library = '${root.path}${Platform.pathSeparator}半途';
      final String breaking = '$library${Platform.pathSeparator}Z 入口';

      // 列举顺序决定走到哪一步才炸：这里按名字排序，保证 A、B 先被扫完。
      final List<FileSystemEntity> Function(Directory) fallback =
          LibraryScanner.listDirectory;
      LibraryScanner.debugSetDirectoryLister((Directory dir) {
        final List<FileSystemEntity> children = fallback(dir);
        children.sort(
          (FileSystemEntity a, FileSystemEntity b) =>
              a.path.toLowerCase().compareTo(b.path.toLowerCase()),
        );
        return children;
      });
      addTearDown(() => LibraryScanner.debugSetDirectoryLister(null));

      final FileStat? Function(FileSystemEntity) defaultStat =
          LibraryScanner.statEntity;
      LibraryScanner.debugSetStatReader((FileSystemEntity entity) {
        if (entity.path == breaking) {
          throw FileSystemException('读不了', entity.path, OSError('I/O', 5));
        }
        return defaultStat(entity);
      });
      addTearDown(() => LibraryScanner.debugSetStatReader(null));

      final LibraryScanResult result = scanLibrary(library).libraries.single;

      expect(result.ok, isFalse, reason: '中途失败要让用户知道这一轮不完整');
      expect(result.error, contains('扫描中断'));
      expect(result.entries.single.folderName, 'A 入口');
      expect(result.skippedVideoDirCount, 1, reason: '已攒下的「未收录」计数不许清零');
      expect(result.skippedVideoDirs.single, endsWith('B 散装'));
      expect(
        result.entryFingerprints.keys.single,
        endsWith('A 入口'),
        reason: '已攒下的指纹不许丢，否则下一轮重扫全部重解析',
      );
    });

    test('读不了的样本封顶但计数给全', () {
      final int total = LibraryScanner.maxUnreadableDirSamples + 5;
      for (int i = 1; i <= total; i++) {
        Directory(
          '${root.path}${Platform.pathSeparator}坏库'
          '${Platform.pathSeparator}坏 $i',
        ).createSync(recursive: true);
      }
      final List<FileSystemEntity> Function(Directory) fallback =
          LibraryScanner.listDirectory;
      LibraryScanner.debugSetDirectoryLister((Directory dir) {
        if (baseNameOf(dir.path).startsWith('坏 ')) {
          throw FileSystemException(
            'Cannot open directory',
            dir.path,
            OSError('Permission denied', 5),
          );
        }
        return fallback(dir);
      });

      final LibraryScanResult result = scanLibrary(
        '${root.path}${Platform.pathSeparator}坏库',
      ).libraries.single;

      expect(result.unreadableDirCount, total);
      expect(
        result.unreadableDirs.length,
        LibraryScanner.maxUnreadableDirSamples,
      );
    });

    test('错误码按平台分表：Windows 的 1 / 13 不是权限问题', () {
      // 两端码表不能合并：Windows 上 1 是 ERROR_INVALID_FUNCTION、13 是
      // ERROR_INVALID_DATA，把用户引去开「所有文件访问」白转一圈。
      AppPlatform.debugSetAndroid(false);
      addTearDown(() => AppPlatform.debugSetAndroid(null));
      expect(ScanIssueKind.fromOsErrorCode(5), ScanIssueKind.permissionDenied);
      expect(ScanIssueKind.fromOsErrorCode(1), ScanIssueKind.other);
      expect(ScanIssueKind.fromOsErrorCode(13), ScanIssueKind.other);
      expect(ScanIssueKind.fromOsErrorCode(2), ScanIssueKind.notFound);
      expect(ScanIssueKind.fromOsErrorCode(3), ScanIssueKind.notFound);
      expect(ScanIssueKind.fromOsErrorCode(32), ScanIssueKind.other);
      expect(ScanIssueKind.fromOsErrorCode(null), ScanIssueKind.other);
      expect(
        ScanIssueKind.fromException(
          const FileSystemException('x', r'D:', OSError('denied', 5)),
        ),
        ScanIssueKind.permissionDenied,
      );

      // POSIX (Android)：EPERM 1 与 EACCES 13 才是权限不足。
      AppPlatform.debugSetAndroid(true);
      expect(ScanIssueKind.fromOsErrorCode(1), ScanIssueKind.permissionDenied);
      expect(ScanIssueKind.fromOsErrorCode(13), ScanIssueKind.permissionDenied);
      expect(ScanIssueKind.fromOsErrorCode(5), ScanIssueKind.other);
      expect(ScanIssueKind.fromOsErrorCode(2), ScanIssueKind.notFound);
      expect(
        ScanIssueKind.fromException(
          const FileSystemException('x', '/a', OSError('denied', 13)),
        ),
        ScanIssueKind.permissionDenied,
      );
    });
  });
}
