import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 扫描诊断的界面侧：「这个目录为什么不在海报墙上」要说得出口。
///
/// 首页在「一个入口都没扫到」时给出空墙提示；设置页在媒体库行给出未收录
/// 数，点开列出样本路径。扫描端的行为 (什么算、什么不算) 在
/// library_scanner_test.dart 的「未收录目录的诊断」组里。
void main() {
  late Directory sandbox;
  late Directory mixedLibrary;

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_diagnostics_');
    mixedLibrary = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();

    void write(Directory base, String relative) {
      final File file = File('${base.path}${Platform.pathSeparator}$relative');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(<int>[0]);
    }

    write(
      mixedLibrary,
      '[2018.10] 古立特 [TRIGGER][VCB-Studio]${Platform.pathSeparator}Thumbs'
      '${Platform.pathSeparator}Cover.jpg',
    );
    write(
      mixedLibrary,
      '[2018.10] 古立特 [TRIGGER][VCB-Studio]${Platform.pathSeparator}'
      '古立特 [01].mp4',
    );
    write(mixedLibrary, '[存目] 孤独摇滚！${Platform.pathSeparator}孤独摇滚！ [01].mkv');
  });

  tearDown(() {
    enableRealImageLoading();
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  Future<AppState> bootState(List<LibraryConfig> libraries) async {
    final AppState state = AppState(
      store: InMemorySettingsStore(
        AppSettings(libraries: libraries, hasCompletedFirstRun: true),
      ),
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

  Future<void> pumpScreen(
    WidgetTester tester,
    AppState state,
    Widget screen,
  ) async {
    useLogicalViewSize(tester, const Size(1600, 1400));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('空墙提示：库里只有缺 Thumbs 的视频目录时，首页把原因说出来', (tester) async {
    // 这个库一个入口都没有，只有一个含视频的目录。
    final Directory onlyVideos = Directory(
      '${sandbox.path}${Platform.pathSeparator}散装',
    )..createSync();
    File('${onlyVideos.path}${Platform.pathSeparator}散装 [01].mp4')
        .writeAsBytesSync(<int>[0]);

    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: onlyVideos.path),
    ]);
    expect(state.library.emptyWallHint, isNotNull);

    await pumpScreen(tester, state, const HomeScreen());
    expect(find.textContaining('没有扫到海报入口'), findsOneWidget);
    expect(find.textContaining('缺少直接的 Thumbs 文件夹'), findsOneWidget);
  });

  testWidgets('库里有入口时不提示 (漏了几个目录的情况归设置页管)', (tester) async {
    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: mixedLibrary.path),
    ]);
    expect(state.library.emptyWallHint, isNull);

    await pumpScreen(tester, state, const HomeScreen());
    expect(find.textContaining('没有扫到海报入口'), findsNothing);
  });

  testWidgets('设置页给出未收录数，点开列出样本路径', (tester) async {
    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: mixedLibrary.path),
    ]);

    await pumpScreen(tester, state, const SettingsScreen());
    const String link = '另有 1 个目录含视频但没有 Thumbs 文件夹，未收录';
    expect(find.text(link), findsOneWidget);

    await tester.tap(find.text(link));
    await tester.pumpAndSettle();
    expect(find.textContaining('孤独摇滚'), findsWidgets);
    expect(find.textContaining('其余'), findsNothing);
  });

  testWidgets('样本封顶时弹窗说明还有多少没列出', (tester) async {
    // 201 个新目录加上 setUp 里的 1 个共 202，超过 200 的样本上限：
    // 计数给全，弹窗提示「其余 N 个未列出」。
    for (int i = 1; i <= 201; i++) {
      final File file = File(
        '${mixedLibrary.path}${Platform.pathSeparator}散装 $i'
        '${Platform.pathSeparator}散装 $i.mp4',
      );
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(<int>[0]);
    }
    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: mixedLibrary.path),
    ]);

    await pumpScreen(tester, state, const SettingsScreen());
    await tester.tap(find.text('另有 202 个目录含视频但没有 Thumbs 文件夹，未收录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('其余 2 个未列出'), findsOneWidget);
  });
}
