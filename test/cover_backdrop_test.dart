import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/screens/detail/detail_backdrop.dart';
import 'package:local_media_center/services/cover_backdrop.dart';
import 'package:local_media_center/services/cover_palette.dart';

import 'test_helpers.dart';

/// 详情页背景 (Mica 管线) 的成品验收：尺寸、不透明、遮罩方向、染色、缓存。
///
/// 数值部分 (主色调提取 / 对比度 / 遮罩公式) 在 test/cover_palette_test.dart 里逐条
/// 对齐参考实现；这里管的是「按真实管线跑一遍之后拿到的那张图对不对」。
void main() {
  /// 造一张封面：左半是饱和红、右半是暗蓝，上方亮下方暗 —— 三件事都能从成品图上看出来。
  Future<Uint8List> buildCoverPng(int width, int height) async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width / 2, height.toDouble()),
      Paint()..color = const Color(0xFFD82020),
    );
    canvas.drawRect(
      Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()),
      Paint()..color = const Color(0xFF203040),
    );
    final ui.Image image = await recorder.endRecording().toImage(width, height);
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    image.dispose();
    return data!.buffer.asUint8List();
  }

  Future<CoverBackdrop?> loadBackdrop(WidgetTester tester, String path) async {
    late CoverBackdrop? backdrop;
    await tester.runAsync(() async {
      backdrop = await CoverBackdropLoader.load(path);
    });
    return backdrop;
  }

  testWidgets('烤出来的背景：2 倍尺寸、不透明、上亮下暗、带上主色调', (WidgetTester tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(400, 600);
    });
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    final File cover = File('${dir.path}${Platform.pathSeparator}Cover.png')
      ..writeAsBytesSync(png);

    CoverBackdropLoader.clearCache();
    final CoverBackdrop? loaded = await loadBackdrop(tester, cover.path);
    expect(loaded, isNotNull);
    final CoverBackdrop backdrop = loaded!;

    // 1. 尺寸：解码宽度 96、按 2:3 得 144，模糊那一步放大到 2 倍。
    expect(backdrop.image.width, CoverBackdropLoader.decodedWidth * 2);
    expect(backdrop.image.height, 144 * 2);

    // 2. 主色调：左半是饱和红，它应该赢过右半的暗蓝。
    expect(backdrop.dominantColor.r, greaterThan(backdrop.dominantColor.b));
    expect(backdrop.dominantColor.r * 255, greaterThan(120));

    late ByteData raw;
    await tester.runAsync(() async {
      raw = (await backdrop.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
    });
    final Uint8List pixels = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    final int width = backdrop.image.width;
    final int height = backdrop.image.height;

    double rowMean(int y) {
      int sum = 0;
      for (int x = 0; x < width; x++) {
        final int index = (y * width + x) * 4;
        sum += pixels[index] + pixels[index + 1] + pixels[index + 2];
      }
      return sum / (width * 3);
    }

    // 3. 不透明：压暗与遮罩都算进 RGB，不许靠 alpha (那会引离屏图层)。
    for (int i = 3; i < pixels.length; i += 4) {
      if (pixels[i] != 255) {
        fail('背景图必须是画好的不透明像素，第 ${i ~/ 4} 个像素 alpha=${pixels[i]}');
      }
    }

    // 4. 遮罩自上而下加深，模糊之后仍然保持这个方向。
    expect(
      rowMean(0),
      greaterThan(rowMean(height - 1)),
      reason: 'Mica 的黑遮罩是自上而下的线性渐变',
    );

    // 5. 染色：背景的红色分量明显高于蓝色 (参考里主色调只给强调色，这里按真实 Mica
    //    的语义把它染进背景，强度 0.18)。
    int meanR = 0;
    int meanB = 0;
    for (int i = 0; i < pixels.length; i += 4) {
      meanR += pixels[i];
      meanB += pixels[i + 2];
    }
    expect(meanR, greaterThan(meanB));
  });

  testWidgets('同一张封面只烤一次，缓存命中直接复用', (WidgetTester tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(200, 300);
    });
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    final File cover = File('${dir.path}${Platform.pathSeparator}Cover.png')
      ..writeAsBytesSync(png);

    CoverBackdropLoader.clearCache();
    final CoverBackdrop? first = await loadBackdrop(tester, cover.path);
    final CoverBackdrop? second = await loadBackdrop(tester, cover.path);
    expect(first, isNotNull);
    expect(identical(first, second), isTrue, reason: '第二次应当直接拿缓存');

    // 文件不在 / 路径为空时安静地返回 null，让页面退回底色。
    expect(await loadBackdrop(tester, '${dir.path}/missing.png'), isNull);
    expect(await CoverBackdropLoader.load(null), isNull);
  });

  testWidgets('驱逐缓存时不许 dispose 还可能被持有的图', (WidgetTester tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(40, 60);
    });
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    CoverBackdropLoader.clearCache();

    // 进详情页先驻留的那一张：`DetailBackdrop` 的 RawImage 会跨帧持有它。
    final File firstCover = File('${dir.path}${Platform.pathSeparator}c0.png')
      ..writeAsBytesSync(png);
    final CoverBackdrop? first = await loadBackdrop(tester, firstCover.path);
    expect(first, isNotNull);

    // 再灌满并越过上限：一集一张封面时 `prefetchAll` 烤完整版就是这样，
    // 最早插入的那张最先被驱逐。
    for (int i = 1; i <= CoverBackdropLoader.maxCacheEntries; i++) {
      final File cover = File('${dir.path}${Platform.pathSeparator}c$i.png')
        ..writeAsBytesSync(png);
      expect(await loadBackdrop(tester, cover.path), isNotNull);
    }

    // 驱逐只摘表：那张图可能还在屏幕上画着，dispose 了下一帧就是绘制已回收的图。
    expect(
      first!.image.debugDisposed,
      isFalse,
      reason: '被驱逐的图可能正被 RawImage 持有绘制，只能交给 GC 释放',
    );
    late ByteData? raw;
    await tester.runAsync(() async {
      raw = await first.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    });
    expect(raw, isNotNull, reason: '被驱逐的图应当还能读出像素');
  });

  testWidgets('换封面时不清空旧背景图，新的没好之前还是旧的', (WidgetTester tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(40, 60);
    });
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    final File coverA = File('${dir.path}${Platform.pathSeparator}a.png')
      ..writeAsBytesSync(png);
    final File coverB = File('${dir.path}${Platform.pathSeparator}b.png')
      ..writeAsBytesSync(png);

    // 先把 A 烤好进缓存 (真实解码走 runAsync)，widget 侧就只剩命中缓存的微任务。
    CoverBackdropLoader.clearCache();
    final CoverBackdrop? baked = await loadBackdrop(tester, coverA.path);
    expect(baked, isNotNull);

    await tester.pumpWidget(
      MaterialApp(home: DetailBackdrop(coverPath: coverA.path)),
    );
    await tester.pump();
    expect(
      tester.widget<RawImage>(find.byType(RawImage)).image,
      same(baked!.image),
    );

    // 换到 B：测试里关掉解码让 load 立刻回 null (相当于「新的还没烤好」)，
    // 旧图不许被清掉 —— 清掉的话键盘扫过选集时每换一张就闪一下纯底色。
    disableRealImageLoading();
    await tester.pumpWidget(
      MaterialApp(home: DetailBackdrop(coverPath: coverB.path)),
    );
    await tester.pump();
    expect(
      tester.widget<RawImage>(find.byType(RawImage)).image,
      same(baked.image),
      reason: '新背景没就绪时留住旧图',
    );

    // 显式清空 (封面路径为空) 仍然要清。
    await tester.pumpWidget(
      const MaterialApp(home: DetailBackdrop(coverPath: '')),
    );
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
    enableRealImageLoading();
  });

  /// 造一张封面并取它的背景，[name] 不同就是不同的缓存键。
  Future<CoverBackdrop> bake(
    WidgetTester tester,
    Directory dir,
    String name,
  ) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(40, 60);
    });
    final File file = File('${dir.path}${Platform.pathSeparator}$name')
      ..writeAsBytesSync(png);
    final CoverBackdrop? backdrop = await loadBackdrop(tester, file.path);
    expect(backdrop, isNotNull);
    return backdrop!;
  }

  testWidgets('驱逐按「最久没用」算，命中会重排', (WidgetTester tester) async {
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    CoverBackdropLoader.clearCache();

    // 灌满缓存 (正好 maxCacheEntries 张)，记下第一张与第二张。
    final List<CoverBackdrop> filled = <CoverBackdrop>[];
    for (int i = 0; i < CoverBackdropLoader.maxCacheEntries; i++) {
      filled.add(await bake(tester, dir, 'c$i.png'));
    }

    // 命中第一张 (它变成「刚用过」)，再进新的一张：该被挤掉的是第二张。
    final CoverBackdrop? touched = await loadBackdrop(
      tester,
      '${dir.path}${Platform.pathSeparator}c0.png',
    );
    expect(identical(touched, filled.first), isTrue);
    expect(await bake(tester, dir, 'fresh.png'), isNotNull);

    final CoverBackdrop? firstAgain = await loadBackdrop(
      tester,
      '${dir.path}${Platform.pathSeparator}c0.png',
    );
    expect(
      identical(firstAgain, filled.first),
      isTrue,
      reason: '命中过的不许被驱逐 (FIFO 不重排时这里会红)',
    );
    final CoverBackdrop? secondAgain = await loadBackdrop(
      tester,
      '${dir.path}${Platform.pathSeparator}c1.png',
    );
    expect(
      identical(secondAgain, filled[1]),
      isFalse,
      reason: '被挤掉的是最久没用的那张，再取要重烤',
    );
  });

  testWidgets('同一个封面并发 load 只烤一次，拿到的是同一张', (WidgetTester tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(40, 60);
    });
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    final File cover = File('${dir.path}${Platform.pathSeparator}c.png')
      ..writeAsBytesSync(png);
    CoverBackdropLoader.clearCache();

    // 不等第一个就发第二个：两份都在烤才算「并发」。
    late CoverBackdrop? first;
    late CoverBackdrop? second;
    await tester.runAsync(() async {
      final List<CoverBackdrop?> results = await Future.wait(
        <Future<CoverBackdrop?>>[
          CoverBackdropLoader.load(cover.path),
          CoverBackdropLoader.load(cover.path),
        ],
      );
      first = results[0];
      second = results[1];
    });

    expect(first, isNotNull);
    expect(
      identical(first, second),
      isTrue,
      reason: '并发的两次 load 该共用一份烤图，烤两次会多出一张没人认领的图',
    );
  });

  testWidgets('clearCache 把在途的烤图也清掉，不写回缓存', (WidgetTester tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await buildCoverPng(40, 60);
    });
    final Directory dir = Directory.systemTemp.createTempSync('lmc_backdrop_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    final File cover = File('${dir.path}${Platform.pathSeparator}c.png')
      ..writeAsBytesSync(png);
    CoverBackdropLoader.clearCache();

    late CoverBackdrop? inflight;
    await tester.runAsync(() async {
      final Future<CoverBackdrop?> started = CoverBackdropLoader.load(
        cover.path,
      );
      // 读盘还没回来就把缓存清了 (测试之间清场就是这个形态)。
      CoverBackdropLoader.clearCache();
      inflight = await started;
    });
    expect(inflight, isNotNull, reason: '在途那张照常交给调用方');

    final CoverBackdrop? again = await loadBackdrop(tester, cover.path);
    expect(identical(again, inflight), isFalse, reason: '清过之后不许被在途的写回顶上，再取要重烤');
  });

  test('主色调与微调参数在参考实现给的量级上', () {
    // 纯红：s = 1、l = 0.5 → 权重最高的那个桶应当就是它；微调后仍是红 (暗色模式
    // 红色区间会提饱和提亮)，不会掉到灰。
    final Uint8List red = Uint8List.fromList(<int>[
      for (int i = 0; i < 100; i++) ...<int>[0xD8, 0x20, 0x20, 0xFF],
    ]);
    final Color dominant = dominantColorOf(red, 10, 10);
    expect(dominant.r, greaterThan(dominant.g));
    final Color adjusted = adjustForUi(dominant, darkMode: true);
    expect(adjusted.r, greaterThan(adjusted.g));
    expect(adjusted.r, greaterThan(0.5));
  });
}
