import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/media_cover.dart';
import '../../models/media_entry.dart';
import '../../models/resume_point.dart';
import '../../services/settings_store.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/focus_ring.dart';
import '../../widgets/focusable_card.dart';
import '../../widgets/media_image.dart';
import '../detail_screen.dart';
import '../page_layout.dart';

/// 「继续观看」横条。
class ContinueWatching extends StatelessWidget {
  const ContinueWatching({super.key, required this.entries});

  final List<RecentPlay> entries;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    // 续播点一次算完 (逐条调 resumePointFor 是逐条一轮目录指纹，
    // 见 [PlayerController.resumePointsFor])。
    final Map<String, ResumePoint?> resumes = state.player.resumePointsFor(
      <MediaSeries>[
        for (final RecentPlay item in entries)
          ?state.catalog.seriesById(item.seriesKey),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 18, kPagePadding, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.history_rounded,
                size: 15,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 8),
              const Text(
                '继续观看',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              // 标题行的动作按钮统一是「裸文字 + 前置图标」(`TextButton.icon`)，
              // 与设置页各面板标题行同一档 (见 AGENTS「界面约定」)。
              TextButton.icon(
                onPressed: state.player.clearRecent,
                icon: const Icon(Icons.delete_sweep_rounded, size: 15),
                label: const Text('清空记录'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 78,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entries.length,
              separatorBuilder: (BuildContext context, int index) =>
                  const SizedBox(width: 10),
              itemBuilder: (BuildContext context, int index) {
                final RecentPlay item = entries[index];
                final MediaSeries? series = state.catalog.seriesById(
                  item.seriesKey,
                );
                // 封面与集名都跟「续播点」走 (与海报墙 / 详情页进来时同一张)：
                // watch_later 指向哪一集就用哪一集的封面与集名。播放记录只记得
                // 起播那一集，弹弹 play / 系统默认档没有 watch_later 时才轮到它。
                final ResumePoint? resume = resumes[series?.id];
                final MediaCover? cover =
                    series?.coverForResume(resume) ?? series?.cover;
                return _RecentCard(
                  // 按记录身份打 key：删掉一条后 ListView 槽位会腾挪，没有 key 的话
                  // 槽位 0 的卡片 State (小叉的唤出状态、焦点节点) 会被下一条记录
                  // 原样接盘 —— 键盘唤出过小叉的那张卡删掉后，下一张按 E 变成「收回」。
                  key: ValueKey<String>(item.dedupeKey),
                  entry: item,
                  episodeLabel: resume?.episode.label ?? item.episodeLabel,
                  coverPath: cover?.path,
                  coverAspectRatio: cover?.aspectRatio,
                  onRemove: () => state.player.removeRecent(item),
                  onTap: series == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DetailScreen(seriesId: series.id),
                          ),
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条「继续观看」记录：封面 + 作品名 + 续播那一集，右上角一颗小叉。
///
/// 小叉两条路露面：鼠标悬停这张卡，或键盘焦点在卡上按 E —— 后者会把焦点直接
/// 送到小叉上 (见 [_RecentCardState._toggleRemove])。
class _RecentCard extends StatefulWidget {
  const _RecentCard({
    super.key,
    required this.entry,
    required this.episodeLabel,
    required this.coverPath,
    this.coverAspectRatio,
    this.onRemove,
    this.onTap,
  });

  final RecentPlay entry;

  /// 卡片上那一行集名：续播点所在的那一集 (见 [ResumePoint])，没有续播点时
  /// 退回播放记录里起播那一集。
  final String episodeLabel;
  final String? coverPath;

  /// 封面的宽高比，用来决定缩略图从哪一侧裁切 (见 [AppTheme.coverAlignment])。
  final double? coverAspectRatio;

  /// 单独删掉这一条记录 (右上角的小叉)；为空时不画那颗叉。
  final VoidCallback? onRemove;

  final VoidCallback? onTap;

  @override
  State<_RecentCard> createState() => _RecentCardState();
}

class _RecentCardState extends State<_RecentCard> {
  /// 鼠标是否停在这张卡上，用来决定右上角的小叉露不露面 (露面理由之一，
  /// 另一条是键盘唤出的 [_removeArmed])。
  ///
  /// 为什么不复用 [FocusableCard] 报上来的悬停：那一份只对「点得开」的记录上报
  /// (`FocusableActionDetector` 的 enabled)，而小叉得连僵尸记录也能用 —— 库被移除
  /// 或目录改名之后记录还在，那张卡既点不开也不亮，但必须让人能把它单独删掉。
  /// 卡片自己的底色高亮仍然跟着 `FocusableCard` 的悬停走，两者互不影响。
  bool _hovered = false;

  /// 小叉是否因键盘 (E) 唤出 —— 唤出时它上屏并接管焦点，再按 E 才收回去。
  ///
  /// 与 [_hovered] 是两条并行的露面理由：鼠标悬停只管上屏 (点击即删)，键盘唤出
  /// 才把焦点送上去 (空格 / 回车删)。两条各管各的，互不打断。
  bool _removeArmed = false;

  /// 焦点是否正落在小叉上：卡片自己的焦点环这时要让位 (焦点只有一种表达)。
  ///
  /// [FocusableCard] 报上来的 `focused` 是「本节点**或子树**有焦点」的语义，小叉
  /// 拿走焦点后它仍为真 —— 不再问一句的话，卡片环与小叉环会叠着画两圈。
  bool _removeFocused = false;

  /// 卡片自己的焦点节点：小叉退回时把焦点送回这里。
  final FocusNode _cardFocus = FocusNode(debugLabel: 'recent-card');

  /// 小叉的焦点节点 (见 [_toggleRemove])。
  final FocusNode _removeFocus = FocusNode(debugLabel: 'recent-remove');

  @override
  void dispose() {
    _cardFocus.dispose();
    _removeFocus.dispose();
    super.dispose();
  }

  /// 小叉被长按 / E 唤出之后，点卡片外的任何地方都收回去。
  ///
  /// 触摸端原来的唯一收法是「再长按一次卡片」，而长按本来就不显眼：唤出小叉以后
  /// 用户往往已经在看别处，直接点一下就点进了详情页 (或点了别的卡)，小叉还挂着。
  /// 用 [TapRegion] 收这一下最省事 —— 它按「点在区域外」判定，不需要在整面墙上
  /// 铺一层手势层去抢卡片的点击。
  void _handleTapOutside(PointerDownEvent event) {
    if (!_removeArmed) {
      return;
    }
    setState(() => _removeArmed = false);
    if (_removeFocused) {
      // 焦点还给卡片：小叉这帧就下树了，留着焦点在已卸载的节点上没有意义。
      _removeFocus.unfocus();
    }
  }

  /// E 键在卡片与小叉之间来回接送焦点：没唤出就唤出，已唤出就收回。
  ///
  /// 小叉自己不接 E (它只吃空格 / 回车)，E 泡到 [FocusableCard] 的开关意图落回
  /// 这里 —— 两个焦点态共用这一个入口，方向由 [_removeArmed] 当前值决定。唤出时
  /// 小叉这帧才上树，焦点要等挂好再送。
  void _toggleRemove() {
    if (widget.onRemove == null) {
      return;
    }
    if (_removeArmed) {
      _cardFocus.requestFocus();
      setState(() => _removeArmed = false);
    } else {
      setState(() => _removeArmed = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _removeFocus.requestFocus();
        }
      });
    }
  }

  /// 小叉的焦点变化：卡片环让位 / 回位，以及「焦点去了别处」时顺手收起键盘态。
  ///
  /// 后者是给 Tab 走神兜底：焦点换到别的卡片后，这张卡的「已唤出」没有理由留着
  /// (悬停还在就照旧露面)。删除与 E 收回两条路都以焦点离开告终，这里收尾是幂等的；
  /// 卡片被删时 State 在拆，不许再 setState。
  void _handleRemoveFocusChanged(bool focused) {
    if (!mounted || _removeFocused == focused) {
      return;
    }
    setState(() {
      _removeFocused = focused;
      if (!focused) {
        _removeArmed = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    final VoidCallback? onRemove = widget.onRemove;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: FocusableCard(
        focusNode: _cardFocus,
        onActivate: widget.onTap,
        onToggle: onRemove == null ? null : _toggleRemove,
        // 触摸平台没有悬停：长按卡片把右上角的小叉唤出来，再长按收回
        // (与键盘的 E 走同一个开关)。
        onLongPress: onRemove == null ? null : _toggleRemove,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        builder: (BuildContext context, bool hovered, bool focused) {
          // 焦点只由焦点环表达，卡片自身的底色与描边只跟着悬停走。
          final bool highlighted = enabled && hovered;
          return TapRegion(
            onTapOutside: _handleTapOutside,
            child: Stack(
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 130),
                  width: 208,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: highlighted
                        ? AppTheme.surfaceHigh
                        : AppTheme.surface,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: highlighted
                          ? AppTheme.accent.withValues(alpha: 0.5)
                          : AppTheme.divider,
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          width: 38,
                          height: 58,
                          child: MediaImage(
                            path: widget.coverPath,
                            label: widget.entry.title,
                            // 缩略图比海报更窄，横向封面这里也是右对齐，免得只看得到中间。
                            alignment: AppTheme.coverAlignment(
                              widget.coverAspectRatio,
                            ),
                            cacheWidth: AppTheme.recentThumbCacheWidth,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              widget.entry.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              widget.episodeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.accent,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // 条件子项各给固定的 key：它们在 Stack 的 children 列表里时有时无，
                // 没 key 的话增删会让后面的孩子换槽位、被当成新控件重建 —— 小叉的
                // 焦点状态会在焦点刚送上去的那一刻被整个换新 (FocusRing 与小叉叠环、
                // 环消失都是这么来的)。
                if (focused && !_removeFocused)
                  Positioned.fill(
                    key: const ValueKey<String>('recent-focus-ring'),
                    child: FocusRing(radius: 8),
                  ),
                // 小叉露面的两条理由：悬停这张卡，或按 E 唤出 (见 [_removeArmed])。
                // 常态下这条横条与以前一模一样，露出后才有「这一条可以单独拿掉」的
                // 余地 (清空记录在标题行上，管的是全部)。
                if (onRemove != null && (_hovered || _removeArmed))
                  Positioned(
                    key: const ValueKey<String>('recent-remove'),
                    top: 3,
                    right: 3,
                    child: _RemoveRecent(
                      focusNode: _removeFocus,
                      armed: _removeArmed,
                      onTap: onRemove,
                      onFocusChanged: _handleRemoveFocusChanged,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 卡片右上角那颗「拿掉这一条」的小叉。
///
/// **它一露面就是红的，没有「先灰、压上去再红」那一档**：鼠标都是直奔右上角来的，
/// 小叉弹出来时指针往往已经落在它身上了 —— 分两档会先闪一帧灰再变红，指针在它
/// 边界上抖一下还会灰红灰红地跳 (实测：直奔右上角时第 0 帧灰、第 1 帧红)。
/// 「红」本身就已经表达了「这么按会丢东西」。
///
/// 这套配色里红只有一处来源 [AppTheme.errorColor]，与出错图标 / 原因文字共用同一支，
/// 别再手写一个十六进制。
///
/// 点击必须由它自己吃掉，别冒泡成「打开这部作品」：它与卡片本体在同一场指针竞技
/// 里，内层 [GestureDetector] 先到先得 (与 `TagChip` 的小叉同一条)。
///
/// 键盘这一路：焦点由卡片的 E 开关送过来 (见 [_RecentCardState._toggleRemove])，
/// 空格 / 回车删这一条，E 自己不接 —— 泡回卡片的开关意图，把焦点与小叉一起收
/// 回去。删除键同样要吃掉事件，别泡成卡片的 Enter「打开这部作品」。
class _RemoveRecent extends StatefulWidget {
  const _RemoveRecent({
    required this.focusNode,
    required this.armed,
    required this.onTap,
    required this.onFocusChanged,
  });

  /// 小叉的焦点节点，由 [_RecentCardState] 持有并接送焦点。
  final FocusNode focusNode;

  /// 是否处于键盘唤出状态：只有这时小叉才进焦点系统 (可聚焦、画焦点环)，
  /// 悬停露面的小叉只管鼠标点按。
  final bool armed;

  final VoidCallback onTap;

  /// 小叉的焦点变化上报给卡片 (环的让位与键盘态收尾见 [_RecentCardState])。
  final ValueChanged<bool> onFocusChanged;

  @override
  State<_RemoveRecent> createState() => _RemoveRecentState();
}

class _RemoveRecentState extends State<_RemoveRecent> {
  bool _focused = false;

  /// 与 [FocusableCard] 同一套门控：焦点环只在键盘高亮模式下画，鼠标一按下
  /// 模式就切到 touch，环随之收走 (见 [FocusRing])。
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

  /// 空格 / 回车删这一条；其余键 (含 E) 不吃，让 E 泡回卡片的开关意图。
  ///
  /// 按住不放的重复键一律吃掉但不重复删 —— 事件不能漏出去，漏了就会泡成
  /// 卡片的「打开这部作品」。
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final bool removeKey =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.space;
    if (!removeKey) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      widget.onTap();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '从「继续观看」里移除',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Focus(
          focusNode: widget.focusNode,
          canRequestFocus: widget.armed,
          onKeyEvent: _handleKey,
          onFocusChange: (bool value) {
            if (_focused != value) {
              setState(() => _focused = value);
            }
            widget.onFocusChanged(value);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            // 视觉还是 20 的小圆，命中区放大到 36：手指点得中，鼠标观感不变。
            child: SizedBox(
              width: 36,
              height: 36,
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppTheme.errorColor.withValues(alpha: 0.2),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 13,
                            color: AppTheme.errorColor,
                          ),
                        ),
                      ),
                      if (_focused && _keyboardHighlight)
                        Positioned.fill(child: FocusRing(radius: 10)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
