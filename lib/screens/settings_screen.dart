import 'package:flutter/material.dart';

import '../models/media_library.dart';
import '../services/mpv_launcher.dart';
import '../services/settings_store.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/picker_actions.dart';
import 'home_screen.dart' show kPagePadding;

/// 设置页：媒体库管理 + mpv 路径 + 关于。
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
              padding: const EdgeInsets.fromLTRB(kPagePadding, 22, kPagePadding, 40),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: const <Widget>[
                      _LibrariesSection(),
                      SizedBox(height: 22),
                      _PlayerSection(),
                      SizedBox(height: 22),
                      _AboutSection(),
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
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 0.3),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              '配置路径：${SettingsStore().resolveFile().path}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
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
  const _Panel({required this.title, required this.icon, required this.child, this.trailing});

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
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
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
                style: TextStyle(fontSize: 12.5, height: 1.7, color: AppTheme.textSecondary),
              ),
            )
          else
            for (int i = 0; i < libraries.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 20),
              _LibraryRow(library: libraries[i], entryCount: state.entryCountOf(libraries[i].path)),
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
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    error ?? '$entryCount 个海报入口',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: error == null ? AppTheme.textSecondary : const Color(0xFFE06C75),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SelectableText(
                library.path,
                maxLines: 1,
                style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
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
  bool _initialized = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);

    if (!_initialized) {
      _controller.text = state.settings.mpvPath;
      _initialized = true;
    }

    final String? detected = state.mpvExecutable;
    final bool ready = detected != null;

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
            style: TextStyle(fontSize: 12.5, height: 1.7, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Icon(
                ready ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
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
              text: '当前选中的是控制台子系统程序 (.com 或控制台构建)，'
                  '播放时会闪出一个黑色控制台窗口，建议改用同目录下的 mpv.exe。',
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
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
        ],
      ),
    );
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
        style: const TextStyle(fontSize: 12, height: 1.65, color: AppTheme.accent),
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
            text: r'2. 某个目录下直接存在 Thumbs 文件夹时，该目录就是一个「海报入口」，'
                r'不再继续往里找。',
          ),
          _AboutLine(
            text: r'3. 海报取该 Thumbs 文件夹里的 Cover 图片；没有 Cover 时退回 '
                r'folder / poster / thumb 等常见命名，再退回第一张图片。',
          ),
          _AboutLine(
            text: r'4. 视频取入口目录下的视频文件，并在入口目录下再下探一层，'
                r'兼容 SP/、CD1/ 这类排布。',
          ),
          _AboutLine(
            text: r'5. 若视频所在目录的子目录 (例如 Subs/) 里存在外挂字幕，'
                r'会作为 --sub-file-paths 传给 mpv。',
          ),
          _AboutLine(
            text: r'6. 元数据全部由目录名与文件名推断：目录名形如 '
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
        style: const TextStyle(fontSize: 12.5, height: 1.7, color: AppTheme.textSecondary),
      ),
    );
  }
}
