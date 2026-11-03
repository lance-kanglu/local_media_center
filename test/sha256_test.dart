import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/sha256.dart';

void main() {
  group('SHA-256 标准测试向量', () {
    test('空串', () {
      expect(
        sha256Hex(const <int>[]),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('abc', () {
      expect(
        sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('两个块的长串', () {
      expect(
        sha256Hex(
          utf8.encode(
            'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
          ),
        ),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
    });

    test('一百万个 a', () {
      expect(
        sha256Hex(List<int>.filled(1000000, 0x61)),
        'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
      );
    });
  });

  test('输出是 64 位小写十六进制', () {
    final String digest = sha256Hex(<int>[1, 2, 3]);
    expect(digest, hasLength(64));
    expect(digest, matches(RegExp(r'^[0-9a-f]{64}$')));
  });
}
