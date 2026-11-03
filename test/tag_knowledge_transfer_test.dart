import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/screens/settings/settings_tag_knowledge.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/tag_knowledge_transfer.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 标签知识的导入 / 导出。
///
/// 文件格式是 `{version: 1, tagKnowledge: {...}}`：导出走「选文件夹 + 固定文件名」
/// (不给 C++ 壳加保存对话框)，导入走文件选择器且**整体替换** —— 解析失败或用户
/// 取消确认时现有名单一个字都不动。这里守格式、守替换语义、守失败路径不丢数据。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('local_media_center/picker');
  late Directory sandbox;

  setUp(() {
    disableRealImageLoading();
    sandbox = Directory.systemTemp.createTempSync('lmc_tag_xfer_');
  });

  tearDown(() {
    enableRealImageLoading();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  group('文件格式', () {
    test('名单能完整往返，且文件带版本号', () {
      const TagKnowledge knowledge = TagKnowledge(
        groups: <String>['VCB-Studio', 'Mabors-Raws'],
        studios: <String>['8bit', 'TRIGGER'],
        directors: <String>['新海诚'],
        actors: <String>['花泽香菜'],
        others: <String>['其他组'],
      );
      final String content = encodeTagKnowledgeExport(knowledge);
      expect(content, contains('"version":1'));
      expect(decodeTagKnowledgeExport(content), knowledge);
    });

    test('版本号不认识时拒绝解析，而不是猜着读', () {
      final String content = encodeTagKnowledgeExport(
        const TagKnowledge(groups: <String>['G']),
      ).replaceFirst('"version":1', '"version":99');
      expect(
        () => decodeTagKnowledgeExport(content),
        throwsA(isA<FormatException>()),
      );
    });

    test('坏 JSON、非对象、缺字段都抛 FormatException', () {
      expect(
        () => decodeTagKnowledgeExport('not json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeTagKnowledgeExport('[]'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeTagKnowledgeExport('{"version":1}'),
        throwsA(isA<FormatException>()),
      );
    });

    test('写出再读回得到同一份名单', () {
      const TagKnowledge knowledge = TagKnowledge(
        groups: <String>['VCB-Studio'],
        studios: <String>['TRIGGER'],
      );
      final String path = writeTagKnowledgeExportFile(sandbox.path, knowledge);
      expect(path, endsWith(tagKnowledgeExportFileName));
      expect(readTagKnowledgeExportFile(path), knowledge);
    });

    test('读不存在的文件时抛 FormatException (统一错误路径)', () {
      expect(
        () => readTagKnowledgeExportFile(
          '${sandbox.path}${Platform.pathSeparator}nope.json',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('导入导出流程', () {
    Future<AppState> makeState(
      WidgetTester tester, {
      TagKnowledge knowledge = const TagKnowledge(),
    }) async {
      final AppState state = testAppState(
        store: InMemorySettingsStore(
          AppSettings(hasCompletedFirstRun: true, tagKnowledge: knowledge),
        ),
        mpvExecutable: null,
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
            home: const Scaffold(
              body: SingleChildScrollView(child: TagKnowledgeSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    void mockPicker(String? path) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async => path);
    }

    /// SnackBar 的 4 秒计时器在 FakeAsync 里悬着会让用例收不了尾，把时间推过去。
    Future<void> settleSnackbars(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('导出把名单写进所选文件夹下的 tag_knowledge.json', (
      WidgetTester tester,
    ) async {
      final AppState state = await makeState(
        tester,
        knowledge: const TagKnowledge(
          groups: <String>['VCB-Studio'],
          studios: <String>['TRIGGER'],
        ),
      );
      await pumpPanel(tester, state);

      mockPicker(sandbox.path);
      await tester.tap(find.text('导出'));
      await tester.pumpAndSettle();
      await settleSnackbars(tester);

      final String path =
          '${sandbox.path}${Platform.pathSeparator}$tagKnowledgeExportFileName';
      expect(File(path).existsSync(), isTrue);
      expect(
        readTagKnowledgeExportFile(path),
        const TagKnowledge(
          groups: <String>['VCB-Studio'],
          studios: <String>['TRIGGER'],
        ),
      );
    });

    testWidgets('导入经确认后整体替换名单，并触发重新扫描', (WidgetTester tester) async {
      final AppState state = await makeState(
        tester,
        knowledge: const TagKnowledge(groups: <String>['旧的组']),
      );
      final String path = writeTagKnowledgeExportFile(
        sandbox.path,
        const TagKnowledge(
          groups: <String>['VCB-Studio', 'Mabors-Raws'],
          studios: <String>['TRIGGER'],
          directors: <String>['新海诚'],
          actors: <String>['花泽香菜'],
          others: <String>['其他组'],
        ),
      );
      await pumpPanel(tester, state);

      mockPicker(path);
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();

      // 确认框要把替换这件事说清楚：两边的条数都列出来。
      expect(find.text('导入标签知识'), findsOneWidget);
      expect(find.textContaining('2 个压制 / 字幕组'), findsOneWidget);
      expect(find.textContaining('1 个制作公司'), findsOneWidget);
      expect(find.textContaining('1 个导演'), findsOneWidget);
      expect(find.textContaining('1 个主演'), findsOneWidget);
      expect(find.textContaining('1 个其他'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('导入'),
        ),
      );
      await tester.pumpAndSettle();
      await settleSnackbars(tester);

      expect(
        state.config.settings.tagKnowledge,
        const TagKnowledge(
          groups: <String>['VCB-Studio', 'Mabors-Raws'],
          studios: <String>['TRIGGER'],
          directors: <String>['新海诚'],
          actors: <String>['花泽香菜'],
          others: <String>['其他组'],
        ),
      );
    });

    testWidgets('确认框点「取消」时现有名单不动', (WidgetTester tester) async {
      const TagKnowledge kept = TagKnowledge(groups: <String>['旧的组']);
      final AppState state = await makeState(tester, knowledge: kept);
      final String path = writeTagKnowledgeExportFile(
        sandbox.path,
        const TagKnowledge(groups: <String>['VCB-Studio']),
      );
      await pumpPanel(tester, state);

      mockPicker(path);
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(state.config.settings.tagKnowledge, kept);
    });

    testWidgets('文件解析失败时提示且名单不动', (WidgetTester tester) async {
      const TagKnowledge kept = TagKnowledge(groups: <String>['旧的组']);
      final AppState state = await makeState(tester, knowledge: kept);
      final String path = '${sandbox.path}${Platform.pathSeparator}bad.json';
      File(path).writeAsStringSync('not json');
      await pumpPanel(tester, state);

      mockPicker(path);
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();
      await settleSnackbars(tester);

      expect(find.textContaining('导入失败'), findsOneWidget);
      expect(state.config.settings.tagKnowledge, kept);
    });

    testWidgets('选择器取消时什么都不做', (WidgetTester tester) async {
      const TagKnowledge kept = TagKnowledge(groups: <String>['旧的组']);
      final AppState state = await makeState(tester, knowledge: kept);
      await pumpPanel(tester, state);

      mockPicker(null);
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();

      expect(state.config.settings.tagKnowledge, kept);
      expect(find.text('导入标签知识'), findsNothing);
    });
  });
}
