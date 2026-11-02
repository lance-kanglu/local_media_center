import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'dropdown_indicator.dart';

/// 统一样式的下拉框：设置页各面板与首页顶部工具条的「排序方式」共用这一颗。
///
/// 用 `DropdownButtonFormField` 而不是裸 `DropdownButton`：它把按钮包进
/// `InputDecorator` (内部就是 `DropdownButtonHideUnderline` + 带 `inputDecoration`
/// 的 `DropdownButton`)，于是下拉直接吃主题里的 `inputDecorationTheme` —— surfaceHigh
/// 底、divider 描边、8 圆角、上下各 8 的内边距，画出来与同栏的输入框同为
/// [AppTheme.controlHeight] (36)，焦点态也一样是琥珀金描边。裸 `DropdownButton` 会长到
/// 48 (`DropdownMenuItem` 自带 48 的最小高度) 并在底下画一条 1 像素的 `#BDBDBD`
/// 浅灰下划线，在这套深色界面里与谁都不像。
///
/// 外面那层 `ButtonTheme(alignedDropdown: true)` 管的是**展开后的菜单**：框架默认按
/// `_kUnalignedMenuMargin` (start 16 / end 24) 把菜单撑得比控件宽 40 像素、还往左探
/// 出去 16 —— 与「下拉就是这一行的输入框」对不上。打开这个开关后菜单宽度取按钮自己
/// 的宽度、左右边界与控件对齐；它只影响菜单边距与「没有 inputDecoration 的按钮」的
/// 内边距，本控件走的是 inputDecoration 那条路，内边距不受影响。
class ControlDropdown<T> extends StatelessWidget {
  const ControlDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
    this.leading,
  });

  /// 当前选中项。
  final T value;

  /// 可选值，顺序即菜单顺序。
  final List<T> items;

  /// 每一项显示的文字。
  final String Function(T value) labelOf;

  final ValueChanged<T> onChanged;

  /// 字段内容最前面的前置图标 (首页排序控件用它保留那颗排序图标)。
  ///
  /// 只画在选择结果里，菜单项不重复画 —— 菜单是一列选项，每行再顶一个同样的
  /// 图标只是噪声。
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Theme(
      // 与 ControlTextField 同一套：桌面端的 compact 密度会把 InputDecorator
      // 再压掉 8 像素，这里局部钉回 standard，输入框与下拉才都是 36。
      data: Theme.of(context).copyWith(visualDensity: VisualDensity.standard),
      child: ButtonTheme(
        alignedDropdown: true,
        child: DropdownButtonFormField<T>(
          initialValue: value,
          isExpanded: true,
          // 关掉 isDense 并把 itemHeight 设为 null，按钮高度才只由这行 13 号字决定
          // (固定 20)：isDense 的按钮有 24 的硬下限 (框架 `_kDenseButtonHeight`)，
          // 落进 InputDecorator 就会比旁边的输入框高。
          // 菜单项不受影响，仍按 kMinInteractiveDimension (48) 排。
          isDense: false,
          itemHeight: null,
          // 关掉 isDense 后按钮内容由 selectedItemBuilder 决定 —— 缺省那条路用的是
          // DropdownMenuItem，而它自带 48 的最小高度 (框架 `_DropdownMenuItemContainer`
          // 的 minHeight)。
          selectedItemBuilder: (BuildContext context) => <Widget>[
            for (final T item in items)
              Row(
                children: <Widget>[
                  if (leading != null) ...<Widget>[
                    leading!,
                    const SizedBox(width: 8),
                  ],
                  // 首页把它收在 IntrinsicWidth 里按内容取宽，设置页则被 Expanded
                  // 拉满整行 —— 两条路都得让文字放不下时以省略号收尾。
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        labelOf(item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
          ],
          // 右侧的下拉符号与首页顶部工具条「排序方式」那颗保持一致 (见
          // [kDropdownIndicator])：框架缺省给 DropdownButton 画的是实心三角
          // `Icons.arrow_drop_down`，与首页的线性 V 形不是一套图形。
          // iconSize 仍要显式给 16 —— 它同时是 suffixIcon 的最小宽高，缺省的 24
          // 会把下拉撑得比同栏输入框高。
          iconSize: 16,
          icon: kDropdownIndicator,
          iconEnabledColor: AppTheme.textSecondary,
          // 这份 style 必须带上 AppTheme.fontBase：`DropdownButton` 会把它**整份**塞进
          // 自己的 `DefaultTextStyle` (框架 dropdown.dart 的
          // `_textStyle => widget.style ?? textTheme.titleMedium`)，展开后的菜单项用的
          // 也是它 —— 不像普通 Text 那样与继承来的样式合并。只写 fontSize / color 的话，
          // 字体族与汉字回退链就丢了，下拉里 (含菜单项) 的汉字会掉回引擎自己挑的字体，
          // 与旁边几行不是一套字形。
          //
          // 行高 20 也是同一回事：与 AppTheme.inputTextStyle 保持一致，加上
          // inputDecorationTheme 的上下各 8，整个控件正好 36。
          style: AppTheme.fontBase.copyWith(
            fontSize: 13,
            height: 20 / 13,
            color: AppTheme.textPrimary,
          ),
          dropdownColor: AppTheme.surfaceHigh,
          items: <DropdownMenuItem<T>>[
            for (final T item in items)
              DropdownMenuItem<T>(
                value: item,
                child: Text(
                  labelOf(item),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (T? selected) {
            if (selected == null) {
              return;
            }
            onChanged(selected);
          },
        ),
      ),
    );
  }
}
