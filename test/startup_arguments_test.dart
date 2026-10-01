import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/main.dart';

/// 启动参数的解析。
///
/// `--windowed` 决定窗口模式还是全屏，由 Windows 壳 (windows/runner) 自己解析，
/// 但它同样会出现在 Dart 的 `main(args)` 里；若不当成选项剔除，它会被当成
/// 「要打开的作品」的关键字。
void main() {
  test('--windowed 不会被当成要打开的作品', () {
    expect(openTargetFromArguments(<String>['--windowed']), isNull);
    expect(
      openTargetFromArguments(<String>['--windowed', 'SSSS.古立特']),
      'SSSS.古立特',
    );
    expect(
      openTargetFromArguments(<String>['SSSS.古立特', '--windowed']),
      'SSSS.古立特',
    );
  });

  test('取第一个非选项参数作为作品', () {
    expect(openTargetFromArguments(<String>[]), isNull);
    expect(openTargetFromArguments(<String>['--windowed']), isNull);
    expect(
      openTargetFromArguments(<String>[r'D:\资源\[03] 兴趣\动画\[2018.10] SSSS.古立特']),
      r'D:\资源\[03] 兴趣\动画\[2018.10] SSSS.古立特',
    );
    // 空白参数直接跳过。
    expect(openTargetFromArguments(<String>['  ', 'SSSS.古立特']), 'SSSS.古立特');
  });
}
