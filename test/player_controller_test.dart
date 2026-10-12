import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/services/dandanplay_launcher.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/services/watch_later_store.dart';
import 'package:local_media_center/state/player_controller.dart';
import 'package:local_media_center/state/settings_controller.dart';

import 'test_helpers.dart';

/// 播放调度：换播放器要重新探测、没就绪时要拦住、请求里带上正确的可执行文件。
///
/// 这里直接驱动 [PlayerController] (不经过界面)：探测与播放都是注入的替身，
/// 不碰真实进程，也不碰 `%APPDATA%` 下的真实续播记录。
void main() {
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('lmc_player_controller_');
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  String videoFile(String name) {
    final File file = File('${sandbox.path}${Platform.pathSeparator}$name');
    file.writeAsStringSync('x');
    return file.path;
  }

  MediaEpisode episodeOf(String path) => MediaEpisode(
    path: path,
    fileName: path.split(Platform.pathSeparator).last,
    displayName: path.split(Platform.pathSeparator).last,
    number: '01',
    numberValue: 1,
  );

  MediaSeries seriesOf(List<MediaEpisode> episodes) => MediaSeries(
    key: '2018|片名',
    versions: <MediaEntry>[
      MediaEntry(
        dirPath: sandbox.path,
        meta: const MediaMeta(folderName: '片名', title: '片名'),
        episodes: episodes,
      ),
    ],
  );

  /// 造一套控制器：配置走内存替身，探测与播放都是替身。
  Future<({PlayerController player, InMemorySettingsStore store})> makePlayer({
    AppSettings settings = const AppSettings(),
    String? mpvExecutable = r'C:\fake\mpv.exe',
    DandanplayProbe? probe,
    List<PlayRequest>? playLog,
    List<String>? probeLog,
  }) async {
    final InMemorySettingsStore store = InMemorySettingsStore(settings);
    final SettingsController config = SettingsController(store: store);
    await config.load();
    final WatchLaterStore later = WatchLaterStore(
      settingsStore: SettingsStore(overrideDirectory: sandbox),
    );
    final PlayerController player = PlayerController(
      config,
      playHandler: (PlayRequest request) async {
        playLog?.add(request);
        return PlayResult.success(request.executable, request.episodes.length);
      },
      detectHandler: (String preferred) async => mpvExecutable,
      consoleCheckHandler: (String path) async => false,
      dandanplayProbeHandler: (String preferred) async {
        probeLog?.add(preferred);
        return probe ?? const DandanplayProbe();
      },
      watchLater: later,
    );
    await player.detect();
    addTearDown(player.dispose);
    return (player: player, store: store);
  }

  test('播放记录记实际起播的那一集，不是被滤掉的第一集', () async {
    final String first = videoFile('片名 [01].mp4');
    final String second = videoFile('片名 [02].mp4');
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(),
    );
    final SettingsController config = SettingsController(store: store);
    await config.load();
    final PlayerController player = PlayerController(
      config,
      // 模拟 PlayerLauncher 的过滤行为：第一集的文件不在，实际只交出去第二集。
      playHandler: (PlayRequest request) async => PlayResult.success(
        request.executable,
        1,
        firstPlayedPath: request.episodes[1].path,
      ),
      detectHandler: (String preferred) async => r'C:ake\mpv.exe',
      consoleCheckHandler: (String path) async => false,
      watchLater: WatchLaterStore(
        settingsStore: SettingsStore(overrideDirectory: sandbox),
      ),
    );
    await player.detect();
    addTearDown(player.dispose);

    final List<MediaEpisode> episodes = <MediaEpisode>[
      episodeOf(first),
      episodeOf(second),
    ];
    await player.play(seriesOf(episodes), episodes);

    final RecentPlay recent = config.settings.recent.single;
    expect(recent.episodePath, second);
    expect(recent.episodeLabel, episodes[1].label);
  });

  test('默认播放器是 mpv，探测到的路径进了播放请求', () async {
    final String path = videoFile('片名 [01].mp4');
    final List<PlayRequest> played = <PlayRequest>[];
    final env = await makePlayer(playLog: played);

    expect(env.player.kind, PlayerKind.mpv);
    expect(env.player.ready, isTrue);
    expect(env.player.statusText, contains(r'C:\fake\mpv.exe'));

    final PlayResult result = await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(path)]),
      <MediaEpisode>[episodeOf(path)],
      episodeLabel: '第 01 集',
    );

    expect(result.ok, isTrue);
    expect(played.single.kind, PlayerKind.mpv);
    expect(played.single.executable, r'C:\fake\mpv.exe');
    expect(played.single.title, '片名');
    expect(played.single.episodeTitle, '第 01 集');
    // 续播目录交给 mpv 写：它指在应用数据目录下 (这里换成了测试沙箱)。
    expect(played.single.watchLaterDir, contains(sandbox.path));
  });

  test('mpv 没找到时拦住播放并给一句人话', () async {
    final String path = videoFile('片名 [01].mp4');
    final List<PlayRequest> played = <PlayRequest>[];
    final env = await makePlayer(mpvExecutable: null, playLog: played);

    expect(env.player.ready, isFalse);
    final PlayResult result = await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(path)]),
      <MediaEpisode>[episodeOf(path)],
    );

    expect(result.ok, isFalse);
    expect(result.message, contains('未找到 mpv'));
    expect(played, isEmpty, reason: '没就绪就不该去调播放');
  });

  test('切到弹弹 play 会重新探测，并用探测到的 dandanplay.exe', () async {
    final String path = videoFile('片名 [01].mp4');
    final List<PlayRequest> played = <PlayRequest>[];
    final env = await makePlayer(
      probe: const DandanplayProbe(
        executable: r'C:\dandanplay-x64\dandanplay.exe',
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
      playLog: played,
    );

    await env.player.setPlayerKind(PlayerKind.dandanplay);

    expect(env.player.kind, PlayerKind.dandanplay);
    expect(env.player.ready, isTrue);
    expect(
      env.player.statusText,
      contains(r'C:\dandanplay-x64\dandanplay.exe'),
    );
    expect(env.store.settings.playerKind, PlayerKind.dandanplay);
    // 换播放器后 mpv 那边的探测结果不该再挂着。
    expect(env.player.mpvExecutable, isNull);

    await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(path)]),
      <MediaEpisode>[episodeOf(path)],
    );
    expect(played.single.kind, PlayerKind.dandanplay);
    expect(played.single.executable, r'C:\dandanplay-x64\dandanplay.exe');
  });

  test('弹弹 play 只查到专用链时也能播，可执行文件留空', () async {
    final String path = videoFile('片名 [01].mp4');
    final List<PlayRequest> played = <PlayRequest>[];
    final env = await makePlayer(
      probe: const DandanplayProbe(
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
      playLog: played,
    );

    await env.player.setPlayerKind(PlayerKind.dandanplay);

    expect(env.player.ready, isTrue);
    expect(env.player.statusText, contains('解析不出程序路径'));

    await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(path)]),
      <MediaEpisode>[episodeOf(path)],
    );
    expect(played.single.executable, isEmpty, reason: '留空即走专用链');
  });

  test('弹弹 play 两条路都探不到时拦住播放', () async {
    final String path = videoFile('片名 [01].mp4');
    final List<PlayRequest> played = <PlayRequest>[];
    final env = await makePlayer(playLog: played);

    await env.player.setPlayerKind(PlayerKind.dandanplay);

    expect(env.player.ready, isFalse);
    final PlayResult result = await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(path)]),
      <MediaEpisode>[episodeOf(path)],
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('没找到弹弹 play'));
    expect(played, isEmpty);
  });

  test('切到系统默认：不需要探测，请求里没有可执行文件', () async {
    final String path = videoFile('片名 [01].mp4');
    final List<PlayRequest> played = <PlayRequest>[];
    final env = await makePlayer(playLog: played);

    await env.player.setPlayerKind(PlayerKind.system);

    expect(env.player.kind, PlayerKind.system);
    expect(env.player.ready, isTrue, reason: '有没有关联程序是系统的事');
    expect(env.player.statusText, contains('交给系统'));

    final PlayResult result = await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(path)]),
      <MediaEpisode>[episodeOf(path)],
    );
    expect(result.ok, isTrue);
    expect(played.single.kind, PlayerKind.system);
    expect(played.single.executable, isEmpty);
    // 交给系统播放同样写播放记录：续播退回它时要用。
    expect(env.player.recentPlays.single.seriesKey, '2018|片名');
  });

  test('弹弹 play 的路径留空时按注册项自动识别', () async {
    final List<String> probed = <String>[];
    final env = await makePlayer(
      settings: const AppSettings(playerKind: PlayerKind.dandanplay),
      probe: const DandanplayProbe(
        executable: r'C:\dandanplay-x64\dandanplay.exe',
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
      probeLog: probed,
    );

    expect(
      env.player.dandanplayProbe!.executable,
      r'C:\dandanplay-x64\dandanplay.exe',
    );
    // 探测动作拿到的是配置里那条路径 (留空 = 交给自动识别)。
    expect(probed.single, isEmpty);
  });

  test('手动指定了另一个版本时，探测拿到的就是那条路径', () async {
    const String other = r'D:\另一个版本\dandanplay.exe';
    final List<String> probed = <String>[];
    final env = await makePlayer(
      settings: const AppSettings(
        playerKind: PlayerKind.dandanplay,
        dandanplayPath: other,
      ),
      probe: const DandanplayProbe(
        preferredPath: other,
        executable: other,
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
      probeLog: probed,
    );

    expect(env.player.dandanplayProbe!.executable, other);
    expect(probed.single, other);
    // 手动指定也落盘，下次启动还用它。
    expect(env.store.settings.dandanplayPath, other);
  });

  test('手动指定的路径不存在时不给播，点「自动」就能回到注册项里的程序', () async {
    const String typo = r'D:\写错了\dandanplay.exe';
    final env = await makePlayer(
      settings: const AppSettings(
        playerKind: PlayerKind.dandanplay,
        dandanplayPath: typo,
      ),
      probe: const DandanplayProbe(
        preferredPath: typo,
        protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
      ),
    );

    expect(env.player.ready, isFalse, reason: '填错了不悄悄换回注册项里那个');
    final PlayResult result = await env.player.play(
      seriesOf(<MediaEpisode>[episodeOf(videoFile('片名 [01].mp4'))]),
      <MediaEpisode>[episodeOf(videoFile('片名 [02].mp4'))],
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('指定的 dandanplay.exe 不存在'));

    await env.player.setDandanplayPath('');
    expect(env.store.settings.dandanplayPath, isEmpty);
  });

  /// 探测与控制台检查都可挂住的控制器：用来制造「两轮探测交错」。
  Future<PlayerController> makeRacingPlayer({
    required MpvDetectHandler detectHandler,
    required MpvConsoleCheckHandler consoleCheckHandler,
  }) async {
    final InMemorySettingsStore store = InMemorySettingsStore(
      const AppSettings(mpvPath: r'C:\旧的\mpv.exe'),
    );
    final SettingsController config = SettingsController(store: store);
    await config.load();
    final PlayerController player = PlayerController(
      config,
      playHandler: (PlayRequest request) async =>
          PlayResult.success(request.executable, 1),
      detectHandler: detectHandler,
      consoleCheckHandler: consoleCheckHandler,
      watchLater: WatchLaterStore(
        settingsStore: SettingsStore(overrideDirectory: sandbox),
      ),
    );
    addTearDown(player.dispose);
    return player;
  }

  test('快速切换播放器时，过期的探测结果不覆盖新结果', () async {
    final Completer<String?> slow = Completer<String?>();
    int calls = 0;
    final PlayerController player = await makeRacingPlayer(
      // 第一轮探测挂住，第二轮立刻回新路径 —— 用户连切两下就是这个形态。
      detectHandler: (String preferred) async =>
          ++calls == 1 ? await slow.future : r'C:\新的\mpv.exe',
      consoleCheckHandler: (String path) async => false,
    );

    final Future<void> first = player.detect();
    final Future<void> second = player.detect();
    await second;
    expect(player.mpvExecutable, r'C:\新的\mpv.exe');

    // 过期的那一轮这时才回来：丢掉，不许把旧路径盖上去。
    slow.complete(r'C:\旧的\mpv.exe');
    await first;
    expect(player.mpvExecutable, r'C:\新的\mpv.exe');
  });

  test('过期那轮的控制台检查结论同样丢掉', () async {
    final Completer<bool> slow = Completer<bool>();
    int pathCalls = 0;
    int consoleCalls = 0;
    final PlayerController player = await makeRacingPlayer(
      detectHandler: (String preferred) async =>
          ++pathCalls == 1 ? r'C:\旧的\mpv.exe' : r'C:\新的\mpv.exe',
      // 第一轮的控制台检查挂住，第二轮这时候才开始。
      consoleCheckHandler: (String path) async =>
          ++consoleCalls == 1 ? await slow.future : false,
    );

    final Future<void> first = player.detect();
    // 让第一轮先走到「控制台检查」并挂在那儿。
    await Future<void>.delayed(Duration.zero);
    expect(player.mpvExecutable, r'C:\旧的\mpv.exe');

    final Future<void> second = player.detect();
    await second;
    expect(player.mpvExecutable, r'C:\新的\mpv.exe');
    expect(player.mpvIsConsoleBuild, isFalse);

    // 过期那轮的控制台结论这时才回来：丢掉，别把旧结论盖上去。
    slow.complete(true);
    await first;
    expect(player.mpvExecutable, r'C:\新的\mpv.exe');
    expect(player.mpvIsConsoleBuild, isFalse);
  });
}
