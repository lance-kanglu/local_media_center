import 'package:flutter/foundation.dart';

import 'media_episode.dart';

/// 一部作品的续播点：该从哪一集接着看。
///
/// 来源有两处，按可信度排序：mpv 写下的 watch_later (知道连播播到了第几集)，
/// 以及应用自己的播放记录 (只知道上次是从哪一集起播的)。见
/// `PlayerController.resumePointFor`。
@immutable
class ResumePoint {
  const ResumePoint({
    required this.episode,
    required this.versionIndex,
    this.position,
  });

  /// 该接着看的这一集。
  final MediaEpisode episode;

  /// 这一集属于哪个版本 (作品内多个压制版本的序号)。
  final int versionIndex;

  /// mpv 记下的播放位置；应用自己的播放记录里没有这个信息，为 null。
  final Duration? position;

  @override
  String toString() =>
      'ResumePoint(${episode.fileName}, version=$versionIndex, position=$position)';
}
