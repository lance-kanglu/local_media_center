import 'package:flutter/material.dart';

import '../../models/tag_knowledge.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_platform.dart';
import '../../utils/tag_search.dart';
import '../../widgets/control_text_field.dart';
import '../../widgets/control_slot.dart';
import '../../widgets/picker_actions.dart';
import 'settings_panel.dart';

/// 「标签知识」六栏里标签区的固定高度。
///
/// 六栏必须一样高：早先用的是 `minHeight ~ maxHeight` 的浮动高度，栏里标签一多一少，
/// 三块底色就跟着高高低低，标题与下面的添加行也错开一大截，看着很零碎。
/// 内容超过这个高度时标签区自己滚动，不再把这一栏撑长。
const double kTagPoolHeight = 232;

/// 标签胶囊的 Tooltip 触发方式。
///
/// 触摸平台上 Tooltip 默认也吃长按，会和 `LongPressDraggable` 抢同一个手势，
/// 结果标签拖不动、只弹提示；提示本来是给悬停截断名用的，触摸端关掉。
@visibleForTesting
TooltipTriggerMode tagTooltipTriggerMode() {
  return AppPlatform.isAndroid
      ? TooltipTriggerMode.manual
      : TooltipTriggerMode.longPress;
}

/// 标签归类栏。
enum _TagBucket {
  unknown('未知'),
  director('导演'),
  actor('主演'),
  studio('制作公司'),
  group('压制 / 字幕组'),
  other('其他');

  const _TagBucket(this.label);

  /// 中文栏名，标题与提示文案共用。
  final String label;
}

/// 标签知识的编辑区：把扫描到的标签拖进五个归类栏。
///
/// 程序不内置任何标签，因此这里是六栏而不是几张空名单：「未知」栏的数据来自扫描结果
/// (见 [AppState.unknownTags])，另外五栏 (导演 / 主演 / 制作公司 / 压制 · 字幕组 /
/// 其他) 是落盘的名单。六栏都同时是拖拽源与放置目标，任意两栏之间都能互拖；
/// 归类后立即保存并重新扫描，海报墙与详情页立刻按新归类展示。
class TagKnowledgeSection extends StatefulWidget {
  const TagKnowledgeSection({super.key});

  @override
  State<TagKnowledgeSection> createState() => _TagKnowledgeSectionState();
}

class _TagKnowledgeSectionState extends State<TagKnowledgeSection> {
  final TextEditingController _groupController = TextEditingController();
  final TextEditingController _studioController = TextEditingController();
  final TextEditingController _directorController = TextEditingController();
  final TextEditingController _actorController = TextEditingController();
  final TextEditingController _otherController = TextEditingController();

  @override
  void dispose() {
    _groupController.dispose();
    _studioController.dispose();
    _directorController.dispose();
    _actorController.dispose();
    _otherController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final TagKnowledge knowledge = state.config.settings.tagKnowledge;
    // 扫描进行中时先别改名单：改完马上又要重扫，两边会打架。
    final bool enabled = !state.library.scanning;
    // 当前扫描里出现过的标签；为 null 表示还没有扫描结果，无法判断，一律按「在库里」画。
    final Set<String>? seen = state.library.scannedTagTexts;

    return SettingsPanel(
      title: '标签知识',
      icon: Icons.label_outline_rounded,
      // 导入 / 导出进标题行右侧，与「添加媒体库」「验证」「恢复默认」同一档
      // (裸文字 + 前置图标的 TextButton.icon)。扫描进行中不让改，导入也一样。
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextButton.icon(
            onPressed: enabled ? () => exportTagKnowledge(context) : null,
            icon: const Icon(Icons.ios_share_rounded, size: 15),
            label: const Text('导出'),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: enabled ? () => importTagKnowledge(context) : null,
            icon: const Icon(Icons.drive_folder_upload_rounded, size: 15),
            label: const Text('导入'),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '目录名里方括号标签的归类名单，程序不内置任何标签：扫描到的导演、主演、'
            '制作公司、字幕组与压制组都先落在「未知」栏里，把标签拖到「导演」'
            '「主演」「制作公司」「压制 / 字幕组」或「其他」即完成归类，拖回「未知」'
            '即撤销归类，六栏之间都能自由拖动。'
            '点击标签会在海报墙搜索「[标签]」。修改后立即保存并重新扫描。',
            style: TextStyle(
              fontSize: 13,
              height: 1.7,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _TagPool(
                  bucket: _TagBucket.unknown,
                  entries: state.library.unknownTags,
                  emptyHint: '媒体库里还没有需要归类的标签',
                  enabled: enabled,
                  onAccept: (String tag) =>
                      _move(state, tag, _TagBucket.unknown),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TagPool(
                  bucket: _TagBucket.studio,
                  entries: knowledge.studios,
                  emptyHint: '还没有制作公司，从左边拖过来',
                  seenTags: seen,
                  enabled: enabled,
                  onAccept: (String tag) =>
                      _move(state, tag, _TagBucket.studio),
                  onRemove: (String tag) =>
                      _move(state, tag, _TagBucket.unknown),
                  controller: _studioController,
                  inputKey: const ValueKey<String>('tag-studio-input'),
                  addButtonKey: const ValueKey<String>('tag-studio-add'),
                  onAdded: (String value) =>
                      _add(state, value, _TagBucket.studio),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TagPool(
                  bucket: _TagBucket.group,
                  entries: knowledge.groups,
                  emptyHint: '还没有压制 / 字幕组，从左边拖过来',
                  seenTags: seen,
                  enabled: enabled,
                  onAccept: (String tag) => _move(state, tag, _TagBucket.group),
                  onRemove: (String tag) =>
                      _move(state, tag, _TagBucket.unknown),
                  controller: _groupController,
                  inputKey: const ValueKey<String>('tag-group-input'),
                  addButtonKey: const ValueKey<String>('tag-group-add'),
                  onAdded: (String value) =>
                      _add(state, value, _TagBucket.group),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _TagPool(
                  bucket: _TagBucket.director,
                  entries: knowledge.directors,
                  emptyHint: '还没有导演，从「未知」栏拖过来',
                  seenTags: seen,
                  enabled: enabled,
                  onAccept: (String tag) =>
                      _move(state, tag, _TagBucket.director),
                  onRemove: (String tag) =>
                      _move(state, tag, _TagBucket.unknown),
                  controller: _directorController,
                  inputKey: const ValueKey<String>('tag-director-input'),
                  addButtonKey: const ValueKey<String>('tag-director-add'),
                  onAdded: (String value) =>
                      _add(state, value, _TagBucket.director),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TagPool(
                  bucket: _TagBucket.actor,
                  entries: knowledge.actors,
                  emptyHint: '还没有主演，从「未知」栏拖过来',
                  seenTags: seen,
                  enabled: enabled,
                  onAccept: (String tag) => _move(state, tag, _TagBucket.actor),
                  onRemove: (String tag) =>
                      _move(state, tag, _TagBucket.unknown),
                  controller: _actorController,
                  inputKey: const ValueKey<String>('tag-actor-input'),
                  addButtonKey: const ValueKey<String>('tag-actor-add'),
                  onAdded: (String value) =>
                      _add(state, value, _TagBucket.actor),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TagPool(
                  bucket: _TagBucket.other,
                  entries: knowledge.others,
                  emptyHint: '还没有其他标签，从「未知」栏拖过来',
                  seenTags: seen,
                  enabled: enabled,
                  onAccept: (String tag) => _move(state, tag, _TagBucket.other),
                  onRemove: (String tag) =>
                      _move(state, tag, _TagBucket.unknown),
                  controller: _otherController,
                  inputKey: const ValueKey<String>('tag-other-input'),
                  addButtonKey: const ValueKey<String>('tag-other-add'),
                  onAdded: (String value) =>
                      _add(state, value, _TagBucket.other),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 把标签挪到某一栏。
  ///
  /// 先从五张名单里全部摘掉再写进目标名单，保证「一个标签只归一栏」；
  /// 目标是「未知」时只摘不写 —— 「未知」栏本身是从扫描结果现算的，
  /// 撤销归类的标签只要还在媒体库里就会自己回到那一栏。
  void _move(AppState state, String tag, _TagBucket target) {
    final TagKnowledge knowledge = state.config.settings.tagKnowledge;
    final Map<_TagBucket, List<String>> lists = <_TagBucket, List<String>>{
      _TagBucket.group: <String>[...knowledge.groups],
      _TagBucket.studio: <String>[...knowledge.studios],
      _TagBucket.director: <String>[...knowledge.directors],
      _TagBucket.actor: <String>[...knowledge.actors],
      _TagBucket.other: <String>[...knowledge.others],
    };
    for (final List<String> list in lists.values) {
      list.removeWhere((String item) => _sameTag(item, tag));
    }
    lists[target]?.add(tag);
    state.library.updateTagKnowledge(
      TagKnowledge.sanitized(
        groups: lists[_TagBucket.group]!,
        studios: lists[_TagBucket.studio]!,
        directors: lists[_TagBucket.director]!,
        actors: lists[_TagBucket.actor]!,
        others: lists[_TagBucket.other]!,
      ),
    );
  }

  /// 手动添加：同一栏里已有就提示，另一栏里有时直接挪过来。
  void _add(AppState state, String value, _TagBucket target) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final TagKnowledge knowledge = state.config.settings.tagKnowledge;
    if (_contains(knowledge, target, trimmed)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('名单里已经有「$trimmed」了')));
      return;
    }
    switch (target) {
      case _TagBucket.group:
        _groupController.clear();
        break;
      case _TagBucket.studio:
        _studioController.clear();
        break;
      case _TagBucket.director:
        _directorController.clear();
        break;
      case _TagBucket.actor:
        _actorController.clear();
        break;
      case _TagBucket.other:
        _otherController.clear();
        break;
      case _TagBucket.unknown:
        break;
    }
    _move(state, trimmed, target);
  }

  /// 这个标签是否已经在目标栏里。
  static bool _contains(TagKnowledge knowledge, _TagBucket bucket, String tag) {
    switch (bucket) {
      case _TagBucket.group:
        return knowledge.containsGroup(tag);
      case _TagBucket.studio:
        return knowledge.containsStudio(tag);
      case _TagBucket.director:
        return knowledge.containsDirector(tag);
      case _TagBucket.actor:
        return knowledge.containsActor(tag);
      case _TagBucket.other:
        return knowledge.containsOther(tag);
      case _TagBucket.unknown:
        return false;
    }
  }

  /// 归一化比较：名单里的 `VCB-Studio` 与扫描出来的 `vcb-studio` 是同一个标签。
  static bool _sameTag(String a, String b) =>
      TagKnowledge.normalize(a) == TagKnowledge.normalize(b);
}

/// 一栏标签：标题 + 计数 + 可拖放的标签区 (+ 手动添加行)。
///
/// 标签区是 [DragTarget]，栏里的每枚标签又是 [Draggable]，于是六栏之间可以互拖；
/// 光标带着标签悬在某一栏上时，这一栏的底色与边框一起亮起来。
class _TagPool extends StatelessWidget {
  const _TagPool({
    required this.bucket,
    required this.entries,
    required this.emptyHint,
    required this.enabled,
    required this.onAccept,
    this.seenTags,
    this.onRemove,
    this.controller,
    this.inputKey,
    this.addButtonKey,
    this.onAdded,
  });

  final _TagBucket bucket;
  final List<String> entries;
  final String emptyHint;

  /// 当前扫描里出现过的标签 (归一化文本)；null 表示没有扫描结果，一律按「在库里」画。
  /// 不在这一集合里的条目渲染成灰色，提示它当前扫描看不到。
  final Set<String>? seenTags;

  /// 扫描进行中时为 false：添加、删除都先禁用。
  final bool enabled;

  /// 有标签被拖到这一栏时调用。
  final ValueChanged<String> onAccept;

  /// 删除按钮的动作，为空时这一栏的标签没有删除按钮 (「未知」栏就是如此)。
  final ValueChanged<String>? onRemove;

  final TextEditingController? controller;
  final Key? inputKey;
  final Key? addButtonKey;
  final ValueChanged<String>? onAdded;

  @override
  Widget build(BuildContext context) {
    final TextEditingController? controller = this.controller;
    final ValueChanged<String>? onAdded = this.onAdded;
    final ValueChanged<String>? onRemove = this.onRemove;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              bucket.label,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            Text(
              '${entries.length} 个',
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        DragTarget<String>(
          onWillAcceptWithDetails: (DragTargetDetails<String> details) =>
              details.data.trim().isNotEmpty &&
              !_hasEntry(entries, details.data),
          onAcceptWithDetails: (DragTargetDetails<String> details) =>
              onAccept(details.data),
          builder:
              (
                BuildContext context,
                List<String?> candidate,
                List<Object?> rejected,
              ) {
                final bool active = candidate.isNotEmpty;
                return AnimatedContainer(
                  key: ValueKey<String>('tag-pool-${bucket.name}'),
                  duration: const Duration(milliseconds: 120),
                  // 固定高度：六栏的底色块、标题与添加行都对齐；内容多了自己滚动。
                  height: kTagPoolHeight,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: active
                        ? AppTheme.accent.withValues(alpha: 0.14)
                        : AppTheme.background,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: active ? AppTheme.accent : AppTheme.divider,
                    ),
                  ),
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            emptyHint,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.6,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final String entry in entries)
                                _KnowledgeChip(
                                  // 每枚标签要有稳定的身份：栏里的列表会因为归类
                                  // 增删而整体挪位，没有 key 时 Element 按序号复用，
                                  // 「正在悬停」这类状态就会跟着槽位落到旁边那枚标签
                                  // 身上 (拖走一枚后，紧跟其后的那枚一直亮着)。
                                  key: ValueKey<String>(
                                    'tag-chip-${bucket.name}-$entry',
                                  ),
                                  text: entry,
                                  seenInScan: _seen(entry),
                                  onTap: () => searchTagInWall(context, entry),
                                  onRemove: onRemove == null || !enabled
                                      ? null
                                      : () => onRemove(entry),
                                ),
                            ],
                          ),
                        ),
                );
              },
        ),
        if (controller != null && onAdded != null) ...<Widget>[
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: ControlTextField(
                  fieldKey: inputKey,
                  controller: controller,
                  enabled: enabled,
                  decoration: const InputDecoration(hintText: '输入名称'),
                  onSubmitted: enabled ? onAdded : null,
                ),
              ),
              const SizedBox(width: 8),
              // 与左边的输入框等高：Material 按钮在桌面端密度下只画到 32，
              // 比输入框矮 4 像素，见 AppTheme.controlHeight。
              ControlSlot(
                child: OutlinedButton.icon(
                  key: addButtonKey,
                  onPressed: enabled ? () => onAdded(controller.text) : null,
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('添加'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  static bool _hasEntry(List<String> entries, String tag) => entries.any(
    (String item) =>
        TagKnowledge.normalize(item) == TagKnowledge.normalize(tag),
  );

  /// 这一条在当前扫描里还看不看得见。没有扫描结果时不判断，一律按「看得见」处理。
  bool _seen(String tag) =>
      seenTags == null || seenTags!.contains(TagKnowledge.normalize(tag));
}

/// 标签知识栏里的一枚标签：可拖动 (换栏归类)，点击即在海报墙搜索它。
///
/// 带 [onRemove] 时右侧多一个小叉，点它等于把标签拖回「未知」。
/// 当前扫描里已经没有这个标签时 ([seenInScan] 为 false) 画成灰色，提示它是个僵尸条目。
///
/// **这里的标签刻意不进焦点系统**：`Draggable` 与 `GestureDetector` 都不是可聚焦
/// 控件，键盘 Tab 与方向键都不会停在标签上，因此标签也没有焦点环 —— 归类只能靠
/// 拖拽与点击 (鼠标)。同一栏下方的输入框与「添加」按钮是正常控件，键盘照常可用，
/// 想用键盘归类就在目标栏里手动输入名字再添加。这是产品决定，不是漏了焦点环。
class _KnowledgeChip extends StatefulWidget {
  const _KnowledgeChip({
    super.key,
    required this.text,
    required this.onTap,
    this.seenInScan = true,
    this.onRemove,
  });

  final String text;
  final VoidCallback onTap;

  /// 当前扫描里有没有这个标签；false 时整枚标签画成灰色。
  final bool seenInScan;

  final VoidCallback? onRemove;

  @override
  State<_KnowledgeChip> createState() => _KnowledgeChipState();
}

class _KnowledgeChipState extends State<_KnowledgeChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final Widget feedback = Material(
      color: Colors.transparent,
      child: _TagPill(
        text: widget.text,
        seenInScan: widget.seenInScan,
        elevated: true,
      ),
    );
    final Widget childWhenDragging = Opacity(
      opacity: 0.3,
      child: _TagPill(text: widget.text, seenInScan: widget.seenInScan),
    );
    final Widget child = Tooltip(
      triggerMode: tagTooltipTriggerMode(),
      // 窄栏里标签名会被省略号截断，悬停时给出完整的名字；不在库里的补一句说明。
      message: widget.seenInScan ? widget.text : '${widget.text}\n当前扫描里没有这个标签',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: _TagPill(
            text: widget.text,
            seenInScan: widget.seenInScan,
            hovered: _hovered,
            onRemove: widget.onRemove,
          ),
        ),
      ),
    );

    // 触摸平台上普通 Draggable 一按就进入拖拽，纵向滚动会被它抢走；改成按住
    // 再拖。鼠标端保持一按即拖，手感不变。
    if (AppPlatform.isAndroid) {
      return LongPressDraggable<String>(
        data: widget.text,
        feedback: feedback,
        childWhenDragging: childWhenDragging,
        child: child,
      );
    }
    return Draggable<String>(
      data: widget.text,
      // 拖起来的是「标签本身」，反馈里不再带交互 (否则拖拽指针悬在反馈上会反复触发悬停态)。
      feedback: feedback,
      childWhenDragging: childWhenDragging,
      child: child,
    );
  }
}

/// 标签胶囊的外观本体。
///
/// 归类过的标签用琥珀金强调色；当前扫描里已经没有的 (僵尸条目) 一律用次级文字色，
/// 一眼能从这一栏里挑出来。
class _TagPill extends StatelessWidget {
  const _TagPill({
    required this.text,
    this.seenInScan = true,
    this.hovered = false,
    this.elevated = false,
    this.onRemove,
  });

  final String text;

  /// 当前扫描里有没有这个标签；false 时用灰色。
  final bool seenInScan;

  final bool hovered;

  /// 拖动时的那份「浮起来」的样式。
  final bool elevated;

  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final Color color = seenInScan ? AppTheme.accent : AppTheme.textSecondary;
    final bool highlight = hovered || elevated;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.only(left: 9, right: 5, top: 4, bottom: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: highlight ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: color.withValues(alpha: highlight ? 0.75 : 0.3),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 标签名长短不一，窄栏里放不下时宁可省略号，也不能把这一行撑破
          // (拖拽时那份 feedback 用的是同一份布局)。
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.25,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (onRemove != null) ...<Widget>[
            const SizedBox(width: 4),
            Tooltip(
              message: '从名单里移除 $text',
              child: GestureDetector(
                // opaque：小叉自己吃掉点击，别让它继续冒泡成「点击标签去搜索」。
                behavior: HitTestBehavior.opaque,
                onTap: onRemove,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close_rounded,
                    size: 13,
                    color: color.withValues(alpha: 0.75),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
