import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/screens/settings_screen.dart';
import 'package:local_media_center/services/library_scanner.dart';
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
    final AppState state = testAppState(
      store: InMemorySettingsStore(
        AppSettings(libraries: libraries, hasCompletedFirstRun: true),
      ),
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

  testWidgets('设置页给出未收录提示，点开列出样本路径', (tester) async {
    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: mixedLibrary.path),
    ]);

    await pumpScreen(tester, state, const SettingsScreen());
    expect(find.text('存在未收录的目录'), findsOneWidget);

    await tester.tap(find.text('存在未收录的目录'));
    await tester.pumpAndSettle();
    expect(find.text('未收录的目录'), findsOneWidget);
    expect(find.textContaining('孤独摇滚'), findsWidgets);
    expect(find.textContaining('其余'), findsNothing);
  });

  testWidgets('未收录提示与路径左对齐、文字是琥珀金，键盘能打开弹窗', (tester) async {
    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: mixedLibrary.path),
    ]);

    await pumpScreen(tester, state, const SettingsScreen());

    final Finder pathText = find.text(mixedLibrary.path);
    final Finder link = find.text('存在未收录的目录');
    final Finder button = find.ancestor(
      of: link,
      matching: find.byType(TextButton),
    );
    expect(pathText, findsOneWidget);
    expect(link, findsOneWidget);
    expect(button, findsOneWidget, reason: '提示要是一个能聚焦的 TextButton');

    // 左边缘与上面的路径齐平 —— 内边距不为零时会被按钮自己顶进去 6 像素。
    expect(
      tester.getTopLeft(link).dx,
      tester.getTopLeft(pathText).dx,
      reason: '提示文字要与同一行上面的路径左对齐',
    );

    // 文字是琥珀金，量的是画出来的颜色：ButtonStyle 的前景色经
    // `Material.textStyle` 落到子级文字上。
    expect(
      DefaultTextStyle.of(tester.element(link)).style.color,
      AppTheme.accent,
      reason: '提示文字要画成琥珀金',
    );

    // 骨子里是 TextButton，看着仍是一行文字：没有底色，也不留悬停高亮。
    final ButtonStyle style = tester.widget<TextButton>(button).style!;
    expect(style.backgroundColor, isNull);
    expect(style.overlayColor!.resolve(<WidgetState>{}), Colors.transparent);

    // 键盘可达：Tab 走得到它 (裸 GestureDetector 做不到这一点)，Enter 打开弹窗。
    final FocusNode buttonFocus = Focus.of(tester.element(link));
    bool reached = false;
    for (int i = 0; i < 60 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      reached = buttonFocus.hasFocus;
    }
    expect(reached, isTrue, reason: 'Tab 应当能走到这行提示');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('未收录的目录'), findsOneWidget);
  });

  testWidgets('读不了的目录：首页说清类别，设置页在行里给出数量', (tester) async {
    // Windows 上造不出 EACCES (要改 ACL、还会污染临时目录)，用列举替身抛一个
    // EACCES —— 判据只看 osError 码，与真机上的异常同一套，见
    // library_scanner_test.dart 的「不可读目录的诊断」。
    final Directory locked = Directory(
      '${mixedLibrary.path}${Platform.pathSeparator}锁着的',
    )..createSync();
    final List<FileSystemEntity> Function(Directory) fallback =
        LibraryScanner.listDirectory;
    LibraryScanner.debugSetDirectoryLister((Directory dir) {
      if (dir.path == locked.path) {
        throw FileSystemException(
          'Cannot open directory',
          dir.path,
          // 5 是 Windows 的 ERROR_ACCESS_DENIED (判读按平台分表，见
          // `ScanIssueKind.fromOsErrorCode`)。
          OSError('Permission denied', 5),
        );
      }
      return fallback(dir);
    });
    addTearDown(() => LibraryScanner.debugSetDirectoryLister(null));

    final AppState state = await bootState(<LibraryConfig>[
      LibraryConfig(path: mixedLibrary.path),
    ]);
    expect(state.library.scanError, contains('权限不足'));

    await pumpScreen(tester, state, const HomeScreen());
    expect(find.textContaining('个目录读不了'), findsOneWidget);

    await pumpScreen(tester, state, const SettingsScreen());
    expect(find.textContaining('个海报入口 · 1 个目录读不了'), findsWidgets);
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
    await tester.tap(find.text('存在未收录的目录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('其余 2 个未列出'), findsOneWidget);
  });
}
