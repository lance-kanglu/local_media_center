import 'package:flutter/material.dart';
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
