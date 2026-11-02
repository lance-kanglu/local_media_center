/// 方括号分词：把 `[1995.10] 标题 [标签]` 切成方括号段与普通文本段。
///
/// 目录名解析 (取首播日期与标签) 与文件名解析 (取集数、标记与单集名称) 都要这一步，
/// 以前各写了一份，只差「末尾没闭合的 `[` 怎么处置」，所以这里把它做成参数：
///
/// - [keepUnclosedTail] 为 true 时，末尾那段没闭合的文本 (从 `[` 起到结尾) 当作
///   普通文本收下 —— 目录名解析要它，一段被丢掉的文字会改变标题；
/// - 为 false 时直接放弃剩下的部分 —— 文件名解析要它，切不干净的片段混进单集名称
///   比丢掉更糟。
///
/// 方括号里的内容**原样返回** (不 trim)：两处调用方取的字段不同，由它们各自裁。
/// 普通文本段则在切的时候就去掉两端空白，空段不产出。
List<BracketSegment> tokenizeBrackets(
  String name, {
  bool keepUnclosedTail = false,
}) {
  final List<BracketSegment> segments = <BracketSegment>[];
  final int length = name.length;
  int cursor = 0;
  while (cursor < length) {
    if (name[cursor] == '[') {
      final int close = name.indexOf(']', cursor + 1);
      if (close < 0) {
        if (keepUnclosedTail) {
          final String tail = name.substring(cursor).trim();
          if (tail.isNotEmpty) {
            segments.add(
              BracketSegment(
                text: tail,
                isBracket: false,
                atStart: cursor == 0,
              ),
            );
          }
        }
        break;
      }
      segments.add(
        BracketSegment(
          text: name.substring(cursor + 1, close),
          isBracket: true,
          atStart: cursor == 0,
        ),
      );
      cursor = close + 1;
    } else {
      final int next = name.indexOf('[', cursor);
      final String text =
          (next < 0 ? name.substring(cursor) : name.substring(cursor, next))
              .trim();
      if (text.isNotEmpty) {
        segments.add(
          BracketSegment(text: text, isBracket: false, atStart: cursor == 0),
        );
      }
      cursor = next < 0 ? length : next;
    }
  }
  return segments;
}

/// [tokenizeBrackets] 切出的一段。
class BracketSegment {
  const BracketSegment({
    required this.text,
    required this.isBracket,
    required this.atStart,
  });

  /// 段内容：方括号段是括号里的原文 (未 trim)，普通文本段已去掉两端空白。
  final String text;

  /// 这一段是否来自 `[...]`。
  final bool isBracket;

  /// 这一段是否从字符串开头开始 (文件名解析据此判断「前导方括号」)。
  final bool atStart;
}
