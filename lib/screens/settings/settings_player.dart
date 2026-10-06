import 'package:flutter/material.dart';

import '../../services/mpv_launcher.dart';
import '../../services/settings_store.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/control_slot.dart';
import '../../widgets/picker_actions.dart';
import 'settings_panel.dart';

/// 设置页的播放器 (mpv) 面板。
class PlayerSection extends StatefulWidget {
  const PlayerSection({super.key});

  @override
  State<PlayerSection> createState() => _PlayerSectionState();
}

/// mpv 路径行的三个动作按钮不再钉宽度 (v1.25 起)：它们各按自己的文案撑开，
/// 见 [ControlSlot] —— 槽只负责把高度对齐到输入框。
class _PlayerSectionState extends State<PlayerSection> {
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
      _controller.text = state.config.settings.mpvPath;
      _subtitleFolderController.text = state.config.settings.subtitleFolderName;
      _initialized = true;
    }

    final String? detected = state.player.mpvExecutable;
    final bool ready = detected != null;
    final AppSettings settings = state.config.settings;

    return SettingsPanel(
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
              fontSize: 13,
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
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
          if (ready && state.player.mpvIsConsoleBuild) ...<Widget>[
            const SizedBox(height: 10),
            const WarningText(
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
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: r'例如 C:\ProgramData\chocolatey\lib\mpvio.install\tools\mpv.exe',
                  ),
                  onSubmitted: state.player.setMpvPath,
                ),
              ),
              const SizedBox(width: 10),
              // 三个按钮都套进与输入框等高的槽里：Material 按钮在桌面端密度下只画到
              // 32，比输入框矮 4 像素，见 AppTheme.controlHeight。宽度不钉 —— 三个
              // 按钮各按自己的文案撑开，`ControlSlot` 只统一高度 (v1.25 起撤掉了
              // 原先给「浏览」与「应用」钉的同一个宽度)。
              //
              // 顺序是「自动 → 浏览 → 应用」：前两个都是描边按钮 (同一档样式)，
              // 只有「应用」是填充的主按钮，靠右收尾。
              ControlSlot(
                child: OutlinedButton(
                  onPressed: () async {
                    _controller.clear();
                    await state.player.setMpvPath('');
                  },
                  child: const Text(
                    '自动',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ControlSlot(
                child: OutlinedButton(
                  onPressed: () async {
                    final String? picked = await pickMpvExecutable(context);
                    if (picked == null || !context.mounted) {
                      return;
                    }
                    _controller.text = picked;
                    await state.player.setMpvPath(picked);
                  },
                  child: const Text(
                    '浏览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ControlSlot(
                child: FilledButton(
                  onPressed: () => state.player.setMpvPath(_controller.text),
                  child: const Text(
                    '应用',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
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
            onChanged: state.player.setMpvFullscreen,
          ),
          _SwitchRow(
            title: '自动读取子目录里的外挂字幕',
            description:
                '把字幕所在子目录作为 --sub-file-paths 交给 mpv；'
                '关闭后 mpv 只会在视频同目录里找字幕。',
            switchKey: const ValueKey<String>('subtitle-auto-switch'),
            value: settings.autoLoadSubtitles,
            onChanged: state.player.setAutoLoadSubtitles,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              // 标题 + 说明写在左侧一列，与上面两行开关同一个排法。
              SizedBox(
                width: 220,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '字幕文件夹名',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: settings.autoLoadSubtitles
                            ? AppTheme.textPrimary
                            : AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '相对视频目录，默认 '
                      '${AppSettings.defaultSubtitleFolderName}。',
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              // 输入框吃掉剩下的宽度 (右边留给「应用」)，于是这一行的「应用」右缘与
              // 上面那一行最后的「应用」右缘齐平。
              Expanded(
                child: TextField(
                  key: const ValueKey<String>('subtitle-folder-input'),
                  controller: _subtitleFolderController,
                  enabled: settings.autoLoadSubtitles,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: AppSettings.defaultSubtitleFolderName,
                    isDense: true,
                  ),
                  onSubmitted: (String value) => _applySubtitleFolder(state),
                ),
              ),
              const SizedBox(width: 10),
              ControlSlot(
                child: OutlinedButton(
                  onPressed: settings.autoLoadSubtitles
                      ? () => _applySubtitleFolder(state)
                      : null,
                  child: const Text('应用'),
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
    await state.player.setSubtitleFolderName(_subtitleFolderController.text);
    if (!mounted) {
      return;
    }
    _subtitleFolderController.text = state.config.settings.subtitleFolderName;
  }

  Future<void> _verify(BuildContext context, AppState state) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String? executable = state.player.mpvExecutable;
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
        title: const Text('mpv 检测结果', style: TextStyle(fontSize: 17)),
        content: SelectableText(
          version == null
              ? '无法执行 $executable --version'
              : '$executable\n\n$version',
          style: const TextStyle(fontSize: 13, height: 1.7),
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
                    fontSize: 13,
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
