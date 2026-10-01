import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'state/app_scope.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';

/// 本地媒体中心：以海报墙浏览本地媒体库，播放一律交给 mpv。
///
/// 可选启动参数：一个海报入口目录的路径，或一段标题关键字。
/// 传入后启动完成即直接打开对应作品的详情页。
/// `--windowed` 之类以短横线开头的选项由 Windows 壳 (windows/runner) 自己解析
/// (它决定窗口大小与是否全屏)，这里只把它们从作品参数里剔除。
void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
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

class _LocalMediaCenterAppState extends State<LocalMediaCenterApp> {
  final AppState _state = AppState();

  @override
  void initState() {
    super.initState();
    // 读配置 → 探测 mpv → 自动扫描已配置的媒体库。
    _state.bootstrap(openTarget: widget.openTarget);
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: MaterialApp(
        title: '本地媒体中心',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: const HomeScreen(),
        builder: (BuildContext context, Widget? child) {
          return CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              // Esc 返回上一页，桌面端的常规预期。
              const SingleActivator(LogicalKeyboardKey.escape): () {
                final NavigatorState? navigator = Navigator.maybeOf(context);
                if (navigator != null && navigator.canPop()) {
                  navigator.pop();
                }
              },
            },
            child: Focus(
              autofocus: true,
              child: child ?? const SizedBox.shrink(),
            ),
          );
        },
      ),
    );
  }
}
