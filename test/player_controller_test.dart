import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_entry.dart';
import 'package:local_media_center/models/media_episode.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/services/dandanplay_launcher.dart';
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
    List<DandanplayProbe>? probeLog,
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
      dandanplayProbeHandler: () async {
        final DandanplayProbe result = probe ?? const DandanplayProbe();
        probeLog?.add(result);
        return result;
      },
      watchLater: later,
    );
    await player.detect();
    addTearDown(player.dispose);
    return (player: player, store: store);
  }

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

  test('弹弹 play 的程序路径由探测结果给出，且不落配置', () async {
    const DandanplayProbe detected = DandanplayProbe(
      executable: r'C:\dandanplay-x64\dandanplay.exe',
      protocolCommand: r'"C:\dandanplay-x64\dandanplay.exe" "%1"',
    );
    final List<DandanplayProbe> probed = <DandanplayProbe>[];
    final env = await makePlayer(
      settings: const AppSettings(playerKind: PlayerKind.dandanplay),
      probe: detected,
      probeLog: probed,
    );

    expect(env.player.dandanplayProbe!.executable, detected.executable);
    // 配置里没有「弹弹 play 路径」这一项：它是探测出来的，不是用户填的。
    expect(env.store.settings.toJson().containsKey('dandanplayPath'), isFalse);
    expect(probed.single.executable, detected.executable);
  });
}
