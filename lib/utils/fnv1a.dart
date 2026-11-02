import 'dart:typed_data';

/// FNV-1a 64 位散列 (offset basis / prime 取标准值)，按 64 位回绕。
///
/// **这是跨版本持久化契约，只留这一份实现**：扫描指纹 (`LibraryScanner`) 与
/// 视频取样指纹 (`video_fingerprint`) 都会落盘，算法一漂移，已有的扫描缓存、
/// 「已看完」标记与续播判断立刻全部失效。两处以前各写了一遍，改一处忘了另一处
/// 就是这种事故，所以收口到这里。
///
/// 为什么不用 `String.hashCode`：它不保证跨进程 / 跨 Flutter 版本一致，而这里的
/// 输出要存进 JSON 里跨启动比较。
class Fnv1a64 {
  /// 标准 offset basis。
  static const int offsetBasis = 0xcbf29ce484222325;

  /// 标准 prime。
  static const int prime = 0x100000001b3;

  int _hash = offsetBasis;

  /// 把一段文本按 UTF-16 码元逐个混进散列。
  ///
  /// 注意是**码元**不是 UTF-8 字节：扫描指纹历来这么算，换成字节会让所有
  /// 已有指纹同时作废。
  void addString(String value) {
    for (final int unit in value.codeUnits) {
      _hash = (_hash ^ unit) * prime;
    }
  }

  /// 按大端序吃下一个整数，用来把文件大小混进散列。
  void addInt(int value) {
    for (int shift = 56; shift >= 0; shift -= 8) {
      addByte((value >> shift) & 0xFF);
    }
  }

  void addByte(int byte) {
    // Dart 的 int 在 VM 上是 64 位有符号数，乘法溢出的回绕正是 FNV 要的。
    _hash = (_hash ^ byte) * prime;
  }

  void addBytes(List<int> bytes) {
    for (int i = 0; i < bytes.length; i++) {
      addByte(bytes[i]);
    }
  }

  /// 定长 16 位十六进制。
  ///
  /// `toRadixString` 对负数会带一个负号，所以拆成两个 32 位半区分别格式化 ——
  /// 指纹是字符串比较，带负号会让同一份内容在高位变化时格式都不稳定。
  String get hex {
    final String high = ((_hash >> 32) & 0xFFFFFFFF)
        .toRadixString(16)
        .padLeft(8, '0');
    final String low = (_hash & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
    return '$high$low';
  }
}

/// 一次性算一段文本的 FNV-1a 64 指纹 (扫描器用)。
String fnv1a64Hex(String value) => (Fnv1a64()..addString(value)).hex;

/// 一次性算一段字节的 FNV-1a 64 指纹。
String fnv1a64HexOfBytes(Uint8List bytes) => (Fnv1a64()..addBytes(bytes)).hex;
