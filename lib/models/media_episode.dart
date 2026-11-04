import 'package:flutter/foundation.dart';

import '../utils/json_read.dart';

/// 一个可播放的视频文件，集数信息由文件名推断。
@immutable
class MediaEpisode {
  const MediaEpisode({
    required this.path,
    required this.fileName,
    required this.displayName,
    this.episodeTitle,
    this.number,
    this.numberValue,
    this.marks = const <String>[],
    this.sizeBytes = 0,
  });

  /// 视频文件的绝对路径。
  final String path;

  /// 含扩展名的文件名。
  final String fileName;

  /// 去掉扩展名的文件名，文件名里推不出集数时作为展示名。
  final String displayName;

  /// 从文件名推断出的单集名称 (如 `八尺大人`)，分不出单集名称时为 null。
  final String? episodeTitle;

  /// 推断出的集数原文，保留原样 (如 `01`、`11`)。
  final String? number;

  /// 集数的数值形式，仅用于排序；小数集数 (`[11.5]`) 记成 11.5，
  /// 免得排序时与 `[11]` 退化成同一个键。
  final double? numberValue;

  /// 集数之外的标记，如 `OVA`、`NCOP`、`SP`。
  final List<String> marks;

  final int sizeBytes;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    'fileName': fileName,
    'displayName': displayName,
    'episodeTitle': episodeTitle,
    'number': number,
    'numberValue': numberValue,
    'marks': List<String>.from(marks),
    'sizeBytes': sizeBytes,
  };

  static MediaEpisode? fromJson(Map<String, dynamic> json) {
    final String? path = readStringOrNull(json, 'path');
    if (path == null || path.isEmpty) {
      return null;
    }
    return MediaEpisode(
      path: path,
      fileName: readString(json, 'fileName', ''),
      displayName: readString(json, 'displayName', ''),
      episodeTitle: readStringOrNull(json, 'episodeTitle'),
      number: readStringOrNull(json, 'number'),
      numberValue: readDoubleOrNull(json, 'numberValue'),
      marks: <String>[
        for (final Object? item in readList(json, 'marks'))
          if (item is String) item,
      ],
      sizeBytes: readInt(json, 'sizeBytes', 0),
    );
  }

  /// 列表里展示的主标题：优先单集名称，其次集数，最后退回文件名。
  String get label =>
      episodeTitle ?? (number == null ? displayName : '第 $number 集');

  /// 展示用的次要说明 (附加标记)。
  String get subtitle => marks.join(' · ');

  /// 体积的可读文本，未知时为 null。
  String? get sizeText {
    if (sizeBytes <= 0) {
      return null;
    }
    const List<String> units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    double value = sizeBytes.toDouble();
    int unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final String text = unit == 0
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
    return '$text ${units[unit]}';
  }

  @override
  String toString() => 'MediaEpisode($fileName)';
}
