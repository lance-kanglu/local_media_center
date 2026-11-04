import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/storage_access.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_state.dart';

import 'test_helpers.dart';

/// `rescan` 的重入语义与缓存指纹口径。
///
/// 两件曾经出过的事：连点「重新扫描」两份扫描并发互相覆盖结果；缓存指纹取在
/// 扫描结束后，中途改配置就落一份「指纹与内容不配」的缓存。
/// 记下每次落缓存时用的指纹。
class _RecordingCache implements ScanCacheStore {
  _RecordingCache(this.inner);

  final InMemoryScanCacheStore inner;
  final List<String> savedContexts = <String>[];

  @override
  Future<ScanReport?> load(String context) => inner.load(context);

  @override
  Future<void> save(String context, ScanReport report) async {
    savedContexts.add(context);
    await inner.save(context, report);
  }
}

void main() {
  ScanReport emptyReport() => const ScanReport(
    libraries: <LibraryScanResult>[],
    elapsed: Duration.zero,
  );

  test('扫描进行中的后续 rescan 被忽略，不并发第二份', () async {
    final List<String> calls = <String>[];
    final Completer<void> gate = Completer<void>();
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            calls.add('scan');
            await gate.future;
            return emptyReport();
          },
    );

    await state.config.load();
    final Future<void> first = state.library.rescan();
    final Future<void> second = state.library.rescan();
    await second; // 忽略的那次立即返回，不会等第一个扫描
    expect(calls, hasLength(1), reason: '第二份并发扫描只会互相覆盖结果');

    gate.complete();
    await first;
    expect(calls, hasLength(1));
  });

  test('缓存指纹用开扫时的快照，扫描中途改配置收尾补一轮', () async {
    final List<String> calls = <String>[];
    final _RecordingCache cache = _RecordingCache(InMemoryScanCacheStore());
    // 处理器里要反过来改配置 (模拟扫描中途变更)，声明放前面。
    late AppState state;
    state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      cacheStore: cache,
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            calls.add('scan');
            if (calls.length == 1) {
              // 第一轮扫描中途改命名判据：解析上下文指纹随之改变。
              await state.config.update(
                (AppSettings current) => current.copyWith(
                  namingRules: const NamingRules(episodeNoisePattern: 'zzz'),
                ),
              );
            }
            return emptyReport();
          },
    );

    await state.config.load();
    final String contextAtStart = state.library.cacheContext();
    await state.library.rescan();

    // ① 第一轮落缓存必须配开扫时的指纹 —— 扫描结束才取指纹就会写成新配置的指纹，
    //    下次启动按它命中一份旧内容的缓存。
    expect(cache.savedContexts.first, contextAtStart);
    // ② 配置中途变过 → 收尾自动补一轮，墙不会停在过期结果上。
    expect(calls, hasLength(2));
    expect(cache.savedContexts, hasLength(2));
    expect(
      cache.savedContexts.last,
      state.library.cacheContext(),
      reason: '补的那一轮用当下的配置指纹',
    );
  });

  test('unknownTags 与 scannedTagTexts 按扫描结果记忆化，换了报告才重算', () async {
    ScanReport reportWith(List<String> tags) => ScanReport(
      libraries: <LibraryScanResult>[
        LibraryScanResult(
          library: const LibraryConfig(path: 'D:/media'),
          entries: <MediaEntry>[
            MediaEntry(
              dirPath: 'D:/media/作品',
              meta: MediaMeta(
                folderName: '作品',
                title: '作品',
                tags: <MediaTag>[
                  for (final String text in tags)
                    MediaTag(text: text, kind: TagKind.unknown),
                ],
              ),
              episodes: const <MediaEpisode>[],
            ),
          ],
        ),
      ],
      elapsed: Duration.zero,
    );

    int scans = 0;
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            scans++;
            return reportWith(
              scans == 1 ? <String>['TRIGGER'] : <String>['TRIGGER', '新标签'],
            );
          },
    );
    await state.config.load();
    await state.library.rescan();

    // 同一份扫描结果里反复取：同一份实例，既不重扫也不重排。
    expect(
      identical(state.library.unknownTags, state.library.unknownTags),
      isTrue,
    );
    final Set<String>? firstTexts = state.library.scannedTagTexts;
    expect(identical(firstTexts, state.library.scannedTagTexts), isTrue);

    // 换了报告 (实例不同) 才重算，新扫到的标签要出现。
    await state.library.rescan();
    expect(
      identical(firstTexts, state.library.scannedTagTexts),
      isFalse,
      reason: '换了报告要重算',
    );
    expect(state.library.scannedTagTexts, contains('新标签'));
    expect(state.library.unknownTags.toSet(), <String>{'TRIGGER', '新标签'});
  });

  test('扫描结果里有读不了的目录时，scanError 说清类别、数量与样本', () async {
    // 「扫完了但有目录进不去」与整库失败是两码事：墙上有东西，但结果不完整。
    // 类别决定用户该去开权限还是改路径，所以不能只给一句「扫描出错」。
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async => const ScanReport(
            libraries: <LibraryScanResult>[
              LibraryScanResult(
                library: LibraryConfig(path: 'D:/media'),
                entries: <MediaEntry>[],
                scannedDirectories: 5,
                unreadableDirCount: 2,
                unreadableDirs: <ScanIssue>[
                  ScanIssue(
                    path: 'D:/media/锁着的',
                    kind: ScanIssueKind.permissionDenied,
                  ),
                  ScanIssue(path: 'D:/media/也没了', kind: ScanIssueKind.notFound),
                ],
              ),
            ],
            elapsed: Duration.zero,
          ),
    );

    await state.config.load();
    await state.library.rescan();

    final String? error = state.library.scanError;
    expect(error, isNotNull);
    expect(error!, contains('2 个目录读不了'));
    expect(error, contains('权限不足 1 个'));
    expect(error, contains('目录不存在 1 个'));
    expect(error, contains('D:/media/锁着的'), reason: '要给一个能照着找的样本');
    expect(state.library.unreadableDirCountOf('D:/media'), 2);
  });

  test('有子树因嵌套过深没扫时，scanError 说出来而不是静默少作品', () async {
    // 以前超过 maxDepth 的子树直接丢弃：墙上少了作品，界面上没有任何线索。
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async => const ScanReport(
            libraries: <LibraryScanResult>[
              LibraryScanResult(
                library: LibraryConfig(path: 'D:/media'),
                entries: <MediaEntry>[],
                scannedDirectories: 9,
                tooDeepDirCount: 3,
                tooDeepDirs: <String>['D:/media/a/b/c'],
              ),
            ],
            elapsed: Duration.zero,
          ),
    );

    await state.config.load();
    await state.library.rescan();

    final String? error = state.library.scanError;
    expect(error, isNotNull);
    expect(error!, contains('3 个目录嵌套超过'));
    expect(error, contains('没有继续下探'));
    expect(error, contains('D:/media/a/b/c'), reason: '要给出一个能照着找的样本');
    expect(state.library.tooDeepDirCountOf('D:/media'), 3);
  });

  test('没拿到「所有文件访问」时不扫描，授权后回来补扫', () async {
    // 未授权时扫一轮只会把每个库都记成「权限不足」，还会用一份 0 入口的结果
    // 覆盖扫描缓存 —— 等用户在系统设置里开完回来再扫。
    bool granted = false;
    int scans = 0;
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      storageAccess: StorageAccess(
        hasAccess: () async => granted,
        request: () async => granted = true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            scans++;
            return emptyReport();
          },
    );

    await state.bootstrap();
    expect(scans, 0, reason: '未授权时不扫');
    expect(state.storage.granted, isFalse);

    granted = true;
    await state.onResumed();
    expect(scans, 1, reason: '授权后回到前台补扫一轮');
  });

  test('上一轮扫描出错时，回到前台会补扫一轮 (没出错就不白扫)', () async {
    // 外置卷的挂载广播在部分 ROM 上收不到：拔了 U 盘再插回来、切回应用这条最常见的
    // 动作靠「回前台 + 上次扫失败」兜住。
    bool fail = true;
    int scans = 0;
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/usb')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            scans++;
            if (!fail) {
              return emptyReport();
            }
            return const ScanReport(
              libraries: <LibraryScanResult>[
                LibraryScanResult(
                  library: LibraryConfig(path: 'D:/usb'),
                  entries: <MediaEntry>[],
                  error: '目录不存在',
                ),
              ],
              elapsed: Duration.zero,
            );
          },
    );
    await state.config.load();
    await state.library.rescan();
    expect(state.library.scanError, isNotNull);
    expect(scans, 1);

    fail = false;
    await state.onResumed();
    expect(scans, 2, reason: '出错后回前台补扫一轮');
    expect(state.library.scanError, isNull);

    await state.onResumed();
    expect(scans, 2, reason: '一切正常时切前台不该再扫一遍大库');
  });

  test('扫描结果回来时控制器已销毁：不再通知，也不补扫', () async {
    // 退出应用 / 测试 teardown 时扫描还在路上是常态。对已销毁的 ChangeNotifier
    // 通知会触发 debug 断言，所以收尾与进度回调都要先看 _disposed。
    final Completer<ScanReport> pending = Completer<ScanReport>();
    int scans = 0;
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) {
            scans++;
            return pending.future;
          },
    );
    await state.config.load();

    final Future<void> scanning = state.library.rescan();
    state.library.dispose();
    pending.complete(emptyReport());

    await expectLater(scanning, completes, reason: '销毁后收尾不该抛断言');
    expect(scans, 1, reason: '已经销毁就不该再补扫一轮');
  });

  test('销毁后再调用 rescan：入口处就不通知，也不开扫', () async {
    // 同步合并后那行 `unawaited(library.rescan())` 会落在应用销毁的窗口里。
    // 入口处的 notifyListeners 以前没有 _disposed 守卫，debug 下直接触发断言。
    int scans = 0;
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: 'D:/media')],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async {
            scans++;
            return emptyReport();
          },
    );
    await state.config.load();
    state.library.dispose();

    await expectLater(state.library.rescan(), completes);
    // 重扫照常跑：调用方可能是同步回调，扫描本身不依赖控制器是否还活着；
    // 要挡住的只是通知 (以及它后面那轮补扫)。
    expect(scans, 1);
    expect(state.library.scanError, isNull);
  });

  test('销毁后 rescan 走到「全部停用」分支也不通知', () async {
    final AppState state = testAppState(
      settings: const AppSettings(
        libraries: <LibraryConfig>[
          LibraryConfig(path: 'D:/media', enabled: false),
        ],
        hasCompletedFirstRun: true,
      ),
    );
    await state.config.load();
    state.library.dispose();

    await expectLater(state.library.rescan(), completes);
  });

  group('删库前的「先撤选中」守卫', () {
    /// 两个库、都在扫描结果里 (空的也行)，扫描走同步替身。
    Future<AppState> twoLibraries() async {
      final AppState state = testAppState(
        settings: const AppSettings(
          libraries: <LibraryConfig>[
            LibraryConfig(path: 'D:/a'),
            LibraryConfig(path: 'D:/b'),
          ],
          hasCompletedFirstRun: true,
        ),
        scanHandler: (
          List<LibraryConfig> libraries, {
          void Function(int index, LibraryScanResult result)? onProgress,
          TagKnowledge? knowledge,
          NamingRules? rules,
          ScanReport? previous,
        }) async => emptyReport(),
      );
      await state.config.load();
      return state;
    }

    test('删掉正被选中的库时先撤掉选择，不把墙过滤成空的', () async {
      final AppState state = await twoLibraries();
      await state.catalog.setActiveLibrary('D:/a');
      expect(state.catalog.activeLibraryPath, 'D:/a');

      await state.removeLibrary('D:/a');

      // 选中项若还挂在被删的路径上，重扫的每一帧都会按它过滤出空墙 ——
      // 这正是 AGENTS 点名的跨领域故障形态。
      expect(state.catalog.activeLibraryPath, isNull);
      expect(state.config.settings.activeLibraryPath, isEmpty);
      expect(state.library.libraries.map((LibraryConfig l) => l.path), <String>[
        'D:/b',
      ]);
    });

    test('删的是别的库时选择原样留着', () async {
      final AppState state = await twoLibraries();
      await state.catalog.setActiveLibrary('D:/b');

      await state.removeLibrary('D:/a');

      expect(state.catalog.activeLibraryPath, 'D:/b');
      expect(state.config.settings.activeLibraryPath, 'D:/b');
    });
  });

  test('把 Android 系统目录填成媒体库时直接拦住，不留一个 0 入口的库', () async {
    // `Android/data`、`Android/obb` 在 Android 11+ 上读不了，扫出来只会是空墙。
    // 拦住不必等文件系统：判据在路径文本上 (见 LibraryScanner.isSystemDirectoryPath)。
    // 外置卷在这台 ROM 上挂在 /mnt/media_rw，两种写法都要拦住。
    final AppState state = testAppState();

    for (final String path in <String>[
      '/storage/emulated/0/Android/data',
      '/storage/1234-ABCD/Android/obb',
      '/mnt/media_rw/1234-ABCD/Android/data',
    ]) {
      final String? error = await state.library.addLibrary(path);
      expect(error, contains('受系统保护'), reason: path);
      expect(state.library.libraries, isEmpty, reason: path);
    }
  });
}
