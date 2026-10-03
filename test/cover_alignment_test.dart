import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/detail_screen.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/media_image.dart';

import 'test_helpers.dart';

/// 明显横向的封面 (光盘包装那类) 右对齐裁切，竖向封面仍然居中。
///
/// 真实媒体库实测：45 张封面里竖版全在 0.60 ~ 0.75，横扫 (光盘包装) 在 1.42 ~ 1.49，
/// 中间 0.75 ~ 1.42 一张都没有；门槛取 1.2 (见 [AppTheme.landscapeCoverRatio])。
/// 裁切位置由 `Image.alignment` 决定：右对齐 = 画面右侧留下、左侧被裁掉。
void main() {
  late Directory sandbox;
  late Directory library;
  late List<MpvPlayRequest> playLog;

  /// 横向封面：800 × 538，与库里那批光盘包装一致 (1.487)。
  const double wideRatio = 800 / 538;

  /// 竖向封面：800 × 1200 (0.667)，接近海报框本身的 2:3。
  const double tallRatio = 800 / 1200;

  void writeCover(String folder, int width, int height) {
    final File file = File(
      '${library.path}${Platform.pathSeparator}$folder'
      '${Platform.pathSeparator}Thumbs${Platform.pathSeparator}Cover.png',
    );
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(pngHeaderBytes(width, height));
  }

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_align_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    playLog = <MpvPlayRequest>[];

    writeCover('[2026.10] 光盘包装 [Tag]', 800, 538);
    File(
      '${library.path}${Platform.pathSeparator}[2026.10] 光盘包装 [Tag]'
      '${Platform.pathSeparator}光盘包装 [01].mkv',
    ).writeAsBytesSync(<int>[0]);
    writeCover('[2018.10] 正常海报 [Tag]', 800, 1200);
    File(
      '${library.path}${Platform.pathSeparator}[2018.10] 正常海报 [Tag]'
      '${Platform.pathSeparator}正常海报 [01].mkv',
    ).writeAsBytesSync(<int>[0]);
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  Future<AppState> bootState() async {
    final AppState state = AppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
        ),
      ),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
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

  /// 海报墙上的某张卡：`poster_wall` 给每张卡挂了 `poster-<系列 id>` 的 key，
  /// 比按标题文字找稳 (占位图里也会画一遍标题，同一段文字会出现两次)。
  Finder cardOf(String seriesId) =>
      find.byKey(ValueKey<String>('poster-$seriesId'));

  /// 海报卡里那个真正画封面的 `MediaImage`。
  MediaImage coverImageOf(WidgetTester tester, String seriesId) {
    return tester
        .widgetList<MediaImage>(
          find.descendant(
            of: cardOf(seriesId),
            matching: find.byType(MediaImage),
          ),
        )
        .firstWhere((MediaImage image) => image.subtitle != null);
  }

  test('门槛：≥ 1.2 才算明显横向，读不出尺寸时居中', () {
    expect(AppTheme.coverAlignment(null), Alignment.center);
    expect(AppTheme.coverAlignment(tallRatio), Alignment.center);
    expect(AppTheme.coverAlignment(1.0), Alignment.center);
    expect(AppTheme.coverAlignment(1.19), Alignment.center);
    expect(
      AppTheme.coverAlignment(AppTheme.landscapeCoverRatio),
      Alignment.centerRight,
    );
    expect(AppTheme.coverAlignment(wideRatio), Alignment.centerRight);
  });

  testWidgets('海报墙上：横向封面右对齐，竖向封面居中', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    expect(coverImageOf(tester, '2026|光盘包装').alignment, Alignment.centerRight);
    expect(coverImageOf(tester, '2018|正常海报').alignment, Alignment.center);
  });

  testWidgets('详情页主视觉与 Hero 穿梭 widget 都用同一侧裁切', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    // 起飞前先看穿梭 widget：它若居中，飞行途中画面会与落点不一致。
    final Hero hero = tester.widget<Hero>(
      find
          .descendant(of: cardOf('2026|光盘包装'), matching: find.byType(Hero))
          .first,
    );
    final BuildContext context = tester.element(cardOf('2026|光盘包装'));
    final Widget shuttle = hero.flightShuttleBuilder!(
      context,
      const AlwaysStoppedAnimation<double>(0.5),
      HeroFlightDirection.push,
      context,
      context,
    );
    expect(
      ((shuttle as ClipRRect).child as MediaImage).alignment,
      Alignment.centerRight,
    );

    await tester.tap(cardOf('2026|光盘包装'));
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);

    final MediaImage poster = tester
        .widgetList<MediaImage>(
          find.descendant(
            of: find.byType(DetailScreen),
            matching: find.byType(MediaImage),
          ),
        )
        .firstWhere((MediaImage image) => (image.cacheWidth ?? 0) > 64);
    expect(poster.alignment, Alignment.centerRight);
  });

  testWidgets('「继续观看」的小缩略图同样按这一侧裁切', (WidgetTester tester) async {
    final AppState state = AppState(
      store: InMemorySettingsStore(
        AppSettings(
          libraries: <LibraryConfig>[LibraryConfig(path: library.path)],
          hasCompletedFirstRun: true,
          recent: <RecentPlay>[
            RecentPlay(
              episodePath:
                  '${library.path}${Platform.pathSeparator}[2026.10] 光盘包装 [Tag]'
                  '${Platform.pathSeparator}光盘包装 [01].mkv',
              episodeLabel: '第 01 集',
              title: '光盘包装',
              seriesKey: '2026|光盘包装',
              playedAt: DateTime(2026, 1, 1),
            ),
          ],
        ),
      ),
      detectHandler: (String preferred) async => r'C:\fake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      scanHandler: scanWithoutIsolate,
      cacheStore: const NullScanCacheStore(),
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    await pumpApp(tester, state);

    final MediaImage thumbnail = tester
        .widgetList<MediaImage>(find.byType(MediaImage))
        .firstWhere((MediaImage image) => image.cacheWidth == 120);
    expect(thumbnail.alignment, Alignment.centerRight);
  });
}
