import 'package:flutter/foundation.dart';

import '../utils/text_collator.dart';
import 'media_episode.dart';
import 'media_meta.dart';

/// 一个「海报入口」：目录下直接存在 `Thumbs` 文件夹，封面取 `Thumbs` 下的 `Cover` 图片，
/// 可播放视频取自同目录 (必要时下探一层子目录)。
@immutable
class MediaEntry {
  const MediaEntry({
    required this.dirPath,
    required this.meta,
    required this.episodes,
    this.coverPath,
    this.coverAspectRatio,
    this.modifiedAt,
    this.subtitleDirs = const <String>[],
  });

  /// 入口目录的绝对路径。
  final String dirPath;

  final MediaMeta meta;

  /// 封面图片的绝对路径，`Thumbs` 下找不到图片时为 null。
  final String? coverPath;

  /// 封面的宽高比 (`宽 / 高`)，扫描时从图片文件头读出；读不出时为 null。
  ///
  /// 只用来决定海报从哪一侧裁切：明显横向的封面 (光盘包装那类) 居中裁会切在画面
  /// 接缝上，改右对齐 (见 `AppTheme.coverAlignment`)。
  final double? coverAspectRatio;

  final List<MediaEpisode> episodes;

  /// 入口目录的最后修改时间，用于「最近添加」排序。
  final DateTime? modifiedAt;

  /// 存放外挂字幕的子目录名 (相对入口目录)，会作为 mpv 的 `--sub-file-paths` 传入。
  /// 真实媒体库常把字幕统一放在 `Subs\` 下，mpv 默认不会去子目录找。
  final List<String> subtitleDirs;

  /// 目录名，作为错误信息与回退展示用。
  String get folderName => meta.folderName;

  int get episodeCount => episodes.length;

  /// 同一系列不同版本的区分名，取自规格标签。
  String get versionLabel => meta.versionLabel;

  @override
  String toString() => 'MediaEntry($dirPath, ${episodes.length} episodes)';
}

/// 同年同标题的多个海报入口归并为一个系列。
///
/// 真实媒体库常见同一部作品存在多个压制版本 (例如 `SSSS.古立特` 同时有 AVC-8bit AAC
/// 与 HEVC-10bit FLAC 两版)，海报墙上只应出现一张海报，详情页里再切换版本。
@immutable
class MediaSeries {
  const MediaSeries({required this.key, required this.versions});

  /// `年份|归一化标题`，见 [MediaMeta.seriesKey]。
  final String key;

  /// 至少一个版本，按规格标签稳定排序。
  final List<MediaEntry> versions;

  /// 主版本：有封面的优先，其次集数多的优先。
  MediaEntry get primary {
    MediaEntry best = versions.first;
    for (final MediaEntry entry in versions) {
      final bool bestHasCover = best.coverPath != null;
      final bool entryHasCover = entry.coverPath != null;
      if (entryHasCover && !bestHasCover) {
        best = entry;
        continue;
      }
      if (entryHasCover == bestHasCover &&
          entry.episodeCount > best.episodeCount) {
        best = entry;
      }
    }
    return best;
  }

  MediaMeta get meta => primary.meta;

  String get title => meta.title;

  int? get year => meta.year;

  int? get month => meta.month;

  String? get coverPath => primary.coverPath;

  /// 主视觉那张封面的宽高比，读不出时为 null。
  double? get coverAspectRatio => primary.coverAspectRatio;

  int get versionCount => versions.length;

  /// 海报墙上展示的集数：取集数最多的版本。
  int get episodeCount => versions
      .map((MediaEntry e) => e.episodeCount)
      .reduce((int a, int b) => a > b ? a : b);

  DateTime? get latestModifiedAt {
    DateTime? latest;
    for (final MediaEntry entry in versions) {
      final DateTime? at = entry.modifiedAt;
      if (at == null) {
        continue;
      }
      if (latest == null || at.isAfter(latest)) {
        latest = at;
      }
    }
    return latest;
  }

  /// Hero 动画与列表 key 用的稳定标识。
  String get id => key;

  @override
  String toString() => 'MediaSeries($title, $versionCount versions)';
}

/// 把入口列表按 [MediaMeta.seriesKey] 归并成系列。
///
/// 排序规则：先按标题归一化文本，再按年份，保证结果与输入顺序无关。
List<MediaSeries> groupIntoSeries(List<MediaEntry> entries) {
  final Map<String, List<MediaEntry>> buckets = <String, List<MediaEntry>>{};
  for (final MediaEntry entry in entries) {
    buckets.putIfAbsent(entry.meta.seriesKey, () => <MediaEntry>[]).add(entry);
  }
  final List<MediaSeries> result = <MediaSeries>[
    for (final MapEntry<String, List<MediaEntry>> bucket in buckets.entries)
      MediaSeries(
        key: bucket.key,
        versions: List<MediaEntry>.unmodifiable(
          bucket.value.toList()..sort(
            (MediaEntry a, MediaEntry b) =>
                TextCollator.compare(a.versionLabel, b.versionLabel),
          ),
        ),
      ),
  ];
  return result;
}
