import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';

/// `MediaSeries` 的不变量：**至少一个版本**。
///
/// `primary` 取 `versions.first`、`episodeCount` 走 `reduce`，空列表两者都会炸，
/// 而文档早就写着「至少一个版本」—— 构造器用 `assert` 把这句话变成断言，坏构造
/// 在测试 / debug 里立刻暴露，而不是留到海报墙上取主版本时才炸。
void main() {
  MediaEntry entry(String title) => MediaEntry(
    dirPath: 'D:/lib/$title',
    meta: MediaMeta(folderName: title, title: title),
    episodes: <MediaEpisode>[
      MediaEpisode(
        path: 'D:/lib/$title/$title [01].mkv',
        fileName: '$title [01].mkv',
        displayName: '第 01 集',
        number: '01',
        numberValue: 1,
      ),
    ],
  );

  test('versions 不许为空：构造即断言', () {
    expect(
      () => MediaSeries(key: 'k', versions: const <MediaEntry>[]),
      throwsAssertionError,
    );
  });

  test('单版本系列照常取主版本与集数', () {
    final MediaSeries series = MediaSeries(
      key: 'k',
      versions: <MediaEntry>[entry('作品')],
    );
    expect(series.primary.meta.title, '作品');
    expect(series.episodeCount, 1);
    expect(series.versionCount, 1);
  });

  group('路径末段 (baseNameOf)', () {
    test('反斜杠与正斜杠都认，结尾的分隔符先裁掉', () {
      expect(baseNameOf(r'D:\media\[1995.10] EVA'), '[1995.10] EVA');
      expect(baseNameOf('/mnt/media_rw/1231-100E/动画/'), '动画');
      expect(baseNameOf(r'D:\media\作品'), '作品');
      expect(baseNameOf(r'D:\media/混合\分隔/'), '分隔');
    });

    test('没有分隔符时整段就是末段', () {
      expect(baseNameOf('作品'), '作品');
      expect(baseNameOf(''), '');
    });

    test('全是分隔符与盘符根保持原样 (不返回空串)', () {
      expect(baseNameOf('/'), '/');
      expect(baseNameOf(r'\'), r'\');
      // `D:\` 裁掉尾分隔符后是 `D:`，末段就是 `D:`。
      expect(baseNameOf(r'D:\'), 'D:');
    });
  });

  group('标题归一化 (normalizedTitle)', () {
    test('空白 (含全角空格) 全去掉，大小写不敏感', () {
      expect(MediaMeta.normalizedTitle('SSSS.古立特'), 'ssss.古立特');
      expect(MediaMeta.normalizedTitle('进击 的 巨人'), '进击的巨人');
      expect(MediaMeta.normalizedTitle('进击\u3000的巨人'), '进击的巨人');
    });

    test('只去结尾标点，中间的保留', () {
      expect(MediaMeta.normalizedTitle('凉宫春日的忧郁！'), '凉宫春日的忧郁');
      expect(MediaMeta.normalizedTitle('Re:Zero'), 're:zero');
      expect(MediaMeta.normalizedTitle('问号在中间？结尾'), '问号在中间？结尾');
    });
  });
}
