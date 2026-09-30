import 'package:flutter/widgets.dart';

import 'app_state.dart';

/// 把 [AppState] 注入到 widget 树，状态变化时自动重建依赖它的子树。
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  /// 取出状态并订阅其变化。
  static AppState of(BuildContext context) {
    final AppScope? scope = context
        .dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope 未挂载到 widget 树上');
    return scope!.notifier!;
  }

  /// 只读取状态、不订阅变化，用于回调里发命令。
  static AppState read(BuildContext context) {
    final AppScope? scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope 未挂载到 widget 树上');
    return scope!.notifier!;
  }
}
