import 'package:flutter/foundation.dart';

/// 一条「已看完」标记：身份是视频文件的取样指纹 ([hash])，不是路径。
///
/// 用指纹而不是路径当身份：文件在磁盘上换个目录、改个名，标记还在；同一个文件被
/// 两个媒体库收录也只算一条。指纹只读文件头 / 中 / 尾各一小段 (见
/// `VideoFingerprint`)，**不用于校验文件完整性** —— 它唯一的职责是「这两次看到的
/// 是同一个视频文件」，因此文件被重新压制 (内容变了) 之后标记会自然失配。
@immutable
class WatchedMark {
  const WatchedMark({
    required this.hash,
    required this.markedAt,
    this.label = '',
    this.sizeBytes = 0,
  });

  /// 视频文件的取样指纹 (16 位十六进制)。
  final String hash;

  /// 标记的时间。
  final DateTime markedAt;

  /// 标记时的人话说明 (`作品名 · 第 N 集`)，只为人看 JSON 与将来列清单用，
  /// 不参与匹配。
  final String label;

  /// 标记时这个文件的字节数。
  ///
  /// 指纹里本来就混了文件大小，这里再单独记一份，是为了让**筛选**跑在**读盘**之前：
  /// 大小对不上的集数根本不必打开文件。0 表示不知道 (旧配置 / 扫描时读不到)，
  /// 这种标记会关掉那道筛选，退回逐个读盘。
  final int sizeBytes;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hash': hash,
    'markedAt': markedAt.millisecondsSinceEpoch,
    if (label.isNotEmpty) 'label': label,
    if (sizeBytes > 0) 'sizeBytes': sizeBytes,
  };

  static WatchedMark? fromJson(Map<String, dynamic> json) {
    final Object? rawHash = json['hash'];
    if (rawHash is! String || rawHash.isEmpty) {
      return null;
    }
    final Object? rawMarkedAt = json['markedAt'];
    final Object? rawSize = json['sizeBytes'];
    final Object? rawLabel = json['label'];
    return WatchedMark(
      hash: rawHash,
      markedAt: DateTime.fromMillisecondsSinceEpoch(
        rawMarkedAt is num ? rawMarkedAt.toInt() : 0,
      ),
      label: rawLabel is String ? rawLabel : '',
      sizeBytes: rawSize is num ? rawSize.toInt() : 0,
    );
  }

  @override
  String toString() => 'WatchedMark($hash${label.isEmpty ? '' : ', $label'})';
}
