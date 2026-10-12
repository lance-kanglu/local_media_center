import 'package:flutter/foundation.dart';

import '../utils/text_collator.dart';
import 'media_cover.dart';
import 'media_episode.dart';
import 'media_meta.dart';
import 'resume_point.dart';

/// 一个「海报入口」：目录下直接存在 `Thumbs` 文件夹，封面取 `Thumbs` 下的图片，
/// 可播放视频取自同目录 (必要时下探一层子目录)。
///
/// `Thumbs` 下有多张封面时它们与分集一一对应 (见 [covers] 与 [coverIndexForEpisode])。
@immutable
class MediaEntry {
  const MediaEntry({
    required this.dirPath,
    required this.meta,
    required this.episodes,
    this.covers = const <MediaCover>[],
    this.modifiedAt,
    this.subtitleDirs = const <String>[],
  });

  /// 入口目录的绝对路径。
  final String dirPath;

  final MediaMeta meta;

  /// `Thumbs` 下的一组封面，按文件名里的序号排好；一张都找不到时为空。
  ///
  /// 多张封面的入口里，第 i 张对应哪几集由 [coverIndexForEpisode] 决定。
  final List<MediaCover> covers;

  final List<MediaEpisode> episodes;

  /// 入口目录的最后修改时间，用于「最近添加」排序。
  final DateTime? modifiedAt;

  /// 存放外挂字幕的子目录名 (相对入口目录)，会作为 mpv 的 `--sub-file-paths` 传入。
  /// 真实媒体库常把字幕统一放在 `Subs\` 下，mpv 默认不会去子目录找。
  final List<String> subtitleDirs;

  /// 主封面：海报墙、详情页主视觉与背景的默认选择，也是没有续播点时显示的那一张。
  MediaCover? get cover => covers.isEmpty ? null : covers.first;

  /// 主封面的路径，没有封面时为 null。
  String? get coverPath => cover?.path;

  /// 主封面的宽高比 (宽 / 高)，读不出时为 null。
  double? get coverAspectRatio => cover?.aspectRatio;

  /// 第 [episodeIndex] 集 (0 起) 用第几张封面，封面为空时返回 null。
  ///
  /// 按比例均分：`floor(集序号 × 封面数 / 集数)`。封面数与集数相等时它正好等于
  /// [episodeIndex] —— 真实媒体库里 18 个多封面入口有 14 个是这种严格一一对应
  /// (`Cover 01.jpg` 对第 1 集)，剩下 4 个数量不等 (实测「86 -不存在的战区-」与
  /// 「间谍过家家」都是 25 集 2 封面、「八尺八话快乐轮回」是 3 集 2 封面)，
  /// 均分之后前一半集数归第 1 张、后一半归第 2 张。
  int? coverIndexForEpisode(int episodeIndex) {
    if (covers.isEmpty || episodes.isEmpty) {
      return null;
    }
    final int index = episodeIndex.clamp(0, episodes.length - 1);
    return (index * covers.length ~/ episodes.length).clamp(
      0,
      covers.length - 1,
    );
  }

  /// 第 [episodeIndex] 集对应的封面；没有封面时为 null。
  MediaCover? coverAt(int episodeIndex) {
    final int? index = coverIndexForEpisode(episodeIndex);
    return index == null ? null : covers[index];
  }

  /// 第 [coverIndex] 张封面覆盖的第一集 (0 起)。
  ///
  /// 与 [coverIndexForEpisode] 互逆：`ceil(封面序号 × 集数 / 封面数)`。
  int? firstEpisodeOfCover(int coverIndex) {
    if (covers.isEmpty || episodes.isEmpty) {
      return null;
    }
    final int index = coverIndex.clamp(0, covers.length - 1);
    final int first =
        (index * episodes.length + covers.length - 1) ~/ covers.length;
    return first.clamp(0, episodes.length - 1);
  }

  /// 第 [coverIndex] 张封面覆盖的最后一集 (0 起，闭区间)。
  int? lastEpisodeOfCover(int coverIndex) {
    if (covers.isEmpty || episodes.isEmpty) {
      return null;
    }
    final int index = coverIndex.clamp(0, covers.length - 1);
    final int? next = index + 1 >= covers.length
        ? episodes.length
        : firstEpisodeOfCover(index + 1);
    return (next ?? episodes.length) - 1;
  }

  /// 目录名，作为错误信息与回退展示用。
  String get folderName => meta.folderName;

  int get episodeCount => episodes.length;

  /// 同一系列不同版本的区分名，取自规格标签。
  String get versionLabel => meta.versionLabel;

  @override
  String toString() =>
      'MediaEntry($dirPath, ${episodes.length} episodes, ${covers.length} covers)';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'dirPath': dirPath,
    'meta': meta.toJson(),
    'covers': <Map<String, dynamic>>[
      for (final MediaCover cover in covers) cover.toJson(),
    ],
    'episodes': <Map<String, dynamic>>[
      for (final MediaEpisode episode in episodes) episode.toJson(),
    ],
    'modifiedAt': modifiedAt?.millisecondsSinceEpoch,
    'subtitleDirs': List<String>.from(subtitleDirs),
  };

  static MediaEntry? fromJson(Map<String, dynamic> json) {
    final String? dirPath = json['dirPath'] as String?;
    if (dirPath == null || dirPath.isEmpty) {
      return null;
    }
    final List<MediaCover> covers = <MediaCover>[];
    for (final Object? item in (json['covers'] as List?) ?? const <Object?>[]) {
      if (item is! Map) {
        continue;
      }
      final MediaCover? cover = MediaCover.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (cover != null) {
        covers.add(cover);
      }
    }
    final List<MediaEpisode> episodes = <MediaEpisode>[];
    for (final Object? item
        in (json['episodes'] as List?) ?? const <Object?>[]) {
      if (item is! Map) {
        continue;
      }
      final MediaEpisode? episode = MediaEpisode.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (episode != null) {
        episodes.add(episode);
      }
    }
    final Object? metaJson = json['meta'];
    final int? modifiedAt = (json['modifiedAt'] as num?)?.toInt();
    return MediaEntry(
      dirPath: dirPath,
      meta: metaJson is Map
          ? MediaMeta.fromJson(Map<String, dynamic>.from(metaJson))
          : MediaMeta(folderName: '', title: ''),
      covers: covers,
      episodes: episodes,
      modifiedAt: modifiedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(modifiedAt),
      subtitleDirs: <String>[
        for (final Object? item
            in (json['subtitleDirs'] as List?) ?? const <Object?>[])
          if (item is String) item,
      ],
    );
  }
}

/// 同年同标题的多个海报入口归并为一个系列。
///
/// 真实媒体库常见同一部作品存在多个压制版本 (例如 `SSSS.古立特` 同时有 AVC-8bit AAC
/// 与 HEVC-10bit FLAC 两版)，海报墙上只应出现一张海报，详情页里再切换版本。
@immutable
class MediaSeries {
  /// 构造器刻意不是 `const`：空 `versions` 的断言要真正跑到
  /// (`versions.isNotEmpty` 不是常量表达式，const 构造器里写不了)。
  MediaSeries({required this.key, required this.versions})
    : assert(versions.isNotEmpty, 'MediaSeries 至少要有一个版本');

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

  /// 主版本的主封面 (第一张)。
  MediaCover? get cover => primary.cover;

  String? get coverPath => primary.coverPath;

  /// 主视觉那张封面的宽高比，读不出时为 null。
  double? get coverAspectRatio => primary.coverAspectRatio;

  /// 续播那一集对应的封面；没有续播点、或它在版本 / 集数里找不到时退回 [cover]。
  ///
  /// 海报墙上的一张海报因此会跟着「看到第几集」换 —— 推进详情页时主视觉默认也是
  /// 这一张 (详情页默认停在续播点那一集)，`Hero` 起飞与落点是同一张图。
  MediaCover? coverForResume(ResumePoint? resume) {
    if (resume == null) {
      return cover;
    }
    final MediaCover? byPath = coverForEpisodePath(resume.episode.path);
    return byPath ?? cover;
  }

  /// 这一集 (按路径找) 对应的封面；找不到这一集时返回 null。
  MediaCover? coverForEpisodePath(String episodePath) {
    if (episodePath.isEmpty) {
      return null;
    }
    for (final MediaEntry entry in versions) {
      final int index = entry.episodes.indexWhere(
        (MediaEpisode episode) => episode.path == episodePath,
      );
      if (index >= 0) {
        return entry.coverAt(index);
      }
    }
    return null;
  }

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
