import 'play_result.dart';
import 'platform_bridge.dart';
import 'shell_open.dart';

/// 把文件交给「弹弹 play 概念版」的动作签名：成功返回 null，失败返回一句面向
/// 用户的原因。
///
/// 与 [ShellOpenHandler] 分成两个类型，是因为这条路要多带一个目标包名；单测注入
/// 替身后仍然由 [DandanplayAndroidLauncher] 负责包装成败结果。
typedef DandanplayAndroidOpenHandler = Future<String?> Function(
  String path,
  String package,
);

/// 探测「设备上装没装概念版」的函数签名。
///
/// 真实实现走平台通道 (`PackageManager`)，测试里换成同步替身 —— 与
/// `DandanplayProbeHandler` 同一条理由：FakeAsync 区里等不到平台通道的回复。
typedef DandanplayAndroidProbeHandler = Future<bool> Function();

/// 「弹弹 play 概念版」(DanDanPlayForAndroid) 的定位与调起。
///
/// 它是 Windows 版弹弹 play 的开源 Android 分支 (包名 [packageName])，装不装、
/// 装的是哪个 release 与本程序无关 —— 本程序只把视频用 `ACTION_VIEW` 指定包名交给
/// 它，去搜弹幕、渲染、记进度都是它自己的事。
///
/// 调起入口是它 manifest 里导出的 `PlayerIntentActivity`：收 `file` / `content`
/// 两种 scheme 的视频 Intent。本程序一律发 `content://` (FileProvider + 一次性读
/// 权限)，`file://` 从 targetSdk 24 起会直接抛 FileUriExposedException。一个 Intent
/// 只带得动一个文件，所以「播放全部」在这条路上只会打开起播的那一集 —— 与 Windows
/// 上退回 `ddplay:` 专用链时是同一个限制。
class DandanplayAndroidLauncher {
  const DandanplayAndroidLauncher._();

  /// 概念版的包名。它没有上架应用商店，包名是唯一稳定的身份。
  static const String packageName = 'com.xyoye.dandanplay';

  /// 界面与提示里用的名字 (与设置页下拉里的档位名一致)。
  static const String appName = '弹弹 play 概念版';

  /// 设备上装没装概念版。
  ///
  /// 包可见性由 `AndroidManifest.xml` 的 `<queries>` 声明；查询失败 (通道不可用、
  /// 壳返回错误) 一律当成没装，设置页会显示「没有找到」并给出安装提示。
  static Future<bool> isInstalled() async {
    try {
      return await PlatformBridge.isPackageInstalled(packageName);
    } on Object {
      return false;
    }
  }

  /// 拉起概念版播放 [mediaPaths] 的第一个文件。
  ///
  /// 只交第一个：它的外部播放入口一次只收一个 Intent，后面的集数没有地方放。
  /// [open] 是测试注入点 (真实调用会弹出概念版的播放页)。
  static Future<PlayResult> launch(
    List<String> mediaPaths, {
    DandanplayAndroidOpenHandler? open,
  }) async {
    if (mediaPaths.isEmpty) {
      return const PlayResult.failure('没有可播放的视频文件');
    }
    final String first = mediaPaths.first;
    final String? error = await (open ?? _openInApp)(first, packageName);
    if (error != null) {
      return PlayResult.failure('拉起$appName失败：$error');
    }
    return PlayResult.success(null, 1, firstPlayedPath: first);
  }

  /// 真实实现：经平台通道把文件交给概念版。
  static Future<String?> _openInApp(String path, String package) =>
      ShellOpen.openInPackage(path, package);

  /// 已安装状态 → 设置页与播放前拦截共用的一句人话。
  static String statusTextOf(bool installed) =>
      installed ? '已找到$appName ($packageName)' : '没有找到$appName，请先在设备上安装它';
}
