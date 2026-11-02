import 'dart:io';

import 'package:flutter/foundation.dart';

/// 一张图片的像素尺寸。
@immutable
class ImageSize {
  const ImageSize(this.width, this.height);

  final int width;
  final int height;

  /// 宽高比 (`width / height`)，大于 1 表示横向。
  double get aspectRatio => width / height;

  @override
  String toString() => 'ImageSize(${width}x$height)';
}

/// 读图片文件头里的尺寸，不依赖任何第三方库，也不解码像素。
///
/// 用途：封面是横向 (光盘包装那类) 还是竖向，决定海报该从哪一侧裁切
/// (见 `AppTheme.coverAlignment`)。这件事必须在**扫描时**就知道 —— 等图片解码
/// 出来再改对齐方式，用户会看见封面先居中、随后跳一下。
///
/// 只认文件头，所以代价是一次很小的读盘 (默认最多 64 KB)；认不出的格式返回 null，
/// 调用方按「居中」处理即可。
class ImageHeader {
  const ImageHeader._();

  /// 认尺寸时最多读多少字节。
  ///
  /// JPEG 的 SOF 段在 EXIF 缩略图之后，最多可能被推到几十 KB 处；PNG / GIF / BMP /
  /// WEBP 的尺寸都在文件最前面。取 64 KB 足够覆盖真实封面，又不会让几百张封面
  /// 把整个文件读一遍。
  static const int maxHeaderBytes = 64 * 1024;

  /// 读 [path] 指向的图片尺寸；文件读不出或格式认不出时返回 null。
  static ImageSize? readSync(String path) {
    RandomAccessFile? file;
    try {
      file = File(path).openSync();
      final int length = file.lengthSync();
      final int want = length < maxHeaderBytes ? length : maxHeaderBytes;
      if (want < 16) {
        return null;
      }
      return parse(file.readSync(want));
    } on FileSystemException {
      return null;
    } on Object {
      return null;
    } finally {
      try {
        file?.closeSync();
      } on Object {
        // 关不掉就算了，不能因为收尾失败把扫描带崩。
      }
    }
  }

  /// 从文件头字节里解析尺寸；按**内容**判断格式，不看扩展名。
  static ImageSize? parse(Uint8List bytes) {
    if (_startsWith(bytes, _pngSignature)) {
      return _parsePng(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return _parseJpeg(bytes);
    }
    if (_startsWith(bytes, _gif87a) || _startsWith(bytes, _gif89a)) {
      return _parseGif(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return _parseBmp(bytes);
    }
    if (_startsWith(bytes, _riff) &&
        bytes.length >= 16 &&
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50) {
      return _parseWebp(bytes);
    }
    return null;
  }

  static const List<int> _pngSignature = <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];
  static const List<int> _gif87a = <int>[0x47, 0x49, 0x46, 0x38, 0x37, 0x61];
  static const List<int> _gif89a = <int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61];
  static const List<int> _riff = <int>[0x52, 0x49, 0x46, 0x46];

  static bool _startsWith(Uint8List bytes, List<int> prefix) {
    if (bytes.length < prefix.length) {
      return false;
    }
    for (int i = 0; i < prefix.length; i++) {
      if (bytes[i] != prefix[i]) {
        return false;
      }
    }
    return true;
  }

  /// PNG：签名 (8) + 长度 (4) + `IHDR` (4) + 宽 (4) + 高 (4)。
  static ImageSize? _parsePng(Uint8List bytes) {
    if (bytes.length < 24) {
      return null;
    }
    if (!(bytes[12] == 0x49 && bytes[13] == 0x48 && bytes[14] == 0x44)) {
      return null; // 第一个块不是 IHDR，不按 PNG 处理
    }
    return _size(_uint32be(bytes, 16), _uint32be(bytes, 20));
  }

  /// JPEG：逐段跳过，直到 SOF 段；里面有高 (2) + 宽 (2)。
  static ImageSize? _parseJpeg(Uint8List bytes) {
    int index = 2;
    while (index + 3 < bytes.length) {
      if (bytes[index] != 0xFF) {
        index++; // 段间允许有填充字节
        continue;
      }
      final int marker = bytes[index + 1];
      index += 2;
      if (marker == 0xFF) {
        index--; // 填充的 0xFF，退回一格
        continue;
      }
      // 无长度字段的标记：RST 与 TEM。
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        continue;
      }
      if (marker == 0xD8 || marker == 0xD9) {
        continue;
      }
      if (index + 1 >= bytes.length) {
        return null;
      }
      final int segmentLength = _uint16be(bytes, index);
      if (segmentLength < 2) {
        return null;
      }
      final bool isSof =
          (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (isSof) {
        // 宽高在 index+3..index+6，最后一个字节是 index+6：只要 index+7 <= 长度
        // 就够读。写成 `>=` 会把「SOF 恰好贴着读窗末尾」误判成截断 —— 封面读不出
        // 宽高比、裁切退回居中。
        if (index + 7 > bytes.length) {
          return null;
        }
        return _size(_uint16be(bytes, index + 5), _uint16be(bytes, index + 3));
      }
      if (marker == 0xDA) {
        return null; // 到了图像数据，前面没有 SOF
      }
      index += segmentLength;
    }
    return null;
  }

  /// GIF：签名 (6) + 宽 (2, 小端) + 高 (2, 小端)。
  static ImageSize? _parseGif(Uint8List bytes) {
    if (bytes.length < 10) {
      return null;
    }
    return _size(_uint16le(bytes, 6), _uint16le(bytes, 8));
  }

  /// BMP：`BM` + 文件头 (12) + DIB 头长度 (4) + 宽 (4, 小端) + 高 (4, 小端，可为负)。
  static ImageSize? _parseBmp(Uint8List bytes) {
    if (bytes.length < 26) {
      return null;
    }
    final int headerSize = _uint32le(bytes, 14);
    if (headerSize < 40) {
      return null; // 老式 BITMAPCOREHEADER 等不认
    }
    final int width = _int32le(bytes, 18);
    final int height = _int32le(bytes, 22);
    return _size(width, height < 0 ? -height : height);
  }

  /// WEBP：三种子格式，宽高都藏在各自的头里。
  ///
  /// 布局都是 `RIFF` (4) + 大小 (4) + `WEBP` (4) + 子块 fourCC (4) + 子块大小 (4)，
  /// 再往后是子块负载 —— 三个分支各取各的字节，长度也各判各的。
  static ImageSize? _parseWebp(Uint8List bytes) {
    if (bytes.length < 20) {
      return null;
    }
    final String fourCc = String.fromCharCodes(bytes.sublist(12, 16));
    if (fourCc == 'VP8 ') {
      // 有损：负载前 3 字节是帧标签，随后是起始码 9D 01 2A，再往后 14 位宽 + 14 位高。
      if (bytes.length < 30) {
        return null;
      }
      if (!(bytes[23] == 0x9D && bytes[24] == 0x01 && bytes[25] == 0x2A)) {
        return null;
      }
      return _size(
        _uint16le(bytes, 26) & 0x3FFF,
        _uint16le(bytes, 28) & 0x3FFF,
      );
    }
    if (fourCc == 'VP8L') {
      if (bytes.length < 25 || bytes[20] != 0x2F) {
        return null;
      }
      // 14 位宽-1、14 位高-1，从第 21 字节起按小端读 4 字节。
      final int bits = _uint32le(bytes, 21);
      return _size((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1);
    }
    if (fourCc == 'VP8X') {
      // 扩展：4 字节 flag 之后是画布宽-1、高-1，各 3 字节小端 (从第 24 字节起)。
      if (bytes.length < 30) {
        return null;
      }
      final int width = bytes[24] | (bytes[25] << 8) | (bytes[26] << 16);
      final int height = bytes[27] | (bytes[28] << 8) | (bytes[29] << 16);
      return _size(width + 1, height + 1);
    }
    return null;
  }

  /// 宽高都得是正数才有意义，否则当认不出处理。
  static ImageSize? _size(int width, int height) {
    if (width <= 0 || height <= 0) {
      return null;
    }
    // 上限纯属防呆：真实封面不可能有这么大，出现这种数说明位置读错了。
    if (width > 100000 || height > 100000) {
      return null;
    }
    return ImageSize(width, height);
  }

  static int _uint16be(Uint8List bytes, int index) =>
      (bytes[index] << 8) | bytes[index + 1];

  static int _uint16le(Uint8List bytes, int index) =>
      bytes[index] | (bytes[index + 1] << 8);

  static int _uint32be(Uint8List bytes, int index) =>
      (bytes[index] << 24) |
      (bytes[index + 1] << 16) |
      (bytes[index + 2] << 8) |
      bytes[index + 3];

  static int _uint32le(Uint8List bytes, int index) =>
      bytes[index] |
      (bytes[index + 1] << 8) |
      (bytes[index + 2] << 16) |
      (bytes[index + 3] << 24);

  static int _int32le(Uint8List bytes, int index) {
    final int value = _uint32le(bytes, index);
    return value >= 0x80000000 ? value - 0x100000000 : value;
  }
}
