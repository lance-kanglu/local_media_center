import 'dart:convert';
import 'dart:typed_data';

import 'pinyin_table.dart';

/// Android 端的中文排序：按拼音音节比较，行为对齐 Windows 的 `CompareStringEx`。
///
/// Windows 有系统 collator 可用，Android 没有；这里把「汉字 → 音节序号」的表
/// 烘进 [pinyinTableBase64] (见 `tool/generate_pinyin_table.py`)，运行时把每个字
/// 换成音节序号再比。基础汉字区之外的生僻字排在拼音字之后，按码点决出次序。
///
/// 比较键是逐字符拼出来的：拉丁字母与数字保持原码 (大小写折叠)，汉字落到
/// `U+E000` 起的私用区 —— 于是「符号 / 数字 / 拉丁」排在汉字之前，与 zh-CN
/// 的惯例一致；同音字再按原码点决胜，排序结果是确定的全序。
class PinyinCollator {
  const PinyinCollator._();

  /// 基础汉字区的起点。
  static const int _firstHan = 0x4E00;

  /// 表里没有读音的汉字 (生僻字) 落在这个区段，排在所有拼音字之后。
  static const int _unknownHanBase = 0xF000;

  /// 有读音的汉字落在这个区段，起点 + 音节序号。
  static const int _hanBase = 0xE000;

  static Uint16List? _ranks;
  static final Map<String, String> _keyCache = <String, String>{};

  /// 按拼音比较两段文本。
  static int compare(String a, String b) {
    if (a == b) {
      return 0;
    }
    final int result = _keyOf(a).compareTo(_keyOf(b));
    if (result != 0) {
      return result;
    }
    return a.compareTo(b);
  }

  static String _keyOf(String value) {
    final String? cached = _keyCache[value];
    if (cached != null) {
      return cached;
    }
    final String key = _buildKey(value);
    // 缓存只服务「同一批标题反复排序」，给个上限避免长跑时无限涨。
    if (_keyCache.length >= 4000) {
      _keyCache.clear();
    }
    _keyCache[value] = key;
    return key;
  }

  static String _buildKey(String value) {
    final StringBuffer buffer = StringBuffer();
    for (final int code in value.runes) {
      final int? rank = _rankOf(code);
      if (rank != null) {
        buffer.writeCharCode(_hanBase + rank);
      } else if (code >= _firstHan && code < _firstHan + _table.length) {
        // 表里没有读音的生僻字：排在拼音字之后，各自按码点分散开。
        buffer.writeCharCode(_unknownHanBase + ((code - _firstHan) % 0x0FFF));
      } else if (code >= 0x41 && code <= 0x5A) {
        // 拉丁字母大小写折叠，与 Windows 的 NORM_IGNORECASE 一致。
        buffer.writeCharCode(code + 0x20);
      } else {
        buffer.writeCharCode(code);
      }
    }
    return buffer.toString();
  }

  static int? _rankOf(int code) {
    final int index = code - _firstHan;
    final Uint16List table = _table;
    if (index < 0 || index >= table.length) {
      return null;
    }
    final int value = table[index];
    return value == 0 ? null : value - 1;
  }

  /// 懒解码：第一次比较时才解开 base64，扫描 isolate 里也不会重复解码。
  static Uint16List get _table {
    final Uint16List? cached = _ranks;
    if (cached != null) {
      return cached;
    }
    final Uint8List bytes = base64Decode(pinyinTableBase64);
    final Uint16List ranks = Uint16List(bytes.length ~/ 2);
    for (int i = 0; i < ranks.length; i++) {
      ranks[i] = bytes[i * 2] | (bytes[i * 2 + 1] << 8);
    }
    _ranks = ranks;
    return ranks;
  }
}
