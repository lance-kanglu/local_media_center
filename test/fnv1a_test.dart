import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/fnv1a.dart';

/// FNV-1a 64 的**跨版本持久化契约**。
///
/// 扫描指纹与视频取样指纹都会落盘 (扫描缓存、已看完标记)：算法是哪一个变体
/// (按码元还是按字节、怎么格式化十六进制) 决定了历史数据还认不认。这里用标准
/// 向量把它钉死，`library_scanner` / `video_fingerprint` 共用这一份实现。
void main() {
  test('标准向量 (码元输入)', () {
    expect(fnv1a64Hex(''), 'cbf29ce484222325');
    expect(fnv1a64Hex('a'), 'af63dc4c8601ec8c');
    expect(fnv1a64Hex('abc'), 'e71fa2190541574b');
    // 中文按 UTF-16 码元混入 (不是 UTF-8 字节)：扫描指纹历来这么算。
    expect(fnv1a64Hex('封面|1|2'), '49c30c68ad1d5987');
  });

  test('标准向量 (字节输入)', () {
    expect(
      fnv1a64HexOfBytes(Uint8List.fromList('foobar'.codeUnits)),
      '85944171f73967e8',
    );
  });

  test('码元与字节是两条不同的路，别顺手统一', () {
    // '封' 的码元是 0x5C01，UTF-8 是 E5 B0 81：两条路必须给出不同的结果。
    final String byUnit = fnv1a64Hex('封');
    final String byBytes = fnv1a64HexOfBytes(
      Uint8List.fromList(<int>[0xE5, 0xB0, 0x81]),
    );
    expect(byUnit, isNot(byBytes));
  });

  test('addInt 按大端序混入，与依次 addByte 等价', () {
    final Fnv1a64 byInt = Fnv1a64()..addInt(0x0102030405060708);
    final Fnv1a64 byBytes = Fnv1a64()
      ..addBytes(Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]));
    expect(byInt.hex, byBytes.hex);
  });
}
