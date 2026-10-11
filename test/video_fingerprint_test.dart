import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/video_fingerprint.dart';

/// 取样指纹的判据。它不是内容校验和 (改一个字节基本不会被发现)，要守的是另一套：
///
/// - **取样必须跨到头 / 中 / 尾**：同一个压制组的不同集，开头那几十 KB (EBML /
///   MP4 头、编码参数、muxing app) 往往一模一样，只看头部会让几集算出同一个指纹，
///   在界面上表现成「标记一集，几集一起变暗」；
/// - **文件大小要混进散列**：头部相同、尾部又恰好相同 (例如同一段片头的两集) 时，
///   长度是最后一道区分；
/// - **小文件整份读**：不能为了凑三段而把 100 KB 的文件读成互相重叠的三段，
///   那样尾部那几个字节永远参与不进来。
void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('lmc_fingerprint_');
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  String write(String name, List<int> bytes) {
    final File file = File('${dir.path}${Platform.pathSeparator}$name');
    file.writeAsBytesSync(bytes);
    return file.path;
  }

  /// 造一集：头 64 KiB 是「公共头」 (所有集都一样)，之后按 [seed] 铺开。
  Uint8List episodeBytes(int length, {int seed = 1}) {
    final Uint8List data = Uint8List(length);
    final int head = length < VideoFingerprint.windowBytes
        ? length
        : VideoFingerprint.windowBytes;
    for (int i = 0; i < head; i++) {
      data[i] = 0x5A;
    }
    for (int i = head; i < length; i++) {
      data[i] = (seed + i) & 0xFF;
    }
    return data;
  }

  test('取样窗口：小文件整份读，大文件取头 / 中 / 尾三段', () {
    expect(VideoFingerprint.sampleWindows(0), isEmpty);
    // 恰好 3 个窗口以内：整份读，窗口就是整个文件。
    expect(VideoFingerprint.sampleWindows(100 * 1024), <(int, int)>[
      (0, 100 * 1024),
    ]);
    expect(VideoFingerprint.sampleWindows(3 * 64 * 1024), <(int, int)>[
      (0, 3 * 64 * 1024),
    ]);

    final int length = 400 * 1024;
    final List<(int, int)> windows = VideoFingerprint.sampleWindows(length);
    expect(windows, hasLength(3));
    // 头部对齐起点、尾部贴着文件末、中部落在中间。
    expect(windows[0].$1, 0);
    expect(windows[2].$1, length - 64 * 1024);
    expect(windows[1].$1, ((length - 64 * 1024) / 2).round());
    for (final (int offset, int size) in windows) {
      expect(size, 64 * 1024);
      expect(offset, greaterThanOrEqualTo(0));
      expect(offset + size, lessThanOrEqualTo(length));
    }
    // 三段互不重叠 —— 重叠了就白读一遍。
    expect(windows[0].$1 + windows[0].$2, lessThanOrEqualTo(windows[1].$1));
    expect(windows[1].$1 + windows[1].$2, lessThanOrEqualTo(windows[2].$1));
  });

  test('同一文件两次算出同一个指纹，且是 16 位十六进制', () async {
    final String path = write('same.mkv', episodeBytes(400 * 1024));
    final String first = await VideoFingerprint.of(path);
    expect(await VideoFingerprint.of(path), first);
    expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(first), isTrue);
  });

  test('公共头相同、只有中部不同时指纹不同', () async {
    final Uint8List a = episodeBytes(400 * 1024);
    final Uint8List b = Uint8List.fromList(a)..[200 * 1024] ^= 0xFF;
    expect(
      await VideoFingerprint.of(write('a.mkv', a)),
      isNot(await VideoFingerprint.of(write('b.mkv', b))),
    );
  });

  test('公共头与中部相同、只有尾部不同时指纹不同', () async {
    final Uint8List a = episodeBytes(400 * 1024);
    final Uint8List b = Uint8List.fromList(a)..[395 * 1024] ^= 0xFF;
    expect(
      await VideoFingerprint.of(write('a.mkv', a)),
      isNot(await VideoFingerprint.of(write('b.mkv', b))),
    );
  });

  test('内容相同但大小不同时指纹不同', () async {
    final Uint8List a = episodeBytes(400 * 1024);
    final Uint8List b = Uint8List.fromList(<int>[...a, 0x00]);
    expect(
      await VideoFingerprint.of(write('a.mkv', a)),
      isNot(await VideoFingerprint.of(write('b.mkv', b))),
    );
  });

  test('小文件整份读：只有最后一个字节不同也算不同', () async {
    final Uint8List a = episodeBytes(100 * 1024);
    final Uint8List b = Uint8List.fromList(a)..[100 * 1024 - 1] ^= 0xFF;
    expect(
      await VideoFingerprint.of(write('a.mkv', a)),
      isNot(await VideoFingerprint.of(write('b.mkv', b))),
    );
  });

  test('空文件不崩，指纹仍是 16 位十六进制', () async {
    final String hash = await VideoFingerprint.of(write('empty.mkv', <int>[]));
    expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(hash), isTrue);
  });

  test('文件读不出来时抛异常，交给调用方决定怎么提示', () async {
    await expectLater(
      VideoFingerprint.of('${dir.path}${Platform.pathSeparator}missing.mkv'),
      throwsA(isA<FileSystemException>()),
    );
  });
}
