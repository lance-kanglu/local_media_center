import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/screens/settings/settings_naming.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/scan_cache.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 命名规则面板：判据改完要落盘并重扫，写坏了要拦住，恢复默认要真的回到默认。
void main() {
  setUp(disableRealImageLoading);
  tearDown(enableRealImageLoading);

  /// 配置走内存替身、扫描走同步通道，时序完全由测试掌握 (见 test_helpers 顶部)。
  /// [scanLog] 每被扫描一次追加一条，用来断言「改判据确实触发了重扫」。
  Future<AppState> makeState({
    AppSettings? settings,
    InMemorySettingsStore? store,
    List<String>? scanLog,
  }) async {
    final AppState state = AppState(
      store: store ?? InMemorySettingsStore(settings ?? const AppSettings()),
      cacheStore: const NullScanCacheStore(),
      detectHandler: (String preferred) async => null,
      consoleCheckHandler: (String path) async => false,
      scanHandler:
          (
            List<LibraryConfig> libraries, {
            void Function(int index, LibraryScanResult result)? onProgress,
            TagKnowledge? knowledge,
            NamingRules? rules,
          }) async {
            scanLog?.add(rules?.titleSplit.name ?? '');
            return ScanReport(
              libraries: const <LibraryScanResult>[],
              elapsed: Duration.zero,
            );
          },
      playHandler: (MpvPlayRequest request) async =>
          MpvLaunchResult.success(request.executable, request.episodes.length),
    );
    await state.bootstrap();
    return state;
  }

  Future<void> pumpPanel(WidgetTester tester, AppState state) async {
    useLogicalViewSize(tester, const Size(1600, 1400));
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: NamingRulesSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> apply(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, '应用并重新扫描'));
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, String key) => tester
      .widget<TextField>(find.byKey(ValueKey<String>(key)))
      .controller!
      .text;

  testWidgets('面板把当前判据填进输入框', (WidgetTester tester) async {
    final AppState state = await makeState();
    await pumpPanel(tester, state);

    expect(
      textOf(tester, 'naming-premiere'),
      NamingRules.defaultPremierePattern,
    );
    expect(
      textOf(tester, 'naming-episode-number'),
      NamingRules.defaultEpisodeNumberPattern,
    );
    expect(textOf(tester, 'naming-episode-fallbacks'), contains('第\\s*'));
    expect(
      textOf(tester, 'naming-episode-noise'),
      NamingRules.defaultEpisodeNoisePattern,
    );
  });

  testWidgets('改判据后点应用，落盘并用新判据重新扫描', (WidgetTester tester) async {
    final List<String> scanLog = <String>[];
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: r'D:\media')],
      ),
    );
    final AppState state = await makeState(store: store, scanLog: scanLog);

    await pumpPanel(tester, state);
    await tester.enterText(
      find.byKey(const ValueKey<String>('naming-episode-number')),
      r'^EP(\d+)$',
    );
    await tester.tap(find.byType(DropdownButton<TitleSplitPolicy>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(TitleSplitPolicy.matchOnly.label));
    await tester.pumpAndSettle();
    await apply(tester);

    final NamingRules saved = state.config.settings.namingRules;
    expect(saved.episodeNumberPattern, r'^EP(\d+)$');
    expect(saved.titleSplit, TitleSplitPolicy.matchOnly);
    expect(store.saveCount, 1);
    // 启动扫一次 (默认判据)，应用后再扫一次 (新判据)。
    expect(scanLog, <String>['matchThenFirst', 'matchOnly']);
  });

  testWidgets('判据写坏时拦住，既不落盘也不重扫', (WidgetTester tester) async {
    final List<String> scanLog = <String>[];
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(
        libraries: <LibraryConfig>[LibraryConfig(path: r'D:\media')],
      ),
    );
    final AppState state = await makeState(store: store, scanLog: scanLog);

    await pumpPanel(tester, state);
    await tester.enterText(
      find.byKey(const ValueKey<String>('naming-tag-spec')),
      r'(?:1080p',
    );
    await apply(tester);

    expect(find.textContaining('不是合法的正则表达式'), findsOneWidget);
    expect(
      state.config.settings.namingRules.tagSpecPattern,
      NamingRules.defaultTagSpecPattern,
    );
    expect(store.saveCount, 0);
    // 只有启动那一次扫描。
    expect(scanLog, <String>['matchThenFirst']);
  });

  testWidgets('恢复默认把改过的判据与策略一并回到默认', (WidgetTester tester) async {
    final AppState state = await makeState(
      settings: const AppSettings(
        namingRules: NamingRules(
          episodeNumberPattern: r'^EP(\d+)$',
          titleSplit: TitleSplitPolicy.off,
        ),
      ),
    );
    await pumpPanel(tester, state);

    expect(textOf(tester, 'naming-episode-number'), r'^EP(\d+)$');

    await tester.tap(find.widgetWithText(OutlinedButton, '恢复默认'));
    await tester.pumpAndSettle();

    expect(state.config.settings.namingRules, NamingRules.defaults);
    expect(
      textOf(tester, 'naming-episode-number'),
      NamingRules.defaultEpisodeNumberPattern,
    );
    expect(find.textContaining('不是合法的正则表达式'), findsNothing);
  });
}
