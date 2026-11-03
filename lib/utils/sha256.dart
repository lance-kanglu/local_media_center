/// 纯 Dart 的 SHA-256 (FIPS 180-4)。
///
/// 项目不引第三方依赖，`package:crypto` 用不了；而自签名证书的指纹要和浏览器、
/// NAS 管理页面显示的那一串对得上 (它们都是 SHA-256)，所以这里按标准实现一份。
///
/// 只用于**指纹比对**：判断这次连上的是不是上次信任过的那张证书。它不参与任何
/// 内容校验 (同步快照的一致性靠内容比较，不靠摘要)。
String sha256Hex(List<int> input) {
  const List<int> roundConstants = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, //
    0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  final List<int> hash = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];

  // 补位：一个 0x80、若干个 0，最后 8 字节放原始比特长度 (大端)。
  final List<int> message = List<int>.from(input)..add(0x80);
  while (message.length % 64 != 56) {
    message.add(0);
  }
  final int bitLength = input.length * 8;
  for (int shift = 56; shift >= 0; shift -= 8) {
    message.add((bitLength >> shift) & 0xff);
  }

  final List<int> schedule = List<int>.filled(64, 0);
  for (int offset = 0; offset < message.length; offset += 64) {
    for (int i = 0; i < 16; i++) {
      final int base = offset + i * 4;
      schedule[i] =
          (message[base] << 24) |
          (message[base + 1] << 16) |
          (message[base + 2] << 8) |
          message[base + 3];
    }
    for (int i = 16; i < 64; i++) {
      final int s0 =
          _rotateRight(schedule[i - 15], 7) ^
          _rotateRight(schedule[i - 15], 18) ^
          (schedule[i - 15] >> 3);
      final int s1 =
          _rotateRight(schedule[i - 2], 17) ^
          _rotateRight(schedule[i - 2], 19) ^
          (schedule[i - 2] >> 10);
      schedule[i] = (schedule[i - 16] + s0 + schedule[i - 7] + s1) & 0xffffffff;
    }

    int a = hash[0];
    int b = hash[1];
    int c = hash[2];
    int d = hash[3];
    int e = hash[4];
    int f = hash[5];
    int g = hash[6];
    int h = hash[7];

    for (int i = 0; i < 64; i++) {
      final int s1 =
          _rotateRight(e, 6) ^ _rotateRight(e, 11) ^ _rotateRight(e, 25);
      final int choice = (e & f) ^ ((~e & 0xffffffff) & g);
      final int temp1 =
          (h + s1 + choice + roundConstants[i] + schedule[i]) & 0xffffffff;
      final int s0 =
          _rotateRight(a, 2) ^ _rotateRight(a, 13) ^ _rotateRight(a, 22);
      final int majority = (a & b) ^ (a & c) ^ (b & c);
      final int temp2 = (s0 + majority) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    hash[0] = (hash[0] + a) & 0xffffffff;
    hash[1] = (hash[1] + b) & 0xffffffff;
    hash[2] = (hash[2] + c) & 0xffffffff;
    hash[3] = (hash[3] + d) & 0xffffffff;
    hash[4] = (hash[4] + e) & 0xffffffff;
    hash[5] = (hash[5] + f) & 0xffffffff;
    hash[6] = (hash[6] + g) & 0xffffffff;
    hash[7] = (hash[7] + h) & 0xffffffff;
  }

  final StringBuffer hex = StringBuffer();
  for (final int word in hash) {
    hex.write(word.toRadixString(16).padLeft(8, '0'));
  }
  return hex.toString();
}

int _rotateRight(int value, int shift) {
  return ((value >> shift) | (value << (32 - shift))) & 0xffffffff;
}
