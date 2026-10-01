import 'package:flutter/material.dart';

import '../models/tag_knowledge.dart';
import '../models/media_library.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/picker_actions.dart';
import 'home_screen.dart' show kPagePadding;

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

/// 标签名单的编辑区：压制 / 字幕组与制作公司两张名单，可增删、可恢复默认。
///
/// 每次修改都会落盘并触发重新扫描，让新的归类立刻反映到海报墙。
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

    return _Panel(
      title: '标签知识',
      icon: Icons.label_outline_rounded,
      trailing: TextButton.icon(
        onPressed: knowledge.isDefault
            ? null
            : () => state.updateTagKnowledge(const TagKnowledge()),
        icon: const Icon(Icons.restore_rounded, size: 15),
        label: const Text('恢复默认名单'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '目录名里方括号标签的归类名单：命中「压制 / 字幕组」的片段按字幕压制组展示，'
            '命中「制作公司」的按制作公司展示；名单之外的片段仍按常见关键词推断。'
            '修改后立即保存并重新扫描。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.7,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          _KnowledgeList(
            state: state,
            heading: '压制 / 字幕组',
            entries: knowledge.groups,
            controller: _groupController,
            inputKey: const ValueKey<String>('tag-group-input'),
            addButtonKey: const ValueKey<String>('tag-group-add'),
            onAdded: (String value) => _add(state, isGroup: true, value: value),
            onRemoved: (String value) =>
                _remove(state, isGroup: true, value: value),
          ),
          const SizedBox(height: 16),
          _KnowledgeList(
            state: state,
            heading: '制作公司',
            entries: knowledge.studios,
            controller: _studioController,
            inputKey: const ValueKey<String>('tag-studio-input'),
            addButtonKey: const ValueKey<String>('tag-studio-add'),
            onAdded: (String value) =>
                _add(state, isGroup: false, value: value),
            onRemoved: (String value) =>
                _remove(state, isGroup: false, value: value),
          ),
        ],
      ),
    );
  }

  void _add(AppState state, {required bool isGroup, required String value}) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final TagKnowledge knowledge = state.settings.tagKnowledge;
    final Set<String> existing = isGroup
        ? knowledge.normalizedGroups
        : knowledge.normalizedStudios;
    if (existing.contains(TagKnowledge.normalize(trimmed))) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('名单里已经有「$trimmed」了')));
      return;
    }
    final TagKnowledge updated = TagKnowledge.sanitized(
      groups: isGroup
          ? <String>[...knowledge.groups, trimmed]
          : knowledge.groups,
      studios: isGroup
          ? knowledge.studios
          : <String>[...knowledge.studios, trimmed],
    );
    (isGroup ? _groupController : _studioController).clear();
    state.updateTagKnowledge(updated);
  }

  void _remove(AppState state, {required bool isGroup, required String value}) {
    final TagKnowledge knowledge = state.settings.tagKnowledge;
    final TagKnowledge updated = TagKnowledge.sanitized(
      groups: isGroup
          ? knowledge.groups.where((String item) => item != value).toList()
          : knowledge.groups,
      studios: isGroup
          ? knowledge.studios
          : knowledge.studios.where((String item) => item != value).toList(),
    );
    state.updateTagKnowledge(updated);
  }
}

/// 单张名单：标题 + 词条 + 添加行。
class _KnowledgeList extends StatelessWidget {
  const _KnowledgeList({
    required this.state,
    required this.heading,
    required this.entries,
    required this.controller,
    required this.inputKey,
    required this.addButtonKey,
    required this.onAdded,
    required this.onRemoved,
  });

  final AppState state;
  final String heading;
  final List<String> entries;
  final TextEditingController controller;
  final Key inputKey;
  final Key addButtonKey;
  final ValueChanged<String> onAdded;
  final ValueChanged<String> onRemoved;

  @override
  Widget build(BuildContext context) {
    final AppState state = this.state;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              heading,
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
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '名单为空，标签将完全按关键词推断。',
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final String entry in entries)
                    InputChip(
                      label: Text(entry, style: const TextStyle(fontSize: 12)),
                      tooltip: '从名单移除 $entry',
                      visualDensity: VisualDensity.compact,
                      deleteIcon: const Icon(Icons.close_rounded, size: 15),
                      onDeleted: state.scanning ? null : () => onRemoved(entry),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                key: inputKey,
                controller: controller,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(hintText: '输入名称，回车或点「添加」'),
                onSubmitted: onAdded,
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              key: addButtonKey,
              onPressed: state.scanning ? null : () => onAdded(controller.text),
              icon: const Icon(Icons.add_rounded, size: 15),
              label: const Text('添加'),
            ),
          ],
        ),
      ],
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
