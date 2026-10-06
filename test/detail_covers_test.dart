import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_cover.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/screens/detail/detail_covers.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/media_image.dart';

import 'test_helpers.dart';

/// 详情页封面条：一张封面对哪几集、点击预览并跳集。
void main() {
  setUp(disableRealImageLoading);
  tearDown(enableRealImageLoading);

  MediaEntry entry(int episodes, int covers) => MediaEntry(
    dirPath: 'D:/lib/作品',
    meta: const MediaMeta(folderName: '作品', title: '作品'),
    episodes: <MediaEpisode>[
      for (int i = 0; i < episodes; i++)
        MediaEpisode(
          path: 'D:/lib/作品/第$i集.mkv',
          fileName: '第$i集.mkv',
          displayName: '第$i集',
          number: '${i + 1}'.padLeft(2, '0'),
          numberValue: i + 1,
        ),
    ],
    covers: <MediaCover>[
      for (int i = 0; i < covers; i++)
        MediaCover(path: 'D:/lib/作品/Thumbs/Cover ${i + 1}.jpg'),
    ],
  );

  Future<void> pumpStrip(
    WidgetTester tester,
    MediaEntry value, {
    int active = 0,
    ValueChanged<int>? onTap,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 900,
              child: CoverStrip(
                entry: value,
                activeIndex: active,
                onTap: onTap ?? (int index) {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 封面条里那一张缩略图 (按封面路径区分)。
  Finder thumb(String name) => find.descendant(
    of: find.byType(CoverStrip),
    matching: find.byWidgetPredicate(
      (Widget widget) => widget is MediaImage && widget.path!.endsWith(name),
    ),
  );

  testWidgets('一张封面对一集：每张下面写着集数', (WidgetTester tester) async {
    await pumpStrip(tester, entry(4, 4));

    expect(find.text('封面'), findsOneWidget);
    expect(find.text('4 张 · 每张对一集'), findsOneWidget);
    for (int i = 1; i <= 4; i++) {
      expect(thumb('Cover $i.jpg'), findsOneWidget, reason: '第 $i 张封面');
      expect(
        find.descendant(
          of: find.byType(CoverStrip),
          matching: find.text('0$i'),
        ),
        findsOneWidget,
        reason: '第 $i 张下面写它的集数',
      );
    }
  });

  testWidgets('数量不等时写出覆盖的集数区间', (WidgetTester tester) async {
    await pumpStrip(tester, entry(3, 2));

    expect(find.text('2 张 · 按集数均分'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CoverStrip),
        matching: find.text('01-02'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(CoverStrip), matching: find.text('03')),
      findsOneWidget,
    );
  });

  testWidgets('只有一张封面时整条不出现', (WidgetTester tester) async {
    await pumpStrip(tester, entry(1, 1));
    expect(find.byType(CoverStrip), findsOneWidget);
    expect(find.text('封面'), findsNothing);
  });

  testWidgets('点哪一张就上报哪一张的序号', (WidgetTester tester) async {
    final List<int> tapped = <int>[];
    await pumpStrip(tester, entry(3, 3), onTap: tapped.add);

    await tester.tap(thumb('Cover 3.jpg'));
    await tester.pump();

    expect(tapped, <int>[2]);
  });

  testWidgets('选中的那张用强调色描边', (WidgetTester tester) async {
    await pumpStrip(tester, entry(3, 3), active: 1);

    Color borderOf(int index) {
      final Container box = tester.widget<Container>(
        find
            .ancestor(
              of: thumb('Cover ${index + 1}.jpg'),
              matching: find.byType(Container),
            )
            .first,
      );
      return ((box.decoration! as BoxDecoration).border! as Border).top.color;
    }

    expect(borderOf(1), AppTheme.accent);
    expect(borderOf(0), AppTheme.divider);
  });

  testWidgets('悬停的那张缩略图描边变强调色，移开后收回分隔线', (WidgetTester tester) async {
    await pumpStrip(tester, entry(3, 3), active: 0);

    Color borderOf(int index) {
      final AnimatedContainer box = tester.widget<AnimatedContainer>(
        find
            .ancestor(
              of: thumb('Cover ${index + 1}.jpg'),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      return ((box.decoration! as BoxDecoration).border! as Border).top.color;
    }

    // 常态：选中的那张是满强调色，其余是分隔线色。
    expect(borderOf(0), AppTheme.accent);
    expect(borderOf(1), AppTheme.divider);

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(thumb('Cover 2.jpg')));
    await tester.pumpAndSettle();

    // 悬停把描边点亮到与选集卡片同一个值 (强调色压到 0.65)，但不抢选中那圈满强调色。
    expect(borderOf(1), AppTheme.accent.withValues(alpha: 0.65));
    expect(borderOf(0), AppTheme.accent, reason: '悬停只是点亮自己，不改「当前封面」');

    await gesture.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(borderOf(1), AppTheme.divider, reason: '指针移开后描边要收回去');
  });
}
