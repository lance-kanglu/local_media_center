import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/resume_point.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 续播：从 mpv 的 watch_later 读出「上次看到第几集」，详情页与海报墙据此续播。
///
/// 这条链路修的是一个具体的错位：「播放全部」把整条列表交给 mpv，应用只知道起点是
/// 第一集；用户看到第 7 集退出后，应用记的还是第一集。现在改由 mpv 写下的续播记录
/// 说话 —— 它记的正是退出时那个文件。
const String _coverPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  late Directory sandbox;
  late Directory library;
  late Directory watchLaterDir;
  late List<MpvPlayRequest> playLog;

  /// AVC 版：三集。
  late String avcDir;

  /// HEVC 版：一集，用来验证「续播点跟着版本走」。
  late String hevcDir;

  const String avcSpec = '[BDRip 1080p AVC-8bit AAC][zh-Hans]';
  const String hevcSpec = '[BDRip 1080p HEVC-10bit FLAC][zh-Hans]';

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_resume_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    watchLaterDir = Directory(
      '${sandbox.path}${Platform.pathSeparator}${WatchLaterStore.directoryName}',
    )..createSync(recursive: true);
    playLog = <MpvPlayRequest>[];

    avcDir =
        '${library.path}${Platform.pathSeparator}[2018.10] 古立特 [TRIGGER]$avcSpec';
    hevcDir =
        '${library.path}${Platform.pathSeparator}[2018.10] 古立特 [TRIGGER]$hevcSpec';

    void write(String dir, String relative, List<int> bytes) {
      final File file = File('$dir${Platform.pathSeparator}$relative');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes);
    }

    final List<int> cover = base64Decode(_coverPngBase64);
    write(avcDir, 'Thumbs${Platform.pathSeparator}Cover.png', cover);
    for (int i = 1; i <= 3; i++) {
      write(avcDir, '古立特 [0$i].mp4', <int>[0]);
    }
    write(hevcDir, 'Thumbs${Platform.pathSeparator}Cover.png', cover);
    write(hevcDir, '古立特 [01].mkv', <int>[0]);
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  String episodePath(String dir, String fileName) =>
      '$dir${Platform.pathSeparator}$fileName';

  /// 按 mpv 的格式写一个续播条目。
  ///
  /// 文件名本身是路径的哈希 (mpv 用大写十六进制)，应用只读内容，所以这里随便取个
  /// 不重复的名字；内容与 mpv 0.41 实测格式逐字一致。
  File writeEntry(String videoPath, {double? start, DateTime? modifiedAt}) {
    final String name = normalizeWatchLaterPath(videoPath).hashCode
        .toRadixString(16)
        .toUpperCase();
    final File file = File(
      '${watchLaterDir.path}${Platform.pathSeparator}$name',
    );
    final StringBuffer buffer = StringBuffer()..writeln('# $videoPath');
    if (start != null) {
      buffer.writeln('start=$start');
    }
    file.writeAsStringSync(buffer.toString());
    if (modifiedAt != null) {
      file.setLastModifiedSync(modifiedAt);
    }
    return file;
  }

  WatchLaterStore watchLater() =>
      WatchLaterStore(settingsStore: SettingsStore(overrideDirectory: sandbox));

  Future<AppState> bootState({AppSettings? settings}) async {
    final AppState state = AppState(
      store: InMemorySettingsStore(
        settings ??
            AppSettings(
              libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
              hasCompletedFirstRun: true,
            ),
      ),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
      watchLaterStore: watchLater(),
      playHandler: (MpvPlayRequest request) async {
        playLog.add(request);
        return MpvLaunchResult.success(
          request.executable,
          request.episodes.length,
        );
      },
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpApp(WidgetTester tester, AppState state) async {
    useLogicalViewSize(tester, const Size(1600, 1400));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('WatchLaterStore', () {
    test('读出 mpv 写下的条目：路径与播放位置', () {
      writeEntry(
        episodePath(avcDir, '古立特 [02].mp4'),
        start: 123.456,
        modifiedAt: DateTime(2026, 1, 2, 3, 4, 5),
      );

      final Map<String, WatchLaterEntry> entries = watchLater().readSync();
      expect(entries.length, 1);
      final WatchLaterEntry entry = entries.values.single;
      expect(entry.path, episodePath(avcDir, '古立特 [02].mp4'));
      expect(entry.position, const Duration(milliseconds: 123456));
      expect(entry.updatedAt, DateTime(2026, 1, 2, 3, 4, 5));
    });

    test('目录的「redirect entry」与没有路径注释的条目都跳过', () {
      final File redirect = File(
        '${watchLaterDir.path}${Platform.pathSeparator}AAAA',
      )..writeAsStringSync('# redirect entry\n# E:\\待定\n');
      expect(redirect.existsSync(), isTrue);
      File('${watchLaterDir.path}${Platform.pathSeparator}BBBB')
          .writeAsStringSync('start=10.0\n');

      expect(watchLater().readSync(), isEmpty);
    });

    test('路径归一化：分隔符与大小写不同也算同一集', () {
      writeEntry(episodePath(avcDir, '古立特 [02].mp4'));
      final Map<String, WatchLaterEntry> entries = watchLater().readSync();
      final String probe = episodePath(
        avcDir,
        '古立特 [02].mp4',
      ).replaceAll(r'\', '/').toUpperCase();
      expect(entries[normalizeWatchLaterPath(probe)], isNotNull);
    });

    test('目录指纹随条目变化，用来决定要不要重读', () {
      expect(watchLater().signatureSync(), '0:0');
      writeEntry(episodePath(avcDir, '古立特 [01].mp4'));
      final String first = watchLater().signatureSync();
      expect(first, isNot('0:0'));
      writeEntry(
        episodePath(avcDir, '古立特 [02].mp4'),
        modifiedAt: DateTime(2030),
      );
      expect(watchLater().signatureSync(), isNot(first));
    });
  });

  group('续播点', () {
    test('连播看到第几集由 watch_later 决定，而不是播放记录里的起点', () async {
      // 播放记录停在第一集 (「播放全部」写下的是起点)，mpv 的记录说看到第二集。
      final AppState state = await bootState(
        settings: AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
          recent: <RecentPlay>[
            RecentPlay(
              episodePath: episodePath(avcDir, '古立特 [01].mp4'),
              episodeLabel: '第 01 集',
              title: '古立特',
              seriesKey: '2018|古立特',
              playedAt: DateTime(2026, 1, 1),
            ),
          ],
        ),
      );
      writeEntry(episodePath(avcDir, '古立特 [02].mp4'), start: 30);

      final MediaSeries series = state.catalog.visibleSeries.single;
      final ResumePoint? resume = state.player.resumePointFor(series);
      expect(resume, isNotNull);
      expect(resume!.episode.fileName, '古立特 [02].mp4');
      expect(resume.versionIndex, 0);
      expect(resume.position, const Duration(seconds: 30));
    });

    test('watch_later 读不到时退回应用自己的播放记录', () async {
      final AppState state = await bootState(
        settings: AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
          recent: <RecentPlay>[
            RecentPlay(
              episodePath: episodePath(hevcDir, '古立特 [01].mkv'),
              episodeLabel: '第 01 集',
              title: '古立特',
              seriesKey: '2018|古立特',
              playedAt: DateTime(2026, 1, 1),
            ),
          ],
        ),
      );

      final ResumePoint? resume = state.player.resumePointFor(
        state.catalog.visibleSeries.single,
      );
      expect(resume, isNotNull);
      expect(resume!.episode.fileName, '古立特 [01].mkv');
      expect(resume.versionIndex, 1, reason: '续播点要指出它在哪个版本里');
    });

    test('取最近看过的那一集，旧的条目不会盖住新的', () async {
      final AppState state = await bootState();
      writeEntry(
        episodePath(avcDir, '古立特 [03].mp4'),
        modifiedAt: DateTime(2026, 1, 1),
      );
      writeEntry(
        episodePath(avcDir, '古立特 [01].mp4'),
        modifiedAt: DateTime(2026, 2, 1),
      );

      expect(
        state.player
            .resumePointFor(state.catalog.visibleSeries.single)!
            .episode
            .fileName,
        '古立特 [01].mp4',
      );
    });
  });

  group('详情页', () {
    testWidgets('主按钮变成「续播 第 N 集」，并把该集起的列表交给 mpv', (WidgetTester tester) async {
      writeEntry(episodePath(avcDir, '古立特 [02].mp4'), start: 30);
      final AppState state = await bootState();
      await pumpApp(tester, state);

      await tester.tap(find.byType(PosterCard));
      await tester.pumpAndSettle();

      // 主按钮是续播，「播放全部」让位给描边的「从头播放」。
      expect(find.text('续播 第 02 集'), findsOneWidget);
      expect(find.text('播放全部'), findsNothing);
      expect(find.text('从头播放'), findsOneWidget);

      await tester.tap(find.text('续播 第 02 集'));
      await tester.pump();

      expect(playLog.length, 1);
      expect(
        playLog.single.episodes.map((dynamic e) => e.fileName).toList(),
        <String>['古立特 [02].mp4', '古立特 [03].mp4'],
        reason: '续播要把这一集及其之后的集数一起交出去，连播才不断档',
      );
      expect(playLog.single.episodeTitle, '第 02 集');
    });

    testWidgets('打开详情页就停在上次看过的那个版本', (WidgetTester tester) async {
      writeEntry(episodePath(hevcDir, '古立特 [01].mkv'));
      final AppState state = await bootState();
      await pumpApp(tester, state);

      await tester.tap(find.byType(PosterCard));
      await tester.pumpAndSettle();

      // HEVC 版只有一集：选中它时选集里只剩第 01 集。
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('version-1')),
          matching: find.byIcon(Icons.check_circle_rounded),
        ),
        findsOneWidget,
        reason: '上次看的是 HEVC 版，进来就该停在 HEVC 版',
      );
      expect(find.byKey(const ValueKey<String>('episode-1')), findsNothing);
      expect(find.text('续播 第 01 集'), findsOneWidget);
    });

    testWidgets('切到别的版本后主按钮回到「播放全部」', (WidgetTester tester) async {
      writeEntry(episodePath(hevcDir, '古立特 [01].mkv'));
      final AppState state = await bootState();
      await pumpApp(tester, state);
      await tester.tap(find.byType(PosterCard));
      await tester.pumpAndSettle();
      expect(find.text('续播 第 01 集'), findsOneWidget);

      // 续播点属于 HEVC 版 (version-1)，切回 AVC 版 (version-0) 时它对不上号。
      await tester.tap(find.byKey(const ValueKey<String>('version-0')));
      await tester.pumpAndSettle();
      expect(find.text('续播 第 01 集'), findsNothing);
      expect(find.text('播放全部'), findsOneWidget);

      await tester.tap(find.text('播放全部'));
      await tester.pump();
      expect(
        playLog.single.episodes.map((dynamic e) => e.fileName).toList(),
        <String>['古立特 [01].mp4', '古立特 [02].mp4', '古立特 [03].mp4'],
      );
    });

    testWidgets('没有续播点时仍是「播放全部」', (WidgetTester tester) async {
      final AppState state = await bootState();
      await pumpApp(tester, state);

      await tester.tap(find.byType(PosterCard));
      await tester.pumpAndSettle();

      expect(find.text('播放全部'), findsOneWidget);
      expect(find.text('从头播放'), findsNothing);
    });
  });

  group('海报墙', () {
    testWidgets('空格播放从续播点那一集开始，而不是第一集', (WidgetTester tester) async {
      writeEntry(episodePath(avcDir, '古立特 [02].mp4'));
      final AppState state = await bootState();
      await pumpApp(tester, state);

      final Finder card = find.byType(PosterCard);
      Focus.of(
        tester.element(
          find
              .descendant(of: card, matching: find.byType(GestureDetector))
              .first,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(playLog.length, 1);
      expect(
        playLog.single.episodes.map((dynamic e) => e.fileName).toList(),
        <String>['古立特 [02].mp4', '古立特 [03].mp4'],
      );
      expect(playLog.single.episodeTitle, '第 02 集');
    });

    testWidgets('没有任何记录时从第一集开始，只交这一集', (WidgetTester tester) async {
      final AppState state = await bootState();
      await pumpApp(tester, state);

      final Finder card = find.byType(PosterCard);
      Focus.of(
        tester.element(
          find
              .descendant(of: card, matching: find.byType(GestureDetector))
              .first,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(
        playLog.single.episodes.map((dynamic e) => e.fileName).toList(),
        <String>['古立特 [01].mp4'],
      );
    });
  });
}
