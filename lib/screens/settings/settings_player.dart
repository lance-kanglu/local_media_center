import 'package:flutter/material.dart';

import '../../models/player_kind.dart';
import '../../services/dandanplay_launcher.dart';
import '../../services/mpv_launcher.dart';
import '../../services/settings_store.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/control_slot.dart';
import '../../widgets/picker_actions.dart';
import 'settings_dropdown.dart';
import 'settings_panel.dart';

/// 设置页的播放器面板：先选播放器，下面按选中的那一档显示它自己的设置。
///
/// 三档的设置互不相干，藏在各自的块里：mpv 是完整的路径 + 全屏 + 字幕，
/// 弹弹play 是可执行文件 (留空走专用链)，系统默认没有任何旋钮 (由系统的文件关联
/// 决定用什么程序打开)。
class PlayerSection extends StatefulWidget {
  const PlayerSection({super.key});

  @override
  State<PlayerSection> createState() => _PlayerSectionState();
}

/// 路径行的三个动作按钮不再钉宽度 (v1.25 起)：它们各按自己的文案撑开，
/// 见 [ControlSlot] —— 槽只负责把高度对齐到输入框。
class _PlayerSectionState extends State<PlayerSection> {
  final TextEditingController _mpvController = TextEditingController();
  final TextEditingController _subtitleFolderController =
      TextEditingController();
  final TextEditingController _dandanplayController = TextEditingController();
  bool _initialized = false;

  @override
  void dispose() {
    _mpvController.dispose();
    _subtitleFolderController.dispose();
    _dandanplayController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    final AppSettings settings = state.config.settings;

    if (!_initialized) {
      _mpvController.text = settings.mpvPath;
      _subtitleFolderController.text = settings.subtitleFolderName;
      _dandanplayController.text = settings.dandanplayPath;
      _initialized = true;
    }

    return SettingsPanel(
      title: '播放器',
      icon: Icons.play_circle_outline_rounded,
      trailing: _verifyButton(context, state, settings.playerKind),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const SizedBox(
                width: 108,
                child: Text(
                  '用哪个播放器',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SettingsDropdown<PlayerKind>(
                  value: settings.playerKind,
                  items: PlayerKind.values,
                  labelOf: (PlayerKind kind) => kind.label,
                  onChanged: state.player.setPlayerKind,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 14),
          // 按选中的播放器换整块内容：三档的旋钮完全不同，混在一起会让「哪些设置
          // 现在生效」变得要靠猜。
          switch (settings.playerKind) {
            PlayerKind.mpv => _mpvSettings(context, state, settings),
            PlayerKind.dandanplay => _dandanplaySettings(
              context,
              state,
              settings,
            ),
            PlayerKind.system => _systemSettings(),
          },
        ],
      ),
    );
  }

  /// 标题行右侧的「验证」：只验当前这一档 (系统默认没有任何东西可验)。
  Widget? _verifyButton(BuildContext context, AppState state, PlayerKind kind) {
    return switch (kind) {
      PlayerKind.mpv => TextButton.icon(
        onPressed: () => _verifyMpv(context, state),
        icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
        label: const Text('验证'),
      ),
      PlayerKind.dandanplay => TextButton.icon(
        onPressed: () => _verifyDandanplay(context, state),
        icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
        label: const Text('验证'),
      ),
      PlayerKind.system => null,
    };
  }

  /// mpv 那一档：路径行 + 全屏 + 字幕，与 v1.31 及以前完全一致。
  Widget _mpvSettings(
    BuildContext context,
    AppState state,
    AppSettings settings,
  ) {
    final String? detected = state.player.mpvExecutable;
    final bool ready = detected != null;

    return Column(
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
        _StatusRow(
          ready: ready,
          text: ready ? '已识别：$detected' : '未找到 mpv，请手动指定 mpv.exe 的路径',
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
                controller: _mpvController,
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
                  _mpvController.clear();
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
                  _mpvController.text = picked;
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
                onPressed: () => state.player.setMpvPath(_mpvController.text),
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
    );
  }

  /// 弹弹play 那一档：路径行 (留空走专用链) + 续播说明。
  Widget _dandanplaySettings(
    BuildContext context,
    AppState state,
    AppSettings settings,
  ) {
    final DandanplayProbe? probe = state.player.dandanplayProbe;
    final bool ready = probe?.ready ?? false;
    final String? executable = probe?.executable;
    final String? command = probe?.protocolCommand;
    final bool pathGiven = settings.dandanplayPath.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const Text(
          '播放交给本机的弹弹play。指定了 dandanplay.exe 就走命令行 '
          '(一次能把整批集数交给它)；留空则用 ddplay: 专用链，由系统按注册好的'
          '协议拉起弹弹play —— 专用链一次只带得动一个文件，'
          '「播放全部」只会打开起播的那一集。',
          style: TextStyle(
            fontSize: 13,
            height: 1.7,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 14),
        _StatusRow(
          ready: ready,
          text: ready
              ? (executable != null
                    ? '已识别：$executable (命令行拉起)'
                    : '专用链已关联：$command')
              : (pathGiven
                    ? '指定的路径不存在，也没找到 ddplay: 专用链'
                    : '没找到弹弹play，请手动指定 dandanplay.exe 的路径'),
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const ValueKey<String>('dandanplay-path-input'),
                controller: _dandanplayController,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  hintText:
                      r'留空走 ddplay: 专用链，例如 C:\dandanplay-x64\dandanplay.exe',
                ),
                onSubmitted: state.player.setDandanplayPath,
              ),
            ),
            const SizedBox(width: 10),
            // 与 mpv 那一行同款三按钮：留空即「自动」走专用链。
            ControlSlot(
              child: OutlinedButton(
                onPressed: () async {
                  _dandanplayController.clear();
                  await state.player.setDandanplayPath('');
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
                  final String? picked = await pickDandanplayExecutable(
                    context,
                  );
                  if (picked == null || !context.mounted) {
                    return;
                  }
                  _dandanplayController.text = picked;
                  await state.player.setDandanplayPath(picked);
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
                onPressed: () =>
                    state.player.setDandanplayPath(_dandanplayController.text),
                child: const Text(
                  '应用',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const _ResumeNotice(),
      ],
    );
  }

  /// 系统默认那一档：没有任何旋钮，只有一句说明。
  Widget _systemSettings() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '播放时直接把视频文件交给系统：由 Windows 里注册的默认关联程序打开它，'
          '本程序不关心具体是哪一个播放器，也不给它传任何参数，一次只打开起播的'
          '那一集。文件类型没有关联的程序时，系统会自己告诉你。',
          style: TextStyle(
            fontSize: 13,
            height: 1.7,
            color: AppTheme.textSecondary,
          ),
        ),
        SizedBox(height: 14),
        _StatusRow(ready: true, text: '由系统的默认关联程序打开'),
        SizedBox(height: 14),
        _ResumeNotice(),
      ],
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

  Future<void> _verifyMpv(BuildContext context, AppState state) async {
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
    await _showVerifyDialog(
      context,
      title: 'mpv 检测结果',
      body: version == null
          ? '无法执行 $executable --version'
          : '$executable\n\n$version',
    );
  }

  /// 弹弹play 的「验证」：重新探一次，把两条路的现状一次说清。
  ///
  /// 探测结果平时只在换设置或启动时刷新，装完弹弹play 不想重启程序的话点这里 ——
  /// 探测走控制器那条注入的通道 (与启动时同一份实现)，界面不自己去翻注册表。
  Future<void> _verifyDandanplay(BuildContext context, AppState state) async {
    await state.player.detect();
    if (!context.mounted) {
      return;
    }
    final String path = state.config.settings.dandanplayPath.trim();
    final DandanplayProbe? probe = state.player.dandanplayProbe;
    final String? executable = probe?.executable;
    final String commandLine = path.isEmpty
        ? '未指定 dandanplay.exe，播放时走专用链'
        : (executable ?? '$path (路径不存在)');
    final String protocol = probe?.protocolCommand ?? '系统里没有注册 ddplay: 专用链';
    await _showVerifyDialog(
      context,
      title: '弹弹play 检测结果',
      body: '命令行方式：$commandLine\n\n专用链 (ddplay:)：$protocol',
    );
  }

  /// 与「关于」对话框同一版式：17 号标题 + 13 号正文 (可选中) + 「关闭」。
  Future<void> _showVerifyDialog(
    BuildContext context, {
    required String title,
    required String body,
  }) {
    return showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 17)),
        content: SelectableText(
          body,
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

/// 「续播位置只有 mpv 会留下」这条事实，弹弹play 与系统默认两档共用。
class _ResumeNotice extends StatelessWidget {
  const _ResumeNotice();

  @override
  Widget build(BuildContext context) {
    return const Text(
      '续播位置由 mpv 的续播记录给出；用这一档播放时，续播点退回本程序的播放记录。',
      style: TextStyle(
        fontSize: 11.5,
        height: 1.5,
        color: AppTheme.textSecondary,
      ),
    );
  }
}

/// 一行现状：左边一个「可用 / 不可用」图标，右边一句人话。
class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.ready, required this.text});

  final bool ready;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(
          ready ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
          size: 15,
          color: ready ? const Color(0xFF6FCF97) : AppTheme.accent,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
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
