import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/widgets/edge_crop.dart';

/// 海报边缘那条细线：封面**源图**最外一行常常是亮的，而 `BoxFit.cover` 在源图比
/// 2:3 更宽时只裁左右，于是那一行被原样画在海报上边缘，看着像镶了一圈描边。
/// 本机用真实封面实测 (1080 × 1527，第 0 行均值 (93, 63, 66) 对第 1 行 (41, 10, 14)；
/// 最后一行 (106, 125, 165) 对倒数第二行 (30, 51, 96))：不裁时海报第一行的亮度
/// 39.5、内部行 28.6；裁 1 逻辑像素之后第一行 28.7、内部行 29.1，线没了。
///
/// 这里用一张合成的「上下各压一条亮线」的图复现同一件事 —— 不依赖用户的媒体库，
/// 断言才有意义：
///   - 对照组 (inset 0) 必须**看得见**那条线，否则这条用例是恒真的；
///   - 裁边组 (inset 1) 的边缘行必须与内部行齐平。
void main() {
  /// 造一张 464 × 696 的图：底色中灰，最上一行与最下一行是亮线。
  ///
  /// 尺寸取海报框 (232 × 348) 的两倍，正好复刻真实封面「解码宽度是显示宽度两倍」
  /// 的降采样条件 —— 1 像素的线在降采样里会与邻行混合，但仍然是边缘那一行最亮。
  Future<ui.Image> buildStripedImage() async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    const double width = 464;
    const double height = 696;
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, width, height),
      Paint()..color = const Color(0xFF3C3C3C),
    );
    final Paint line = Paint()..color = const Color(0xFFC8C8C8);
    canvas.drawRect(const Rect.fromLTWH(0, 0, width, 1), line);
    canvas.drawRect(const Rect.fromLTWH(0, height - 1, width, 1), line);
    return recorder.endRecording().toImage(width.toInt(), height.toInt());
  }

  /// 取一行像素的三通道均值。
  double rowMean(ByteData data, int imageWidth, Rect rect, int y) {
    final int from = rect.left.round() + 20;
    final int to = rect.right.round() - 20;
    int sum = 0;
    int count = 0;
    for (int x = from; x <= to; x++) {
      final int offset = (y * imageWidth + x) * 4;
      sum +=
          data.getUint8(offset) +
          data.getUint8(offset + 1) +
          data.getUint8(offset + 2);
      count += 3;
    }
    return sum / count;
  }

  testWidgets('海报边缘的亮线被 EdgeCrop 切掉，对照组里那条线必须看得见', (WidgetTester tester) async {
    late ui.Image cover;
    await tester.runAsync(() async {
      cover = await buildStripedImage();
    });

    Widget frame(String name, double inset) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Container(
          key: ValueKey<String>(name),
          width: AppTheme.posterWidth,
          height: AppTheme.posterHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.posterRadius),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppTheme.posterRadius - 1),
            child: EdgeCrop(
              inset: inset,
              child: RawImage(image: cover, fit: BoxFit.cover),
            ),
          ),
        ),
      );
    }

    final GlobalKey boundaryKey = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundaryKey,
          child: ColoredBox(
            color: AppTheme.background,
            child: Row(
              children: <Widget>[
                frame('plain', 0),
                frame('cropped', AppTheme.posterEdgeCrop),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    late ByteData data;
    late int width;
    await tester.runAsync(() async {
      final RenderRepaintBoundary boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ui.Image shot = await boundary.toImage();
      width = shot.width;
      data = (await shot.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      shot.dispose();
    });

    final Rect plain = tester.getRect(
      find.byKey(const ValueKey<String>('plain')),
    );
    final Rect cropped = tester.getRect(
      find.byKey(const ValueKey<String>('cropped')),
    );

    // 对照组：第一行明显比内部行亮 —— 这就是「看上去像描边」的那条线。
    final double plainTop = rowMean(data, width, plain, plain.top.round());
    final double plainInner = rowMean(
      data,
      width,
      plain,
      plain.top.round() + 6,
    );
    expect(
      plainTop - plainInner,
      greaterThan(5),
      reason: '对照组里源图自带的亮边必须看得见，否则这条用例是恒真的',
    );
    final double plainBottom = rowMean(
      data,
      width,
      plain,
      plain.bottom.round() - 1,
    );
    final double plainBottomInner = rowMean(
      data,
      width,
      plain,
      plain.bottom.round() - 6,
    );
    expect(plainBottom - plainBottomInner, greaterThan(5));

    // 裁边组：边缘行与内部行齐平。
    final double croppedTop = rowMean(
      data,
      width,
      cropped,
      cropped.top.round(),
    );
    final double croppedInner = rowMean(
      data,
      width,
      cropped,
      cropped.top.round() + 6,
    );
    expect(
      (croppedTop - croppedInner).abs(),
      lessThan(5),
      reason: '上边缘不该再有那条亮线 (实测修前 +10.9、修后 −0.4)',
    );
    final double croppedBottom = rowMean(
      data,
      width,
      cropped,
      cropped.bottom.round() - 1,
    );
    final double croppedBottomInner = rowMean(
      data,
      width,
      cropped,
      cropped.bottom.round() - 6,
    );
    expect(
      (croppedBottom - croppedBottomInner).abs(),
      lessThan(5),
      reason: '下边缘同理',
    );
  });
}
