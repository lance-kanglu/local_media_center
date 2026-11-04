import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/media_episode.dart';
import '../models/player_kind.dart';
import 'android_player_launcher.dart';
import 'dandanplay_launcher.dart';
import 'mpv_launcher.dart';
import 'play_result.dart';
import 'shell_open.dart';
import 'system_player_launcher.dart';

// 播放 API 只有一个入口：谁要拉起播放器，连同请求与结果两个类型一起从这里拿。
export 'play_result.dart';

/// 一次播放请求：与播放器无关的「放哪些集」，加上各播放器自己的那几个旋钮。
///
/// 由 `PlayerController` 按当前选中的播放器装好后交给 [PlayerLauncher.play]；
/// 只有对应播放器读得懂的那几个字段，别的实现直接不看 (见各字段注释)。
@immutable
class PlayRequest {
  const PlayRequest({
    required this.kind,
    required this.episodes,
    this.executable = '',
    this.title,
    this.episodeTitle,
    this.subtitleDirs = const <String>[],
    this.fullscreen = false,
    this.watchLaterDir,
  });

  /// 交给哪个播放器，见 [PlayerKind]。
  final PlayerKind kind;

  /// 要播放的集数，顺序即播放列表顺序。
  final List<MediaEpisode> episodes;

  /// 选中播放器的可执行文件：mpv 是 mpv.exe，弹弹 play 留空表示走 `ddplay:`
  /// 专用链，交给系统打开时为空串。
  final String executable;

  /// 写进播放器标题的作品名 (只有 mpv 用得上)。
  final String? title;

  /// 单集播放时附加到标题后面的集数名 (只有 mpv 用得上)。
  final String? episodeTitle;

  /// 相对视频目录的字幕子目录名 (只有 mpv 用得上)。
  final List<String> subtitleDirs;

  /// 是否让播放器全屏 (只有 mpv 用得上)。
  final bool fullscreen;

  /// 交给 mpv 的续播记录目录 (只有 mpv 用得上)。
  final String? watchLaterDir;
}

/// 真正拉起播放器的动作，测试注入替身以便断言播放请求。
typedef PlayHandler = Future<PlayResult> Function(PlayRequest request);

/// 按选中的播放器把一次播放请求分发给对应的实现。
///
/// 这里只做三件与播放器无关的事：拦下「一集都没有」、把文件已不在的集数滤掉、
/// 按 [PlayRequest.kind] 转发。真正的参数组装在各播放器自己的文件里
/// (`mpv_launcher` / `dandanplay_launcher` / `android_player_launcher` /
/// `system_player_launcher`)。
class PlayerLauncher {
  const PlayerLauncher._();

  /// 播放 [request]。
  ///
  /// [open] 是把文件或专用链交给系统的动作，只在「弹弹 play 走专用链」与「交给系统
  /// 打开」两条路上用得到；[openInPackage] 是 Android 上指定包名打开的动作，只有
  /// Android 上那三个包名播放器用得到。两者留成参数都是为了单测能注入替身 (真实
  /// 调用会弹出播放窗口)。
  static Future<PlayResult> play(
    PlayRequest request, {
    ShellOpenHandler? open,
    AndroidPlayerOpenHandler? openInPackage,
  }) async {
    if (request.episodes.isEmpty) {
      return const PlayResult.failure('没有可播放的视频文件');
    }

    // 逐集确认文件还在，几十上百次 stat 并发发出，不阻塞 UI 线程。
    final List<bool> present = await Future.wait(<Future<bool>>[
      for (final MediaEpisode episode in request.episodes)
        File(episode.path).exists(),
    ]);
    final List<String> paths = <String>[
      for (int i = 0; i < request.episodes.length; i++)
        if (present[i]) request.episodes[i].path,
    ];
    if (paths.isEmpty) {
      return const PlayResult.failure('视频文件已不存在，请重新扫描媒体库');
    }

    switch (request.kind) {
      case PlayerKind.mpv:
        return MpvLauncher.launch(
          MpvPlayRequest(
            executable: request.executable,
            title: request.title,
            episodeTitle: request.episodeTitle,
            subtitleDirs: request.subtitleDirs,
            fullscreen: request.fullscreen,
            watchLaterDir: request.watchLaterDir,
          ),
          paths,
        );
      case PlayerKind.dandanplay:
        return DandanplayLauncher.launch(request.executable, paths, open: open);
      case PlayerKind.dandanplayAndroid:
        return AndroidPlayerLauncher.launch(
          dandanplayAndroidPlayer,
          paths,
          open: openInPackage,
        );
      case PlayerKind.mxPlayerPro:
        return AndroidPlayerLauncher.launch(
          mxPlayerPlayer,
          paths,
          open: openInPackage,
        );
      case PlayerKind.vlcAndroid:
        return AndroidPlayerLauncher.launch(
          vlcPlayer,
          paths,
          open: openInPackage,
        );
      case PlayerKind.system:
        return SystemPlayerLauncher.launch(paths, open: open);
    }
  }
}
