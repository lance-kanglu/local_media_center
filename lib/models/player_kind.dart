import '../utils/app_platform.dart';

/// 播放视频用哪个播放器。
///
/// 六个档位对应六种调起方式，见 `PlayerLauncher`：
/// [mpv] 走命令行 (也只有它会把续播位置留给应用读)，[dandanplay] 优先命令行、
/// 留空可执行文件时退回 `ddplay:` 专用链，[dandanplayAndroid] / [mxPlayerPro] /
/// [vlcAndroid] 用 `ACTION_VIEW` 指定包名把文件交给设备上的那个应用，[system]
/// 把文件直接交给系统的关联程序。
///
/// Windows 与 Android 各有一组档位：Android 上没有 mpv.exe、没有注册表、也没有
/// `ShellExecuteExW`，可选的是三个包名播放器 (设备上装了对应应用时) 与 [system]。
/// 配置跟着人走时 (例如把 Windows 的 config.json 拷过来)，别的平台的档位按
/// [fallback] 收下，不会把应用卡在「找不到 mpv」上。
enum PlayerKind {
  mpv('mpv'),
  dandanplay('弹弹 play'),
  dandanplayAndroid('弹弹 play 概念版'),
  mxPlayerPro('MX 播放器专业版'),
  vlcAndroid('VLC'),
  system('系统默认');

  const PlayerKind(this.label);

  /// 设置页下拉里显示的名字。
  final String label;

  /// 当前平台可选的档位。
  ///
  /// Android 上把三个具体播放器排在前面 (与 Windows 的排法一致：具体播放器在前、
  /// 交给系统兜底在后)，装没装由设置页的现状行说，不在这里藏。
  static List<PlayerKind> get available {
    if (AppPlatform.isAndroid) {
      return const <PlayerKind>[
        PlayerKind.dandanplayAndroid,
        PlayerKind.mxPlayerPro,
        PlayerKind.vlcAndroid,
        PlayerKind.system,
      ];
    }
    return const <PlayerKind>[
      PlayerKind.mpv,
      PlayerKind.dandanplay,
      PlayerKind.system,
    ];
  }

  /// 当前平台的默认档位：Windows 沿用 mpv，Android 沿用系统默认。
  ///
  /// Android 上没有把具体播放器设成默认：升级前所有配置读出来都是 system，换默认值
  /// 等于替用户改播放器；这三个包名播放器只是多出来的档位，由用户自己选。
  static PlayerKind get fallback {
    return AppPlatform.isAndroid ? PlayerKind.system : PlayerKind.mpv;
  }

  /// 从配置里读回来 (落盘用的是 [name])；认不出或当前平台没有这一档时退回
  /// [fallback]。
  ///
  /// 旧配置里没有这个键，Windows 上退回 mpv 正好等于升级前的行为 (那时候播放
  /// 一律交给 mpv)，不会因为多了一个字段就换掉用户正在用的播放器。
  static PlayerKind fromName(String? name) {
    for (final PlayerKind kind in PlayerKind.values) {
      if (kind.name == name && available.contains(kind)) {
        return kind;
      }
    }
    return fallback;
  }
}
