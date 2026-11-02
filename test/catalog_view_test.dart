import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_state.dart';

import 'test_helpers.dart';

/// 海报墙的浏览视图：启动参数怎么定位到一部作品、搜索的五路命中。
///
/// 这两条都是「界面不报错、只是结果不对」的纯派生逻辑 —— 顺序或分支错了，
/// 用户看到的是「启动参数没打开那部作品」「搜不到明明存在的作品」。
void main() {
  MediaEntry entry({
    required String dirPath,
    required String title,
    List<MediaTag> tags = const <MediaTag>[],
    List<String> episodeFiles = const <String>[],
  }) {
    return MediaEntry(
      dirPath: dirPath,
      meta: MediaMeta(
        folderName: baseNameOf(dirPath),
        title: title,
        tags: tags,
      ),
      episodes: <MediaEpisode>[
        for (final String file in episodeFiles)
          MediaEpisode(
            path: '$dirPath${Platform.pathSeparator}$file',
            fileName: file,
            displayName: file,
          ),
      ],
    );
  }

  /// 造一个「扫描已经完成」的状态：报告由 [entries] 组成，全在同一个媒体库里。
  Future<AppState> scanned(List<MediaEntry> entries) async {
    final AppState state = testAppState(
      settings: AppSettings(
        libraries: <LibraryConfig>[
          const LibraryConfig(path: r'D:\media'),
          const LibraryConfig(path: r'E:\备份'),
        ],
        hasCompletedFirstRun: true,
      ),
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
            ScanReport? previous,
          }) async => ScanReport(
            libraries: <LibraryScanResult>[
              LibraryScanResult(
                library: const LibraryConfig(path: r'D:\media'),
                entries: entries,
              ),
            ],
            elapsed: Duration.zero,
          ),
    );
    await state.config.load();
    await state.library.rescan();
    return state;
  }

  /// 一部作品：目录名与标题故意不同，才能分辨「按目录名」与「按标题」两档。
  MediaEntry eva() => entry(
    dirPath: r'D:\media\动画\[1995.10] EVA [BDRip]',
    title: '新世纪福音战士',
    tags: const <MediaTag>[MediaTag(text: 'GAINAX', kind: TagKind.studio)],
    episodeFiles: const <String>['EVA [01] 使徒袭来.mp4'],
  );

  MediaEntry bebop() => entry(
    dirPath: r'D:\media\珍藏\[1998.04] Cowboy Bebop',
    title: '星际牛仔',
    tags: const <MediaTag>[MediaTag(text: 'SUNRISE', kind: TagKind.studio)],
  );

  group('openTarget 的三级回退', () {
    test('入口目录路径精确命中 (Windows 反斜杠、结尾斜杠、大小写都容错)', () async {
      final AppState state = await scanned(<MediaEntry>[eva(), bebop()]);
      final String id = state.catalog.visibleSeries
          .firstWhere((MediaSeries s) => s.title == '新世纪福音战士')
          .id;

      // 尾部斜杠被裁掉、大小写不分。
      state.catalog.openTarget(r'd:\media\动画\[1995.10] EVA [BDRip]\');
      expect(state.catalog.pendingOpenSeriesId, id);
      expect(state.catalog.consumePendingOpen(), id);
      expect(state.catalog.pendingOpenSeriesId, isNull, reason: '取出即清空');
    });

    test('只给入口目录名也能定位', () async {
      final AppState state = await scanned(<MediaEntry>[eva(), bebop()]);
      state.catalog.openTarget('[1995.10] EVA [BDRip]');
      expect(state.catalog.pendingOpenSeriesId, isNotNull);
      expect(
        state.catalog.seriesById(state.catalog.pendingOpenSeriesId!)?.title,
        '新世纪福音战士',
      );
    });

    test('目录名对不上时退回标题关键字', () async {
      final AppState state = await scanned(<MediaEntry>[eva(), bebop()]);
      // 目录名里没有「福音」两个字，只有标题有：走的是第三档。
      state.catalog.openTarget('福音');
      expect(
        state.catalog.seriesById(state.catalog.pendingOpenSeriesId!)?.title,
        '新世纪福音战士',
      );
    });

    test('目录名命中优先于标题包含 (两档都能命中时按更近的那一档)', () async {
      // 同一个关键字既能当某个入口的目录名、又是另一部作品的标题片段：
      // 目录名那一档必须先跑，否则启动参数会飘到「名字里含这个词」的作品上。
      final AppState state = await scanned(<MediaEntry>[
        entry(dirPath: r'D:\media\动画\福音战士', title: 'EVA'),
        entry(dirPath: r'D:\media\动画\剧场版', title: '福音战士 剧场版'),
      ]);
      state.catalog.openTarget('福音战士');
      expect(
        state.catalog.seriesById(state.catalog.pendingOpenSeriesId!)?.title,
        'EVA',
        reason: '目录名精确命中优先于另一部作品的标题包含',
      );
    });

    test('哪里都对不上时不挂待打开项，界面照常停在墙上', () async {
      final AppState state = await scanned(<MediaEntry>[eva(), bebop()]);
      state.catalog.openTarget('不存在的作品');
      expect(state.catalog.pendingOpenSeriesId, isNull);
    });

    test('空串与纯空白目标什么都不做', () async {
      final AppState state = await scanned(<MediaEntry>[eva(), bebop()]);
      state.catalog.openTarget('');
      state.catalog.openTarget('   ');
      expect(state.catalog.pendingOpenSeriesId, isNull);
    });
  });

  group('搜索的五路命中', () {
    Future<List<String>> titlesFor(
      List<MediaEntry> entries,
      String query,
    ) async {
      final AppState state = await scanned(entries);
      state.catalog.setQuery(query);
      return <String>[
        for (final MediaSeries series in state.catalog.visibleSeries)
          series.title,
      ];
    }

    test('标题', () async {
      expect(await titlesFor(<MediaEntry>[eva(), bebop()], '福音'), <String>[
        '新世纪福音战士',
      ]);
    });

    test('入口目录名 (标题里没有的词也算)', () async {
      expect(await titlesFor(<MediaEntry>[eva(), bebop()], 'bdrip'), <String>[
        '新世纪福音战士',
      ]);
    });

    test('标签', () async {
      expect(await titlesFor(<MediaEntry>[eva(), bebop()], 'sunrise'), <String>[
        '星际牛仔',
      ]);
    });

    test('集数文件名', () async {
      expect(await titlesFor(<MediaEntry>[eva(), bebop()], '使徒'), <String>[
        '新世纪福音战士',
      ]);
    });

    test('入口路径 (只有路径里有的词)', () async {
      expect(await titlesFor(<MediaEntry>[eva(), bebop()], '珍藏'), <String>[
        '星际牛仔',
      ]);
    });
  });
}
