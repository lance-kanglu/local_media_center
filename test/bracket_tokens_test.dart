import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/bracket_tokens.dart';

/// 方括号分词：目录名解析与文件名解析共用这一份，只差「末尾没闭合的 `[` 怎么处置」。
void main() {
  List<String> shape(List<BracketSegment> segments) => <String>[
    for (final BracketSegment s in segments)
      '${s.isBracket ? '[]' : '""'}:${s.text}',
  ];

  test('方括号段与普通文本段交替切出，顺序不变', () {
    expect(
      shape(tokenizeBrackets('[1995.10] 新世纪福音战士 [BDRip 1080p][zh-Hans]')),
      <String>['[]:1995.10', '"":新世纪福音战士', '[]:BDRip 1080p', '[]:zh-Hans'],
    );
  });

  test('方括号内容原样返回，普通文本去掉两端空白', () {
    expect(shape(tokenizeBrackets('  [ 带空格 ]  标题  ')), <String>[
      '[]: 带空格 ',
      '"":标题',
    ]);
  });

  test('atStart 只对贴着开头的段为真', () {
    final List<BracketSegment> segments = tokenizeBrackets(
      '[2016.11] 作品名 [01] 单集名',
    );
    expect(segments.map((BracketSegment s) => s.atStart), <bool>[
      true,
      false,
      false,
      false,
    ]);
    // 中间那段普通文本从 0 号位置之后开始，不算开头。
    expect(segments[1].isBracket, isFalse);
  });

  test('末尾没闭合的 `[`：按需保留为普通文本或整段丢弃', () {
    const String name = '作品名 [01] 未闭合 [尾巴';
    expect(shape(tokenizeBrackets(name, keepUnclosedTail: true)), <String>[
      '"":作品名',
      '[]:01',
      '"":未闭合',
      // `[` 起到结尾整段当作普通文本收下 (目录名解析要它：丢掉会改变标题)。
      '"":[尾巴',
    ]);
    // 文件名解析选这一档：从没闭合的 `[` 起整段丢弃 (之前切好的段照旧保留)。
    expect(shape(tokenizeBrackets(name)), <String>[
      '"":作品名',
      '[]:01',
      '"":未闭合',
    ]);
  });

  test('空串与空段不产出', () {
    expect(tokenizeBrackets(''), isEmpty);
    expect(shape(tokenizeBrackets('[]  []')), <String>['[]:', '[]:']);
    expect(shape(tokenizeBrackets('   ')), isEmpty);
  });
}
