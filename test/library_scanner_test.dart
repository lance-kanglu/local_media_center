import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/library_scanner.dart';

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
}
