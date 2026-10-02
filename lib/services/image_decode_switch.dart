/// 全局图片解码开关 (仅供测试)。
///
/// 本应用有两条真实解码路径 —— `MediaImage` 的 `Image.file` 与
/// `CoverBackdropLoader` 的 `instantiateImageCodec`。两者都是异步文件 I/O，而
/// `testWidgets` 的 FakeAsync 区里悬挂的 I/O 会让测试 isolate 静默退出 (现象是
/// 同套件后续用例全部 `did not complete` 且没有报错，见 test/test_helpers.dart
/// 顶部说明)，因此 widget 测试在 `setUp` 里把它置为 true，两条路径都直接走占位 /
/// 返回 null，一次盘都不读。
///
/// 应用运行时恒为 false。
library;

bool debugSkipMediaImageLoading = false;
