import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/resume_point.dart';
import 'package:local_media_center/screens/detail/detail_episodes.dart'
    show EpisodeTile;
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home/continue_watching.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/focus_ring.dart';
import 'package:local_media_center/widgets/focusable_card.dart';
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
  late List<PlayRequest> playLog;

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
    playLog = <PlayRequest>[];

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
    final AppState state = testAppState(
      store: InMemorySettingsStore(
        settings ??
            AppSettings(
              libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
              hasCompletedFirstRun: true,
            ),
      ),
      watchLaterStore: watchLater(),
      playLog: playLog,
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
      expect(find.byType(EpisodeTile), findsOneWidget, reason: 'HEVC 版只有一集');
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

  group('继续观看', () {
    /// 两条记录：一条是这个库里的作品，一条指向已经不在库里的作品 (系列 id 找不到)。
    AppSettings twoRecords() => AppSettings(
      libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
      hasCompletedFirstRun: true,
      recent: <RecentPlay>[
        RecentPlay(
          episodePath: episodePath(avcDir, '古立特 [01].mp4'),
          episodeLabel: '第 01 集',
          title: '古立特',
          seriesKey: '2018|古立特',
          playedAt: DateTime(2026, 1, 2),
        ),
        RecentPlay(
          episodePath: r'D:\别的作品\别的作品 [01].mkv',
          episodeLabel: '第 01 集',
          title: '别的作品',
          seriesKey: '2020|别的作品',
          playedAt: DateTime(2026, 1, 1),
        ),
      ],
    );

    testWidgets('「清空记录」是带图标的标题行动作 (与设置页同一档)', (WidgetTester tester) async {
      // 标题行的动作按钮统一是「裸文字 + 前置图标」(TextButton.icon)：
      // 不带图标的话它与设置页那些「重新扫描」「关于」看着不是一档。
      final AppState state = await bootState(settings: twoRecords());
      await pumpApp(tester, state);

      final Finder clear = find.widgetWithText(TextButton, '清空记录');
      expect(clear, findsOneWidget);
      expect(
        find.descendant(
          of: clear,
          matching: find.byIcon(Icons.delete_sweep_rounded),
        ),
        findsOneWidget,
        reason: '要带前置图标',
      );
      expect(
        find.descendant(
          of: find.byType(ContinueWatching),
          matching: find.byType(OutlinedButton),
        ),
        findsNothing,
        reason: '这一档不该出现带框按钮',
      );
    });

    testWidgets('小叉只在悬停时出现，点它只拿掉这一条记录、不打开详情页', (WidgetTester tester) async {
      // 悬停 / 聚焦类用例按 AGENTS.md 钉住高亮模式，测的才是真机那一档：卡片
      // 自身的悬停高亮与焦点环都被 `FocusManager.highlightMode` 门控。注意小叉的
      // 显隐取自卡片自己的 MouseRegion，**不**受这道门控 (钉不钉它都会露面)。
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );

      final AppState state = await bootState(settings: twoRecords());
      await pumpApp(tester, state);

      final Finder cards = find.descendant(
        of: find.byType(ContinueWatching),
        matching: find.byType(FocusableCard),
      );
      expect(cards, findsNWidgets(2));
      expect(find.byIcon(Icons.close_rounded), findsNothing, reason: '常态下不画小叉');

      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      // 真实的鼠标路径：直奔右上角那颗叉，不先经过卡片中心 —— 小叉弹出来时指针
      // 往往已经落在它身上了，所以它必须**一露面就是红的**。
      await mouse.moveTo(
        tester.getTopRight(cards.first) + const Offset(-13, 13),
      );

      final Finder remove = find.descendant(
        of: cards.first,
        matching: find.byIcon(Icons.close_rounded),
      );
      // 逐帧盯到小叉出现的那一帧为止，量到的必须是红的：分两档 (先灰、压上去再红)
      // 时这一帧是 textSecondary，下一帧才变红 —— 那一下正是用户看到的闪烁。
      Color? firstSeen;
      for (int i = 0; i < 5 && firstSeen == null; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (remove.evaluate().isNotEmpty) {
          firstSeen = tester.widget<Icon>(remove).color;
        }
      }
      expect(remove, findsOneWidget, reason: '鼠标停在这张卡上才露出小叉');
      expect(
        find.byIcon(Icons.close_rounded),
        findsOneWidget,
        reason: '旁边那张卡不长叉',
      );
      expect(firstSeen, AppTheme.errorColor, reason: '一露面就是红的，没有先灰一帧');

      // 真按下这一颗小叉 (鼠标)：它自己吃掉这次点击，别冒泡成「打开这部作品」。
      await mouse.down(tester.getCenter(remove));
      await mouse.up();
      await tester.pumpAndSettle();

      expect(
        state.player.recentPlays.map((RecentPlay r) => r.seriesKey).toList(),
        <String>['2020|别的作品'],
        reason: '只删掉被点的那一条',
      );
      expect(find.byType(DetailScreen), findsNothing, reason: '点小叉不该顺手打开详情页');
      expect(cards, findsOneWidget, reason: '删掉的那张卡从横条上消失');
    });

    testWidgets('触摸端长按唤出的小叉，点卡片外的任何地方就收回去', (WidgetTester tester) async {
      // 触摸端没有悬停：长按唤出小叉之后，原来的唯一收法是「再长按一次卡片」，
      // 而长按不显眼 —— 用户这时往往已经在看别处，一拍空白处小叉还挂着。
      final AppState state = await bootState(settings: twoRecords());
      await pumpApp(tester, state);

      final Finder cards = find.descendant(
        of: find.byType(ContinueWatching),
        matching: find.byType(FocusableCard),
      );
      expect(find.byIcon(Icons.close_rounded), findsNothing, reason: '常态下不画小叉');

      await tester.longPress(cards.first);
      await tester.pumpAndSettle();
      expect(
        find.byIcon(Icons.close_rounded),
        findsOneWidget,
        reason: '长按唤出小叉',
      );

      // 横条上靠右的空白处：不在任何一张卡的范围内，也不是小叉。
      await tester.tapAt(tester.getTopLeft(cards.last) + const Offset(420, 20));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.close_rounded), findsNothing, reason: '点空白处收回');
      expect(state.player.recentPlays, hasLength(2), reason: '收回不是删除，两条记录都还在');
    });

    testWidgets('库已经不在了的记录 (那张卡点不开) 也能单独删掉', (WidgetTester tester) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );

      final AppState state = await bootState(settings: twoRecords());
      await pumpApp(tester, state);

      final Finder cards = find.descendant(
        of: find.byType(ContinueWatching),
        matching: find.byType(FocusableCard),
      );
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      // 第二张卡指向的作品已经不在库里：卡片既点不开也不亮，小叉必须照样露面，
      // 否则这条记录只能靠「清空记录」整锅端掉。
      await mouse.moveTo(tester.getCenter(cards.at(1)));
      await tester.pumpAndSettle();

      final Finder remove = find.descendant(
        of: cards.at(1),
        matching: find.byIcon(Icons.close_rounded),
      );
      expect(remove, findsOneWidget);

      await mouse.down(tester.getCenter(remove));
      await mouse.up();
      await tester.pumpAndSettle();

      expect(
        state.player.recentPlays.map((RecentPlay r) => r.seriesKey).toList(),
        <String>['2018|古立特'],
      );
      expect(find.byType(DetailScreen), findsNothing);
    });

    testWidgets('键盘：焦点在卡上按 E 露出小叉并把焦点送上去，再按 E 收回', (WidgetTester tester) async {
      // 焦点环只在键盘高亮模式下画 (FocusableCard 与小叉同一套门控，见 AGENTS.md)，
      // 不钉住 traditional 连焦点环的断言都测不到。
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );

      final AppState state = await bootState(settings: twoRecords());
      await pumpApp(tester, state);

      final Finder cards = find.descendant(
        of: find.byType(ContinueWatching),
        matching: find.byType(FocusableCard),
      );
      Finder cardBody(int index) => find
          .descendant(
            of: cards.at(index),
            matching: find.byType(GestureDetector),
          )
          .first;

      Focus.of(tester.element(cardBody(0))).requestFocus();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close_rounded), findsNothing, reason: '常态下不画小叉');
      expect(find.byType(FocusRing), findsOneWidget, reason: '焦点环跟着卡片');

      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();

      final Finder remove = find.descendant(
        of: cards.at(0),
        matching: find.byIcon(Icons.close_rounded),
      );
      expect(remove, findsOneWidget, reason: '按 E 露出小叉');
      expect(
        Focus.of(tester.element(remove)).hasPrimaryFocus,
        isTrue,
        reason: '焦点送到小叉上',
      );
      expect(
        Focus.of(tester.element(cardBody(0))).hasPrimaryFocus,
        isFalse,
        reason: '卡片让出焦点',
      );
      // 焦点只有一种表达：环从小卡片本体挪到小叉上，树里始终只有一圈。
      // (FocusRing 与小叉的图标是 Stack 兄弟，所以按卡片子树数环。)
      expect(
        find.descendant(of: cards.at(0), matching: find.byType(FocusRing)),
        findsOneWidget,
      );
      expect(find.byType(FocusRing), findsNWidgets(1));

      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();

      expect(
        find.byIcon(Icons.close_rounded),
        findsNothing,
        reason: '再按 E 小叉收回',
      );
      expect(
        Focus.of(tester.element(cardBody(0))).hasPrimaryFocus,
        isTrue,
        reason: '焦点回到记录本身',
      );
      expect(state.player.recentPlays, hasLength(2), reason: 'E 只是接送焦点，不删记录');
    });

    testWidgets('键盘：小叉聚焦时按回车 / 空格删除这一条', (WidgetTester tester) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );

      final AppState state = await bootState(settings: twoRecords());
      await pumpApp(tester, state);

      final Finder cards = find.descendant(
        of: find.byType(ContinueWatching),
        matching: find.byType(FocusableCard),
      );
      Finder cardBody(int index) => find
          .descendant(
            of: cards.at(index),
            matching: find.byType(GestureDetector),
          )
          .first;

      // 第一张卡点得开：回车必须只删记录，不许泡成卡片的「打开这部作品」。
      Focus.of(tester.element(cardBody(0))).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        state.player.recentPlays.map((RecentPlay r) => r.seriesKey).toList(),
        <String>['2020|别的作品'],
        reason: '只删掉被点的那一条',
      );
      expect(find.byType(DetailScreen), findsNothing, reason: '回车是删，不是打开详情页');
      expect(cards, findsOneWidget);

      // 第二张是僵尸记录 (库已不在，点不开)：只有开关动作也要能聚焦，
      // 否则键盘这条删除通道对它不存在，又落回「清空记录」整锅端。
      final Finder zombieBody = cardBody(0);
      Focus.of(tester.element(zombieBody)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(state.player.recentPlays, isEmpty);
      expect(find.byType(DetailScreen), findsNothing);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
    });
  });
}
