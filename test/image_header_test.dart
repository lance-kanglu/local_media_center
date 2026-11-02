import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/image_header.dart';

/// 图片文件头解析：扫描时靠它判断封面是横向还是竖向 (决定海报从哪一侧裁切)。
///
/// 各格式用**最小的合法文件头**构造，PNG 另有一条用引擎真编出来的图作对照 ——
/// 手搓的头只能证明「按这个布局读得对」，真图才能证明「真实文件长这样」。
Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

/// PNG：签名 + IHDR 长度 + `IHDR` + 宽 + 高。
Uint8List _pngHeader(int width, int height) => _bytes(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // 签名
  0x00, 0x00, 0x00, 0x0D, // IHDR 长度
  0x49, 0x48, 0x44, 0x52, // "IHDR"
  (width >> 24) & 0xFF, (width >> 16) & 0xFF, (width >> 8) & 0xFF, width & 0xFF,
  (height >> 24) & 0xFF,
  (height >> 16) & 0xFF,
  (height >> 8) & 0xFF,
  height & 0xFF,
  0x08, 0x02, 0x00, 0x00, 0x00, // 位深 / 颜色类型 / 压缩 / 滤波 / 隔行
]);

/// JPEG：SOI + APP0(JFIF) + SOF0 (含高与宽) + 图像数据起始。
Uint8List _jpegHeader(int width, int height) {
  final List<int> sof = <int>[
    0xFF, 0xC0, // SOF0
    0x00, 0x11, // 段长 17
    0x08, // 精度
    (height >> 8) & 0xFF, height & 0xFF,
    (width >> 8) & 0xFF, width & 0xFF,
    0x03, // 分量数
  ];
  return _bytes(<int>[
    0xFF, 0xD8, // SOI
    0xFF, 0xE0, 0x00, 0x10, // APP0 段长 16
    0x4A, 0x46, 0x49, 0x46, 0x00, // "JFIF\0"
    0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
    ...sof,
    0xFF, 0xDA, 0x00, 0x08, // SOS
  ]);
}

Uint8List _gifHeader(int width, int height) => _bytes(<int>[
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, // "GIF89a"
  width & 0xFF, (width >> 8) & 0xFF,
  height & 0xFF, (height >> 8) & 0xFF,
]);

Uint8List _bmpHeader(int width, int height) {
  final List<int> header = <int>[
    0x42, 0x4D, // "BM"
    0, 0, 0, 0, // 文件大小
    0, 0, 0, 0, // 保留
    54, 0, 0, 0, // 数据偏移
    40, 0, 0, 0, // DIB 头长度
  ];
  void pushLe32(List<int> out, int value) {
    out.addAll(<int>[
      value & 0xFF,
      (value >> 8) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 24) & 0xFF,
    ]);
  }

  pushLe32(header, width);
  pushLe32(header, height);
  header.addAll(<int>[1, 0, 24, 0]); // 平面数 / 位深
  return _bytes(header);
}

Uint8List _webpHeader(String fourCc, List<int> chunkTail) {
  final List<int> chunk = <int>[...fourCc.codeUnits, ...chunkTail];
  final List<int> body = <int>[0x57, 0x45, 0x42, 0x50, ...chunk]; // "WEBP"
  return _bytes(<int>[
    0x52, 0x49, 0x46, 0x46, // "RIFF"
    ...<int>[body.length & 0xFF, (body.length >> 8) & 0xFF, 0, 0],
    ...body,
  ]);
}

void main() {
  group('parse', () {
    test('PNG：读 IHDR 里的宽高', () {
      expect(ImageHeader.parse(_pngHeader(800, 538))?.width, 800);
      expect(ImageHeader.parse(_pngHeader(800, 538))?.height, 538);
    });

    test('JPEG：跳过 APP0 后从 SOF0 读宽高 (光盘包装那类的真实场景)', () {
      final ImageSize? size = ImageHeader.parse(_jpegHeader(750, 502));
      expect(size?.width, 750);
      expect(size?.height, 502);
      expect(size!.aspectRatio, closeTo(1.494, 0.001));
    });

    test('SOF 恰好贴着读窗末尾时照样读得出', () {
      // 宽高的最后一个字节就是文件末尾：合法，只要 index+7 <= 长度。
      // 守卫写成 `>=` 时这里会误判成截断，封面因此读不出宽高比。
      final Uint8List tail = _bytes(<int>[
        0xFF, 0xD8, // SOI
        0xFF, 0xC0, // SOF0
        0x00, 0x11, // 段长
        0x08, // 精度
        (502 >> 8) & 0xFF, 502 & 0xFF, // 高
        (750 >> 8) & 0xFF, 750 & 0xFF, // 宽
      ]);
      expect(ImageHeader.parse(tail)?.toString(), 'ImageSize(750x502)');
    });

    test('GIF / BMP / WEBP 三种子格式都能读', () {
      expect(
        ImageHeader.parse(_gifHeader(120, 90))?.toString(),
        'ImageSize(120x90)',
      );
      expect(
        ImageHeader.parse(_bmpHeader(640, 480))?.toString(),
        'ImageSize(640x480)',
      );
      // VP8 (有损)：帧标签 3 字节 + 起始码，随后 14 位宽高。
      expect(
        ImageHeader.parse(
          _webpHeader('VP8 ', <int>[
            0x1A, 0, 0, 0, // 块大小
            0x00, 0x00, 0x00, // 帧标签 (解析用不到)
            0x9D, 0x01, 0x2A,
            0x58, 0x02, // 宽 600 = 0x0258
            0x20, 0x01, // 高 288 = 0x0120
          ]),
        )?.toString(),
        'ImageSize(600x288)',
      );
      // VP8L (无损)：signature 0x2F + 14 位 (宽-1) + 14 位 (高-1)。
      final int bits = (200 - 1) | ((100 - 1) << 14);
      expect(
        ImageHeader.parse(
          _webpHeader('VP8L', <int>[
            0x0F,
            0,
            0,
            0,
            0x2F,
            bits & 0xFF,
            (bits >> 8) & 0xFF,
            (bits >> 16) & 0xFF,
            (bits >> 24) & 0xFF,
          ]),
        )?.toString(),
        'ImageSize(200x100)',
      );
      // VP8X (扩展)：画布宽-1 / 高-1 各三字节。
      expect(
        ImageHeader.parse(
          _webpHeader('VP8X', <int>[
            0x0A,
            0,
            0,
            0,
            0x00,
            0x00,
            0x00,
            0x00,
            (300 - 1) & 0xFF,
            ((300 - 1) >> 8) & 0xFF,
            ((300 - 1) >> 16) & 0xFF,
            (150 - 1) & 0xFF,
            ((150 - 1) >> 8) & 0xFF,
            ((150 - 1) >> 16) & 0xFF,
          ]),
        )?.toString(),
        'ImageSize(300x150)',
      );
    });

    test('认不出或明显不完整时返回 null，调用方按居中处理', () {
      expect(ImageHeader.parse(_bytes(<int>[])), isNull);
      expect(
        ImageHeader.parse(_bytes('not an image at all'.codeUnits)),
        isNull,
      );
      // PNG 签名对但被截断
      expect(
        ImageHeader.parse(_bytes(_pngHeader(800, 538).sublist(0, 20))),
        isNull,
      );
      // JPEG 只有 SOI
      expect(ImageHeader.parse(_bytes(<int>[0xFF, 0xD8, 0xFF, 0xD9])), isNull);
      // 宽高为 0 (BMP 里 0 宽是非法值)
      expect(ImageHeader.parse(_bmpHeader(0, 480)), isNull);
      // 尺寸离谱，说明位置读错了
      expect(ImageHeader.parse(_pngHeader(999999, 538)), isNull);
    });
  });

  testWidgets('引擎真编出来的 PNG 也能读出尺寸，readSync 走文件也一样', (
    WidgetTester tester,
  ) async {
    late Uint8List png;
    await tester.runAsync(() async {
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 60, 40),
        Paint()..color = const Color(0xFF336699),
      );
      final ui.Image image = await recorder.endRecording().toImage(60, 40);
      final ByteData? data = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      image.dispose();
      png = data!.buffer.asUint8List();
    });

    expect(ImageHeader.parse(png)?.toString(), 'ImageSize(60x40)');

    final Directory dir = Directory.systemTemp.createTempSync('lmc_header_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    final File file = File('${dir.path}${Platform.pathSeparator}cover.png')
      ..writeAsBytesSync(png);
    expect(ImageHeader.readSync(file.path)?.toString(), 'ImageSize(60x40)');
    expect(
      ImageHeader.readSync('${dir.path}${Platform.pathSeparator}missing.png'),
      isNull,
    );
  });
}
