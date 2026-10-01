import 'package:flutter/material.dart';

import '../models/tag_knowledge.dart';
import '../models/media_library.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/tag_search.dart';
import '../widgets/picker_actions.dart';
import 'home_screen.dart' show kPagePadding;

/// 「标签知识」三栏里标签区的固定高度。
///
/// 三栏必须一样高：早先用的是 `minHeight ~ maxHeight` 的浮动高度，栏里标签一多一少，
/// 三块底色就跟着高高低低，标题与下面的添加行也错开一大截，看着很零碎。
/// 内容超过这个高度时标签区自己滚动，不再把这一栏撑长。
const double kTagPoolHeight = 232;

/// 设置页：媒体库管理 + mpv 路径 + 标签知识 + 关于。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SettingsHeader(state: state),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                kPagePadding,
                22,
                kPagePadding,
                40,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (state.configNotice != null) ...<Widget>[
                        _WarningText(text: state.configNotice!),
                        const SizedBox(height: 22),
                      ],
                      const _LibrariesSection(),
                      const SizedBox(height: 22),
                      const _PlayerSection(),
                      const SizedBox(height: 22),
                      const _TagKnowledgeSection(),
                      const SizedBox(height: 22),
                      const _AboutSection(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(kPagePadding, 16, kPagePadding, 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.divider)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: '返回海报墙',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 6),
          const Text(
            '设置',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              '配置路径：${SettingsStore().resolveFile().path}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: state.scanning ? null : state.rescan,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(state.scanning ? '正在扫描. . .' : '重新扫描'),
          ),
        ],
      ),
    );
  }
}

/// 统一的设置面板外壳。
class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 16, color: AppTheme.accent),
              const SizedBox(width: 9),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

class _LibrariesSection extends StatelessWidget {
  const _LibrariesSection();

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final List<LibraryConfig> libraries = state.libraries;

    return _Panel(
      title: '媒体库',
      icon: Icons.video_library_outlined,
      trailing: TextButton.icon(
        onPressed: () => pickAndAddLibrary(context),
        icon: const Icon(Icons.add_rounded, size: 16),
        label: const Text('添加媒体库'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (libraries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '还没有媒体库。添加一个本地文件夹，程序会在其中寻找含 Thumbs 文件夹的目录作为海报入口。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.7,
                  color: AppTheme.textSecondary,
                ),
              ),
            )
          else
            for (int i = 0; i < libraries.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 20),
              _LibraryRow(
                library: libraries[i],
                entryCount: state.entryCountOf(libraries[i].path),
              ),
            ],
        ],
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.library, required this.entryCount});

  final LibraryConfig library;
  final int entryCount;

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final String? error = _errorOf(state, library.path);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Icon(
          error == null ? Icons.folder_rounded : Icons.folder_off_rounded,
          size: 18,
          color: error == null ? AppTheme.accent : const Color(0xFFE06C75),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(
                    library.displayName,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    error ?? '$entryCount 个海报入口',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: error == null
                          ? AppTheme.textSecondary
                          : const Color(0xFFE06C75),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SelectableText(
                library.path,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Tooltip(
          message: library.enabled ? '停用 (不参与扫描)' : '启用',
          child: Switch(
            value: library.enabled,
            onChanged: (_) => state.toggleLibrary(library.path),
          ),
        ),
        IconButton(
          tooltip: '从媒体库列表移除 (不会删除磁盘上的文件)',
          onPressed: () => _confirmRemove(context, state, library),
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
        ),
      ],
    );
  }

  static String? _errorOf(AppState state, String path) {
    final ScanReport? report = state.report;
    if (report == null) {
      return null;
    }
    for (final LibraryScanResult result in report.libraries) {
      if (result.library.path == path && !result.ok) {
        return result.error;
      }
    }
    return null;
  }

  static Future<void> _confirmRemove(
    BuildContext context,
    AppState state,
    LibraryConfig library,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('移除媒体库', style: TextStyle(fontSize: 16)),
        content: Text(
          '将「${library.displayName}」从媒体库列表移除？\n'
          '磁盘上的文件不会被删除，只影响本程序的索引。',
          style: const TextStyle(fontSize: 13, height: 1.7),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await state.removeLibrary(library.path);
    }
  }
}

class _PlayerSection extends StatefulWidget {
  const _PlayerSection();

  @override
  State<_PlayerSection> createState() => _PlayerSectionState();
}

class _PlayerSectionState extends State<_PlayerSection> {
  final TextEditingController _controller = TextEditingController();
  final TextEditingController _subtitleFolderController =
      TextEditingController();
  bool _initialized = false;

  @override
  void dispose() {
    _controller.dispose();
    _subtitleFolderController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);

    if (!_initialized) {
      _controller.text = state.settings.mpvPath;
      _subtitleFolderController.text = state.settings.subtitleFolderName;
      _initialized = true;
    }

    final String? detected = state.mpvExecutable;
    final bool ready = detected != null;
    final AppSettings settings = state.settings;

    return _Panel(
      title: '播放器 (mpv)',
      icon: Icons.play_circle_outline_rounded,
      trailing: TextButton.icon(
        onPressed: () => _verify(context, state),
        icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
        label: const Text('验证'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '本程序不具备任何播放能力，播放视频一律调用本机的 mpv。'
            '留空表示按 PATH 与常见安装位置自动探测。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.7,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Icon(
                ready
                    ? Icons.check_circle_rounded
                    : Icons.warning_amber_rounded,
                size: 15,
                color: ready ? const Color(0xFF6FCF97) : AppTheme.accent,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  ready ? '已识别：$detected' : '未找到 mpv，请手动指定 mpv.exe 的路径',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          if (ready && state.mpvIsConsoleBuild) ...<Widget>[
            const SizedBox(height: 10),
            const _WarningText(
              text:
                  '当前选中的是控制台子系统程序 (.com 或控制台构建)，'
                  '播放时会闪出一个黑色控制台窗口，建议改用同目录下的 mpv.exe。',
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const ValueKey<String>('mpv-path-input'),
                  controller: _controller,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: const InputDecoration(
                    hintText: r'例如 C:\ProgramData\chocolatey\lib\mpvio.install\tools\mpv.exe',
                  ),
                  onSubmitted: state.setMpvPath,
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: () async {
                  final String? picked = await pickMpvExecutable(context);
                  if (picked == null || !context.mounted) {
                    return;
                  }
                  _controller.text = picked;
                  await state.setMpvPath(picked);
                },
                child: const Text('浏览. . .'),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: () => state.setMpvPath(_controller.text),
                child: const Text('应用'),
              ),
              const SizedBox(width: 10),
              TextButton(
                onPressed: () async {
                  _controller.clear();
                  await state.setMpvPath('');
                },
                child: const Text('自动探测'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Divider(height: 1),
          const SizedBox(height: 8),
          _SwitchRow(
            title: '播放时让 mpv 全屏',
            description:
                '以 --fullscreen=yes 启动 mpv，播放立刻铺满屏幕；'
                '关闭时由 mpv 自己的配置决定。',
            switchKey: const ValueKey<String>('mpv-fullscreen-switch'),
            value: settings.mpvFullscreen,
            onChanged: state.setMpvFullscreen,
          ),
          _SwitchRow(
            title: '自动读取子目录里的外挂字幕',
            description:
                '把字幕所在子目录作为 --sub-file-paths 交给 mpv；'
                '关闭后 mpv 只会在视频同目录里找字幕。',
            switchKey: const ValueKey<String>('subtitle-auto-switch'),
            value: settings.autoLoadSubtitles,
            onChanged: state.setAutoLoadSubtitles,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              SizedBox(
                width: 220,
                child: Text(
                  '字幕文件夹名',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: settings.autoLoadSubtitles
                        ? AppTheme.textPrimary
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
              SizedBox(
                width: 180,
                child: TextField(
                  key: const ValueKey<String>('subtitle-folder-input'),
                  controller: _subtitleFolderController,
                  enabled: settings.autoLoadSubtitles,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: AppSettings.defaultSubtitleFolderName,
                    isDense: true,
                  ),
                  onSubmitted: (String value) => _applySubtitleFolder(state),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: settings.autoLoadSubtitles
                    ? () => _applySubtitleFolder(state)
                    : null,
                child: const Text('应用'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '相对视频目录，默认 ${AppSettings.defaultSubtitleFolderName}。',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 应用字幕文件夹名：规范化后写进配置，并把输入框回写成落盘的值，
  /// 让用户一眼看到非法字符被清掉了 (例如 `Sub/s` 会变成 `Subs`)。
  Future<void> _applySubtitleFolder(AppState state) async {
    await state.setSubtitleFolderName(_subtitleFolderController.text);
    if (!mounted) {
      return;
    }
    _subtitleFolderController.text = state.settings.subtitleFolderName;
  }

  Future<void> _verify(BuildContext context, AppState state) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String? executable = state.mpvExecutable;
    if (executable == null) {
      messenger.showSnackBar(const SnackBar(content: Text('还没有可用的 mpv 路径')));
      return;
    }
    final String? version = await MpvLauncher.version(executable);
    if (!context.mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('mpv 检测结果', style: TextStyle(fontSize: 16)),
        content: SelectableText(
          version == null
              ? '无法执行 $executable --version'
              : '$executable\n\n$version',
          style: const TextStyle(fontSize: 12.5, height: 1.7),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

/// 一行开关设置：左边标题与说明，右边开关。
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
    this.switchKey,
  });

  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Key? switchKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Switch(key: switchKey, value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _WarningText extends StatelessWidget {
  const _WarningText({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          height: 1.65,
          color: AppTheme.accent,
        ),
      ),
    );
  }
}

/// 标签归类栏。
enum _TagBucket {
  unknown('未知'),
  studio('制作公司'),
  group('压制 / 字幕组');

  const _TagBucket(this.label);

  /// 中文栏名，标题与提示文案共用。
  final String label;
}

/// 标签知识的编辑区：把扫描到的标签拖进「制作公司」或「压制 / 字幕组」。
///
/// 程序不内置任何标签，因此这里是三栏而不是两张名单：「未知」栏的数据来自扫描结果
/// (见 [AppState.unknownTags])，另外两栏是落盘的两张名单。三栏都同时是拖拽源与
/// 放置目标，任意两栏之间都能互拖；归类后立即保存并重新扫描，海报墙与详情页
/// 立刻按新归类展示。
class _TagKnowledgeSection extends StatefulWidget {
  const _TagKnowledgeSection();

  @override
  State<_TagKnowledgeSection> createState() => _TagKnowledgeSectionState();
}

class _TagKnowledgeSectionState extends State<_TagKnowledgeSection> {
  final TextEditingController _groupController = TextEditingController();
  final TextEditingController _studioController = TextEditingController();

  @override
  void dispose() {
    _groupController.dispose();
    _studioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final TagKnowledge knowledge = state.settings.tagKnowledge;
    // 扫描进行中时先别改名单：改完马上又要重扫，两边会打架。
    final bool enabled = !state.scanning;
    // 当前扫描里出现过的标签；为 null 表示还没有扫描结果，无法判断，一律按「在库里」画。
    final Set<String>? seen = state.scannedTagTexts;

    return _Panel(
      title: '标签知识',
      icon: Icons.label_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '目录名里方括号标签的归类名单，程序不内置任何标签：扫描到的制作公司、'
            '字幕组与压制组都先落在「未知」栏里，把标签拖到「制作公司」或'
            '「压制 / 字幕组」即完成归类，拖回「未知」即撤销归类，三栏之间都能自由拖动。'
            '点击标签会在海报墙搜索它。修改后立即保存并重新扫描。',
            style: TextStyle(
              fontSize: 12.5,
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
                  entries: state.unknownTags,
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
        ],
      ),
    );
  }

  /// 把标签挪到某一栏。
  ///
  /// 先从两张名单里摘掉再写进目标名单，保证「一个标签只归一栏」；
  /// 目标是「未知」时只摘不写 —— 「未知」栏本身是从扫描结果现算的，
  /// 撤销归类的标签只要还在媒体库里就会自己回到那一栏。
  void _move(AppState state, String tag, _TagBucket target) {
    final TagKnowledge knowledge = state.settings.tagKnowledge;
    final List<String> groups = <String>[
      for (final String item in knowledge.groups)
        if (!_sameTag(item, tag)) item,
    ];
    final List<String> studios = <String>[
      for (final String item in knowledge.studios)
        if (!_sameTag(item, tag)) item,
    ];
    if (target == _TagBucket.group) {
      groups.add(tag);
    } else if (target == _TagBucket.studio) {
      studios.add(tag);
    }
    state.updateTagKnowledge(
      TagKnowledge.sanitized(groups: groups, studios: studios),
    );
  }

  /// 手动添加：同一栏里已有就提示，另一栏里有时直接挪过来。
  void _add(AppState state, String value, _TagBucket target) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final TagKnowledge knowledge = state.settings.tagKnowledge;
    final bool exists = target == _TagBucket.group
        ? knowledge.containsGroup(trimmed)
        : knowledge.containsStudio(trimmed);
    if (exists) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('名单里已经有「$trimmed」了')));
      return;
    }
    (target == _TagBucket.group ? _groupController : _studioController).clear();
    _move(state, trimmed, target);
  }

  /// 归一化比较：名单里的 `VCB-Studio` 与扫描出来的 `vcb-studio` 是同一个标签。
  static bool _sameTag(String a, String b) =>
      TagKnowledge.normalize(a) == TagKnowledge.normalize(b);
}

/// 一栏标签：标题 + 计数 + 可拖放的标签区 (+ 手动添加行)。
///
/// 标签区是 [DragTarget]，栏里的每枚标签又是 [Draggable]，于是三栏之间可以互拖；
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
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${entries.length} 个',
              style: const TextStyle(
                fontSize: 11,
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
                  // 固定高度：三栏的底色块、标题与添加行都对齐；内容多了自己滚动。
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
                              fontSize: 11,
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
                child: TextField(
                  key: inputKey,
                  controller: controller,
                  enabled: enabled,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: const InputDecoration(hintText: '输入名称'),
                  onSubmitted: enabled ? onAdded : null,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: addButtonKey,
                onPressed: enabled ? () => onAdded(controller.text) : null,
                icon: const Icon(Icons.add_rounded, size: 15),
                label: const Text('添加'),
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
class _KnowledgeChip extends StatefulWidget {
  const _KnowledgeChip({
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
    return Draggable<String>(
      data: widget.text,
      // 拖起来的是「标签本身」，反馈里不再带交互 (否则拖拽指针悬在反馈上会反复触发悬停态)。
      feedback: Material(
        color: Colors.transparent,
        child: _TagPill(
          text: widget.text,
          seenInScan: widget.seenInScan,
          elevated: true,
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.3,
        child: _TagPill(text: widget.text, seenInScan: widget.seenInScan),
      ),
      child: Tooltip(
        // 窄栏里标签名会被省略号截断，悬停时给出完整的名字；不在库里的补一句说明。
        message: widget.seenInScan
            ? widget.text
            : '${widget.text}\n当前扫描里没有这个标签',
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
      ),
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

class _AboutSection extends StatelessWidget {
  const _AboutSection();

  @override
  Widget build(BuildContext context) {
    return const _Panel(
      title: '扫描规则',
      icon: Icons.info_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _AboutLine(text: r'1. 从媒体库根目录开始递归遍历所有子文件夹。'),
          _AboutLine(
            text:
                r'2. 某个目录下直接存在 Thumbs 文件夹时，该目录就是一个「海报入口」，'
                r'不再继续往里找。',
          ),
          _AboutLine(
            text:
                r'3. 海报取该 Thumbs 文件夹里的 Cover 图片；没有 Cover 时退回 '
                r'folder / poster / thumb 等常见命名，再退回第一张图片。',
          ),
          _AboutLine(
            text:
                r'4. 视频取入口目录下的视频文件，并在入口目录下再下探一层，'
                r'兼容 SP/、CD1/ 这类排布。',
          ),
          _AboutLine(
            text:
                r'5. 若视频所在目录的子目录 (默认名为 Subs，可在「播放器」里改) '
                r'里存在外挂字幕，会作为 --sub-file-paths 传给 mpv；'
                r'不需要这个行为时把「自动读取子目录里的外挂字幕」关掉即可。',
          ),
          _AboutLine(
            text:
                r'6. 元数据全部由目录名与文件名推断：目录名形如 '
                r'[1995.10] 标题 [制作组][压制组][规格][语言]，'
                r'完全不做刮削。',
          ),
          SizedBox(height: 6),
          _AboutLine(text: r'7. 同年同标题的多个入口会归并为同一部作品的多个版本。'),
        ],
      ),
    );
  }
}

class _AboutLine extends StatelessWidget {
  const _AboutLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          height: 1.7,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}
