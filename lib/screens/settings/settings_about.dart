import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'settings_panel.dart';

/// 设置页的「扫描规则」面板。
class AboutSection extends StatelessWidget {
  const AboutSection({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsPanel(
      title: '扫描规则',
      icon: Icons.info_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const _AboutLine(text: r'1. 从媒体库根目录开始递归遍历所有子文件夹。'),
          const _AboutLine(
            text:
                r'2. 某个目录下直接存在 Thumbs 文件夹时，该目录就是一个「海报入口」，'
                r'不再继续往里找。',
          ),
          const _AboutLine(
            text:
                r'3. 海报取该 Thumbs 文件夹里的 Cover 图片；没有 Cover 时退回 '
                r'folder / poster / thumb 等常见命名，再退回第一张图片。',
          ),
          const _AboutLine(
            text:
                r'4. 视频取入口目录下的视频文件，并在入口目录下再下探一层，'
                r'兼容 SP/、CD1/ 这类排布。',
          ),
          const _AboutLine(
            text:
                r'5. 若视频所在目录的子目录 (默认名为 Subs，可在「播放器」里改) '
                r'里存在外挂字幕，会作为 --sub-file-paths 传给 mpv；'
                r'不需要这个行为时把「自动读取子目录里的外挂字幕」关掉即可。',
          ),
          const _AboutLine(
            text:
                r'6. 元数据全部由目录名与文件名推断：目录名形如 '
                r'[1995.10] 标题 [制作组][压制组][规格][语言]，'
                r'完全不做刮削。',
          ),
          const SizedBox(height: 6),
          const _AboutLine(text: r'7. 同年同标题的多个入口会归并为同一部作品的多个版本。'),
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
