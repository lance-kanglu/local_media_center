import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/media_cover.dart';
import '../../models/media_entry.dart';
import '../../models/media_episode.dart';
import '../../models/media_meta.dart';
import '../../models/resume_point.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_log.dart';
import '../../utils/app_platform.dart';
import '../../utils/tag_search.dart';
import '../../widgets/edge_crop.dart';
import '../../widgets/media_image.dart';
import '../../widgets/tag_chip.dart';

/// 详情页操作按钮 (续播 / 从头播放 / 打开目录 / 复制路径 / 收藏) 共用的图标尺寸。
///
/// 按钮高度 = 「图标与文字里更高的那个」+ 同一份上下内边距，而 14 像素中文的行高
/// 只有 18；原先三个按钮的图标分别是 20 / 17 / 15，量出来就是 36 / 34 / 34 个逻辑
/// 像素，「播放全部」比旁边两个高出 2 像素。图标统一到 18 之后三者都不高于行高，
/// 高度只由同一份内边距与行高决定，永远相等。
const double _kHeroActionIconSize = 18;

/// 续播按钮的文字最宽只到常态文案的 2 倍，见 [_ResumeLabel]。
const double _kResumeLabelMaxFactor = 2;

/// 详情页主视觉：左侧海报，右侧标题、标签与操作。
class DetailHero extends StatelessWidget {
  const DetailHero({
    super.key,
    required this.series,
    required this.entry,
    required this.onPlayAll,
    this.cover,
    this.resume,
    this.onResume,
    this.isFavorite = false,
    this.onToggleFavorite,
  });

  final MediaSeries series;
  final MediaEntry entry;

  /// 主视觉要画的那一张封面；留空时用主版本的第一张。
  ///
  /// 详情页会把它换成「当前那一集」的封面 (点封面条缩略图 / 键盘聚焦选集卡片时跟着换)。
  final MediaCover? cover;

  /// 从头连播当前版本的全部集数。
  final VoidCallback onPlayAll;

  /// 当前版本的续播点，为空表示这一版没有看过。
  final ResumePoint? resume;

  /// 「续播 第 N 集」，[resume] 为空时为 null (主按钮退回「播放全部」)。
  final VoidCallback? onResume;

  /// 这部作品当前收没收藏。
  final bool isFavorite;

  /// 收藏 / 取消收藏整部作品；为空时不显示收藏按钮。
  final VoidCallback? onToggleFavorite;

  /// 按标签名去重，保留先出现的那枚。
  ///
  /// 同一个方括号在目录名里出现两次 (`[TRIGGER] 作品 [TRIGGER]`) 会解析出两枚
  /// 同名标签，两枚胶囊共用 `hero-credit-<名字>` 这份 key 会撞车：debug 直接
  /// 断言 `Duplicate keys found`，release 下退回按槽位复用 Element。同名标签
  /// 本来也不该画两遍。
  static List<MediaTag> _uniqueTags(List<MediaTag> tags) {
    final Set<String> seen = <String>{};
    return <MediaTag>[
      for (final MediaTag tag in tags)
        if (seen.add(tag.text)) tag,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final MediaMeta meta = entry.meta;
    final List<MediaTag> credits = _uniqueTags(<MediaTag>[
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.director),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.actor),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.studio),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.group),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.other),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.unknown),
    ]);
    final List<MediaTag> technical = _uniqueTags(<MediaTag>[
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.spec),
      ...meta.tags.where((MediaTag t) => t.kind == TagKind.language),
    ]);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Hero(
          tag: 'poster-${series.id}',
          child: _Poster(
            series: series,
            meta: meta,
            cover: cover ?? series.cover,
          ),
        ),
        const SizedBox(width: 34),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                series.title,
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 12),
              _MetaRow(series: series, entry: entry),
              if (credits.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final MediaTag tag in credits)
                      TagChip.of(
                        tag,
                        // 换到另一部作品时列表整体换掉，没有 key 的话 Element 按序号
                        // 复用，「正在悬停」的状态会落到新列表的同一槽位上 (见
                        // `_KnowledgeChip` 那条同样的坑)。
                        key: ValueKey<String>('hero-credit-${tag.text}'),
                        onTap: () => searchTagInWall(context, tag.text),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 22),
              // 用 Wrap 而不是 Row：看过这一版时有五个按钮 (续播 / 从头播放 / 打开目录 /
              // 复制路径 / 收藏)，窗口一窄 (或「播放全部」刚被换成「续播 第 N 集」) 这一行
              // 就放不下 —— Row 会直接溢出，Wrap 换行，宽窗口下仍是一行。
              // 详情页这一排按 Windows 的桌面密度画：Android 默认的 standard 密度 +
              // padded 触控目标会把按钮撑到 48，而 Windows 是 compact + shrinkWrap
              // 的 32。局部钉住这两项，两端按钮同高，也不再跟着平台变。
              Theme(
                data: Theme.of(context).copyWith(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    // 看过这一版时主按钮是「续播 第 N 集」：进来最想干的事是接着看，
                    // 不是从第一集重来。这一排按钮里只有它是填充色，主次一眼分得开。
                    if (resume != null && onResume != null) ...<Widget>[
                      FilledButton.icon(
                        onPressed: onResume,
                        icon: const Icon(
                          Icons.play_arrow_rounded,
                          size: _kHeroActionIconSize,
                        ),
                        label: _ResumeLabel(episode: resume!.episode),
                      ),
                      OutlinedButton.icon(
                        onPressed: entry.episodes.isEmpty ? null : onPlayAll,
                        icon: const Icon(
                          Icons.replay_rounded,
                          size: _kHeroActionIconSize,
                        ),
                        label: const Text('从头播放'),
                      ),
                    ] else
                      FilledButton.icon(
                        onPressed: entry.episodes.isEmpty ? null : onPlayAll,
                        icon: const Icon(
                          Icons.play_arrow_rounded,
                          size: _kHeroActionIconSize,
                        ),
                        label: const Text('播放全部'),
                      ),
                    // Android 没有「在文件管理器里定位到这个目录」的通用入口，
                    // 这一档只保留「复制路径」。
                    if (!AppPlatform.isAndroid)
                      OutlinedButton.icon(
                        onPressed: () => openInExplorer(entry.dirPath),
                        icon: const Icon(
                          Icons.folder_open_rounded,
                          size: _kHeroActionIconSize,
                        ),
                        label: const Text('打开目录'),
                      ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final ScaffoldMessengerState messenger =
                            ScaffoldMessenger.of(context);
                        await Clipboard.setData(
                          ClipboardData(text: entry.dirPath),
                        );
                        messenger.showSnackBar(
                          const SnackBar(content: Text('已复制目录路径')),
                        );
                      },
                      icon: const Icon(
                        Icons.content_copy_rounded,
                        size: _kHeroActionIconSize,
                      ),
                      label: const Text('复制路径'),
                    ),
                    if (onToggleFavorite != null)
                      OutlinedButton.icon(
                        onPressed: onToggleFavorite,
                        icon: Icon(
                          isFavorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: _kHeroActionIconSize,
                          color: isFavorite ? AppTheme.accent : null,
                        ),
                        label: Text(isFavorite ? '已收藏' : '收藏'),
                      ),
                  ],
                ),
              ),
              if (technical.isNotEmpty) ...<Widget>[
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final MediaTag tag in technical)
                      TagChip.of(
                        tag,
                        key: ValueKey<String>('hero-technical-${tag.text}'),
                        onTap: () => searchTagInWall(context, tag.text),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              SelectableText(
                entry.dirPath,
                maxLines: 2,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 续播按钮的文字：最宽是常态文案的 [_kResumeLabelMaxFactor] 倍，放不下就省略号。
///
/// 标签是「续播 + 单集名称」，而单集名称由文件名推断：没有集数时它可能是整整一条
/// 标题，按钮会被撑到整栏宽，把同排另外四个按钮挤到下一行 (v1.57 用户截图里就是
/// 这样)。这里按常态文案「续播 第 N 集」的 2 倍封顶，超出的字在行尾收省略号。
///
/// 宽度用按钮自己的文字样式现量 (按钮的 `Material` 会把 `textStyle` 落成
/// `DefaultTextStyle`)，所以换字体、改字号、用户放大文字都跟着走，不写死像素。
class _ResumeLabel extends StatelessWidget {
  const _ResumeLabel({required this.episode});

  final MediaEpisode episode;

  /// 常态文案：有集数时就是「续播 第 N 集」；没有集数的作品 (单体视频、剧场版)
  /// 没有这一档，按「第 01 集」算 —— 它只用来量宽度，不会显示出来。
  String get _baseText => '续播 第 ${episode.number ?? '01'} 集';

  @override
  Widget build(BuildContext context) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: _baseText,
        style: DefaultTextStyle.of(context).style,
      ),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final double maxWidth = painter.width * _kResumeLabelMaxFactor;
    painter.dispose();
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Text(
        '续播 ${episode.label}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// 详情页那张大海报，也是 `Hero` 的子节点。
class _Poster extends StatelessWidget {
  const _Poster({required this.series, required this.meta, this.cover});

  final MediaSeries series;
  final MediaMeta meta;
  final MediaCover? cover;

  @override
  Widget build(BuildContext context) {
    final Widget image = MediaImage(
      path: cover?.path ?? series.coverPath,
      label: series.title,
      subtitle: meta.premiereText,
      // 明显横向的封面 (光盘包装那类) 右对齐，与海报墙用的是同一份判断；
      // 宽高比跟着每张封面走，同一部作品的不同集封面可以横竖不一。
      alignment: AppTheme.coverAlignment(
        cover?.aspectRatio ?? series.coverAspectRatio,
      ),
      // 与海报墙用同一个解码宽度：这张图在墙上就已经解好了，
      // Hero 飞行时直接命中缓存，不会先空一下再补上。
      cacheWidth: AppTheme.coverCacheWidth(context),
    );
    // 这里只画投影，不画描边：`DecoratedBox` 的边框画在子节点 (封面图) 之下，而封面
    // 那层 `ClipRRect` 的圆角比外框小 1 像素，外框与封面之间正好留出 1 像素的缝 ——
    // 描边就从这条缝里透出来，整张海报看上去镶了一圈细线 (与海报卡片那条「悬停渗出
    // 描边」同一个来路)。要与深色背景分开，靠投影就够了。
    //
    // 光去掉描边还不够：封面源图自己最外一行常常就是亮的 (`BoxFit.cover` 在源图比
    // 2:3 更宽时不会裁上下)，那两行会被原样画在海报边缘，看着还是像一圈描边 ——
    // 交给 `EdgeCrop` 切掉最外 1 个逻辑像素，见它的文档注释。
    return Container(
      width: AppTheme.posterWidth,
      height: AppTheme.posterHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.posterRadius),
        boxShadow: AppTheme.posterShadow(opacity: 0.65, blur: 30),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.posterRadius - 1),
        child: EdgeCrop(inset: AppTheme.posterEdgeCrop, child: image),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.series, required this.entry});

  final MediaSeries series;
  final MediaEntry entry;

  @override
  Widget build(BuildContext context) {
    // 每一段自带前面那颗分隔圆点，换行时圆点跟着段落走，不会孤零零留在行尾。
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4,
      children: <Widget>[
        _MetaItem(text: entry.meta.premiereText ?? '首播日期未知'),
        _MetaItem(text: '${entry.episodes.length} 集', leading: true),
        if (entry.subtitleDirs.isNotEmpty)
          _MetaItem(
            text: '外挂字幕 ${entry.subtitleDirs.join(' / ')}',
            leading: true,
          ),
        if (series.versionCount > 1)
          _MetaItem(
            text: '共 ${series.versionCount} 个版本',
            leading: true,
            color: AppTheme.accentCool,
          ),
      ],
    );
  }
}

/// [_MetaRow] 里的一段：可选的分隔圆点 + 一段文本。
///
/// 用 `Wrap` 排而不是 `Row`：窄窗口下长字幕目录名会把不可换行的 `Row` 撑出
/// RenderFlex overflow。`Wrap` 给孩子的宽度上界是它自己的宽度，所以一段文本
/// 优先换到下一行、只有单段就比整行还宽时才省略号截断。
class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.text, this.leading = false, this.color});

  final String text;
  final bool leading;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (leading)
          Container(
            width: 3,
            height: 3,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: AppTheme.textSecondary,
              shape: BoxShape.circle,
            ),
          ),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: color ?? AppTheme.textSecondary,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}

/// 打开入口目录时交给 `explorer.exe` 的参数。
///
/// 只把目录本身作为唯一参数，**不要**加 `/select,` 前缀。实测 (`Process.run`)：
///
/// - `/select,<目录>` 在目录**不含空格**时正常，含空格时只打开默认位置 (落在「文档」)；
/// - 只传目录本身时，含空格、方括号、`&` 与日文的目录名都能正确打开。
///
/// 差别就在空格：Dart 在 Windows 上会给含空格的参数整体加引号 (单独传目录时正是靠它
/// 才没被空格拆开)，而 explorer 认不出被引号包住的 `/select,` 开关。媒体库目录名里空格
/// 是常态，所以旧的写法等于从未生效；现在打开的正是入口目录本身，按钮也随之改名。
@visibleForTesting
List<String> explorerOpenArguments(String path) => <String>[path];

/// 启动外部进程的入口。**只给测试注入替身用** —— 真跑会弹出资源管理器窗口。
@visibleForTesting
Future<ProcessResult> Function(String executable, List<String> arguments)
debugExplorerRunner = Process.run;

/// 在资源管理器里打开入口目录。
///
/// 不等结果，也不让异常冲出去 (与 `PlayerController.clearRecent` 同一种
/// `unawaited` 收口)：打开文件夹只是个旁路动作，启动失败记一笔即可，
/// 不值得变成未处理异常。
void openInExplorer(String path) {
  if (!AppPlatform.isWindows) {
    return;
  }
  unawaited(_runExplorer(path));
}

Future<void> _runExplorer(String path) async {
  try {
    await debugExplorerRunner('explorer.exe', explorerOpenArguments(path));
  } on Object catch (error) {
    AppLog.log('打开目录失败：$error');
  }
}
