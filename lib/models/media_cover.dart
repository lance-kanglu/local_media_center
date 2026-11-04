import 'package:flutter/foundation.dart';

import '../utils/json_read.dart';

/// 入口目录里的一张封面。
///
/// 一个入口目录可以有多张封面，真实媒体库的形态是「一张封面对一集」：
/// `Thumbs\Cover 01.jpg` 对第 1 集、`Cover 02.jpg` 对第 2 集…… 数量与集数不一致时
/// 按比例均分，见 `MediaEntry.coverIndexForEpisode`。
@immutable
class MediaCover {
  const MediaCover({required this.path, this.aspectRatio});

  /// 封面图片的绝对路径。
  final String path;

  /// 宽高比 (宽 / 高)，扫描时从图片文件头读出；读不出时为 null。
  ///
  /// 只用来决定这张封面在海报框里从哪一侧裁切 (见 `AppTheme.coverAlignment`)。
  /// 它**跟着每张封面走**而不是整个入口一个值：同一部作品的不同集封面可以横竖不一
  /// (光盘包装那类横向封面就常混在里面)。
  final double? aspectRatio;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    'aspectRatio': aspectRatio,
  };

  static MediaCover? fromJson(Map<String, dynamic> json) {
    final String? path = readStringOrNull(json, 'path');
    if (path == null || path.isEmpty) {
      return null;
    }
    return MediaCover(
      path: path,
      aspectRatio: readDoubleOrNull(json, 'aspectRatio'),
    );
  }

  @override
  String toString() => 'MediaCover($path)';
}
