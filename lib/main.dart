import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_info.dart';
import 'screens/home_screen.dart';
import 'state/app_scope.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'utils/app_log.dart';
import 'utils/app_paths.dart';
import 'utils/app_platform.dart';
import 'widgets/app_ui_scale.dart';
import 'widgets/back_navigation.dart';

/// 本地媒体中心：以海报墙浏览本地媒体库，播放交给系统里注册的播放器。
///
/// 可选启动参数：一个海报入口目录的路径，或一段标题关键字。
/// 传入后启动完成即直接打开对应作品的详情页。
/// `--windowed` 之类以短横线开头的选项由 Windows 壳 (windows/runner) 自己解析
/// (它决定窗口大小与是否全屏)，这里只把它们从作品参数里剔除。
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android 上没有 %APPDATA% 可用，配置目录要先从 Context.filesDir 取回来。
  await AppPaths.initialize();
  // 落盘日志从这里打开：release 版没有控制台，启动这一行是排查的第一条线索。
  AppLog.enable();
  AppLog.log(
    '启动 ${AppInfo.name} ${AppInfo.version}+${AppInfo.buildNumber} · '
    '${Platform.operatingSystem} · 数据目录 ${AppPaths.dataDirectory.path}',
  );
  if (Platform.isAndroid) {
    // 只做横屏；沉浸式全屏与桌面端「无标题栏铺满」的观感一致。
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
  runApp(LocalMediaCenterApp(openTarget: openTargetFromArguments(args)));
}

/// 从启动参数里取出要直接打开的作品，取第一个不以短横线开头的参数。
@visibleForTesting
String? openTargetFromArguments(List<String> args) {
  for (final String arg in args) {
    final String trimmed = arg.trim();
    if (trimmed.isEmpty || trimmed.startsWith('-')) {
      continue;
    }
    return trimmed;
  }
  return null;
}

class LocalMediaCenterApp extends StatefulWidget {
  const LocalMediaCenterApp({super.key, this.openTarget});

  /// 启动参数指定的作品，为空时停在海报墙。
  final String? openTarget;

  @override
  State<LocalMediaCenterApp> createState() => _LocalMediaCenterAppState();
}

class _LocalMediaCenterAppState extends State<LocalMediaCenterApp>
    with WidgetsBindingObserver {
  final AppState _state = AppState();

  /// 交给 [BackNavigation] 用：全局返回键要从 Navigator 上取，不能靠 builder 的 context。
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 读配置 → 探测选中的播放器 → 自动扫描已配置的媒体库。
    _state.bootstrap(openTarget: widget.openTarget);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _state.dispose();
    super.dispose();
  }

  /// 生命周期分发：回前台重新检查权限，退到后台结算待确认的播放记录。
  ///
  /// Android 上「交给系统播放」会先弹「打开方式」：取消时只会 inactive → resumed，
  /// 选中播放器才会 inactive → hidden/paused。播放记录靠这个差别决定写不写
  /// (见 `PlaybackConfirmation`)。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_state.onResumed());
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        unawaited(_state.onBackground());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: MaterialApp(
        title: '本地媒体中心',
        debugShowCheckedModeBanner: false,
        navigatorKey: _navigatorKey,
        theme: AppTheme.dark(),
        home: const HomeScreen(),
        builder: (BuildContext context, Widget? child) {
          Widget content = BackNavigation(
            navigatorKey: _navigatorKey,
            child: child ?? const SizedBox.shrink(),
          );
          // 系统「大字体」会把固定高度的卡片文字撑破 (海报卡的文字区高 66)。
          // Android 上把缩放夹在 1.2 以内；Windows 没有这个系统设置，不干预。
          if (AppPlatform.isAndroid) {
            content = MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: content,
            );
          }
          return AppUiScale(child: content);
        },
      ),
    );
  }
}
