import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/utils/mime_type.dart';

/// 扩展名 → MIME 的整张表。
///
/// 交给系统的播放器靠 MIME 挑应用：写错一个扩展名，那一类文件在「系统默认」这一档
/// 就弹不出选择器 (部分播放器只声明具体类型)。这张表以前只被两个用例顺带碰到。
void main() {
  test('常见容器给准确的 MIME', () {
    const Map<String, String> expected = <String, String>{
      'mp4': 'video/mp4',
      'm4v': 'video/mp4',
      'mkv': 'video/x-matroska',
      'webm': 'video/webm',
      'avi': 'video/x-msvideo',
      'mov': 'video/quicktime',
      'ts': 'video/mp2t',
      'm2ts': 'video/mp2t',
      'mts': 'video/mp2t',
      'flv': 'video/x-flv',
      'wmv': 'video/x-ms-wmv',
      'mpg': 'video/mpeg',
      'mpeg': 'video/mpeg',
      '3gp': 'video/3gpp',
      'ogv': 'video/ogg',
    };
    for (final MapEntry<String, String> entry in expected.entries) {
      expect(
        videoMimeForPath('D:/媒体库/片名 [01].${entry.key}'),
        entry.value,
        reason: '.${entry.key} 的 MIME 写错了',
      );
    }
  });

  test('扩展名大小写不敏感', () {
    expect(videoMimeForPath(r'D:\a\B.MKV'), 'video/x-matroska');
    expect(videoMimeForPath(r'D:\a\B.Mp4'), 'video/mp4');
  });

  test('认不出的扩展名退回 video/*', () {
    // 退成 video/* 至少还能弹出系统选择器；写死一个猜的 MIME 反而可能一个都匹配不上。
    expect(videoMimeForPath(r'D:\a\b.rmvb'), 'video/*');
    expect(videoMimeForPath('/sdcard/没有扩展名'), 'video/*');
    expect(videoMimeForPath(''), 'video/*');
  });

  test('只按最后一段扩展名判断，路径里的点不会干扰', () {
    expect(videoMimeForPath(r'D:\媒体库.2026\片名 [01].mkv'), 'video/x-matroska');
    expect(videoMimeForPath('/sdcard/v1.2/动画/第 01 集.mp4'), 'video/mp4');
  });
}
