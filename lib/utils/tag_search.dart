import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../state/app_state.dart';

/// 点击标签 = 在海报墙搜索它。
///
/// 两处按钮都走这里：详情页的标签胶囊与设置页「标签知识」里的标签。做法是把标签
/// 原文包成 `[标签]` 写进 [AppState.query] (海报墙顶部那个搜索框会跟着显示，见
/// `_TopBarState`)，再把路由栈退回最底层的海报墙 —— 搜索结果就摆在用户眼前。
///
/// 包方括号是因为目录名里的标签本来就写成 `[标签]`：搜索词跟着这个形态走，
/// 才能只命中这个标签，而不是把标签当普通子串误命中标题或别的标签。
///
/// 退栈用 `popUntil(isFirst)` 而不是 `pop()`：从设置页连点两次进来的路径上
/// (海报墙 → 设置 → 详情页) 也能一步回到海报墙。
void searchTagInWall(BuildContext context, String tag) {
  final AppState state = AppScope.read(context);
  state.catalog.setQuery('[$tag]');
  Navigator.of(context).popUntil((Route<dynamic> route) => route.isFirst);
}
