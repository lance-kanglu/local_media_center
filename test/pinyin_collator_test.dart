import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/app_platform.dart';
import 'package:local_media_center/utils/pinyin_collator.dart';
import 'package:local_media_center/utils/text_collator.dart';

void main() {
  tearDown(() => AppPlatform.debugSetAndroid(null));

  test('中文按拼音排序，而不是码点序', () {
    final List<String> titles = <String>['新', '败', '阿', '波', '测'];
    titles.sort(PinyinCollator.compare);
    expect(titles, <String>['阿', '败', '波', '测', '新']);
  });

  test('同音字按码点决胜，结果确定', () {
    final List<String> first = <String>['枝', '汁', '只', '知']
      ..sort(PinyinCollator.compare);
    final List<String> second = <String>['枝', '汁', '只', '知']
      ..sort(PinyinCollator.compare);
    expect(first, second);
    expect(PinyinCollator.compare('枝', '枝'), 0);
  });

  test('拉丁字母大小写折叠，且排在汉字之前', () {
    final List<String> values = <String>['败', 'b', 'A', '阿'];
    values.sort(PinyinCollator.compare);
    expect(values.first, 'A');
    expect(values.last, '败');
  });

  test('生僻字不会把排序打崩', () {
    final List<String> values = <String>['阿', '龘', '波'];
    values.sort(PinyinCollator.compare);
    expect(values.first, '阿');
    expect(values.last, '龘');
  });

  test('Android 上 TextCollator 走拼音表', () {
    AppPlatform.debugSetAndroid(true);
    final List<String> titles = <String>['新', '败'];
    titles.sort(TextCollator.compare);
    expect(titles, <String>['败', '新']);
  });
}
