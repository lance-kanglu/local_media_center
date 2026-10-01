import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 全局的「返回上一页」按键：Esc 与 Backspace。
///
/// **为什么不用 `CallbackShortcuts` + `Navigator.maybeOf(context)`**：`MaterialApp.builder`
/// 拿到的 context 在 Navigator **之上** (`WidgetsApp.build` 里 `Builder` 包住路由)，
/// 而 `Navigator.maybeOf` 只往祖先找，于是永远拿到 null，整条 Esc 分支静默失效 ——
/// v1.6 及更早的「Esc 返回」就是这么坏的 (提示上写着 Esc，按下去毫无反应)。
/// 这里改成拿 `navigatorKey` 里的 NavigatorState，不依赖 context 挂在树的哪一层。
///
/// **Backspace 必须让开输入框**：`DefaultTextEditingShortcuts` 挂在比这层更高的位置，
/// 而键事件是从焦点节点往上冒泡的，所以本层先拿到 Backspace。输入框聚焦时要原样放行，
/// 否则在海报墙的搜索框里按退格会变成「返回上一页」。
class BackNavigation extends StatelessWidget {
  const BackNavigation({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(autofocus: true, onKeyEvent: _handleKeyEvent, child: child);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    // 只认按下那一下：长按重复不该连续弹掉多层页面。
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    final LogicalKeyboardKey key = event.logicalKey;
    final bool isEscape = key == LogicalKeyboardKey.escape;
    if (!isEscape && key != LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }
    if (!isEscape && hasTextEditingFocus()) {
      return KeyEventResult.ignored;
    }

    final NavigatorState? navigator = navigatorKey.currentState;
    if (navigator == null || !navigator.canPop()) {
      return KeyEventResult.ignored;
    }
    navigator.maybePop();
    return KeyEventResult.handled;
  }
}

/// 当前键盘焦点是否落在可编辑文本上。
///
/// 焦点节点由 `EditableText` 内部那个 `Focus` 持有，所以不能只看焦点节点自己的
/// widget 类型，要顺着元素树往上找 [EditableText]。
@visibleForTesting
bool hasTextEditingFocus() {
  final BuildContext? context = FocusManager.instance.primaryFocus?.context;
  if (context == null) {
    return false;
  }
  return context.widget is EditableText ||
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}
