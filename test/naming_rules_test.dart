import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/services/episode_name_parser.dart';
import 'package:local_media_center/services/folder_name_parser.dart';
import 'package:local_media_center/services/settings_store.dart';

/// 规则表的两端各钉一组：往回是 JSON 往返，往前是「改一条判据就改一个解析结果」。
/// 默认规则下的行为由 episode_name_parser_test / folder_name_parser_test 整体守着。
void main() {
  group('JSON 往返', () {
    test('默认规则往返后逐项相同', () {
      expect(
        NamingRules.fromJson(NamingRules.defaults.toJson()),
        NamingRules.defaults,
      );
    });

    test('改过的规则往返后逐项相同', () {
      const NamingRules custom = NamingRules(
        premierePattern: r'^〈(\d{4})〉$',
        episodeNumberPattern: r'^EP(\d+)$',
        episodeFallbackPatterns: <String>[r'v(\d{2})$'],
        episodeNoisePattern: r'(?:x264)',
        tagSpecPattern: r'(?:1080p)',
        tagLanguagePattern: r'^cn$',
        titleSplit: TitleSplitPolicy.matchOnly,
      );
      expect(NamingRules.fromJson(custom.toJson()), custom);
    });

    test('缺键的旧配置回落到默认判据', () {
      const NamingRules rules = NamingRules();
      expect(rules, NamingRules.defaults);
      expect(rules.isDefault, isTrue);
    });

    test('空字符串与坏枚举按默认处理，但空兜底列表是「用户清空」', () {
      final NamingRules rules = NamingRules.fromJson(<String, dynamic>{
        'premiere': '',
        'episodeFallbacks': <String>[],
        'titleSplit': '不存在的策略',
      });
      // 单条判据写空白回落默认；兜底列表是**键在但空**，说明用户故意关掉了
      // 全部兜底写法 —— 收下空表，别再悄悄塞回默认那三条。
      expect(rules.premierePattern, NamingRules.defaultPremierePattern);
      expect(rules.titleSplit, TitleSplitPolicy.matchThenFirst);
      expect(rules.episodeFallbackPatterns, isEmpty);
      expect(rules.isDefault, isFalse);
    });

    test('旧配置里没有兜底键时才回落默认三条', () {
      final NamingRules rules = NamingRules.fromJson(<String, dynamic>{
        'premiere': NamingRules.defaultPremierePattern,
      });
      expect(
        rules.episodeFallbackPatterns,
        NamingRules.defaultEpisodeFallbackPatterns,
      );
      expect(rules, NamingRules.defaults);
    });

    test('兜底列表类型写坏时按没写处理，不拖崩配置', () {
      final NamingRules rules = NamingRules.fromJson(<String, dynamic>{
        'episodeFallbacks': 'not-a-list',
      });
      expect(
        rules.episodeFallbackPatterns,
        NamingRules.defaultEpisodeFallbackPatterns,
      );
    });

    test('清空兜底后往返仍是空 (不会重启后又长回来)', () {
      final NamingRules cleared = NamingRules.defaults.copyWith(
        episodeFallbackPatterns: const <String>[],
      );
      expect(NamingRules.fromJson(cleared.toJson()), cleared);
    });

    test('命名判据随 AppSettings 落盘并读回', () {
      const NamingRules custom = NamingRules(titleSplit: TitleSplitPolicy.off);
      final AppSettings saved = AppSettings(namingRules: custom);
      final AppSettings loaded = AppSettings.fromJson(saved.toJson());
      expect(loaded.namingRules, custom);
    });
  });

  group('判据表真的说了算', () {
    test('默认规则解析真实文件名 (与历来行为一致)', () {
      final EpisodeNameParser parser = EpisodeNameParser();
      final MediaEpisode episode = parser.parse(
        r'D:\lib\[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人.mp4',
        seriesTitle: '八尺八话快乐轮回 ～异形怪异谈～',
      )!;
      expect(episode.number, '01');
      expect(episode.episodeTitle, '八尺大人');
    });

    test('换一条兜底写法，认出来的集数跟着变', () {
      final EpisodeNameParser legacy = EpisodeNameParser();
      final EpisodeNameParser custom = EpisodeNameParser(
        rules: const NamingRules(
          episodeFallbackPatterns: <String>[r'v(\d{2})$'],
        ),
      );
      const String path = r'D:\lib\作品 v03.mkv';
      expect(legacy.parse(path)!.number, isNull);
      expect(custom.parse(path)!.number, '03');
    });

    test('兜底写法的顺序决定谁生效', () {
      // 文件名同时满足两条时，表里靠前的那条说了算。
      final EpisodeNameParser dashedFirst = EpisodeNameParser(
        rules: const NamingRules(
          episodeFallbackPatterns: <String>[
            r'[-–—]\s*(\d{1,4})(?:\s|$)',
            r'第\s*(\d{1,4})\s*[话話集]',
          ],
        ),
      );
      final MediaEpisode episode = dashedFirst.parse(
        r'D:\lib\作品 - 09 第03话.mkv',
      )!;
      expect(episode.number, '09');
    });

    test('方括号集数判据换成 EPxx 写法', () {
      final EpisodeNameParser parser = EpisodeNameParser(
        rules: const NamingRules(episodeNumberPattern: r'^EP(\d+)$'),
      );
      final MediaEpisode episode = parser.parse(r'D:\lib\作品 [EP07].mkv')!;
      // number 是认出来的那一段原文，numberValue 取捕获组。
      expect(episode.number, 'EP07');
      expect(episode.numberValue, 7);
      // 旧判据下的 `[01]` 不再是集数，成了标记。
      final MediaEpisode legacy = parser.parse(r'D:\lib\作品 [01].mkv')!;
      expect(legacy.number, isNull);
      expect(legacy.marks, <String>['01']);
    });

    test('首播日期判据换写法后，日期归日期', () {
      final FolderNameParser parser = FolderNameParser(
        rules: const NamingRules(premierePattern: r'^FY(\d{4})$'),
      );
      final MediaMeta meta = parser.parse('[FY2024] 作品 [A组]');
      expect(meta.year, 2024);
      expect(meta.title, '作品');
    });

    test('默认噪音判据的短词按整词匹配', () {
      // 解析器拿这条正则做子串匹配 (`hasMatch`)：短词不补边界时 `[Scans]` 命中
      // `sc`、`[Escape]` 也命中 `sc`，正常标记会被当噪音吞掉。
      final RegExp noise = RegExp(
        NamingRules.defaultEpisodeNoisePattern,
        caseSensitive: false,
      );
      expect(noise.hasMatch('SC'), isTrue);
      expect(noise.hasMatch('1080p'), isTrue);
      // `\bbd\b` 不再命中组合词，所以这几个要显式列在判据里，否则会从噪音
      // 变成标记 (等于顺手引入一种新行为)。
      expect(noise.hasMatch('BDRip'), isTrue);
      expect(noise.hasMatch('WebRip'), isTrue);
      expect(noise.hasMatch('Scans'), isFalse);
      expect(noise.hasMatch('Escape'), isFalse);
    });

    test('方括号噪音判据说了算：命中排掉，不命中的留成标记', () {
      final EpisodeNameParser parser = EpisodeNameParser(
        rules: const NamingRules(episodeNoisePattern: r'(?:repack)'),
      );
      final MediaEpisode noisy = parser.parse(r'D:\lib\作品 [01][DTS].mkv')!;
      expect(noisy.marks, <String>['DTS']);
      final MediaEpisode clean = parser.parse(r'D:\lib\作品 [01][repack].mkv')!;
      expect(clean.marks, isEmpty);
    });

    test('标签规格判据换了之后，规格与未知互换', () {
      final FolderNameParser parser = FolderNameParser(
        rules: const NamingRules(tagSpecPattern: r'(?:BDRip)'),
      );
      final MediaMeta meta = parser.parse('作品 [BDRip][1080p]');
      expect(meta.textsOf(TagKind.spec), <String>['BDRip']);
      expect(meta.textsOf(TagKind.unknown), <String>['1080p']);
    });

    test('拆分策略：只按作品名匹配，对不上时不猜', () {
      final EpisodeNameParser matchThenFirst = EpisodeNameParser();
      final EpisodeNameParser matchOnly = EpisodeNameParser(
        rules: const NamingRules(titleSplit: TitleSplitPolicy.matchOnly),
      );
      const String path = r'D:\lib\榨精病栋 [06] ～沼尻篇～.mp4';
      // 简繁对不上时，历来行为是把第一段当作品名 (这里恰好猜对了)。
      expect(
        matchThenFirst.parse(path, seriesTitle: '榨精病棟')!.episodeTitle,
        '～沼尻篇～',
      );
      // 只认同名的策略下对不上就是不猜。
      expect(matchOnly.parse(path, seriesTitle: '榨精病棟')!.episodeTitle, isNull);
      // 对得上时两种策略一致。
      expect(matchOnly.parse(path, seriesTitle: '榨精病栋')!.episodeTitle, '～沼尻篇～');
    });

    test('拆分策略：关掉后不再出单集名称', () {
      final EpisodeNameParser parser = EpisodeNameParser(
        rules: const NamingRules(titleSplit: TitleSplitPolicy.off),
      );
      final MediaEpisode episode = parser.parse(
        r'D:\lib\作品 [01] 单集名.mkv',
        seriesTitle: '作品',
      )!;
      expect(episode.episodeTitle, isNull);
      expect(episode.label, '第 01 集');
    });

    test('判据写坏时退回默认，不把扫描拖崩', () {
      final EpisodeNameParser parser = EpisodeNameParser(
        rules: const NamingRules(episodeNumberPattern: r'^EP(\d+$'),
      );
      final MediaEpisode episode = parser.parse(r'D:\lib\作品 [03].mkv')!;
      expect(episode.number, '03');
    });

    test('判据的捕获组不够时按没取到处理，不抛异常', () {
      final FolderNameParser parser = FolderNameParser(
        rules: const NamingRules(premierePattern: r'^FY\d{4}$'),
      );
      final MediaMeta meta = parser.parse('[FY2024] 作品');
      expect(meta.year, isNull);
      expect(meta.title, '作品');
    });
  });
}
