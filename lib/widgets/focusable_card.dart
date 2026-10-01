import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 卡片上「确认」的意图：Enter 与小键盘回车。
class _ActivateIntent extends Intent {
  const _ActivateIntent();
}

/// 卡片上「直接播放」的意图：空格。
class _SpaceIntent extends Intent {
  const _SpaceIntent();
}

/// 接收悬停与焦点状态后构建卡片内容的函数。
typedef FocusableCardBuilder = Widget Function(
  BuildContext context,
  bool hovered,
  bool focused,
);

/// 让自定义卡片控件具备键盘可用性。
///
/// Flutter 只把 Material 按钮那类内置控件接进了焦点系统，本项目里用
/// `GestureDetector` 画的卡片得自己接：这层 widget 让卡片能被方向键与 Tab
/// 导航到，Enter (含小键盘回车) 触发 [onActivate]，空格触发 [onSpace]
/// (留空时退化为 [onActivate]，例如选集卡片按空格就是播这一集)。
///
/// 悬停与焦点状态一并交给 [builder]，由卡片自己决定怎么表现 —— 悬停放大、
/// 焦点画一圈强调色描边之类，都在卡片内部完成。两种状态都由
/// `FocusableActionDetector` 统一管理：鼠标指针与悬停高亮不再需要各自的
/// `MouseRegion`，也就不会出现「焦点在卡片上但鼠标指针不变」这类不一致。
class FocusableCard extends StatefulWidget {
  const FocusableCard({
    super.key,
    required this.builder,
    this.onActivate,
    this.onSpace,
    this.autofocus = false,
    this.mouseCursor = SystemMouseCursors.click,
  });

  final FocusableCardBuilder builder;

  /// Enter 的动作；与 [onSpace] 都为空时卡片不可聚焦。
  final VoidCallback? onActivate;

  /// 空格的动作，为空时与 [onActivate] 相同。
  final VoidCallback? onSpace;

  final bool autofocus;

  /// 鼠标停在卡片上时的指针形状。
  final MouseCursor mouseCursor;

  @override
  State<FocusableCard> createState() => _FocusableCardState();
}

class _FocusableCardState extends State<FocusableCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final VoidCallback? activate = widget.onActivate;
    final VoidCallback? space = widget.onSpace ?? activate;
    final bool enabled = activate != null || space != null;

    return FocusableActionDetector(
      autofocus: widget.autofocus,
      enabled: enabled,
      mouseCursor: widget.mouseCursor,
      onShowHoverHighlight: (bool value) {
        if (_hovered != value) {
          setState(() => _hovered = value);
        }
      },
      onShowFocusHighlight: (bool value) {
        if (_focused != value) {
          setState(() => _focused = value);
        }
      },
      // 这两条改写的是应用级默认快捷键 (Enter / 空格 → ActivateIntent)：
      // 卡片是焦点所在处最近的 Shortcuts，所以按下的键先到它这里。
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): _ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): _ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): _SpaceIntent(),
      },
      actions: <Type, Action<Intent>>{
        _ActivateIntent: CallbackAction<_ActivateIntent>(
          onInvoke: (_ActivateIntent intent) {
            widget.onActivate?.call();
            return null;
          },
        ),
        _SpaceIntent: CallbackAction<_SpaceIntent>(
          onInvoke: (_SpaceIntent intent) {
            space?.call();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: activate,
        // 卡片留白也应当响应点击与悬停；不可用时不要拦住下层控件的命中。
        behavior: enabled
            ? HitTestBehavior.opaque
            : HitTestBehavior.deferToChild,
        child: widget.builder(context, _hovered, _focused),
      ),
    );
  }
}
