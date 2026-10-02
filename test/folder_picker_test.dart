import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/folder_picker.dart';

/// 方法通道的返回值有三种形态：路径字符串、null (取消)、平台错误。
/// C++ 侧的对话框行为没法在单元测试里跑，这里用 mock 通道守住 Dart 侧
/// 对三种形态的解释，真实对话框由 `test_integration` 或手工部署验证。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('local_media_center/picker');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('通道返回路径时得到 picked 结果，并附带标题与起始目录', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          received = call;
          return r'D:\资源\动画';
        });

    final PickerResult result = await FolderPicker.pickFolder(
      title: '选择媒体库文件夹',
      initialDirectory: r'D:\资源',
    );

    expect(result.ok, isTrue);
    expect(result.path, r'D:\资源\动画');
    expect(result.cancelled, isFalse);
    expect(received!.method, 'pickFolder');
    expect(received!.arguments, <String, Object?>{
      'title': '选择媒体库文件夹',
      'initialDirectory': r'D:\资源',
    });
  });

  test('通道返回 null 表示用户取消', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async => null);

    final PickerResult result = await FolderPicker.pickFolder();

    expect(result.cancelled, isTrue);
    expect(result.ok, isFalse);
    expect(result.error, isNull);
  });

  test('平台错误映射成中文说明', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(code: 'dialog_create_failed');
        });

    final PickerResult result = await FolderPicker.pickFile(
      title: '选择 mpv 可执行文件',
      filterName: 'mpv (mpv.exe)',
      filterSpec: '*.exe',
    );

    expect(result.ok, isFalse);
    expect(result.cancelled, isFalse);
    expect(result.error, '无法创建系统文件对话框');
  });

  test('未知错误码退回平台消息而不是崩溃', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(code: 'future_code', message: '新错误');
        });

    final PickerResult result = await FolderPicker.pickFolder();

    expect(result.error, '新错误');
  });

  test('文件选择走 pickFile 方法并携带过滤器', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          received = call;
          return r'C:\tools\mpv.exe';
        });

    final PickerResult result = await FolderPicker.pickFile(
      title: '选择 mpv 可执行文件',
      filterName: 'mpv (mpv.exe)',
      filterSpec: '*.exe',
    );

    expect(result.path, r'C:\tools\mpv.exe');
    expect(received!.method, 'pickFile');
    expect(received!.arguments['filterSpec'], '*.exe');
  });
}
