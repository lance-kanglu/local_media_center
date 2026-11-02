import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/services/library_scanner.dart';

/// 符号链接 / 目录联接 (Windows)。
///
/// 背景：`LibraryScanner` 列举目录用 `listSync(followLinks: false)`，联接在它眼里
/// 是 `Link`，而扫描的判断只认 `Directory` / `File`。于是「`Thumbs` 是联接」的整部
/// 作品会从墙上消失，首页还会误报「这些目录缺少直接的 Thumbs 文件夹」；
/// 「入口目录是联接」时连跳过计数都没有。
///
/// 这批用例只能靠在真文件系统上 `mklink /J` 造联接：
/// [LibraryScanner.debugSetDirectoryLister] 换出来的实体是内存对象，没有「真实
/// 路径」可言，测不了断环，也测不了「目标被移走」。目录联接 (`/J`) 不需要管理员
/// 权限 (符号链接 `/D` 才要)，所以能直接进测试。
void main() {
  late Directory root;

  /// 造过的联接路径，拆除时先单独删 —— 目录联接指向的目标可能就在同一棵树里，
  /// 交给递归删除去猜「跟不跟链接」不如自己按「先删链接、再删树」来。
  late List<String> links;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lmc_links_');
    links = <String>[];
  });

  tearDown(() {
    for (final String link in links.reversed) {
      try {
        if (Link(link).existsSync()) {
          Link(link).deleteSync();
        }
      } on FileSystemException {
        // 拆不掉就算了：整个临时目录随后还会被递归删掉。
      }
    }
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  String at(String relative) {
    final String separator = Platform.pathSeparator;
    return '${root.path}$separator'
        '${relative.replaceAll('/', separator)}';
  }

  void makeDir(String relative) {
    Directory(at(relative)).createSync(recursive: true);
  }

  void writeFile(String relative) {
    final File file = File(at(relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('x');
  }

  /// 造一个目录联接。目标必须已经存在。
  void makeJunction(String link, String target) {
    makeDir(link.substring(0, link.lastIndexOf('/')));
    final ProcessResult result = Process.runSync('cmd', <String>[
      '/c',
      'mklink',
      '/J',
      at(link),
      at(target),
    ]);
    expect(
      result.exitCode,
      0,
      reason: 'mklink /J 失败：${result.stdout}${result.stderr}',
    );
    links.add(at(link));
  }

  LibraryScanResult scanLibrary(String relative) {
    return LibraryScanner.scanSync(<LibraryConfig>[
      LibraryConfig(path: at(relative)),
    ]).libraries.single;
  }

  group('目录联接', () {
    test('入口目录是联接时照常收录，且不误报缺少 Thumbs', () {
      writeFile('正本/作品/Thumbs/Cover.jpg');
      writeFile('正本/作品/作品 [01].mp4');
      makeDir('库');
      makeJunction('库/作品', '正本/作品');

      final LibraryScanResult result = scanLibrary('库');

      expect(result.ok, isTrue);
      expect(result.entries, hasLength(1));
      final MediaEntry entry = result.entries.single;
      expect(entry.folderName, '作品');
      expect(entry.episodes, hasLength(1));
      expect(entry.covers, hasLength(1));
      // 误报的来源：入口目录没被认出来时，它会被算成「有视频但缺 Thumbs」。
      expect(result.skippedVideoDirCount, 0);
      expect(result.unreadableDirCount, 0);
    });

    test('Thumbs 是联接时封面照常找到', () {
      writeFile('正本/封面/Cover.jpg');
      makeDir('库/作品');
      writeFile('库/作品/作品 [01].mp4');
      makeJunction('库/作品/Thumbs', '正本/封面');

      final LibraryScanResult result = scanLibrary('库');

      final MediaEntry entry = result.entries.single;
      expect(entry.covers, hasLength(1));
      expect(entry.covers.single.path, endsWith('Cover.jpg'));
      expect(entry.episodes, hasLength(1));
      expect(result.unreadableDirCount, 0);
    });

    test('入口下的子目录是联接时，里面的集数不丢', () {
      writeFile('正本/SP/作品 SP [02].mkv');
      writeFile('库/作品/Thumbs/Cover.jpg');
      writeFile('库/作品/作品 [01].mkv');
      makeJunction('库/作品/SP', '正本/SP');

      final LibraryScanResult result = scanLibrary('库');

      final List<MediaEpisode> episodes = result.entries.single.episodes;
      expect(
        episodes.map((MediaEpisode episode) => episode.number).toList(),
        <String>['01', '02'],
      );
    });

    test('同一个真实目录挂两条链接时两边都收录', () {
      writeFile('正本/作品/Thumbs/Cover.jpg');
      writeFile('正本/作品/作品 [01].mp4');
      makeDir('库');
      makeJunction('库/甲', '正本/作品');
      makeJunction('库/乙', '正本/作品');

      final LibraryScanResult result = scanLibrary('库');

      // 断环用的是「下探栈」而不是全局集合：只有指回祖先才是环，两条并列的
      // 链接各是一条独立的分支，都该出现在墙上。
      expect(
        result.entries.map((MediaEntry entry) => entry.folderName).toSet(),
        <String>{'甲', '乙'},
      );
    });

    test('联接指回祖先时立刻断掉，不等 maxDepth 兜底', () {
      writeFile('库/作品/Thumbs/Cover.jpg');
      writeFile('库/作品/作品 [01].mkv');
      // 作品旁的子目录里挂一个指回自己的联接：这一步没断就会 作品/回环/回环/…
      // 一直列到 maxDepth (8 层) 才停。
      makeJunction('库/作品/回环', '库');

      final LibraryScanResult result = scanLibrary('库');

      expect(result.entries.single.episodes, hasLength(1));
      // 库根 + 作品两层；环那一条在进栈时就被放弃，不计数。
      expect(result.scannedDirectories, 2);
      expect(result.unreadableDirCount, 0);
    });

    test('链接目标被移走时记一笔读不了，不静默跳过', () {
      writeFile('库/作品/Thumbs/Cover.jpg');
      writeFile('库/作品/作品 [01].mkv');
      writeFile('正本/挂掉的/Cover.jpg');
      makeJunction('库/作品/挂掉的', '正本/挂掉的');
      // 只删目标，链接留着 —— 它随即变成一个悬空联接。
      Directory(at('正本/挂掉的')).deleteSync(recursive: true);

      final LibraryScanResult result = scanLibrary('库');

      expect(result.ok, isTrue);
      expect(result.entries.single.folderName, '作品');
      expect(result.unreadableDirCount, 1);
      expect(result.unreadableDirs.single.path, endsWith('挂掉的'));
      // 悬空联接由 `resolveSymbolicLinksSync` 抛错 (系统自己说「找不到」)，
      // 类别归到「不存在」，用户照着提示去修链接即可。
      expect(result.unreadableDirs.single.kind, ScanIssueKind.notFound);
    });
  }, skip: Platform.isWindows ? null : 'Windows 专有：目录联接要 mklink /J 才造得出来');
}
