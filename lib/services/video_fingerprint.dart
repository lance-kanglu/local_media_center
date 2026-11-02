import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/fnv1a.dart';

/// 取视频文件指纹的动作，测试里替换成不读盘的替身。
typedef VideoFingerprintHandler = Future<String> Function(String path);

/// 视频文件的**取样指纹**：头部、居中、尾部各取一小段，连同文件大小算一个
/// FNV-1a 64 位散列，输出 16 位十六进制。
///
/// **它不是内容校验和，也不该被当成校验和用**：一共只读 3 × 64 KiB (小文件整份读)，
/// 改一个字节基本不会被发现。它要回答的只有一个问题 —— 「这次看到的和上次标记的
/// 是不是同一个视频文件」，因此取样必须跨到头、中、尾三段，并把文件大小混进去：
/// 同一个压制组的不同集，开头的 EBML / MP4 头高度相似 (muxing app、编码参数一样)，
/// 只看头部会让好几集算出同一个标记，表现成「标记一集，几集一起变暗」。
///
/// 反过来说，重新压制之后内容变了，标记会自然失配 —— 这正是取样指纹的语义
/// (「同一个文件」而不是「同一集」)，不是缺陷。文件挪了目录、改了名则不受影响。
class VideoFingerprint {
  const VideoFingerprint._();

  /// 每个取样窗口的字节数。
  static const int windowBytes = 64 * 1024;

  /// 最多取几个窗口；文件不超过这个数乘 [windowBytes] 时整份读。
  static const int maxWindows = 3;

  /// 要读的 (起点, 长度) 列表。
  ///
  /// 小文件 (≤ 3 个窗口) 一次整份读完，不去算三个会互相重叠的窗口；大文件取
  /// 头部、居中、尾部三段，三段互不重叠且都在文件范围内。
  @visibleForTesting
  static List<(int, int)> sampleWindows(
    int length, {
    int window = windowBytes,
  }) {
    if (length <= 0) {
      return const <(int, int)>[];
    }
    if (length <= window * maxWindows) {
      return <(int, int)>[(0, length)];
    }
    final int middle = ((length - window) / 2).round();
    return <(int, int)>[
      (0, window),
      (middle, window),
      (length - window, window),
    ];
  }

  /// 算一个视频文件的指纹；文件读不出来时抛 [FileSystemException]。
  static Future<String> of(String path) async {
    final RandomAccessFile file = await File(path).open();
    try {
      final int length = await file.length();
      final Fnv1a64 hasher = Fnv1a64()..addInt(length);
      for (final (int offset, int size) in sampleWindows(length)) {
        await file.setPosition(offset);
        hasher.addBytes(await file.read(size));
      }
      return hasher.hex;
    } finally {
      await file.close();
    }
  }
}
