import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:local_media_center/widgets/focusable_card.dart';
import 'package:local_media_center/widgets/poster_card.dart';

import 'test_helpers.dart';

/// 键盘导航：方向键移动焦点、Enter 确认、焦点在海报上时空格直接播放。
///
/// 焦点是不是真的落在某张卡片上，靠的是卡片内部那个 `FocusNode` 的
/// `hasPrimaryFocus` —— 它正是按键事件分发与描边绘制的依据；至于「描边画出来了
/// 没有」另有一条用例，只在那里断言绘制结果。
void main() {
  /// 1×1 的合法 PNG，作为 Thumbs 里的封面。
  const String coverPngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

  /// 四部作品：窄窗口下排成两行 (每行三张)，既能测左右也能测上下。
  const List<String> titles = <String>['阿尔法', '贝塔', '伽马', '德尔塔'];

  late Directory sandbox;
  late Directory library;
  late List<MpvPlayRequest> playLog;

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_keyboard_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}动画')
      ..createSync();
    playLog = <MpvPlayRequest>[];

    const String spec = '[VCB-Studio][BDRip 1080p AVC-8bit AAC][zh-Hans]';
    for (int i = 0; i < titles.length; i++) {
      final String title = titles[i];
      final String dir =
          '${library.path}${Platform.pathSeparator}'
          '[${2018 + i}.10] $title $spec';
      void write(String relativePath, List<int> bytes) {
        final File file = File('$dir${Platform.pathSeparator}$relativePath');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(bytes);
      }

      write(
        'Thumbs${Platform.pathSeparator}Cover.png',
        base64Decode(coverPngBase64),
      );
      write('$title [01].mp4', <int>[0]);
      write('$title [02].mp4', <int>[0]);
      if (i == 0) {
        write('Subs${Platform.pathSeparator}$title [01].zh-Hans.srt', <int>[0]);
      }
    }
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

  /// 窗口窄到只排得下三列，四部作品因此分成两行。
  Future<void> pumpApp(WidgetTester tester, AppState state) async {
    useLogicalViewSize(tester, const Size(760, 1000));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 卡片内部的 FocusNode：FocusableCard 把焦点节点建在 GestureDetector 之上，
  /// 从卡片里任意一个子控件往上找就能拿到它。
  FocusNode focusNodeOf(WidgetTester tester, Finder card) {
    final Finder inner = find
        .descendant(of: card, matching: find.byType(GestureDetector))
        .first;
    return Focus.of(tester.element(inner));
  }

  /// 把键盘焦点直接放到某张卡片上，作为按键导航的起点。
  Future<void> focusCard(WidgetTester tester, Finder card) async {
    focusNodeOf(tester, card).requestFocus();
    await tester.pumpAndSettle();
  }

  /// 当前持有焦点的海报下标，焦点不在海报上时为 null。
  int? focusedCardIndex(WidgetTester tester) {
    final Finder cards = find.byType(PosterCard);
    for (int i = 0; i < cards.evaluate().length; i++) {
      if (focusNodeOf(tester, cards.at(i)).hasPrimaryFocus) {
        return i;
      }
    }
    return null;
  }

  /// 这张海报是否画出了键盘焦点描边 (2 像素的强调色边框)。
  bool hasFocusRing(WidgetTester tester, Finder card) {
    return tester
        .widgetList<DecoratedBox>(
          find.descendant(of: card, matching: find.byType(DecoratedBox)),
        )
        .any((DecoratedBox box) {
          final Decoration decoration = box.decoration;
          if (decoration is! BoxDecoration) {
            return false;
          }
          final BoxBorder? border = decoration.border;
          return border is Border && border.top.width == 2;
        });
  }

  testWidgets('从没有焦点开始，按方向键能把焦点带到海报墙上', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);
    expect(focusedCardIndex(tester), isNull, reason: '启动时焦点不落在任何海报上');

    // 方向键从「没有焦点」出发时会先落到最上面的那个可聚焦控件 (顶部工具条的搜索框)，
    // 再按才进入海报墙 —— 这里不写死按几下，只要求几下之内一定能走到海报上。
    for (int i = 0; i < 4 && focusedCardIndex(tester) == null; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(focusedCardIndex(tester), isNotNull, reason: '按方向键应当能走到海报墙上');
  });

  testWidgets('方向键在相邻海报之间移动焦点', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    final Finder cards = find.byType(PosterCard);
    expect(cards, findsNWidgets(titles.length));

    await focusCard(tester, cards.at(0));
    expect(focusedCardIndex(tester), 0);

    // 左右：同一行里的相邻海报。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(focusedCardIndex(tester), 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(focusedCardIndex(tester), 0);

    // 上下：同一列的下一行，横向位置不变。
    final Offset first = tester.getCenter(cards.at(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final int? below = focusedCardIndex(tester);
    expect(below, isNotNull, reason: '方向键下应当把焦点移到下一行的海报上');
    final Offset belowCenter = tester.getCenter(cards.at(below!));
    expect(belowCenter.dy, greaterThan(first.dy));
    expect(belowCenter.dx, first.dx, reason: '上下移动应当留在同一列');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focusedCardIndex(tester), 0);

    // Tab 走的是同一套焦点系统，顺序按控件的阅读顺序。
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedCardIndex(tester), 1);

    // Shift + Tab 反向退回上一张。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(focusedCardIndex(tester), 0);
  });

  testWidgets('键盘聚焦的海报画出焦点描边，其它海报没有', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    final Finder cards = find.byType(PosterCard);
    await focusCard(tester, cards.at(0));
    // 键盘交互会把焦点高亮模式切成「传统」，焦点指示才会画出来 —— 真机上是
    // 按键之后才显示，鼠标点击不会给桌面端常见的焦点框。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(focusedCardIndex(tester), 1);
    expect(hasFocusRing(tester, cards.at(1)), isTrue);
    expect(hasFocusRing(tester, cards.at(0)), isFalse);
  });

  testWidgets('焦点在海报上按 Enter 进入详情页', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    final Finder card = find.byType(PosterCard).at(1);
    final String title = tester.widget<PosterCard>(card).series.title;
    await focusCard(tester, card);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byType(DetailScreen), findsOneWidget);
    expect(find.text('选集'), findsOneWidget);
    expect(find.text(title), findsWidgets);
    expect(playLog, isEmpty, reason: 'Enter 只是进详情页，不该顺手把视频交出去');
  });

  testWidgets('焦点在海报上按空格直接播放这一部', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    final Finder card = find.byType(PosterCard).at(2);
    final String title = tester.widget<PosterCard>(card).series.title;
    await focusCard(tester, card);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.byType(DetailScreen), findsNothing);
    expect(playLog.length, 1);
    expect(playLog.single.title, title);
    // 没有播放记录时从第一集开始。
    expect(playLog.single.episodes.single.fileName, '$title [01].mp4');
  });

  testWidgets('焦点在详情页的选集卡片上按 Enter 播这一集', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    await focusCard(tester, find.byType(PosterCard).at(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);

    final Finder tile = find.byKey(const ValueKey<String>('episode-1'));
    await focusCard(tester, tile);
    expect(focusNodeOf(tester, tile).hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(playLog.length, 1);
    expect(playLog.single.episodes.single.fileName, '${titles.first} [02].mp4');
    expect(playLog.single.episodeTitle, '第 02 集');
  });

  testWidgets('焦点环只在键盘操作后出现，鼠标点过就消失', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    await focusCard(tester, find.byType(PosterCard).at(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    final Finder tile = find.byKey(const ValueKey<String>('episode-0'));

    // 先用鼠标在空白处点一下：高亮模式切到 touch，与平时用鼠标操作过之后一样
    // (前面那次 Enter 已经把模式切成 traditional，所以这里必须先点一下)。
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    await focusCard(tester, tile);
    expect(focusNodeOf(tester, tile).hasPrimaryFocus, isTrue);
    expect(hasFocusRing(tester, tile), isFalse, reason: '鼠标点过之后不画焦点环');

    // controlLeft 是修饰键，只把高亮模式切到 traditional，不会移动焦点。
    await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(hasFocusRing(tester, tile), isTrue, reason: '键盘操作过就要画出来');

    // 鼠标点一下这张卡片：模式切回 touch，键盘焦点框立刻收走。
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(
      focusNodeOf(tester, tile).hasPrimaryFocus,
      isTrue,
      reason: '点击不该把焦点丢掉',
    );
    expect(hasFocusRing(tester, tile), isFalse, reason: '用鼠标点过之后不该再留键盘焦点框');

    await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(hasFocusRing(tester, tile), isTrue, reason: '再按键盘焦点环要回来');
  });

  testWidgets('标签知识里的标签不进焦点系统，同一栏的输入框与按钮照常可聚焦', (WidgetTester tester) async {
    final AppState state = await bootState();
    await pumpApp(tester, state);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();

    final Finder pool = find.byKey(const ValueKey<String>('tag-pool-studio'));
    await tester.ensureVisible(pool);
    await tester.pumpAndSettle();

    // 结构：标签胶囊是 Draggable + GestureDetector，没有 FocusableCard 那层焦点节点；
    // 同一栏下方的输入框与「添加」按钮是正常控件，仍在焦点系统里。
    expect(
      find.descendant(of: pool, matching: find.byType(FocusableCard)),
      findsNothing,
      reason: '标签胶囊不该带焦点节点',
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('tag-studio-input')),
        matching: find.byType(EditableText),
      ),
      findsOneWidget,
      reason: '输入框仍然可聚焦可输入',
    );

    // 行为：键盘把整页走一遍，焦点一次都不该落进标签栏里。
    final Element poolElement = tester.element(pool);
    for (int i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final BuildContext? focusContext =
          FocusManager.instance.primaryFocus?.context;
      if (focusContext is! Element) {
        continue;
      }
      bool insidePool = false;
      focusContext.visitAncestorElements((Element ancestor) {
        if (identical(ancestor, poolElement)) {
          insidePool = true;
          return false;
        }
        return true;
      });
      expect(insidePool, isFalse, reason: 'Tab 第 ${i + 1} 次时焦点落进了标签栏');
    }
  });
}
