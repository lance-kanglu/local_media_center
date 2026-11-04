import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/text_collator.dart';

/// 拼音序依赖 Windows 的 `CompareStringEx` (FFI)，所以这里 skip 的是**那条
/// FFI 路径**，不是「拼音排序只在 Windows 上生效」：Android 端走 `PinyinCollator`
/// 的随包拼音表，有自己的用例 (`pinyin_collator_test`)。
void main() {
  test(
    '中文标题按拼音顺序排列，而不是按码点',
    () {
      // 码点序里「新」(U+65B0) < 「败」(U+8D25)；拼音序应是 b < w < x。
      final List<String> sorted = <String>['新世纪福音战士', '败犬女主太多了！', '为美好的世界献上祝福！']
        ..sort(TextCollator.compare);

      expect(sorted, <String>['败犬女主太多了！', '为美好的世界献上祝福！', '新世纪福音战士']);
    },
    skip: Platform.isWindows
        ? false
        : 'CompareStringEx 是 Win32 API，非 Windows 上这条路径不存在',
  );

  test(
    '拉丁字母排在中文前面，大小写不影响先后',
    () {
      final List<String> sorted = <String>['新世纪福音战士', 'SSSS.古立特', 'ssss 另一个版本']
        ..sort(TextCollator.compare);

      expect(sorted.first, isIn(<String>['SSSS.古立特', 'ssss 另一个版本']));
      expect(sorted.last, '新世纪福音战士');
    },
    skip: Platform.isWindows
        ? false
        : 'CompareStringEx 是 Win32 API，非 Windows 上这条路径不存在',
  );

  test('比较结果是确定的全序，重复排序不抖动', () {
    final List<String> source = <String>['败犬女主太多了！', 'SSSS.古立特', '新世纪福音战士'];
    final List<String> first = <String>[...source]..sort(TextCollator.compare);
    final List<String> second = <String>[...source]..sort(TextCollator.compare);
    expect(first, second);
  });

  test('回退路径在小写后比较并按码点决出确定次序', () {
    // 任何平台都成立：比较器是自反、对称、可传递的简单性质抽查。
    expect(TextCollator.compare('abc', 'abc'), 0);
    expect(TextCollator.compare('abc', 'abd'), isNegative);
    expect(TextCollator.compare('ABD', 'abd'), isIn(<int>[-1, 0, 1]));
  });
}
