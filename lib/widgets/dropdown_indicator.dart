import 'package:flutter/material.dart';

/// 下拉类控件右侧的指示符号。
///
/// 首页顶部工具条的「排序方式」按钮与设置页所有下拉 (`SettingsDropdown`) 共用这
/// 一颗：首页那颗是 `PopupMenuButton` 自己拼进 Row 的，设置页那颗是
/// `DropdownButtonFormField` 的 suffixIcon，而框架给后者配的缺省图标是实心三角
/// `Icons.arrow_drop_down` —— 不显式传的话两处并排看是两套图形。
///
/// 尺寸 16 也与首页那颗一致：`iconSize` 同时决定 suffixIcon 的最小宽高，设置页若
/// 沿用 `DropdownButton` 缺省的 24，下拉会被撑到比同栏输入框高。
const Icon kDropdownIndicator = Icon(Icons.expand_more_rounded, size: 16);
