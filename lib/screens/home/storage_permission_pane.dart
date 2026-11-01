import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';

/// 没有「所有文件访问」权限时占住海报墙位置的引导面板。
///
/// 只靠顶部那条提示还不够：权限被撤销后扫描会静默拿到 0 个入口，墙上原本会写
/// 「没有找到任何海报入口」，看着像媒体库真的空了。这里把「先开权限」说清楚。
class StoragePermissionPane extends StatelessWidget {
  const StoragePermissionPane({super.key});

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.folder_off_rounded,
                size: 40,
                color: AppTheme.accent,
              ),
              const SizedBox(height: 14),
              const Text(
                '需要「所有文件访问」权限',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              const Text(
                '媒体库在共享存储里。Android 11 起要先开启「所有文件访问」，'
                '本程序才能扫描目录、把视频交给播放器。'
                '开启后返回应用会自动重新扫描。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: state.storage.request,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('去开启'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
