import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 壳里两处「不写就静默失效」的配置。
///
/// 它们不是 Flutter 代码，widget 测试碰不到；但它们是弹弹 play 概念版能否
/// 自动加载弹幕的硬前提：provider 必须是补过 document 列的
/// `VideoFileProvider`（否则 `DocumentFile.canRead()` 为 false、hash 算不出来），
/// `<queries>` 里必须有概念版的包名（否则 Android 11+ 把「装了」报成「没装」）。
/// 读文件断言比等真机回归便宜。
void main() {
  final String manifest = File('android/app/src/main/AndroidManifest.xml')
      .readAsStringSync();
  final String providerFile = File(
    'android/app/src/main/kotlin/com/lmc/localmediacenter/VideoFileProvider.kt',
  ).readAsStringSync();
  final String filePaths = File('android/app/src/main/res/xml/file_paths.xml')
      .readAsStringSync();

  group('Android 网络权限', () {
    test('release 的 Manifest 带 INTERNET', () {
      // debug / profile 的 Manifest 自带这条，main 里没有；缺了它，release 包
      // 每次请求都是 SocketException: Operation not permitted。
      expect(manifest, contains('android.permission.INTERNET'));
    });

    test('允许局域网明文 HTTP', () {
      // 家庭 NAS 的 WebDAV 常年是 http://192.168.x.x，Android 9+ 默认禁明文。
      expect(manifest, contains('android:usesCleartextTraffic="true"'));
    });
  });

  group('Android FileProvider', () {
    test('provider 用补过 document 列的子类，权限模型不变', () {
      expect(manifest, contains('android:name=".VideoFileProvider"'));
      expect(
        manifest,
        isNot(contains('android:name="androidx.core.content.FileProvider"')),
        reason: '原生 FileProvider 只回答 _display_name / _size，DocumentFile 会读不出 mime_type',
      );
      expect(
        manifest,
        contains(r'android:authorities="${applicationId}.fileprovider"'),
      );
      expect(manifest, contains('android:exported="false"'));
      expect(manifest, contains('android:grantUriPermissions="true"'));
    });

    test('VideoFileProvider 补出 DocumentFile 需要的列', () {
      // DocumentFile.exists() 查 document_id；canRead() 要求 mime_type 非空。
      expect(
        providerFile,
        contains('DocumentsContract.Document.COLUMN_MIME_TYPE'),
      );
      expect(
        providerFile,
        contains('DocumentsContract.Document.COLUMN_DOCUMENT_ID'),
      );
      expect(
        providerFile,
        contains('DocumentsContract.Document.COLUMN_LAST_MODIFIED'),
      );
      // 名称与大小仍按 FileProvider 认的两列回填。
      expect(providerFile, contains('OpenableColumns.DISPLAY_NAME'));
      expect(providerFile, contains('OpenableColumns.SIZE'));
    });

    test('映射范围收窄到存储卷，不再把整个文件系统交出去', () {
      // <root-path path="." /> 能把任意路径换成 content://，包含应用私有目录下的
      // config.json / sync.json；exported=false 与一次性读权限只是缓解。
      // 注释里写着这一条 (说明为什么不再那么写)，断言前先把注释剔掉。
      final String declared = filePaths.replaceAll(
        RegExp(r'<!--[\s\S]*?-->'),
        '',
      );
      expect(
        declared,
        isNot(contains('path="."')),
        reason: '根路径映射等于把整个文件系统都交出去',
      );
      // 内部存储 (/storage/emulated/0) 与 SD 卡 / U 盘两种挂载点都要覆盖，
      // 少一条就是「媒体在 U 盘上时点播放没有任何反应」。
      expect(filePaths, contains('path="storage/"'));
      expect(filePaths, contains('path="mnt/media_rw/"'));
      expect(filePaths, contains('<root-path'));
    });

    test('包可见性里留着三个按包名调起的播放器', () {
      // 少一条就会把「装了」误报成「没装」：Android 11+ 的包可见性对没声明的包
      // 直接抛 NameNotFoundException，设置页那一档就永远显示「没有找到」。
      expect(
        manifest,
        contains('<package android:name="com.xyoye.dandanplay"/>'),
      );
      expect(
        manifest,
        contains('<package android:name="com.mxtech.videoplayer.pro"/>'),
      );
      expect(manifest, contains('<package android:name="org.videolan.vlc"/>'));
    });
  });
}
