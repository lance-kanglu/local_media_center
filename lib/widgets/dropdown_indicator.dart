import 'package:flutter/material.dart';

/// 下拉类控件右侧的指示符号。
///
/// 首页顶部工具条的「排序方式」与设置页所有下拉都走同一个 `ControlDropdown`
/// (`DropdownButtonFormField`)，这颗图标就是它的 suffixIcon —— 框架给下拉配的
/// 缺省图标是实心三角 `Icons.arrow_drop_down`，不显式传的话与界面上其它
/// 圆角图标是两套图形。
///
/// 尺寸 16 也定在这儿：`iconSize` 同时决定 suffixIcon 的最小宽高，沿用
/// `DropdownButton` 缺省的 24 会把下拉撑到比同栏输入框高。
const Icon kDropdownIndicator = Icon(Icons.expand_more_rounded, size: 16);
