import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_cover.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/state/library_controller.dart';
import 'package:local_media_center/state/settings_controller.dart';

import 'test_helpers.dart';

/// 扫描缓存的两端：文件格式要能完整往返、指纹不对要作废；
/// 时序上要「先出缓存墙，扫完再整份替换」。
void main() {
  MediaEntry sampleEntry() => MediaEntry(
    dirPath: r'D:\media\[1995.10] 新世纪福音战士',
    meta: const MediaMeta(
      folderName: '[1995.10] 新世纪福音战士',
      title: '新世纪福音战士',
      year: 1995,
      month: 10,
      tags: <MediaTag>[
        MediaTag(text: 'GAINAX', kind: TagKind.studio),
        MediaTag(text: 'BDRip 1080p', kind: TagKind.spec),
      ],
    ),
    covers: const <MediaCover>[
      MediaCover(path: r'D:\media\...\Thumbs\Cover 01.jpg', aspectRatio: 2 / 3),
      MediaCover(path: r'D:\media\...\Thumbs\Cover 02.jpg'),
    ],
    episodes: <MediaEpisode>[
      const MediaEpisode(
        path: r'D:\media\...\[01].mkv',
        fileName: '[01].mkv',
        displayName: '[01]',
        number: '01',
        numberValue: 1,
        marks: <String>['OVA'],
        sizeBytes: 1024,
      ),
      MediaEpisode(
        path: r'D:\media\...\[02].mkv',
        fileName: '[02].mkv',
        displayName: '[02]',
        episodeTitle: '八尺大人',
        number: '02',
        numberValue: 2,
        sizeBytes: 2048,
      ),
    ],
    modifiedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    subtitleDirs: const <String>['Subs'],
  );

  ScanReport sampleReport() => ScanReport(
    libraries: <LibraryScanResult>[
      LibraryScanResult(
        library: const LibraryConfig(path: r'D:\media', customName: '番剧库'),
        entries: <MediaEntry>[sampleEntry()],
        scannedDirectories: 12,
        skippedVideoDirCount: 2,
        skippedVideoDirs: <String>[r'D:\media\散装', r'D:\media\另一处'],
        unreadableDirCount: 1,
        unreadableDirs: const <ScanIssue>[
          ScanIssue(
            path: r'D:\media\锁着的',
            kind: ScanIssueKind.permissionDenied,
          ),
        ],
        tooDeepDirCount: 2,
        tooDeepDirs: const <String>[r'D:\media\太深的\一层\二层'],
        reusedEntryCount: 1,
      ),
      const LibraryScanResult(
        library: LibraryConfig(path: r'E:\备份'),
        entries: <MediaEntry>[],
        error: '目录不存在或不可访问',
      ),
    ],
    elapsed: const Duration(milliseconds: 345),
  );

  group('FileScanCacheStore', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('lmc_scan_cache_');
    });

    tearDown(() {
      if (sandbox.existsSync()) {
        sandbox.deleteSync(recursive: true);
      }
    });

    FileScanCacheStore store() =>
        FileScanCacheStore(overrideDirectory: sandbox);

    test('存进去的报告能完整读回来', () async {
      final ScanReport report = sampleReport();
      await store().save('指纹', report);
      final ScanReport? loaded = await store().load('指纹');

      expect(loaded, isNotNull);
      expect(loaded!.toJson(), report.toJson());
      expect(loaded.elapsed, const Duration(milliseconds: 345));
      expect(loaded.libraries.first.entries.first.meta.year, 1995);
      expect(
        loaded.libraries.first.entries.first.episodes[1].episodeTitle,
        '八尺大人',
      );
      expect(loaded.libraries.first.skippedVideoDirCount, 2);
      expect(loaded.libraries.first.unreadableDirCount, 1);
      // 复用数漏了往返的话，冷启动期间「新增入口」会虚报成入口总数。
      expect(loaded.libraries.first.reusedEntryCount, 1);
      // 「过深未扫」也是诊断的一部分：漏了往返，重启后那句提示就消失了。
      expect(loaded.libraries.first.tooDeepDirCount, 2);
      expect(loaded.libraries.first.tooDeepDirs.single, endsWith('二层'));
      expect(loaded.reusedEntryCount, 1);
      expect(loaded.newEntryCount, 0);
      expect(
        loaded.libraries.first.unreadableDirs.single.kind,
        ScanIssueKind.permissionDenied,
      );
      expect(
        loaded.libraries.first.unreadableDirs.single.path,
        r'D:\media\锁着的',
      );
      expect(loaded.libraries[1].error, '目录不存在或不可访问');
    });

    test('指纹对不上时当没有缓存', () async {
      await store().save('指纹 A', sampleReport());
      expect(await store().load('指纹 B'), isNull);
    });

    test('没有缓存文件时返回 null', () async {
      expect(await store().load('指纹'), isNull);
    });

    test('缓存文件损坏时返回 null 而不是抛异常', () async {
      final File file = store().resolveFile();
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('这不是 JSON');
      expect(await store().load('指纹'), isNull);

      file.writeAsStringSync(jsonEncode(<String, dynamic>{'version': 99}));
      expect(await store().load('指纹'), isNull);
    });

    test('一条字段写坏只丢那一条，不整份作废', () async {
      await store().save('指纹', sampleReport());
      final File file = store().resolveFile();
      final Map<String, dynamic> json =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final Map<String, dynamic> report =
          json['report'] as Map<String, dynamic>;
      // 手改缓存 (或旧版本写下的形态)：计数写成字符串、某个入口没有路径。
      // 裸 `as num?` / `as String?` 会把 TypeError 抛到 load 的 catch 里，
      // 整份缓存作废 → 冷启动全量重解析。坏的字段现在各自退回落值。
      report['elapsedMs'] = '345';
      final List<Object?> libraries = report['libraries'] as List<Object?>;
      final Map<String, dynamic> first =
          libraries.first as Map<String, dynamic>;
      first['scannedDirectories'] = '12';
      first['skippedVideoDirs'] = 7;
      (first['entries'] as List<Object?>).add(<String, dynamic>{'dirPath': 17});
      file.writeAsStringSync(jsonEncode(json));

      final ScanReport? loaded = await store().load('指纹');

      expect(loaded, isNotNull, reason: '一个坏字段不该让整份缓存作废');
      expect(loaded!.elapsed, Duration.zero);
      expect(loaded.libraries, hasLength(2));
      expect(loaded.libraries.first.scannedDirectories, 0);
      expect(loaded.libraries.first.skippedVideoDirs, isEmpty);
      // 坏的那条入口被跳过，好的那条照常带着分集与封面。
      expect(loaded.libraries.first.entries, hasLength(1));
      expect(loaded.libraries.first.entries.first.episodes, hasLength(2));
      expect(loaded.libraries.first.entries.first.meta.year, 1995);
    });

    test('读写不留下临时文件', () async {
      await store().save('指纹', sampleReport());
      expect(store().resolveFile().existsSync(), isTrue);
      expect(File('${store().resolveFile().path}.tmp').existsSync(), isFalse);
    });

    test('缓存目录建不出来时 save 不抛异常', () async {
      // 把缓存目录的位置占成一个文件：create 必失败。这个异常以前直抛给调用方。
      final File occupied = File('${sandbox.path}/blocked')
        ..writeAsStringSync('x');
      final FileScanCacheStore broken = FileScanCacheStore(
        overrideDirectory: Directory(occupied.path),
      );

      await expectLater(broken.save('指纹', sampleReport()), completes);
    });
  });

  group('LibraryController 两段式', () {
    Future<LibraryController> controller({
      required ScanCacheStore cache,
      required LibraryScanHandler scan,
      AppSettings? settings,
    }) async {
      final SettingsController config = SettingsController(
        store: InMemorySettingsStore(
          settings ??
              const AppSettings(
                libraries: <LibraryConfig>[LibraryConfig(path: r'D:\media')],
              ),
        ),
      );
      // 配置先落定：控制器只认加载过的配置，否则媒体库清单是空的。
      await config.load();
      return LibraryController(config, scanHandler: scan, cacheStore: cache);
    }

    test('loadCache 只出墙不扫描', () async {
      final InMemoryScanCacheStore cache = InMemoryScanCacheStore();
      bool scanned = false;
      final LibraryController library = await controller(
        cache: cache,
        scan:
            (
              List<LibraryConfig> libraries, {
              void Function(int index, LibraryScanResult result)? onProgress,
              TagKnowledge? knowledge,
              NamingRules? rules,
              ScanReport? previous,
            }) async {
              scanned = true;
              return ScanReport(
                libraries: const <LibraryScanResult>[],
                elapsed: Duration.zero,
              );
            },
      );
      cache.cached = sampleReport();
      cache.cachedContext = library.cacheContext();

      expect(await library.loadCache(), isTrue);
      expect(library.totalEntryCount, 1);
      expect(scanned, isFalse);
    });

    test('缓存写不进去时，已扫完的结果照常上墙、不报「扫描失败」', () async {
      final Directory sandbox = Directory.systemTemp.createTempSync(
        'lmc_cache_blocked_',
      );
      addTearDown(() {
        if (sandbox.existsSync()) {
          sandbox.deleteSync(recursive: true);
        }
      });
      final File occupied = File('${sandbox.path}/blocked')
        ..writeAsStringSync('x');

      final LibraryController library = await controller(
        cache: FileScanCacheStore(overrideDirectory: Directory(occupied.path)),
        scan: (
          List<LibraryConfig> libraries, {
          void Function(int index, LibraryScanResult result)? onProgress,
          TagKnowledge? knowledge,
          NamingRules? rules,
          ScanReport? previous,
        }) async => sampleReport(),
      );

      await library.rescan();

      expect(library.totalEntryCount, 1);
      expect(
        library.scanError,
        isNot(contains('扫描失败')),
        reason: '缓存写不进去不等于扫描失败',
      );
      // 诊断汇总在落缓存之后才拼：以前这一步被异常跳过，用户只看到一句「扫描失败」。
      expect(library.scanError, contains('读不了'));
      expect(library.scanning, isFalse);
    });

    test('rescan 用新结果整份替换并落缓存', () async {
      final InMemoryScanCacheStore cache = InMemoryScanCacheStore();
      final LibraryController library = await controller(
        cache: cache,
        scan: (
          List<LibraryConfig> libraries, {
          void Function(int index, LibraryScanResult result)? onProgress,
          TagKnowledge? knowledge,
          NamingRules? rules,
          ScanReport? previous,
        }) async => sampleReport(),
      );

      await library.rescan();

      expect(library.totalEntryCount, 1);
      expect(cache.saveCount, 1);
      expect(cache.lastSavedContext, library.cacheContext());
      // 落盘后再 loadCache 要能读回同一份。
      expect(await library.loadCache(), isTrue);
    });

    test('标签名单或命名判据变了，缓存就不作数', () async {
      final InMemoryScanCacheStore cache = InMemoryScanCacheStore();
      final LibraryController library = await controller(
        cache: cache,
        scan:
            (
              List<LibraryConfig> libraries, {
              void Function(int index, LibraryScanResult result)? onProgress,
              TagKnowledge? knowledge,
              NamingRules? rules,
              ScanReport? previous,
            }) async => ScanReport(
              libraries: const <LibraryScanResult>[],
              elapsed: Duration.zero,
            ),
      );
      cache.cached = sampleReport();
      cache.cachedContext = library.cacheContext();

      // 同一份名单：认。
      expect(await library.loadCache(), isTrue);

      // 改了命名判据：解析结果会不同，缓存作废。
      cache.cachedContext = jsonEncode(<String, dynamic>{'旧': '指纹'});
      expect(await library.loadCache(), isFalse);
    });
  });

  group('启动次序', () {
    test('bootstrap 先出缓存墙，再扫描、最后落缓存', () async {
      final List<String> order = <String>[];
      final InMemoryScanCacheStore inner = InMemoryScanCacheStore();
      final AppState state = testAppState(
        store: InMemorySettingsStore(
          const AppSettings(
            libraries: <LibraryConfig>[LibraryConfig(path: r'D:\media')],
          ),
        ),
        cacheStore: _OrderLogCache(inner, order),
        mpvExecutable: null,
        scanHandler:
            (
              List<LibraryConfig> libraries, {
              void Function(int index, LibraryScanResult result)? onProgress,
              TagKnowledge? knowledge,
              NamingRules? rules,
              ScanReport? previous,
            }) async {
              order.add('scan');
              return sampleReport();
            },
      );
      inner.cached = sampleReport();
      inner.cachedContext = state.library.cacheContext();

      await state.bootstrap();

      expect(order, <String>['load', 'scan', 'save']);
      expect(state.library.totalEntryCount, 1);
    });
  });
}

/// 给 [InMemoryScanCacheStore] 套一层调用日志，用来断言「load → scan → save」。
class _OrderLogCache implements ScanCacheStore {
  _OrderLogCache(this._inner, this.order);

  final ScanCacheStore _inner;
  final List<String> order;

  @override
  Future<ScanReport?> load(String context) async {
    order.add('load');
    return _inner.load(context);
  }

  @override
  Future<void> save(String context, ScanReport report) async {
    order.add('save');
    return _inner.save(context, report);
  }
}
