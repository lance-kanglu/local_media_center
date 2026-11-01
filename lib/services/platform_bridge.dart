import 'package:flutter/services.dart';

/// Android 原生能力的 Dart 侧封装。
///
/// 通道在 `android/app/src/main/kotlin/.../MainActivity.kt` 里实现，只做四件事：
/// 应用私有目录、全盘访问权限、文件夹/文件选择器、把视频交给系统播放器。
/// Windows 侧对应的能力在 `windows/runner` 里，两者共用 [FolderPicker] 与
/// [ShellOpen] 这两个对外 API，界面层不需要知道自己跑在哪个平台。
class PlatformBridge {
  const PlatformBridge._();

  static const MethodChannel channel = MethodChannel(
    'local_media_center/platform',
  );

  /// 应用私有数据目录 (`Context.filesDir`)，配置与扫描缓存都落在这里。
  static Future<String?> dataDirectory() {
    return channel.invokeMethod<String>('getDataDirectory');
  }

  /// 是否已经拿到「所有文件访问」。
  static Future<bool> hasAllFilesAccess() async {
    return await channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
  }

  /// 打开系统的「所有文件访问」开关页；用户回来之后由调用方重新检查。
  static Future<void> requestAllFilesAccess() {
    return channel.invokeMethod<void>('requestAllFilesAccess');
  }

  /// 内部存储与各外置存储的根目录。
  static Future<List<String>> storageRoots() async {
    final List<Object?>? raw = await channel.invokeMethod<List<Object?>>(
      'getStorageRoots',
    );
    return <String>[
      for (final Object? item in raw ?? const <Object?>[])
        if (item is String && item.isNotEmpty) item,
    ];
  }

  /// 把文件交给系统里注册的播放器。
  static Future<void> openFile(String path, String mime) {
    return channel.invokeMethod<void>('openFile', <String, Object?>{
      'path': path,
      'mime': mime,
    });
  }

  /// 系统文件夹选择器，返回换算好的真实路径；用户取消时返回 null。
  static Future<String?> pickFolder() {
    return channel.invokeMethod<String>('pickFolder');
  }

  /// 系统文件选择器，选中的文件会先抄进应用缓存，返回缓存里的真实路径。
  static Future<String?> pickFile() {
    return channel.invokeMethod<String>('pickFile');
  }
}
