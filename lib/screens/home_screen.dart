import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'detail_screen.dart';
import 'home/home_bars.dart';
import 'home/home_top_bar.dart';
import 'home/poster_wall.dart';
import 'home/storage_permission_pane.dart';
import 'home/welcome_pane.dart';

/// 海报墙首页。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.of(context);
    _openPendingSeriesIfNeeded(context, state);

    if (state.booting) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              SizedBox(height: 18),
              Text(
                '正在加载配置. . .',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    final bool hasLibraries = state.library.hasLibraries;
    // 只求值一次：两次独立求值之间 mpv 可能正好写完 watch_later 条目，
    // 第二次拿到 null 就被下面的 `!` 解包崩掉 (顶栏这一行因此见过空断言)。
    final String? watchLaterNotice = state.player.watchLaterNotice;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const HomeTopBar(),
          if (!state.storage.granted) const StoragePermissionBar(),
          if (hasLibraries && state.library.libraries.length > 1)
            const LibraryBar(key: ValueKey<String>('library-bar')),
          if (state.library.scanning) const ScanBar(),
          if (state.library.scanError != null)
            NoticeBar(
              icon: Icons.error_outline_rounded,
              color: AppTheme.errorColor,
              message: state.library.scanError!,
            ),
          if (state.config.configNotice != null)
            NoticeBar(
              icon: Icons.warning_amber_rounded,
              color: AppTheme.accent,
              message: state.config.configNotice!,
            ),
          if (watchLaterNotice != null)
            NoticeBar(
              icon: Icons.watch_later_outlined,
              color: AppTheme.textSecondary,
              message: watchLaterNotice,
            ),
          if (state.storage.granted &&
              !state.library.scanning &&
              state.library.emptyWallHint != null)
            NoticeBar(
              icon: Icons.info_outline_rounded,
              color: AppTheme.textSecondary,
              message: state.library.emptyWallHint!,
            ),
          Expanded(
            child: !state.storage.granted
                ? const StoragePermissionPane()
                : (hasLibraries ? const PosterWall() : const WelcomePane()),
          ),
        ],
      ),
    );
  }

  /// 启动参数指定的作品要等扫描完成后才能定位，因此在首帧之后再跳转。
  void _openPendingSeriesIfNeeded(BuildContext context, AppState state) {
    if (state.booting ||
        state.library.scanning ||
        state.catalog.pendingOpenSeriesId == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final String? seriesId = state.catalog.consumePendingOpen();
      if (seriesId == null || !mounted) {
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DetailScreen(seriesId: seriesId),
        ),
      );
    });
  }
}
