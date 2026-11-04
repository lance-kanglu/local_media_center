import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/app_info.dart';

import 'test_helpers.dart';

/// `AppInfo` 是 Dart 侧的**手写镜像** —— 运行时零第三方依赖，拿不到 `pubspec.yaml`
/// 里的构建期配置 (理由见 `lib/app_info.dart` 的文档注释)。这组用例就是那份镜像与
/// 版本单一来源之间的对账，防止两处漂移 (bump 版本号时最容易只改一处)。
void main() {
  test('AppInfo 的版本号与 pubspec.yaml 的 version 字段一致', () {
    // 纯同步读盘：`testWidgets` 的 FakeAsync 区里不能出现真实异步文件 I/O，
    // 这里用 readAsStringSync，且用例是普通 test。
    final String pubspec = File(
      '${projectRoot().path}${Platform.pathSeparator}pubspec.yaml',
    ).readAsStringSync();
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

  test('README 的「当前版本」与 AppInfo.version 一致', () {
    // README 是用户唯一会看版本号的地方，它漂了比 AppInfo 漂了更显眼：v1.57 的
    // tag 上首行还写着 v1.56，而同一个文件的「更新说明」里已经有 v1.57 的条目。
    final String readme = File(
      '${projectRoot().path}${Platform.pathSeparator}README.md',
    ).readAsStringSync();
    final RegExpMatch? match = RegExp(
      r'^> 当前版本：\*\*(v\S+?)\*\*',
      multiLine: true,
    ).firstMatch(readme);
    expect(match, isNotNull, reason: 'README 首部应当有一行「> 当前版本：**vX.Y**」');

    // 与 README 的写法对齐：末位为 0 的段省略 (1.57.0 → v1.57、1.2.0 → v1.2)。
    final List<String> parts = AppInfo.version.split('.');
    while (parts.length > 1 && parts.last == '0') {
      parts.removeLast();
    }
    expect(
      match!.group(1),
      'v${parts.join('.')}',
      reason: 'bump 版本号时 README 的「当前版本」要跟着改 (末位 0 省略)',
    );
  });
}
