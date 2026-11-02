import '../../widgets/control_text_field.dart';
import '../../widgets/dropdown_indicator.dart';

import 'package:flutter/material.dart';

import '../../models/media_library.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../page_layout.dart';
import '../settings_screen.dart';

/// 顶部工具条里排序按钮的圆角。
///
/// 按钮本体的圆角与它内部 InkWell 的圆角必须一致，见 [_SortButton]。
const double _kTopBarControlRadius = 8;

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
    final Duration? elapsed = state.library.lastScanElapsed;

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
          Expanded(
            child: _StatsText(state: state, elapsed: elapsed),
          ),
          const SizedBox(width: 16),
          _SearchField(controller: _controller, state: state),
          const SizedBox(width: 10),
          const _FavoritesToggle(),
          const SizedBox(width: 6),
          const _SortButton(),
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
  const _StatsText({required this.state, required this.elapsed});

  final AppState state;
  final Duration? elapsed;

  @override
  Widget build(BuildContext context) {
    if (!state.library.hasLibraries) {
      return const Text(
        '尚未添加媒体库',
        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
      );
    }
    final List<String> parts = <String>[
      '${state.catalog.visibleSeries.length} 部作品',
      '${state.library.totalEntryCount} 个海报入口',
    ];
    if (elapsed != null) {
      parts.add('扫描用时 ${elapsed!.inMilliseconds} ms');
    }
    // 增量扫描的诊断：指纹命中、跳过解析的入口数。全量扫描时是 0，不占地方。
    final int reused = state.library.report?.reusedEntryCount ?? 0;
    if (reused > 0) {
      parts.add('复用 $reused 个入口');
    }
    return Text(
      parts.join('  ·  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
    );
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
          // 于是常态下只看得到一个 28 高的框，比旁边 36 高的排序按钮矮一截。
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

class _SortButton extends StatefulWidget {
  const _SortButton();

  @override
  State<_SortButton> createState() => _SortButtonState();
}

class _SortButtonState extends State<_SortButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return PopupMenuButton<SortMode>(
      tooltip: '排序方式',
      onSelected: state.catalog.setSortMode,
      position: PopupMenuPosition.under,
      color: AppTheme.surfaceHigh,
      // PopupMenuButton 的 child 会被它内部的 InkWell 包住，水波纹 (splash) 与按下高亮
      // (highlight) 都画在 Material 的 ink 层上，也就是按钮本体底下：一旦 ink 的裁剪形状
      // 与按钮圆角不一致 (不传 borderRadius 时它按整个矩形裁剪)，圆角处那四块矩形边角
      // 就会从按钮外面露出来。传进与按钮本体相同的圆角，ink 才会被裁进按钮自己的形状里。
      borderRadius: BorderRadius.circular(_kTopBarControlRadius),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<SortMode>>[
        for (final SortMode mode in SortMode.values)
          PopupMenuItem<SortMode>(
            value: mode,
            height: 38,
            child: Row(
              children: <Widget>[
                Icon(
                  state.catalog.sortMode == mode
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 15,
                  color: state.catalog.sortMode == mode
                      ? AppTheme.accent
                      : AppTheme.textSecondary,
                ),
                const SizedBox(width: 10),
                Text(mode.label, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
      ],
      // 悬停高亮只能靠自己改底色：按钮本体是一层不透明的 Container，ink 层的悬停高亮
      // 被它整个盖住，看不见 (与按下高亮露出方角是同一个成因)。旁边图标按钮的悬停高亮
      // 就是一层 8% 白，这里用同一强度的 [AppTheme.surfaceHover] 提亮底色。
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: AppTheme.controlHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hovered ? AppTheme.surfaceHover : AppTheme.surfaceHigh,
            borderRadius: BorderRadius.circular(_kTopBarControlRadius),
            border: Border.all(
              color: _hovered
                  ? AppTheme.accent.withValues(alpha: 0.45)
                  : AppTheme.divider,
            ),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.sort_rounded, size: 16),
              const SizedBox(width: 8),
              Text(
                state.catalog.sortMode.label,
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(width: 4),
              kDropdownIndicator,
            ],
          ),
        ),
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
