import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/shell_open.dart';

/// 「交给系统打开」的 Dart 侧：通道返回值有三种形态 —— 成功、平台错误 (带 Win32
/// 错误码)、平台不支持。C++ 侧真正调用 `ShellExecuteExW` 的那一步没法在单元测试里
/// 跑 (会真的弹出播放窗口)，这里守住 Dart 侧对三种形态的解释。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('local_media_center/shell');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('通道成功时返回 null，并把目标原样带过去', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          received = call;
          return null;
        });

    final String? error = await ShellOpen.open(r'D:\媒体库\片名 [01].mkv');

    expect(error, isNull);
    expect(received!.method, 'open');
    expect(received!.arguments, <String, Object?>{
      'target': r'D:\媒体库\片名 [01].mkv',
    });
  });

  test('Win32 错误码换成中文说明', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(code: 'shell_open_failed', message: '1155');
        });

    final String? error = await ShellOpen.open('ddplay:D%3A%5Ctest.mp4');

    expect(error, '系统里没有能打开它的程序');
  });

  test('认不出的错误码把数字带上，不假装成功', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(code: 'shell_open_failed', message: '9999');
        });

    expect(await ShellOpen.open(r'D:\a.mp4'), '系统拒绝打开 (错误码 9999)');
  });

  test('没有壳 (测试环境 / 别的平台) 时给一句说明', () async {
    final String? error = await ShellOpen.open(r'D:\a.mp4');
    expect(error, '当前平台不支持交给系统打开');
  });

  test('空目标不去碰系统', () async {
    bool called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          called = true;
          return null;
        });

    expect(await ShellOpen.open('   '), '没有可打开的目标');
    expect(called, isFalse);
  });
}
