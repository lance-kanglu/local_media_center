import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/library_scanner.dart';

/// 增量扫描：入口指纹没变就复用旧解析结果，变了才重解析。
///
/// 指纹覆盖解析语义范围 (入口直下文件、下探一层、Thumbs 直下、入口目录 mtime)；
/// 解析上下文 (标签名单 / 命名判据) 一变整份作废。这里守「复用判定」这层逻辑，
/// 用真实的临时目录树跑 [LibraryScanner.scanSync]。
void main() {
  late Directory sandbox;
  late Directory library;

  const String avc =
      '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][BDRip 1080p AVC-8bit AAC][zh-Hans]';
  const String other = '[2019.01] 别的作品 [SomeGroup][BDRip 1080p AVC-8bit AAC]';

  void writeFile(String relativePath, List<int> bytes) {
    final File file = File(
      '${library.path}${Platform.pathSeparator}$relativePath',
    );
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  void writeEntry(
    String dir, {
    List<String> episodes = const <String>['ep [01].mp4'],
  }) {
    writeFile(
      '$dir${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
      <int>[0],
    );
    for (final String episode in episodes) {
      writeFile('$dir${Platform.pathSeparator}$episode', <int>[0]);
    }
  }

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('lmc_incr_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  ScanReport scan({ScanReport? previous, TagKnowledge? knowledge}) {
    return LibraryScanner.scanSync(
      <LibraryConfig>[LibraryConfig(path: library.path)],
      previous: previous,
      knowledge: knowledge,
    );
  }

  test('指纹没变的入口整条复用，变了的入口重解析', () {
    writeEntry(avc);
    writeEntry(other);
    final ScanReport first = scan();
    expect(first.reusedEntryCount, 0);
    // 首次扫描一个都没复用，两个入口都算「新增」。
    expect(first.newEntryCount, 2);
    expect(first.libraries.single.entries, hasLength(2));
    expect(first.libraries.single.entryFingerprints, hasLength(2));

    // 全部没变：全部复用，连解析产物都应是同一份内容，新增入口为 0。
    final ScanReport second = scan(previous: first);
    expect(second.reusedEntryCount, 2);
    expect(second.newEntryCount, 0);
    for (int i = 0; i < 2; i++) {
      expect(
        second.libraries.single.entries[i].toJson(),
        first.libraries.single.entries[i].toJson(),
      );
    }

    // 给一部加一集：只有它重解析，另一部照旧复用 —— 于是「新增」只有一个。
    writeFile('$other${Platform.pathSeparator}ep [02].mp4', <int>[0]);
    final ScanReport third = scan(previous: second);
    expect(third.reusedEntryCount, 1);
    expect(third.newEntryCount, 1);
    final MediaEntry changed = third.libraries.single.entries.firstWhere(
      (MediaEntry e) => e.dirPath.contains('别的作品'),
    );
    expect(changed.episodes, hasLength(2));
  });

  test('增量结果仍按目录名排序 (命中项插回应有位置)', () {
    // 命中项由主 isolate 用上次的对象补回，新解析的这批在 isolate 里排过 ——
    // 两边必须按同一个键归并，否则「只改中间那一部」会让墙上的顺序乱掉。
    // 这里把库根的枚举顺序反过来，制造「命中项的枚举顺序 ≠ 目录名顺序」：
    // 直接按枚举顺序拼回去的实现会在这里露馅。
    const String a = '作品 A [组]';
    const String b = '作品 B [组]';
    const String c = '作品 C [组]';
    writeEntry(a);
    writeEntry(b);
    writeEntry(c);
    final ScanReport first = scan();
    expect(first.libraries.single.entries, hasLength(3));

    final List<FileSystemEntity> Function(Directory) fallback =
        LibraryScanner.listDirectory;
    LibraryScanner.debugSetDirectoryLister((Directory dir) {
      final List<FileSystemEntity> children = fallback(dir);
      return dir.path == library.path ? children.reversed.toList() : children;
    });
    addTearDown(() => LibraryScanner.debugSetDirectoryLister(null));

    writeFile('$b${Platform.pathSeparator}ep [02].mp4', <int>[0]);
    final ScanReport second = scan(previous: first);
    expect(second.reusedEntryCount, 2);
    expect(
      second.libraries.single.entries
          .map((MediaEntry entry) => entry.folderName)
          .toList(),
      <String>[a, b, c],
    );
  });

  test('删除的入口不残留，新增的入口被解析', () {
    writeEntry(avc);
    final ScanReport first = scan();
    expect(first.libraries.single.entries, hasLength(1));

    // 换一部作品：旧的整个目录删掉，新的建起来。
    Directory('${library.path}${Platform.pathSeparator}$avc')
        .deleteSync(recursive: true);
    writeEntry(other);

    final ScanReport second = scan(previous: first);
    expect(second.libraries.single.entries, hasLength(1));
    expect(second.libraries.single.entries.single.dirPath, contains('别的作品'));
    // 新入口没有指纹可命中，只有删掉的那条本来会「复用」—— 不该发生。
    expect(second.reusedEntryCount, 0);
    // 换掉的那个入口要重新解析，对用户就是「1 个新增入口」。
    expect(second.newEntryCount, 1);
  });

  test('语义范围内改文件名 / 大小 / mtime 都换指纹；范围外不动指纹', () {
    writeEntry(avc, episodes: <String>['ep [01].mp4']);
    final ScanReport first = scan();
    final String fingerprint =
        first.libraries.single.entryFingerprints.values.single;
    String fingerprintAfter(void Function() change) {
      change();
      return LibraryScanner.fingerprintOf(
        Directory('${library.path}${Platform.pathSeparator}$avc'),
      );
    }

    // 改名 / 追加字节 (大小变) / 重写 (mtime 变) 都换指纹。
    expect(
      fingerprintAfter(
        () =>
            File(
              '${library.path}${Platform.pathSeparator}$avc'
              '${Platform.pathSeparator}ep [01].mp4',
            ).renameSync(
              '${library.path}${Platform.pathSeparator}$avc'
              '${Platform.pathSeparator}ep [02].mp4',
            ),
      ),
      isNot(fingerprint),
    );
    writeEntry(avc, episodes: <String>['ep [01].mp4']);
    expect(
      fingerprintAfter(
        () => File(
          '${library.path}${Platform.pathSeparator}$avc'
          '${Platform.pathSeparator}ep [01].mp4',
        ).writeAsBytesSync(<int>[0, 1, 2, 3]),
      ),
      isNot(fingerprint),
    );

    // 范围外的动静 (下探一层**再往下**的目录) 不换指纹：解析根本不读它。
    // 深层结构要先建好再取基准 —— 在入口下新建子目录会动入口目录自己的 mtime
    // (它进 MediaEntry.modifiedAt，指纹含它是对的)，只有既有深层里的增删才叫范围外。
    writeFile(
      '$avc${Platform.pathSeparator}深层${Platform.pathSeparator}'
      '更深${Platform.pathSeparator}占位.txt',
      <int>[0],
    );
    final String stable = LibraryScanner.fingerprintOf(
      Directory('${library.path}${Platform.pathSeparator}$avc'),
    );
    writeFile(
      '$avc${Platform.pathSeparator}深层${Platform.pathSeparator}'
      '更深${Platform.pathSeparator}无关.txt',
      <int>[0],
    );
    expect(
      LibraryScanner.fingerprintOf(
        Directory('${library.path}${Platform.pathSeparator}$avc'),
      ),
      stable,
    );
  });

  test('入口路径带尾部分隔符时指纹不变 (相对名不多截一个字符)', () {
    writeEntry(avc, episodes: <String>['ep [01].mp4']);
    final String plain = LibraryScanner.fingerprintOf(
      Directory('${library.path}${Platform.pathSeparator}$avc'),
    );
    final String trailing = LibraryScanner.fingerprintOf(
      Directory(
        '${library.path}${Platform.pathSeparator}$avc${Platform.pathSeparator}',
      ),
    );
    expect(trailing, plain);
  });

  test('解析上下文变了整份作废，即使指纹没变也不复用', () {
    writeEntry(avc);
    final ScanReport first = scan();
    expect(first.reusedEntryCount, 0);

    // 名单换了 (哪怕结果碰巧一样)：解析上下文指纹不同，previous 直接被拒。
    const TagKnowledge knowledge = TagKnowledge(studios: <String>['TRIGGER']);
    final ScanReport second = scan(previous: first, knowledge: knowledge);
    expect(second.reusedEntryCount, 0);
    // 上下文没再变时，新结果立刻又可以复用了。
    final ScanReport third = scan(previous: second, knowledge: knowledge);
    expect(third.reusedEntryCount, 1);
  });

  test('旧缓存没有指纹的入口不算可复用，缓存字段能往返', () {
    writeEntry(avc);
    final ScanReport first = scan();
    final Map<String, dynamic> json = first.toJson();
    final ScanReport roundTrip = ScanReport.fromJson(json)!;
    expect(roundTrip.parseContext, first.parseContext);
    expect(
      roundTrip.libraries.single.entryFingerprints,
      first.libraries.single.entryFingerprints,
    );

    // 抹掉指纹模拟更早版本的缓存：该入口不该被复用。
    final Map<String, dynamic> stripped = Map<String, dynamic>.from(json)
      ..['libraries'] = <Object?>[
        <String, dynamic>{
          'library': LibraryConfig(path: library.path).toJson(),
          'entries': <Map<String, dynamic>>[
            for (final dynamic e in first.libraries.single.entries)
              (e as MediaEntry).toJson(),
          ],
          'entryFingerprints': <String, String>{},
        },
      ];
    final ScanReport oldCache = ScanReport.fromJson(stripped)!;
    expect(scan(previous: oldCache).reusedEntryCount, 0);
  });
}
