import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/app_info.dart';

/// `AppInfo` 是 Dart 侧的**手写镜像** —— 运行时零第三方依赖，拿不到 `pubspec.yaml`
/// 里的构建期配置 (理由见 `lib/app_info.dart` 的文档注释)。这组用例就是那份镜像与
/// 版本单一来源之间的对账，防止两处漂移 (bump 版本号时最容易只改一处)。
void main() {
  test('AppInfo 的版本号与 pubspec.yaml 的 version 字段一致', () {
    // 纯同步读盘：`testWidgets` 的 FakeAsync 区里不能出现真实异步文件 I/O，
    // 这里用 readAsStringSync，且用例是普通 test。
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    final RegExpMatch? match = RegExp(
      r'^version:\s*(\S+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml 里应当有 version 字段');

    final List<String> parts = match!.group(1)!.split('+');
    expect(parts, hasLength(2), reason: '版本号形如 1.2.3+4，+ 后是构建号');
    expect(
      AppInfo.version,
      parts[0],
      reason: '改 pubspec.yaml 的版本号时，AppInfo.version 要跟着改',
    );
    expect(
      AppInfo.buildNumber,
      int.parse(parts[1]),
      reason: '构建号同理 (pubspec.yaml 的 + 后面那一截)',
    );
  });
}
