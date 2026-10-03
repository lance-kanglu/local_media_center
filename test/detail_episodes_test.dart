import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/screens/detail/detail_episodes.dart';
import 'package:local_media_center/theme/app_theme.dart';

/// 选集卡片上的主行文字与左侧徽章。
///
/// 主行取谁由 [MediaEpisode.label] 决定 (单集名称 → 集数 → 文件名)，这里钉住卡片
/// 把它画在哪儿；另外钉住没有集数时徽章不再是三角播放键 —— 行尾那颗播放图标已经
/// 表达了这个意思，同一个按钮上出现两次会看不出左侧在说什么。
void main() {
  setUp(() {
    // 悬停高亮被 `FocusManager.highlightMode` 门控：桌面端 (Windows) 初始是
    // traditional，鼠标一停上去就亮；测试环境按 android 解析、初始是 touch，
    // 悬停整个不生效 (而本应用只有 Windows 一个目标)。这里显式钉成桌面那一档。
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  });

  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  Future<void> pumpTile(WidgetTester tester, MediaEpisode episode) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: Center(
            child: SizedBox(
              width: 268,
              child: EpisodeTile(episode: episode, onTap: () {}),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('悬停与键盘聚焦都会上报', (WidgetTester tester) async {
    final List<bool> hovered = <bool>[];
    final List<bool> focused = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: Center(
            child: SizedBox(
              width: 268,
              child: EpisodeTile(
                episode: const MediaEpisode(
                  path: r'E:\里番\a.mp4',
                  fileName: 'a.mp4',
                  displayName: 'a',
                  number: '01',
                  numberValue: 1,
                ),
                onTap: () {},
                onHoverChanged: hovered.add,
                onFocusChanged: focused.add,
              ),
            ),
          ),
        ),
      ),
    );

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(find.byType(EpisodeTile)));
    await tester.pump();
    expect(hovered, <bool>[true], reason: '鼠标进入卡片');

    await gesture.moveTo(const Offset(5, 500));
    await tester.pump();
    expect(hovered, <bool>[true, false], reason: '鼠标离开卡片');

    // 方向键把焦点移过来：主视觉要跟着换，靠的就是这条上报。
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused, <bool>[true]);
  });

  testWidgets('有单集名称时主行显示名称，徽章照旧是集数', (WidgetTester tester) async {
    await pumpTile(
      tester,
      const MediaEpisode(
        path: r'E:\里番\a.mp4',
        fileName: 'a.mp4',
        displayName: '[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人',
        episodeTitle: '八尺大人',
        number: '01',
        numberValue: 1,
        sizeBytes: 1024 * 1024 * 1024,
      ),
    );

    expect(find.text('八尺大人'), findsOneWidget);
    expect(find.text('01'), findsOneWidget);
    expect(find.text('1.0 GB'), findsOneWidget);
    expect(find.byIcon(Icons.movie_creation_rounded), findsNothing);
  });

  testWidgets('没有集数时徽章换场记板，主行退回文件名', (WidgetTester tester) async {
    await pumpTile(
      tester,
      const MediaEpisode(
        path: r'E:\里番\b.mkv',
        fileName: 'b.mkv',
        displayName: '剧场版 总集篇',
        marks: <String>['OVA'],
        sizeBytes: 2 * 1024 * 1024,
      ),
    );

    expect(find.text('剧场版 总集篇'), findsOneWidget);
    expect(find.text('OVA · 2.0 MB'), findsOneWidget);
    expect(find.byIcon(Icons.movie_creation_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    // 行尾那颗播放键还在，只是不再兼职徽章。
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsOneWidget);
  });
}
