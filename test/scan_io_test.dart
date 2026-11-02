import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/services/library_scanner.dart';

/// 扫描的 I/O 次数不变量。
///
/// 之前同一个入口目录被列 3 次 (walk / 指纹 / 收集)，`Thumbs` 2 次，下探一层的
/// 子目录 2 次，每个视频 stat 2 次 (指纹 + 取大小)，入口目录 stat 2 次
/// (指纹 + 取 mtime)。现在一次列举把所有元数据收进 `_EntrySnapshot`，
/// 指纹退化成纯计算 —— 这批用例就是钉这个的：换一个计数的列举 / stat 包装，
/// 断言每个路径只被碰给定的次数。
void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lmc_io_');
  });

  tearDown(() {
    LibraryScanner.debugSetDirectoryLister(null);
    LibraryScanner.debugSetStatReader(null);
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  String at(String relative) =>
      <String>[root.path, ...relative.split('/')].join(Platform.pathSeparator);

  void writeFile(String relative) {
    final File file = File(at(relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('x');
  }

  /// 装好计数的列举 / stat 包装，返回两张「路径 → 次数」的表。
  ({Map<String, int> lists, Map<String, int> stats}) countIo() {
    final Map<String, int> lists = <String, int>{};
    final Map<String, int> stats = <String, int>{};

    final List<FileSystemEntity> Function(Directory) list =
        LibraryScanner.listDirectory;
    LibraryScanner.debugSetDirectoryLister((Directory dir) {
      final String name = baseNameOf(dir.path);
      lists[name] = (lists[name] ?? 0) + 1;
      return list(dir);
    });

    final FileStat? Function(FileSystemEntity) stat = LibraryScanner.statEntity;
    LibraryScanner.debugSetStatReader((FileSystemEntity entity) {
      final String name = baseNameOf(entity.path);
      stats[name] = (stats[name] ?? 0) + 1;
      return stat(entity);
    });

    return (lists: lists, stats: stats);
  }

  ScanReport scan({ScanReport? previous}) {
    return LibraryScanner.scanSync(<LibraryConfig>[
      LibraryConfig(path: at('动画')),
    ], previous: previous);
  }

  void writeEntry() {
    writeFile('动画/作品 [2020.01]/Thumbs/Cover.jpg');
    writeFile('动画/作品 [2020.01]/Thumbs/Cover 02.jpg');
    writeFile('动画/作品 [2020.01]/作品 [2101].mkv');
    writeFile('动画/作品 [2020.01]/作品 [02].mkv');
    writeFile('动画/作品 [2020.01]/Subs/作品 [02].ass');
  }

  test('一个入口只列一次目录、每个文件只 stat 一次', () {
    writeEntry();
    final ({Map<String, int> lists, Map<String, int> stats}) io = countIo();

    final ScanReport report = scan();

    expect(report.libraries.single.entries, hasLength(1));
    // 枚举次数：库根 1 次，入口 1 次，Thumbs 1 次，下探一层 1 次。
    expect(io.lists, <String, int>{
      '动画': 1,
      '作品 [2020.01]': 1,
      'Thumbs': 1,
      'Subs': 1,
    });
    // stat 次数：入口目录 1 次，每个文件 1 次 (不再为「取大小」再 stat 一遍)。
    expect(io.stats, <String, int>{
      '作品 [2020.01]': 1,
      '作品 [2101].mkv': 1,
      '作品 [02].mkv': 1,
      'Cover.jpg': 1,
      'Cover 02.jpg': 1,
      '作品 [02].ass': 1,
    });
  });

  test('增量重扫命中时 I/O 与首扫一样，不多也不少', () {
    writeEntry();
    final ScanReport first = scan();

    final ({Map<String, int> lists, Map<String, int> stats}) io = countIo();
    final ScanReport second = scan(previous: first);

    expect(second.reusedEntryCount, 1);
    // 命中只省「解析 + 读图片头」，指纹要的元数据本来就得读 —— 次数不变。
    expect(io.lists, <String, int>{
      '动画': 1,
      '作品 [2020.01]': 1,
      'Thumbs': 1,
      'Subs': 1,
    });
    expect(io.stats.values.every((int count) => count == 1), isTrue);
  });

  test('扫描记下的指纹与 fingerprintOf 现算的逐字节一致', () {
    writeEntry();
    final ScanReport report = scan();

    expect(
      report.libraries.single.entryFingerprints.values.single,
      LibraryScanner.fingerprintOf(Directory(at('动画/作品 [2020.01]'))),
    );
  });

  test('isolate 版扫描与同步版一致，命中项跨线程回得来', () async {
    // `scanSync` 跑在本进程，`scan` 把活儿送进 isolate：命中项只回 key、
    // 由主 isolate 拿上次的对象补齐 —— 这条链路只有 `scan` 走得到。
    writeEntry();
    final List<LibraryConfig> libraries = <LibraryConfig>[
      LibraryConfig(path: at('动画')),
    ];

    final ScanReport first = await LibraryScanner.scan(libraries);
    expect(first.libraries.single.entries, hasLength(1));
    expect(first.libraries.single.entryFingerprints, hasLength(1));

    final ScanReport second = await LibraryScanner.scan(
      libraries,
      previous: first,
    );
    expect(second.reusedEntryCount, 1);
    expect(
      second.libraries.single.entries.single.toJson(),
      first.libraries.single.entries.single.toJson(),
    );
  });
}
