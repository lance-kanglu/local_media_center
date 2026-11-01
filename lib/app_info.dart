/// 软件名称与版本信息 —— 设置页「关于」对话框的数据来源。
///
/// 版本号的**唯一来源**是 `pubspec.yaml` 的 `version` 字段：`flutter build windows`
/// 会从它往 `windows/runner/Runner.rc` 注入 `FLUTTER_VERSION*`，exe 属性页里看到的
/// 就是同一份值 (打包分发走 `utils\build.ps1`，无需另填)。
///
/// 但 Dart 侧读不到这份构建期配置：运行时零第三方依赖 (取应用版本的标准做法
/// `package_info_plus` 是插件)，标准库里也没有拿 `pubspec.yaml` 的渠道，而最终
/// 分发出去的目录里根本没有那个文件。因此这里留一份手写镜像，
/// `test/app_info_test.dart` 拿 `pubspec.yaml` 的 version 逐字段比对 ——
/// bump 版本号时漏改这里就会红。
class AppInfo {
  const AppInfo._();

  /// 应用名 —— 与窗口标题 (`windows/runner/main.cpp`)、首页顶栏、安装脚本创建的
  /// 快捷方式名是同一个名字。
  static const String name = '本地媒体中心';

  /// 版本号主体，对应 `pubspec.yaml` 里 `+` 之前的部分。
  static const String version = '1.39.1';

  /// 构建号，对应 `pubspec.yaml` 里 `+` 之后的部分。
  static const int buildNumber = 44;

  /// 「关于」对话框里展示的那一行。
  static String get versionLabel => '$version (构建 $buildNumber)';
}
