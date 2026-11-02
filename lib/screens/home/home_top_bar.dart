import '../../widgets/control_text_field.dart';

import 'package:flutter/material.dart';

import '../../models/home_stat.dart';
import '../../models/media_library.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/control_dropdown.dart';
import '../page_layout.dart';
import '../settings_screen.dart';

/// 顶部工具条：应用名、统计、搜索、收藏筛选、排序、刷新、设置。
class HomeTopBar extends StatefulWidget {
  const HomeTopBar({super.key});

  @override
  State<HomeTopBar> createState() => _HomeTopBarState();
}

class _HomeTopBarState extends State<HomeTopBar> {
  final TextEditingController _controller = TextEditingController();
  AppState? _state;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppState state = AppScope.of(context);
    if (identical(state, _state)) {
      return;
    }
    _state?.removeListener(_syncQueryFromState);
    _state = state;
    state.addListener(_syncQueryFromState);
    _syncQueryFromState();
  }

  @override
  void dispose() {
    _state?.removeListener(_syncQueryFromState);
    _controller.dispose();
    super.dispose();
  }

  /// 搜索词也可能由别的页面写入 —— 详情页与设置页里点标签就是「在海报墙搜索它」，
  /// 那条路径不经过输入框，所以这里要把输入框跟到状态后面，
  /// 用户回到海报墙才看得到自己刚才点的是什么。
  void _syncQueryFromState() {
    final String query = _state?.catalog.query ?? '';
    if (_controller.text == query) {
      return;
    }
    _controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 14, kPagePadding, 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.movie_filter_rounded,
            color: AppTheme.accent,
            size: 22,
          ),
          const SizedBox(width: 10),
          const Text(
            '本地媒体中心',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: _StatsText(state: state)),
          const SizedBox(width: 16),
          _SearchField(controller: _controller, state: state),
          const SizedBox(width: 10),
          const _FavoritesToggle(),
          const SizedBox(width: 6),
          const _SortDropdown(),
          const SizedBox(width: 6),
          IconButton(
            tooltip: state.library.scanning ? '正在扫描' : '重新扫描媒体库',
            onPressed: state.library.scanning || !state.library.hasLibraries
                ? null
                : state.library.rescan,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
    );
  }
}

class _StatsText extends StatelessWidget {
  const _StatsText({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    if (!state.library.hasLibraries) {
      return const Text(
        '尚未添加媒体库',
        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
      );
    }
    final Set<HomeStat> hidden = state.config.settings.hiddenHomeStats;
    final List<String> parts = <String>[];
    for (final HomeStat stat in HomeStat.values) {
      if (hidden.contains(stat)) {
        continue;
      }
      final String? text = _statText(stat);
      if (text != null) {
        parts.add(text);
      }
    }
    if (parts.isEmpty) {
      // 四项全隐藏时什么都不画，顶栏其余控件原地不动。
      return const SizedBox.shrink();
    }
    return Text(
      parts.join('  ·  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
    );
  }

  /// 一项统计的文字；数据还没出来 (没有扫描报告) 时返回 null，该项先不显示。
  ///
  /// 顺序由 [HomeStat.values] 决定，[build] 只按这个顺序收集，界面上不提供
  /// 调整顺序的入口。
  String? _statText(HomeStat stat) {
    final ScanReport? report = state.library.report;
    return switch (stat) {
      HomeStat.series => '${state.catalog.visibleSeries.length} 部作品',
      HomeStat.entries => '${state.library.totalEntryCount} 个海报入口',
      HomeStat.scanElapsed =>
        report == null ? null : '扫描用时 ${report.elapsed.inMilliseconds} ms',
      HomeStat.newEntries =>
        report == null ? null : '${report.newEntryCount} 个新增入口',
    };
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.state});

  final TextEditingController controller;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 250,
      height: AppTheme.controlHeight,
      child: ControlTextField(
        controller: controller,
        onChanged: state.catalog.setQuery,
        // 移动端默认「点外面不收键盘」：键盘一弹海报墙只剩一行，点空白处没反应
        // 就只能去按返回键。按键盘上的「完成」也收起来，免得挡住半屏。
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        decoration: InputDecoration(
          hintText: '搜索标题 / 标签 / 文件名',
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          prefixIcon: const Icon(Icons.search_rounded, size: 17),
          // InputDecorator 只按「内容高度」画底色与边框：它自己的盒子被外层
          // SizedBox 撑到 36，画出来的框却只有内容那么高；桌面端主题的
          // VisualDensity.compact 又把内容高度压掉 8 像素 (baseSizeAdjustment.dy)，
          // 于是常态下只看得到一个 28 高的框，比旁边 36 高的排序下拉矮一截。
          // 把前缀图标的盒子撑到控件高度，内容高度就不会低于 36，边框正好填满插槽。
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: AppTheme.controlHeight,
          ),
          suffixIcon: state.catalog.query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 15),
                  tooltip: '清空',
                  onPressed: () {
                    controller.clear();
                    state.catalog.setQuery('');
                  },
                ),
          suffixIconConstraints: const BoxConstraints(minWidth: 28),
        ),
      ),
    );
  }
}

/// 顶部工具条的排序方式下拉。
///
/// 与设置页同一套 [ControlDropdown] (surfaceHigh 底、divider 描边、8 圆角、36 高)，
/// 左侧保留原来那颗排序图标。外层的 [IntrinsicWidth] 是给顶部工具条的 Row 兜底：
/// 它给非 flex 子节点的是无界宽，而 InputDecorator 断言宽度必须有限；按内容收缩
/// 出来的宽度又正好是展开菜单的宽度 (ButtonTheme.alignedDropdown)，收起与展开
/// 左右边界一致，菜单不会比控件宽。
class _SortDropdown extends StatelessWidget {
  const _SortDropdown();

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return IntrinsicWidth(
      child: ControlDropdown<SortMode>(
        value: state.catalog.sortMode,
        items: SortMode.values,
        labelOf: (SortMode mode) => mode.label,
        leading: const Icon(Icons.sort_rounded, size: 16),
        onChanged: state.catalog.setSortMode,
      ),
    );
  }
}

/// 「只看收藏」开关：点亮后海报墙只留收藏的作品。
///
/// 用 [IconButton] 与旁边「重新扫描」「设置」同一档，不带底色框 —— 它是过滤开关
/// 而不是主按钮；状态由星形图标自己表达 (空心 = 全部，琥珀金实心 = 只看收藏)。
class _FavoritesToggle extends StatelessWidget {
  const _FavoritesToggle();

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final bool active = state.catalog.onlyFavorites;
    return IconButton(
      tooltip: active ? '显示全部作品' : '只看收藏',
      onPressed: () => state.catalog.setOnlyFavorites(!active),
      icon: Icon(
        active ? Icons.star_rounded : Icons.star_border_rounded,
        color: active ? AppTheme.accent : null,
      ),
    );
  }
}
