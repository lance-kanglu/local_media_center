import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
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
}
