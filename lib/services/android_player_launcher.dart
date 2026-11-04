import 'package:flutter/foundation.dart';

import '../models/player_kind.dart';
import 'play_result.dart';
import 'platform_bridge.dart';
import 'shell_open.dart';

/// 把文件交给指定包名的动作签名：成功返回 null，失败返回一句面向用户的原因。
///
/// 单测注入替身用 —— 真实调用会真的拉起播放器。
typedef AndroidPlayerOpenHandler = Future<String?> Function(
  String path,
  String package,
);

/// 探测「设备上装没装某个包」的函数签名。
///
/// 真实实现走平台通道 (`PackageManager`)，测试里换成同步替身 —— 与
/// `DandanplayProbeHandler` 同一条理由：FakeAsync 区里等不到平台通道的回复。
typedef AndroidPlayerProbeHandler = Future<bool> Function(String package);

/// 一个「按包名调起」的 Android 播放器。
///
/// 这类播放器没有可执行文件、没有注册表：装没装只能问 `PackageManager`，调起只能
/// 发 `ACTION_VIEW` 并指定包名。它们都是设备里装好的独立应用，本程序只负责把文件
/// 交过去，播放、解码与进度都由它们自己管。
@immutable
class AndroidPlayer {
  const AndroidPlayer({
    required this.kind,
    required this.packageName,
    required this.appName,
    required this.description,
  });

  /// 设置页下拉里的档位。
  final PlayerKind kind;

  /// 包名是它在本机的唯一身份。
  final String packageName;

  /// 界面与提示里用的名字 (与设置页下拉里的档位名一致)。
  final String appName;

  /// 设置页里那一段说明：它是什么、播放能带走什么、装不上时怎么办。
  final String description;
}

/// 「弹弹 play 概念版」(DanDanPlayForAndroid)。
///
/// 它是 Windows 版弹弹 play 的开源 Android 分支：收 `ACTION_VIEW` 指定的包名，
/// 按文件名自动搜弹幕。
const AndroidPlayer dandanplayAndroidPlayer = AndroidPlayer(
  kind: PlayerKind.dandanplayAndroid,
  packageName: 'com.xyoye.dandanplay',
  appName: '弹弹 play 概念版',
  description:
      '播放交给本机的「弹弹 play 概念版」(DanDanPlayForAndroid，开源)。'
      '它会按文件名自动搜索弹幕，播放、弹幕与进度都由它自己管；本程序只把文件'
      '交给它，一次只打开起播的那一集 ——「播放全部」同样只起播第一集。'
      '没有安装它时，请先装好，或把播放器改成「系统默认」。',
);

/// 「MX 播放器专业版」(MX Player Pro)。
///
/// 反编译它的 manifest 确认：播放入口 `com.mxtech.videoplayer.pro.ActivityScreen`
/// 收 `file` / `content` 两种 scheme 加 `video/*` 的 `ACTION_VIEW`，并且仍然读
/// `return_result` / `position` 这些老 Intent API 的额外参数 —— 本程序不传进度
/// (Android 上没有集内进度)，只把 `content://` 与一次性读权限交过去，续播位置由
/// MX 自己按文件记住。
const AndroidPlayer mxPlayerPlayer = AndroidPlayer(
  kind: PlayerKind.mxPlayerPro,
  packageName: 'com.mxtech.videoplayer.pro',
  appName: 'MX 播放器专业版',
  description:
      '播放交给本机的「MX 播放器专业版」(MX Player Pro)。'
      '解码、字幕与软硬件设置都由它自己管，续播位置也由它按文件记住；本程序只把'
      '文件交给它，一次只打开起播的那一集 ——「播放全部」同样只起播第一集。'
      '没有安装它时，请先装好，或把播放器改成「系统默认」。',
);

/// 「VLC」(VideoLAN 的 Android 版)。
///
/// 它的 `StartActivity` 在 manifest 里收 `content` / `file` scheme 加 `video/*`
/// 的 `ACTION_VIEW`，并且按 `type` 直接开 `VideoPlayerActivity` (源码里
/// `startPlaybackFromApp` 那条分支)；本程序只把 `content://` 与一次性读权限交
/// 过去，解码、字幕、音轨与进度都由 VLC 自己管。
const AndroidPlayer vlcPlayer = AndroidPlayer(
  kind: PlayerKind.vlcAndroid,
  packageName: 'org.videolan.vlc',
  appName: 'VLC',
  description:
      '播放交给本机的 VLC (VideoLAN 的 Android 版)。'
      '解码、字幕、音轨与播放进度都由 VLC 自己管，本程序只把文件交给它，一次只'
      '打开起播的那一集 ——「播放全部」同样只起播第一集。没有安装它时，请先装好，'
      '或把播放器改成「系统默认」。',
);

/// Android 上「按包名调起」的播放器，顺序即设置页下拉里的顺序。
const List<AndroidPlayer> androidPlayers = <AndroidPlayer>[
  dandanplayAndroidPlayer,
  mxPlayerPlayer,
  vlcPlayer,
];

/// 按档位取对应的播放器配置；不是这几档时为 null。
AndroidPlayer? androidPlayerFor(PlayerKind kind) {
  for (final AndroidPlayer player in androidPlayers) {
    if (player.kind == kind) {
      return player;
    }
  }
  return null;
}

/// 把文件交给设备上某个播放器：查包名 + 发 Intent。
///
/// 三个播放器走的是同一条 `ACTION_VIEW` 路，差别只在包名与文案，所以实现只有
/// 一份，配置见 [androidPlayers]。发 Intent 那一侧见
/// `ShellOpen.openInPackage` → `PlatformBridge.openFile` → Kotlin 壳。
class AndroidPlayerLauncher {
  const AndroidPlayerLauncher._();

  /// 设备上装没装 [player]。
  ///
  /// 包可见性由 `AndroidManifest.xml` 的 `<queries>` 声明；查询失败 (通道不可用、
  /// 壳返回错误) 一律当成没装，设置页会显示「没有找到」并给出安装提示。
  static Future<bool> isInstalled(AndroidPlayer player) async {
    try {
      return await PlatformBridge.isPackageInstalled(player.packageName);
    } on Object {
      return false;
    }
  }

  /// 拉起 [player] 播放 [mediaPaths] 的第一个文件。
  ///
  /// 只交第一个：它们的外部播放入口一次只收一个 Intent，后面的集数没有地方放。
  /// [open] 是测试注入点 (真实调用会弹出播放器)。
  static Future<PlayResult> launch(
    AndroidPlayer player,
    List<String> mediaPaths, {
    AndroidPlayerOpenHandler? open,
  }) async {
    if (mediaPaths.isEmpty) {
      return const PlayResult.failure('没有可播放的视频文件');
    }
    final String first = mediaPaths.first;
    final String? error = await (open ?? _openInApp)(first, player.packageName);
    if (error != null) {
      return PlayResult.failure('拉起${player.appName}失败：$error');
    }
    return PlayResult.success(null, 1, firstPlayedPath: first);
  }

  /// 真实实现：经平台通道把文件交给指定包名。
  static Future<String?> _openInApp(String path, String package) =>
      ShellOpen.openInPackage(path, package);

  /// 已安装状态 → 设置页与播放前拦截共用的一句人话。
  static String statusTextOf(AndroidPlayer player, bool installed) => installed
      ? '已找到${player.appName} (${player.packageName})'
      : '没有找到${player.appName}，请先在设备上安装它';
}
