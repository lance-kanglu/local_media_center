import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/services/library_scanner.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/widgets/media_image.dart';

/// 在 widget 测试的 `setUp` 里调用：关闭真实图片解码。
///
/// `Image.file` 的异步文件读取在 FakeAsync 区里永远不会完成，悬挂的 I/O 会让
/// 测试 isolate 静默退出。详见 [debugSkipMediaImageLoading]。
void disableRealImageLoading() {
  debugSkipMediaImageLoading = true;
}

/// 在 widget 测试的 `tearDown` 里调用：恢复真实图片解码。
void enableRealImageLoading() {
  debugSkipMediaImageLoading = false;
}

/// 内存版配置仓库，widget 测试用它彻底避开真实文件系统。
///
/// **为什么必须这样**：在 `testWidgets` 里发起「不被等待的真实异步文件 I/O」，
/// 会让测试 isolate 静默退出 —— 后续用例全部报 `did not complete`，
/// 日志里没有任何报错。踩过一次 (AppState 保存播放记录时未 await 的写盘)，
/// 因此 widget 测试里任何 `Future` 形式的文件操作都不允许存在。
/// 只读的同步文件操作 (`listSync`、`statSync`) 不受影响，可以照常使用。
class InMemorySettingsStore extends SettingsStore {
  InMemorySettingsStore(this._settings, {this.loadResult});

  AppSettings _settings;

  /// 需要模拟「配置损坏」等异常读取结果时提供，优先于 [_settings] 返回。
  final SettingsLoadResult? loadResult;

  /// `save` 被调用的次数，用来断言「确实落盘过」。
  int saveCount = 0;

  /// 当前内存里的配置。
  AppSettings get settings => _settings;

  @override
  Future<SettingsLoadResult> load() async =>
      loadResult ?? SettingsLoadResult(settings: _settings);

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
    saveCount++;
  }
}

/// 把测试视口设置成指定的逻辑尺寸。
///
/// 只放大 `physicalSize`、保持默认的 `devicePixelRatio`：改动 DPR 会让渲染树
/// 重建，实测更容易引入不必要的干扰。
void useLogicalViewSize(WidgetTester tester, Size logicalSize) {
  final double dpr = tester.view.devicePixelRatio;
  tester.view.physicalSize = Size(
    logicalSize.width * dpr,
    logicalSize.height * dpr,
  );
  addTearDown(tester.view.resetPhysicalSize);
}

/// 不经过 isolate 的扫描动作，让 widget 测试的时序完全由测试自己掌握。
///
/// 扫描本身只做同步文件读取，走这条通道不产生任何悬挂的异步 I/O。
Future<ScanReport> scanWithoutIsolate(
  List<LibraryConfig> libraries, {
  void Function(int index, LibraryScanResult result)? onProgress,
  TagKnowledge? knowledge,
}) async {
  return LibraryScanner.scanSync(
    libraries,
    onProgress: onProgress,
    knowledge: knowledge,
  );
}
