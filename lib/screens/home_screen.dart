import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'detail_screen.dart';
import 'home/home_bars.dart';
import 'home/home_top_bar.dart';
import 'home/poster_wall.dart';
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

    final bool hasLibraries = state.hasLibraries;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const HomeTopBar(),
          if (hasLibraries && state.libraries.length > 1)
            const LibraryBar(key: ValueKey<String>('library-bar')),
          if (state.scanning) const ScanBar(),
          if (state.scanError != null)
            NoticeBar(
              icon: Icons.error_outline_rounded,
              color: const Color(0xFFE06C75),
              message: state.scanError!,
            ),
          if (state.configNotice != null)
            NoticeBar(
              icon: Icons.warning_amber_rounded,
              color: AppTheme.accent,
              message: state.configNotice!,
            ),
          if (state.watchLaterNotice != null)
            NoticeBar(
              icon: Icons.watch_later_outlined,
              color: AppTheme.textSecondary,
              message: state.watchLaterNotice!,
            ),
          if (!state.scanning && state.emptyWallHint != null)
            NoticeBar(
              icon: Icons.info_outline_rounded,
              color: AppTheme.textSecondary,
              message: state.emptyWallHint!,
            ),
          Expanded(
            child: hasLibraries ? const PosterWall() : const WelcomePane(),
          ),
        ],
      ),
    );
  }

  /// 启动参数指定的作品要等扫描完成后才能定位，因此在首帧之后再跳转。
  void _openPendingSeriesIfNeeded(BuildContext context, AppState state) {
    if (state.booting || state.scanning || state.pendingOpenSeriesId == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final String? seriesId = state.consumePendingOpen();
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
