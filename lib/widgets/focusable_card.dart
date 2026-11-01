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

/// 卡片自己的开关意图：E 键 (如「已看完」标记)。
class _ToggleIntent extends Intent {
  const _ToggleIntent();
}

/// 接收悬停与焦点状态后构建卡片内容的函数。
///
/// [focused] 为 true 时卡片应当画一圈 [FocusRing]；它只会在键盘操作后为 true
/// (鼠标点过之后 `FocusManager.highlightMode` 变成 touch，这里一律给 false)。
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
/// 悬停与焦点状态一并交给 [builder]，由卡片自己决定怎么表现 —— 悬停放大、提亮
/// 底色，焦点则一律画 [FocusRing]。两种状态都由 `FocusableActionDetector` 统一
/// 管理：鼠标指针与悬停高亮不再需要各自的 `MouseRegion`，也就不会出现「焦点在
/// 卡片上但鼠标指针不变」这类不一致。
///
/// **焦点只认键盘**：鼠标点过之后焦点环消失，再按键盘才回来。规则与实现见
/// [_FocusableCardState._keyboardHighlight]。
class FocusableCard extends StatefulWidget {
  const FocusableCard({
    super.key,
    required this.builder,
    this.onActivate,
    this.onSpace,
    this.onToggle,
    this.onSecondaryActivate,
    this.onLongPress,
    this.autofocus = false,
    this.focusNode,
    this.mouseCursor = SystemMouseCursors.click,
    this.onFocusChanged,
  });

  final FocusableCardBuilder builder;

  /// Enter 的动作；[onActivate] / [onSpace] / [onToggle] 三者都为空时卡片不可聚焦。
  final VoidCallback? onActivate;

  /// 空格的动作，为空时与 [onActivate] 相同。
  final VoidCallback? onSpace;

  /// 卡片自己的开关动作 (E 键)，如选集卡片上的「已看完」标记；为空时这个键不接。
  ///
  /// 它与 [onActivate] / [onSpace] 是三种并列的意图：Enter 与空格都是「用这一项」，
  /// 这里改的是这一项的状态。
  final VoidCallback? onToggle;

  /// 鼠标次要键 (右键) 的动作；为空时右键不做事。
  ///
  /// 桌面端的次要键点击由 Flutter 自己派发，没有原生右键菜单参与 —— 这个应用里
  /// 右键就是「切换这一项的标记」这一个动作，不弹菜单。
  final VoidCallback? onSecondaryActivate;

  /// 长按的动作。触摸平台上用它代替「悬停露出的次要操作」。
  final VoidCallback? onLongPress;

  final bool autofocus;

  /// 卡片用的焦点节点；留空时由 [FocusableActionDetector] 自建。
  ///
  /// 外部持有它就能把焦点**送到**某张卡片上 (详情页点封面缩略图时，把焦点落到那一集)，
  /// 键盘接着从那儿走。
  final FocusNode? focusNode;

  /// 鼠标停在卡片上时的指针形状。
  final MouseCursor mouseCursor;

  /// 键盘焦点变化时的回调。
  ///
  /// **它与焦点环同一条门控**：接的是 `FocusableActionDetector.onShowFocusHighlight`，
  /// 那个回调被 `FocusManager.highlightMode` 卡着 —— 鼠标一按下模式就变成 `touch`，
  /// 此后焦点再怎么变都不上报 (焦点环也一样不画)。所以它只覆盖「键盘把焦点移过来」
  /// 这一条路 (方向键移到选集卡片上时，主视觉跟着换)；**鼠标点击请在 `onTap` 里
  /// 直接换预览**，别指望这里。
  final ValueChanged<bool>? onFocusChanged;

  @override
  State<FocusableCard> createState() => _FocusableCardState();
}

class _FocusableCardState extends State<FocusableCard> {
  bool _hovered = false;
  bool _focused = false;

  /// 当前是否处于「键盘高亮」模式。
  ///
  /// 鼠标一按下，`FocusManager.highlightMode` 就从 traditional 切到 touch：此后
  /// 焦点环与悬停高亮都不该再画 —— 用鼠标点过的界面不该留着键盘的焦点框。再按一下
  /// 键盘又切回来。`FocusableActionDetector` 的 `onShowFocusHighlight` 本身也受同一
  /// 门控，这里再显式判断一次，是为了让「只在键盘操作时显示焦点环」这条规则写在
  /// 本文件里、看得见也测得到，而不是靠框架内部行为碰巧成立。
  bool _keyboardHighlight =
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_handleHighlightMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_handleHighlightMode);
    super.dispose();
  }

  void _handleHighlightMode(FocusHighlightMode mode) {
    final bool next = mode == FocusHighlightMode.traditional;
    if (next != _keyboardHighlight) {
      setState(() => _keyboardHighlight = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final VoidCallback? activate = widget.onActivate;
    final VoidCallback? space = widget.onSpace ?? activate;
    final VoidCallback? toggle = widget.onToggle;
    // 有开关动作也要能聚焦：点不开的卡片 (如僵尸播放记录) 靠 E 键干活，
    // 此时 Enter / 空格的意图为空，按下不做事。
    final bool enabled = activate != null || space != null || toggle != null;
    // 焦点环与悬停一起交给 builder：焦点环只在键盘模式下画。
    final bool showFocus = _focused && _keyboardHighlight;

    return FocusableActionDetector(
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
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
          widget.onFocusChanged?.call(value);
        }
      },
      // 这两条改写的是应用级默认快捷键 (Enter / 空格 → ActivateIntent)：
      // 卡片是焦点所在处最近的 Shortcuts，所以按下的键先到它这里。
      // 这张表不是 const 的：E 键只在卡片真的有开关动作时才接。
      shortcuts: <ShortcutActivator, Intent>{
        const SingleActivator(LogicalKeyboardKey.enter):
            const _ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.numpadEnter):
            const _ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.space): const _SpaceIntent(),
        if (toggle != null)
          const SingleActivator(LogicalKeyboardKey.keyE): const _ToggleIntent(),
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
        if (toggle != null)
          _ToggleIntent: CallbackAction<_ToggleIntent>(
            onInvoke: (_ToggleIntent intent) {
              widget.onToggle?.call();
              return null;
            },
          ),
      },
      child: GestureDetector(
        onTap: activate,
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onSecondaryActivate,
        // 卡片留白也应当响应点击与悬停；不可用时不要拦住下层控件的命中。
        behavior: enabled
            ? HitTestBehavior.opaque
            : HitTestBehavior.deferToChild,
        child: widget.builder(context, _hovered, showFocus),
      ),
    );
  }
}
