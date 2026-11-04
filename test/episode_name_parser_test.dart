import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/services/episode_name_parser.dart';

/// 文件名同样取自真实媒体库。
void main() {
  final EpisodeNameParser parser = EpisodeNameParser();

  group('集数推断', () {
    test('方括号里的数字是集数', () {
      final MediaEpisode episode = parser.parse(r'D:\lib\新世纪福音战士 [01].mkv')!;
      expect(episode.number, '01');
      expect(episode.numberValue, 1);
      expect(episode.label, '第 01 集');
      expect(episode.marks, isEmpty);
    });

    test('方括号里的音轨规格不算标记', () {
      final MediaEpisode episode = parser.parse(
        r'D:\lib\星际牛仔 [02][DTS + FLAC].mkv',
      )!;
      expect(episode.number, '02');
      expect(episode.marks, isEmpty);
      expect(episode.label, '第 02 集');
    });

    test('数字方括号在最后时仍取到集数，前面非规格的标记保留', () {
      final MediaEpisode episode = parser.parse(
        r'D:\lib\为美好的世界献上祝福！ [OVA][11].mkv',
      )!;
      expect(episode.number, '11');
      expect(episode.numberValue, 11);
      expect(episode.marks, <String>['OVA']);
      expect(episode.subtitle, 'OVA');
    });

    test('同一文件名里多个数字方括号时取第一个', () {
      // 后一个覆盖前一个的实现会静默解析成第 02 集 (顺序取决于方括号写法)。
      final MediaEpisode episode = parser.parse(r'D:\lib\某番 [01][02].mkv')!;
      expect(episode.number, '01');
      expect(episode.numberValue, 1);
    });

    test('mp4 与常见封装都能识别', () {
      for (final String name in <String>[
        'SSSS.古立特 [03].mp4',
        '片名 [04].m2ts',
        '片名 [05].webm',
      ]) {
        expect(parser.parse('D:\\lib\\$name'), isNotNull, reason: name);
      }
    });

    test('非视频文件返回 null', () {
      expect(parser.parse(r'D:\lib\假面骑士黑日 [01].zh-Hans.srt'), isNull);
      expect(parser.parse(r'D:\lib\Cover.jpg'), isNull);
      expect(parser.parse(r'D:\lib\说明.txt'), isNull);
    });
  });

  group('兜底写法', () {
    test('没有方括号集数时识别第 N 话', () {
      final MediaEpisode episode = parser.parse(r'D:\lib\某番 第03话.mkv')!;
      expect(episode.number, '03');
      expect(episode.numberValue, 3);
    });

    test('没有方括号集数时识别结尾的裸数字', () {
      final MediaEpisode episode = parser.parse(r'D:\lib\Some Show - 07.mkv')!;
      expect(episode.number, '07');
      expect(episode.numberValue, 7);
    });

    test('完全推不出集数时用文件名兜底', () {
      final MediaEpisode episode = parser.parse(r'D:\lib\剧场版 总集篇.mkv')!;
      expect(episode.number, isNull);
      expect(episode.label, '剧场版 总集篇');
    });
  });

  group('单集名称', () {
    test('去掉方括号后，与作品名同名的那段是作品名，剩下的是单集名称', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人.mp4',
        seriesTitle: '八尺八话快乐轮回 ～异形怪异谈～',
      )!;
      expect(episode.number, '01');
      expect(episode.marks, isEmpty, reason: '首播日期方括号属于作品，不算这一集的标记');
      expect(episode.episodeTitle, '八尺大人');
      expect(episode.label, '八尺大人');
    });

    test('作品名用字与目录名不同 (简繁) 时按位置认定第一段是作品名', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\[2023.12] 榨精病棟 [09] ～天童姐妹篇～.mp4',
        seriesTitle: '榨精病栋',
      )!;
      expect(episode.episodeTitle, '～天童姐妹篇～');
      expect(episode.label, '～天童姐妹篇～');
    });

    test('规格方括号夹在单集名称后面也不影响', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\[2019.02] 催眠性指导 [01] 小幡优衣 [720p].mp4',
        seriesTitle: '催眠性指导',
      )!;
      expect(episode.episodeTitle, '小幡优衣');
      expect(episode.marks, isEmpty);
      expect(episode.label, '小幡优衣');
    });

    test('只有作品名一段时退回集数', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\[2020.10] 図書室ノ彼女 ～清楚ナ君ガ堕チルマデ～ [01].mp4',
        seriesTitle: '図書室ノ彼女 ～清楚ナ君ガ堕チルマデ～',
      )!;
      expect(episode.episodeTitle, isNull);
      expect(episode.label, '第 01 集');
    });

    test('既没有单集名称也没有集数时退回文件名', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\夕顔.mp4',
        seriesTitle: '夕顔',
      )!;
      expect(episode.number, isNull);
      expect(episode.episodeTitle, isNull);
      expect(episode.label, '夕顔');
    });

    test('不传作品名时不猜单集名称', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人.mp4',
      )!;
      expect(episode.number, '01');
      expect(episode.episodeTitle, isNull);
      expect(episode.label, '第 01 集');
    });

    test('标题之后的裸四位是集数，不是年份', () {
      final MediaEpisode long = parser.parse(r'E:\里番\海贼王 [1000].mkv')!;
      expect(long.number, '1000');
      expect(long.numberValue, 1000);

      // 集数原文照旧保留 (与 `[01]` → 「第 01 集」一致)，去零只发生在排序值上。
      final MediaEpisode padded = parser.parse(r'E:\里番\某番 [0010].mkv')!;
      expect(padded.number, '0010');
      expect(padded.numberValue, 10);
      expect(padded.label, '第 0010 集');

      // 已知取舍，不修：裸四位没有 `p` 时与年份无从区分，一律按集数。
      expect(parser.parse(r'E:\里番\片名 [1080].mp4')!.number, '1080');
    });

    test('带月日的方括号写在哪儿都是首播日期，不是集数也不是标记', () {
      final MediaEpisode episode = parser.parse(
        r'E:\里番\[2027.10] 海贼王 [1000].mkv',
      )!;
      expect(episode.number, '1000');
      expect(episode.numberValue, 1000);
      expect(episode.marks, isEmpty, reason: '首播日期属于整部作品');

      // 带日的那种写法 (`[2016-11-04]`) 同样成立。
      final MediaEpisode dated = parser.parse(
        r'E:\里番\[2016-11-04] 某番 [02].mkv',
      )!;
      expect(dated.number, '02');
      expect(dated.marks, isEmpty);
    });

    test('文件名开头的裸四位是首播年份，不是集数', () {
      final MediaEpisode episode = parser.parse(r'E:\里番\[2016] 片名 [01].mkv')!;
      expect(episode.number, '01');
      expect(episode.marks, isEmpty);

      // 已知取舍，不修：没有标题、裸四位打头的 `[1000].mkv` 仍算前导年份 ——
      // 这种写法不在整理习惯里 (日期一定写在最前且带月份)。
      expect(parser.parse(r'E:\里番\[1000].mkv')!.number, isNull);
    });

    test('带 p 的分辨率仍然是噪音，不当集数', () {
      final MediaEpisode episode = parser.parse(r'E:\里番\某番 [1080p].mkv')!;
      expect(episode.number, isNull);
      expect(episode.marks, isEmpty);
    });

    test('噪音判据的短词有词边界：Scans / Escape 留成标记，SC 仍是噪音', () {
      // 以前 `[Scans]`、`[Escape]` 都会被 `sc` 这条子串命中而静默消失。
      final MediaEpisode scans = parser.parse(r'E:\里番\某番 [Scans][01].mkv')!;
      expect(scans.marks, <String>['Scans']);
      expect(scans.number, '01');
      final MediaEpisode escape = parser.parse(r'E:\里番\某番 [Escape][02].mkv')!;
      expect(escape.marks, <String>['Escape']);

      // 整段就是短词的照旧排掉；含 `bd` 的组合词也不会因为补了边界就变成标记。
      expect(parser.parse(r'E:\里番\某番 [SC][03].mkv')!.marks, isEmpty);
      expect(parser.parse(r'E:\里番\某番 [BDRip][04].mkv')!.marks, isEmpty);
    });
  });

  group('排序', () {
    test('按集数升序，无集数的排在最后', () {
      final List<MediaEpisode> episodes = <MediaEpisode>[
        parser.parse(r'D:\lib\片名 [10].mkv')!,
        parser.parse(r'D:\lib\片名 [02].mkv')!,
        parser.parse(r'D:\lib\片名 NCOP.mkv')!,
        parser.parse(r'D:\lib\片名 [01].mkv')!,
      ]..sort(EpisodeNameParser.compare);

      expect(episodes.map((MediaEpisode e) => e.number).toList(), <String?>[
        '01',
        '02',
        '10',
        null,
      ]);
    });

    test('小数集数记成小数值，排序不退化成整数部分', () {
      final MediaEpisode episode = parser.parse(r'D:\lib\片名 [11.5].mkv')!;
      expect(episode.number, '11.5');
      expect(episode.numberValue, 11.5);

      final List<MediaEpisode> episodes = <MediaEpisode>[
        parser.parse(r'D:\lib\片名 [12].mkv')!,
        parser.parse(r'D:\lib\片名 [11.5].mkv')!,
        parser.parse(r'D:\lib\片名 [11].mkv')!,
      ]..sort(EpisodeNameParser.compare);

      expect(episodes.map((MediaEpisode e) => e.number).toList(), <String?>[
        '11',
        '11.5',
        '12',
      ]);
    });
  });

  group('兜底判据写坏时', () {
    test('没有捕获组的兜底写法不会凑出一个畸形集数', () {
      // 以前兜底没捕获组时拿 group(0) 凑数：`第01话` 整段被当成集数，标签变成
      // 「第 第01话 集」。判据表的校验会拦住这种写法，手改配置绕过校验时靠这里兜。
      final EpisodeNameParser broken = EpisodeNameParser(
        rules: const NamingRules(episodeFallbackPatterns: <String>[r'第\d+话']),
      );
      final MediaEpisode episode = broken.parse(r'D:\lib\某番 第03话.mkv')!;
      expect(episode.number, isNull);
      expect(episode.label, isNot(contains('第 第')));
    });
  });

  group('体积展示', () {
    test('按单位换算', () {
      const MediaEpisode episode = MediaEpisode(
        path: 'p',
        fileName: 'f.mkv',
        displayName: 'f',
        sizeBytes: 3 * 1024 * 1024 * 1024,
      );
      expect(episode.sizeText, '3.0 GB');
    });

    test('体积未知时为 null', () {
      const MediaEpisode episode = MediaEpisode(
        path: 'p',
        fileName: 'f.mkv',
        displayName: 'f',
      );
      expect(episode.sizeText, isNull);
    });
  });
}
