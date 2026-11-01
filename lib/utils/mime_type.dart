/// 视频扩展名 → MIME。
///
/// 交给系统的播放器靠 MIME 挑应用：写死 `video/*` 也能弹出选择器，但部分播放器
/// 只声明具体类型 (例如只收 `video/x-matroska`)，所以常见容器尽量给准确的。
String videoMimeForPath(String path) {
  final int dot = path.lastIndexOf('.');
  final String extension = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  return switch (extension) {
    'mp4' || 'm4v' => 'video/mp4',
    'mkv' => 'video/x-matroska',
    'webm' => 'video/webm',
    'avi' => 'video/x-msvideo',
    'mov' => 'video/quicktime',
    'ts' || 'm2ts' || 'mts' => 'video/mp2t',
    'flv' => 'video/x-flv',
    'wmv' => 'video/x-ms-wmv',
    'mpg' || 'mpeg' => 'video/mpeg',
    '3gp' => 'video/3gpp',
    'ogv' => 'video/ogg',
    _ => 'video/*',
  };
}
