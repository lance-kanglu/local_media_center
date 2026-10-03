import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_cover.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/resume_point.dart';

/// 「封面 ↔ 单集」的映射：`floor(集序号 × 封面数 / 集数)`。
///
/// 取自真实媒体库的两种形态：一集一张 (18 个多封面入口里 14 个) 与数量不等
/// (「86 -不存在的战区-」与「间谍过家家」25 集 2 封面、「八尺八话快乐轮回」3 集 2 封面)。
void main() {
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

  List<String?> labels(MediaEntry value) => <String?>[
    for (int i = 0; i < value.episodes.length; i++)
      value.coverAt(i)?.path.split(RegExp(r'[\\/]')).last,
  ];

  group('集数 → 封面', () {
    test('一集一张时就是一一对应', () {
      expect(labels(entry(4, 4)), <String?>[
        'Cover 1.jpg',
        'Cover 2.jpg',
        'Cover 3.jpg',
        'Cover 4.jpg',
      ]);
    });

    test('只有一张封面时每一集都用它', () {
      expect(labels(entry(10, 1)), List<String?>.filled(10, 'Cover 1.jpg'));
    });

    test('3 集 2 封面：前两集用第 1 张，第 3 集用第 2 张', () {
      expect(labels(entry(3, 2)), <String?>[
        'Cover 1.jpg',
        'Cover 1.jpg',
        'Cover 2.jpg',
      ]);
    });

    test('25 集 2 封面：前 13 集用第 1 张，后 12 集用第 2 张', () {
      final List<String?> value = labels(entry(25, 2));
      expect(value.take(13).every((String? p) => p == 'Cover 1.jpg'), isTrue);
      expect(value.skip(13).every((String? p) => p == 'Cover 2.jpg'), isTrue);
      expect(value[12], 'Cover 1.jpg');
      expect(value[13], 'Cover 2.jpg');
    });

    test('越界的集序号夹回范围内', () {
      final MediaEntry value = entry(4, 4);
      expect(value.coverIndexForEpisode(-3), 0);
      expect(value.coverIndexForEpisode(99), 3);
    });

    test('没有封面或没有集数时是 null', () {
      expect(entry(4, 0).coverIndexForEpisode(0), isNull);
      expect(entry(4, 0).coverAt(0), isNull);
      expect(entry(0, 2).coverIndexForEpisode(0), isNull);
    });
  });

  group('封面 → 集数', () {
    test('与集数 → 封面互逆 (一集一张)', () {
      final MediaEntry value = entry(4, 4);
      for (int i = 0; i < 4; i++) {
        expect(value.firstEpisodeOfCover(i), i);
        expect(value.lastEpisodeOfCover(i), i);
      }
    });

    test('数量不等时给出覆盖的区间', () {
      final MediaEntry value = entry(3, 2);
      expect(value.firstEpisodeOfCover(0), 0);
      expect(value.lastEpisodeOfCover(0), 1);
      expect(value.firstEpisodeOfCover(1), 2);
      expect(value.lastEpisodeOfCover(1), 2);
    });

    test('区间边界与映射一致 (25 集 2 封面)', () {
      final MediaEntry value = entry(25, 2);
      expect(value.firstEpisodeOfCover(0), 0);
      expect(value.lastEpisodeOfCover(0), 12);
      expect(value.firstEpisodeOfCover(1), 13);
      expect(value.lastEpisodeOfCover(1), 24);
      // 每一集的映射结果都落在它对应那张封面的区间里。
      for (int i = 0; i < 25; i++) {
        final int cover = value.coverIndexForEpisode(i)!;
        expect(i, greaterThanOrEqualTo(value.firstEpisodeOfCover(cover)!));
        expect(i, lessThanOrEqualTo(value.lastEpisodeOfCover(cover)!));
      }
    });
  });

  group('系列取封面', () {
    MediaSeries series() => groupIntoSeries(<MediaEntry>[
      entry(4, 4),
      MediaEntry(
        dirPath: r'D:\lib\作品 另一版',
        meta: const MediaMeta(folderName: '作品 另一版', title: '作品'),
        episodes: <MediaEpisode>[
          const MediaEpisode(
            path: r'D:\lib\作品 另一版\第0集.mkv',
            fileName: '第0集.mkv',
            displayName: '第0集',
            number: '01',
          ),
        ],
        covers: const <MediaCover>[
          MediaCover(path: r'D:\lib\作品 另一版\Thumbs\Cover 01.jpg'),
        ],
      ),
    ]).single;

    test('续播点那一集的封面', () {
      final MediaSeries value = series();
      final MediaEntry first = value.versions.first;
      final ResumePoint resume = ResumePoint(
        episode: first.episodes[2],
        versionIndex: 0,
      );
      expect(
        value.coverForResume(resume)?.path,
        first.covers[2].path,
        reason: '看到第 3 集，墙上那张就该是第 3 集的封面',
      );
    });

    test('没有续播点时退回第一张', () {
      expect(series().coverForResume(null)?.path, contains('Cover 1.jpg'));
    });

    test('续播点指向别的版本时按那一版取', () {
      final MediaSeries value = series();
      final MediaEntry second = value.versions[1];
      final ResumePoint resume = ResumePoint(
        episode: second.episodes.first,
        versionIndex: 1,
      );
      expect(value.coverForResume(resume)?.path, second.covers.first.path);
    });

    test('按路径找不到那一集时退回第一张', () {
      final MediaSeries value = series();
      expect(value.coverForEpisodePath(r'D:\别的地方\x.mkv'), isNull);
      expect(
        value
            .coverForResume(
              ResumePoint(
                episode: const MediaEpisode(
                  path: r'D:\别的地方\x.mkv',
                  fileName: 'x.mkv',
                  displayName: 'x',
                ),
                versionIndex: 0,
              ),
            )
            ?.path,
        contains('Cover 1.jpg'),
      );
    });
  });
}
