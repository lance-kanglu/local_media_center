import 'dart:io';

import 'package:flutter/material.dart';

import '../services/image_decode_switch.dart';
import '../theme/app_theme.dart';
import 'baked_gradient.dart';

// 测试开关过去声明在本文件里；现在两条解码路径 (本文件与 CoverBackdropLoader)
// 都要读它，声明搬到了 services，这里原样转出去，别处的 import 不用改。
export '../services/image_decode_switch.dart' show debugSkipMediaImageLoading;

/// 从本地文件加载图片，失败或缺失时退回由标题生成的占位图。
///
/// 媒体库封面是本地文件而不是 asset，所以统一走 `Image.file`，
/// 并显式给出解码宽度，避免几十上百张海报同时按原始分辨率解码。
class MediaImage extends StatelessWidget {
  const MediaImage({
    super.key,
    required this.path,
    this.label = '',
    this.subtitle,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.cacheWidth,
    this.opacity = 1,
  });

  final String? path;

  /// 占位图上显示的主文本。
  final String label;

  /// 占位图上的次要文本。
  final String? subtitle;

  final BoxFit fit;

  /// 图片比目标框「胖」时保留哪一部分，见 [BoxFit.cover]。
  ///
  /// 海报封面用 `AppTheme.coverAlignment`：竖向封面居中，明显横向的 (光盘包装那类)
  /// 改成右对齐。
  final Alignment alignment;

  /// 解码宽度，控制内存占用。
  final int? cacheWidth;

  /// 绘制这张图时的不透明度 (0 ~ 1)。
  ///
  /// 不要在外面套一层 `Opacity`：那会给整棵子树开一个离屏图层 (saveLayer)，
  /// 而这里的取值只是给这次绘制用的画笔一个 alpha，代价低得多 ——
  /// 官方文档里就是这么建议的 (`Opacity` API 的 "Transparent image" 一节)。
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final String? source = path;
    if (debugSkipMediaImageLoading || source == null || source.isEmpty) {
      return _Placeholder(label: label, subtitle: subtitle);
    }
    return Image.file(
      File(source),
      fit: fit,
      alignment: alignment,
      cacheWidth: cacheWidth,
      filterQuality: FilterQuality.medium,
      opacity: opacity >= 1 ? null : AlwaysStoppedAnimation<double>(opacity),
      gaplessPlayback: true,
      errorBuilder: (BuildContext context, Object error, StackTrace? stack) {
        return _Placeholder(label: label, subtitle: subtitle);
      },
    );
  }
}

/// 无封面时的占位图：按标题散列挑一组渐变色，叠上标题文字。
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.label, this.subtitle});

  final String label;
  final String? subtitle;

  /// 从标题散列出一对渐变色，保证同一部作品每次渲染颜色一致。
  static List<Color> _gradientFor(String seed) {
    const List<List<Color>> palette = <List<Color>>[
      <Color>[Color(0xFF2B3A55), Color(0xFF16202F)],
      <Color>[Color(0xFF3A2E4F), Color(0xFF1D1729)],
      <Color>[Color(0xFF23453F), Color(0xFF122220)],
      <Color>[Color(0xFF4A3327), Color(0xFF231A14)],
      <Color>[Color(0xFF3B2B33), Color(0xFF1E161A)],
      <Color>[Color(0xFF2A3B49), Color(0xFF151E26)],
    ];
    int hash = 0;
    for (final int unit in seed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7FFFFFFF;
    }
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final List<Color> colors = _gradientFor(label.isEmpty ? '?' : label);
    final String? note = subtitle;
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        // 底色渐变换成烘焙好的小图：占位封面会在滚动时逐帧重画，逐帧现算一条渐变的
        // 代价见 `baked_gradient.dart` (一条 1.2 ms，一屏十几张就是十几毫秒)。
        RawImage(
          image: bakedGradient(
            LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
            // 2:3 是海报的比例 (占位封面绝大多数时候贴在 2:3 的框里)，按这个比例烘焙，
            // 拉成别的宽高比时斜角的变化肉眼看不出来。
            width: 32,
            height: 48,
          ),
          fit: BoxFit.fill,
          filterQuality: FilterQuality.low,
        ),
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            // 占位图会被塞进很小的格子：首页「继续观看」卡片上的封面只有 38 × 58，
            // 光那 14 像素的内边距加一行 15 像素的标题就放不下，硬画必然 RenderFlex
            // 溢出 (黄色警告条)。这么小的格子里只留渐变底色，不放文字。
            if (constraints.maxWidth < 48 || constraints.maxHeight < 56) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  if (note != null && note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        note,
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 11.5,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  // Flexible 是兜底：字号与内边距都比格子高时让文字被裁掉，
                  // 而不是把 Column 撑破。
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
