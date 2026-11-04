import 'package:flutter/material.dart';

import '../models/media_cover.dart';
import '../models/media_entry.dart';
import '../theme/app_theme.dart';
import 'bottom_fade.dart';
import 'device_pixel_snap.dart';
import 'edge_crop.dart';
import 'focus_ring.dart';
import 'focusable_card.dart';
import 'media_image.dart';

/// 海报墙上的一张海报卡片。
///
/// 结构参考主流媒体中心：海报保持 2:3 比例，标题与元信息放在海报下方，
/// 悬停时海报轻微放大、投影加深并出现播放按钮。
///
/// 键盘可用性由 [FocusableCard] 提供：方向键把焦点移到海报上，焦点用一圈
/// 强调色描边标出，同样是「出现播放按钮」的触发器；Enter 进详情页，
/// 空格直接播这一部。
class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.series,
    required this.onTap,
    this.onPlay,
    this.cacheWidth,
    this.cover,
    this.favorited = false,
  });

  final MediaSeries series;

  final VoidCallback onTap;

  /// 悬停或聚焦时点击播放按钮的回调，为空时不显示播放按钮。
  final VoidCallback? onPlay;

  /// 封面解码宽度，留空时取 [AppTheme.coverCacheWidth] —— 详情页主视觉用的是
  /// 同一个值，同一张封面因此只解码一次 (见 [AppTheme.coverCacheWidth])。
  final int? cacheWidth;

  /// 这张海报画哪一张封面；留空时用主版本的第一张。
  ///
  /// 海报墙传的是「续播那一集」的封面 (见 [MediaSeries.coverForResume])：一个入口
  /// 目录的封面常常一集一张，详情页进来也停在续播那一集，于是 Hero 起飞与落点是同一张。
  final MediaCover? cover;

  /// 这部作品收没收藏：收藏的海报右上角画一枚琥珀金星标。
  final bool favorited;

  @override
  Widget build(BuildContext context) {
    // 要画的那一张封面：没指定就退回主版本的第一张。
    final MediaCover? shown = cover ?? series.cover;
    return FocusableCard(
      onActivate: onTap,
      onSpace: onPlay,
      // 长按即播：播放按钮只在悬停 / 键盘聚焦时出现，触摸端两条都不成立，墙上
      // 就没有直达播放的入口了。与「继续观看」的长按删除、选集卡片的长按标记
      // 同一个做法 —— 触摸端的次要操作一律走长按。
      onLongPress: onPlay,
      builder: (BuildContext context, bool hovered, bool focused) {
        final bool highlighted = hovered || focused;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.max,
          children: <Widget>[
            Expanded(
              child: Hero(
                tag: 'poster-${series.id}',
                // 飞行途中只画「封面 + 圆角」这一件事。
                //
                // 飞行是个逐帧改尺寸的动画，若沿用海报卡本体当穿梭 widget，那层投影
                // (MaskFilter 模糊 = 每帧一次离屏渲染)、角标与底部渐隐都要跟着逐帧
                // 重新光栅化 —— 实测这一项占了「点海报进详情页」那次卡顿的三成左右。
                // 换成一件只有封面与圆角的 widget 之后，飞行期间每帧只剩一次纹理采样。
                // 代价是这 300 ms 里少了一层投影与角标 (落回墙上时原样恢复)。
                flightShuttleBuilder:
                    (
                      BuildContext flightContext,
                      Animation<double> animation,
                      HeroFlightDirection direction,
                      BuildContext fromHeroContext,
                      BuildContext toHeroContext,
                    ) => ClipRRect(
                      borderRadius: BorderRadius.circular(
                        AppTheme.posterRadius - 1,
                      ),
                      child: MediaImage(
                        path: shown?.path ?? series.coverPath,
                        label: series.title,
                        // 裁切位置与墙上那张一致：不然飞行途中先居中、落回详情页
                        // 才跳到右侧，看起来像图片自己动了。
                        alignment: AppTheme.coverAlignment(
                          shown?.aspectRatio ?? series.coverAspectRatio,
                        ),
                        // 与海报墙用同一个解码宽度：起飞那一刻图已经在缓存里。
                        cacheWidth:
                            cacheWidth ??
                            AppTheme.coverCacheWidth(flightContext),
                      ),
                    ),
                // 放大交给 DevicePixelSnap 一起画，边缘才不会落到半个设备像素上；
                // 用 TweenAnimationBuilder 是为了把动画中间值喂给它 (AnimatedScale 做不到)。
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 1, end: hovered ? 1.035 : 1),
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
                  builder:
                      (BuildContext context, double scale, Widget? child) =>
                          DevicePixelSnap(
                            scale: scale,
                            devicePixelRatio: MediaQuery.devicePixelRatioOf(
                              context,
                            ),
                            child: child,
                          ),
                  child: _PosterFrame(
                    series: series,
                    cover: shown,
                    hovered: hovered,
                    focused: focused,
                    cacheWidth: cacheWidth ?? AppTheme.coverCacheWidth(context),
                    onPlay: onPlay,
                    favorited: favorited,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            // 文字区固定高度，且元信息行始终贴底，保证整面海报墙的文字基线一致。
            SizedBox(
              height: 56,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Text(
                        series.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: highlighted
                              ? AppTheme.textPrimary
                              : AppTheme.posterTitleMuted,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  _MetaLine(series: series),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PosterFrame extends StatelessWidget {
  const _PosterFrame({
    required this.series,
    required this.cover,
    required this.hovered,
    required this.focused,
    required this.cacheWidth,
    required this.favorited,
    this.onPlay,
  });

  final MediaSeries series;
  final MediaCover? cover;
  final bool hovered;
  final bool focused;
  final int cacheWidth;
  final bool favorited;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 2 / 3,
      // 这里只画底色与投影，不要再加 1 像素描边：DecoratedBox 的边框画在子节点 (封面图)
      // 之下，常态下正好被封面盖住看不见，可悬停时整张海报被放大到非整数尺寸，最外一圈
      // 像素的覆盖度只有两三成，边框就会从封面边缘渗出来，成了一条细细的脏描边 (悬停才有，
      // 正是这个来路)。悬停强调交给放大、投影与播放按钮即可。
      // 表示键盘焦点的那圈描边画在 Stack 最上层 (见下面的 _FocusRing)，压在封面之上，
      // 不受这个来路影响。
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(AppTheme.posterRadius),
          boxShadow: AppTheme.posterShadow(
            opacity: hovered ? 0.6 : 0.4,
            blur: hovered ? 26 : 16,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppTheme.posterRadius - 1),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // 封面源图最外一行常常自带一条亮边，`BoxFit.cover` 不一定裁掉它，
              // 这套 `EdgeCrop` 与详情页主视觉用的是同一份处理，见它的文档注释。
              EdgeCrop(
                inset: AppTheme.posterEdgeCrop,
                child: MediaImage(
                  path: cover?.path ?? series.coverPath,
                  label: series.title,
                  subtitle: series.meta.premiereText,
                  // 明显横向的封面 (光盘包装那类) 右对齐，别切在画面接缝上。
                  alignment: AppTheme.coverAlignment(
                    cover?.aspectRatio ?? series.coverAspectRatio,
                  ),
                  cacheWidth: cacheWidth,
                ),
              ),
              // 底部渐隐，保证角标在浅色海报上也清晰。用烘焙好的小图而不是
              // `LinearGradient`：见 [BottomFade] 的说明与实测数据。
              const BottomFade(),
              if (series.year != null)
                Positioned(
                  top: 8,
                  left: 8,
                  child: _Badge(text: '${series.year}'),
                ),
              if (favorited)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Icon(
                    Icons.star_rounded,
                    size: 20,
                    color: AppTheme.accent,
                    shadows: <Shadow>[
                      Shadow(
                        color: Colors.black.withValues(alpha: 0.55),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                ),
              Positioned(
                bottom: 8,
                right: 8,
                child: _Badge(text: '${series.episodeCount} 集'),
              ),
              if (series.versionCount > 1)
                Positioned(
                  bottom: 8,
                  left: 8,
                  child: _Badge(
                    text: '${series.versionCount} 版',
                    color: AppTheme.accentCool,
                  ),
                ),
              // 播放按钮在悬停与键盘聚焦时都出现：焦点在海报上时按空格就播。
              if ((hovered || focused) && onPlay != null)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                    ),
                    child: Center(child: _PlayButton(onTap: onPlay!)),
                  ),
                ),
              if (focused)
                Positioned.fill(
                  child: FocusRing(radius: AppTheme.posterRadius - 1),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayButton extends StatefulWidget {
  const _PlayButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends State<_PlayButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      // 悬停时给一句提示；`Semantics` 把「图标 + 手势」说成一个按钮，
      // 读屏软件与键盘用户都能听出这里能播。触摸端这个按钮根本不出现
      // (它在悬停 / 键盘聚焦时才画)，所以 Tooltip 不会与海报的长按即播抢手势。
      child: Tooltip(
        message: '播放',
        child: Semantics(
          button: true,
          label: '播放',
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _hovered
                    ? AppTheme.accent
                    : AppTheme.accent.withValues(alpha: 0.92),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 16,
                  ),
                ],
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 34,
                color: Color(0xFF1A1206),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: (color ?? Colors.white).withValues(alpha: 0.18),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: color ?? Colors.white.withValues(alpha: 0.92),
        ),
      ),
    );
  }
}

/// 海报下方的元信息行：首播日期 + 规格。
class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.series});

  final MediaSeries series;

  @override
  Widget build(BuildContext context) {
    final String premiere = series.meta.premiereText ?? '日期未知';
    final String spec = series.meta.versionLabel;
    return Text(
      spec.isEmpty ? premiere : '$premiere · $spec',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 11.5,
        color: AppTheme.textSecondary,
        height: 1.2,
      ),
    );
  }
}
