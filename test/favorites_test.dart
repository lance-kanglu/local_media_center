import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 1×1 的合法 PNG，作为 Thumbs 里的封面。
const String _coverPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

/// 收藏：详情页切换、墙上星标、「只看收藏」过滤与空态。
///
/// 收藏的是整部作品 (系列 id)，落盘进 config.json；「只看收藏」只是会话内的
/// 浏览过滤，不落盘。这里都按真实扫描 + 内存配置走完整链路。
void main() {
  late Directory sandbox;
  late Directory library;
  late InMemorySettingsStore store;

  const String avc =
      '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p AVC-8bit AAC][zh-Hans]';
  const String hevc =
      '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p HEVC-10bit FLAC][zh-Hans]';
  const String other =
      '[2019.01] 别的作品 [SomeGroup][BDRip 1080p AVC-8bit AAC][zh-Hans]';

  void writeFile(String relativePath, List<int> bytes) {
    final File file = File(
      '${library.path}${Platform.pathSeparator}$relativePath',
    );
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_fav_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();

    final List<int> cover = base64Decode(_coverPngBase64);
    for (final String dir in <String>[avc, hevc, other]) {
      writeFile(
        '$dir${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
        cover,
      );
      writeFile('$dir${Platform.pathSeparator}ep [01].mp4', <int>[0]);
    }

    store = InMemorySettingsStore(
      AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
        hasCompletedFirstRun: true,
      ),
    );
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  Future<AppState> bootState(
    WidgetTester tester, {
    AppSettings? settings,
  }) async {
    final AppState state = AppState(
      // 传入自定义配置时另起一个内存仓库，别影响同套件里别的用例。
      store: settings == null ? store : InMemorySettingsStore(settings),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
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

  testWidgets('详情页点「收藏」后按钮变「已收藏」，墙上出现星标并落盘', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    final String seriesId = state.catalog.visibleSeries
        .firstWhere((MediaSeries s) => s.title.contains('古立特'))
        .id;
    await pumpApp(tester, state);

    // 两部作品 (SSSS.古立特的两个版本归并成一部，另一部独立)。
    expect(find.byType(PosterCard), findsNWidgets(2));

    await tester.tap(find.byKey(ValueKey<String>('poster-$seriesId')));
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('已收藏'), findsNothing);

    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();

    expect(find.text('已收藏'), findsOneWidget);
    expect(find.text('收藏'), findsNothing);
    // 收藏的是整部作品 (系列 id)，立即落盘。
    expect(store.settings.favorites, hasLength(1));
    expect(store.settings.favorites.single, contains('古立特'));

    // 回到墙上：收藏的那部有星标，另一部没有。
    await tester.tap(find.byTooltip('返回海报墙'));
    await tester.pumpAndSettle();
    final Iterable<Icon> stars = find
        .descendant(
          of: find.byType(PosterCard),
          matching: find.byIcon(Icons.star_rounded),
        )
        .evaluate()
        .map((Element e) => e.widget as Icon);
    expect(stars, hasLength(1));
    expect(stars.single.color, AppTheme.accent);

    // 再点一次取消收藏：星标消失、名单清空。
    await tester.tap(find.byKey(ValueKey<String>('poster-$seriesId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回海报墙'));
    await tester.pumpAndSettle();
    expect(store.settings.favorites, isEmpty);
    expect(
      find.descendant(
        of: find.byType(PosterCard),
        matching: find.byIcon(Icons.star_rounded),
      ),
      findsNothing,
    );
  });

  testWidgets('「只看收藏」只留收藏的作品，关掉后恢复', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    // 收藏「古立特」那部：系列 id 由扫描结果给 (年份|归一化标题)，别在测试里手拼。
    final String favoriteId = state.catalog.visibleSeries
        .firstWhere((MediaSeries s) => s.title.contains('古立特'))
        .id;
    await state.catalog.toggleFavorite(favoriteId);
    await pumpApp(tester, state);
    expect(find.byType(PosterCard), findsNWidgets(2));

    await tester.tap(find.byTooltip('只看收藏'));
    await tester.pumpAndSettle();
    expect(state.catalog.onlyFavorites, isTrue);
    expect(find.byType(PosterCard), findsOneWidget);
    expect(find.textContaining('古立特'), findsWidgets);

    await tester.tap(find.byTooltip('显示全部作品'));
    await tester.pumpAndSettle();
    expect(state.catalog.onlyFavorites, isFalse);
    expect(find.byType(PosterCard), findsNWidgets(2));
  });

  testWidgets('「只看收藏」开着却没有收藏时给出专门的空态', (WidgetTester tester) async {
    final AppState state = await bootState(tester);
    await pumpApp(tester, state);

    await tester.tap(find.byTooltip('只看收藏'));
    await tester.pumpAndSettle();

    expect(find.byType(PosterCard), findsNothing);
    expect(find.text('还没有收藏的作品'), findsOneWidget);
    expect(find.textContaining('进详情页点「收藏」'), findsOneWidget);

    // 空态下再搜索，文案退回「搜不到」那一套，不与收藏空态混着显示。
    state.catalog.setQuery('古立特');
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏的作品'), findsNothing);
    expect(find.textContaining('没有匹配'), findsOneWidget);
  });
}
