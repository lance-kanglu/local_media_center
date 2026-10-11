import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/state/catalog_controller.dart';

/// 海报墙四档排序的「排完是什么顺序」。
///
/// 比较器写错或哪档接错了比较器时界面一声不吭，只是顺序不对 —— 这里用一组
/// 特意互相交叉的样例 (标题与年份、年份与修改时间各排各的) 逐档钉住结果。
void main() {
  /// 造一个单版本系列：标题 / 首播年月 / 目录最后修改时间都在参数里。
  MediaSeries series({
    required String title,
    int? year,
    int? month,
    DateTime? modified,
  }) {
    final MediaEntry entry = MediaEntry(
      dirPath: 'C:\\media\\$title',
      meta: MediaMeta(
        folderName: title,
        title: title,
        year: year,
        month: month,
      ),
      episodes: const <MediaEpisode>[],
      modifiedAt: modified,
    );
    return MediaSeries(key: '$year|$title', versions: <MediaEntry>[entry]);
  }

  // 标题序与年份序、年份序与修改时间序都故意不一致：哪档接错了比较器，
  // 对应那条断言就会红。
  final MediaSeries alpha = series(
    title: 'alpha',
    year: 2001,
    month: 5,
    modified: DateTime(2020),
  );
  final MediaSeries beta = series(
    title: 'beta',
    year: 2010,
    month: 1,
    modified: DateTime(2022),
  );
  final MediaSeries gamma = series(title: 'gamma', year: 2001, month: 2);
  final MediaSeries delta = series(title: 'delta', modified: DateTime(2021));
  final List<MediaSeries> samples = <MediaSeries>[alpha, beta, gamma, delta];

  List<String> orderFor(SortMode mode) {
    final List<MediaSeries> list = List<MediaSeries>.of(samples);
    list.sort(CatalogController.comparatorFor(mode));
    return <String>[for (final MediaSeries s in list) s.title];
  }

  group('comparatorFor', () {
    test('标题升序：按标题排', () {
      expect(orderFor(SortMode.titleAsc), <String>[
        'alpha',
        'beta',
        'delta',
        'gamma',
      ]);
    });

    test('首播旧 → 新：同年比月份，缺年份的一律排最后', () {
      expect(orderFor(SortMode.yearAsc), <String>[
        'gamma',
        'alpha',
        'beta',
        'delta',
      ], reason: 'gamma (2001-02) 在 alpha (2001-05) 前，delta 没有年份垫底');
    });

    test('首播新 → 旧：月份同样倒序，缺年份的仍排最后', () {
      expect(orderFor(SortMode.yearDesc), <String>[
        'beta',
        'alpha',
        'gamma',
        'delta',
      ]);
    });

    test('最近修改：新的在前，没有修改时间的排最后', () {
      expect(orderFor(SortMode.recent), <String>[
        'beta',
        'delta',
        'alpha',
        'gamma',
      ], reason: 'beta (2022) → delta (2021) → alpha (2020) → gamma (无时间)');
    });
  });
}
