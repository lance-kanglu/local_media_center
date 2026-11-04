import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/resume_point.dart';
import 'package:local_media_center/screens/detail/detail_hero.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

/// 详情页主视觉下的那行元数据 (首播日期 · 集数 · 外挂字幕 · 版本数)。
///
/// 窄窗口下长字幕目录名曾把整行撑出 RenderFlex overflow：这行是 `Row` 排的多段
/// 文本，谁都不可换行。量的是「窄窗口下会不会溢出」，溢出会让用例直接失败。
void main() {
  setUp(disableRealImageLoading);
  tearDown(enableRealImageLoading);

  MediaEntry entryWith({
    List<String> subtitleDirs = const <String>[],
    List<MediaTag> tags = const <MediaTag>[],
    String? episodeTitle,
  }) => MediaEntry(
    dirPath: 'D:/lib/作品',
    meta: MediaMeta(folderName: '作品', title: '作品', tags: tags),
    episodes: <MediaEpisode>[
      MediaEpisode(
        path: 'D:/lib/作品/作品 [01].mkv',
        fileName: '作品 [01].mkv',
        displayName: '作品 [01]',
        episodeTitle: episodeTitle,
        number: '01',
        numberValue: 1,
      ),
    ],
    subtitleDirs: subtitleDirs,
  );

  Future<void> pumpHero(
    WidgetTester tester, {
    required MediaEntry entry,
    required Size size,
    ThemeData? theme,
    ResumePoint? resume,
    bool withFavorite = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: DetailHero(
                series: MediaSeries(key: '0|作品', versions: <MediaEntry>[entry]),
                entry: entry,
                onPlayAll: () {},
                resume: resume,
                onResume: resume == null ? null : () {},
                onToggleFavorite: withFavorite ? () {} : null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('窄窗口下 meta 行不溢出，长字幕目录名也不会撑破', (WidgetTester tester) async {
    await pumpHero(
      tester,
      entry: entryWith(
        subtitleDirs: <String>[
          'SomeVeryLongSubtitleFolderName',
          'AnotherQuiteLongSubtitleFolder',
        ],
      ),
      // 海报 232 + 间距 34 之后，右边文字栏只剩 234 个逻辑像素：
      // 这行的文本远长于它，排不下时要换行 / 截断，而不是撑出 overflow。
      size: const Size(500, 520),
    );

    expect(tester.takeException(), isNull, reason: 'meta 行不该溢出');
    expect(find.textContaining('外挂字幕'), findsOneWidget);
  });

  testWidgets('宽窗口下元数据照常一行排开', (WidgetTester tester) async {
    await pumpHero(
      tester,
      entry: entryWith(subtitleDirs: <String>['Subs']),
      size: const Size(900, 520),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('外挂字幕'), findsOneWidget);
    expect(find.textContaining('集'), findsOneWidget);
  });

  testWidgets('同名标签只画一枚，两枚同名胶囊不会撞 key', (WidgetTester tester) async {
    // 目录名里同一个方括号出现两次 ([TRIGGER] 作品 [TRIGGER]) 会解析出两枚
    // 同名标签。胶囊的 key 是 hero-credit-<名字> / hero-technical-<名字>，
    // 不去重的话 debug 直接断言 Duplicate keys found。
    await pumpHero(
      tester,
      entry: entryWith(
        tags: <MediaTag>[
          const MediaTag(text: 'TRIGGER', kind: TagKind.studio),
          const MediaTag(text: 'TRIGGER', kind: TagKind.studio),
          const MediaTag(text: 'BDRip', kind: TagKind.spec),
          const MediaTag(text: 'BDRip', kind: TagKind.spec),
        ],
      ),
      size: const Size(900, 520),
    );

    expect(tester.takeException(), isNull, reason: '同名标签不该让 key 撞车');
    expect(find.text('TRIGGER'), findsOneWidget);
    expect(find.text('BDRip'), findsOneWidget);
  });

  testWidgets('导演 / 主演 / 其他标签也画在 credits 里', (WidgetTester tester) async {
    await pumpHero(
      tester,
      entry: entryWith(
        tags: <MediaTag>[
          const MediaTag(text: '新海诚', kind: TagKind.director),
          const MediaTag(text: '花泽香菜', kind: TagKind.actor),
          const MediaTag(text: '某工作室', kind: TagKind.other),
        ],
      ),
      size: const Size(900, 520),
    );

    expect(find.text('新海诚'), findsOneWidget);
    expect(find.text('花泽香菜'), findsOneWidget);
    expect(find.text('某工作室'), findsOneWidget);
  });

  testWidgets('看过这一版时五个操作按钮在 760 宽窗口下换行而不溢出', (WidgetTester tester) async {
    // 760 逻辑像素是 AGENTS 点名的窄窗：续播 / 从头播放 / 打开目录 / 复制路径 /
    // 收藏五个按钮排一行放不下。当初用 Row 在这里溢出过 123 像素，改成 Wrap；
    // 换回 Row 这条用例立刻红 (RenderFlex overflowed)。
    final MediaEntry entry = entryWith();
    await pumpHero(
      tester,
      entry: entry,
      size: const Size(760, 620),
      theme: AppTheme.dark(),
      resume: ResumePoint(episode: entry.episodes.single, versionIndex: 0),
      withFavorite: true,
    );

    expect(tester.takeException(), isNull, reason: '窄窗下这一排按钮要换行，不许溢出');
    expect(find.text('续播 第 01 集'), findsOneWidget);
    expect(find.text('从头播放'), findsOneWidget);
    expect(find.text('打开目录'), findsOneWidget);
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
  });

  testWidgets('续播按钮的文案最长只到常态的两倍宽，放不下的字收省略号', (WidgetTester tester) async {
    // 单集名称由文件名推断，没有集数时它可能是整整一条标题：按钮曾被撑到整栏宽，
    // 把同排另外四个按钮全挤到下一行。这里按「续播 第 N 集」这档常态文案的 2 倍
    // 封顶，超出的字在行尾收省略号 (见 `_ResumeLabel`)。
    const String longTitle = '色气满满的森日向子老师用哈啊哈啊的淫语从耳边把大脑都侵犯了，学生们在高潮中出里接受她的色气指导';

    Future<double> pumpAndMeasure(String? episodeTitle) async {
      final MediaEntry entry = entryWith(episodeTitle: episodeTitle);
      await pumpHero(
        tester,
        entry: entry,
        size: const Size(1400, 620),
        theme: AppTheme.dark(),
        resume: ResumePoint(episode: entry.episodes.single, versionIndex: 0),
      );
      return tester.getSize(find.byType(FilledButton)).width;
    }

    final double normalWidth = await pumpAndMeasure(null);
    expect(
      tester
          .renderObject<RenderParagraph>(find.text('续播 第 01 集'))
          .didExceedMaxLines,
      isFalse,
      reason: '常态文案要完整显示',
    );

    final double longWidth = await pumpAndMeasure(longTitle);
    expect(
      longWidth,
      lessThanOrEqualTo(normalWidth * 2),
      reason: '再长的集名也只允许长到常态的 2 倍 (常态 $normalWidth, 实测 $longWidth)',
    );
    expect(
      tester
          .renderObject<RenderParagraph>(find.text('续播 $longTitle'))
          .didExceedMaxLines,
      isTrue,
      reason: '放不下的字要被省略号收尾，而不是把按钮撑宽',
    );
  });

  testWidgets('详情页操作按钮按桌面的 32 高画，不再被 Android 触控目标撑高', (
    WidgetTester tester,
  ) async {
    await pumpHero(
      tester,
      entry: entryWith(),
      size: const Size(900, 520),
      theme: AppTheme.dark(),
    );

    final Finder play = find.widgetWithText(FilledButton, '播放全部');
    final Finder copy = find.widgetWithText(OutlinedButton, '复制路径');
    final double playHeight = tester.getSize(play).height;
    expect(playHeight, tester.getSize(copy).height, reason: '实心与描边按钮同高');
    expect(
      playHeight,
      lessThan(40),
      reason: 'Android 默认的 padded 触控目标会把按钮撑到 48，这里要跟 Windows 的 32 一致',
    );
  });
}
