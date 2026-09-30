import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/services/settings_store.dart';

void main() {
  late Directory dir;
  late SettingsStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('lmc_settings_');
    store = SettingsStore(overrideDirectory: dir);
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('没有配置文件时返回默认值', () async {
    final AppSettings settings = await store.load();
    expect(settings.libraries, isEmpty);
    expect(settings.mpvPath, '');
    expect(settings.sortMode, SortMode.titleAsc);
    expect(settings.recent, isEmpty);
  });

  test('配置能完整往返', () async {
    final AppSettings saved = AppSettings(
      libraries: const <LibraryConfig>[
        LibraryConfig(path: r'D:\资源\[03] 兴趣\动画'),
        LibraryConfig(path: r'D:\资源\[03] 兴趣\影视', customName: '影视', enabled: false),
      ],
      mpvPath: r'C:\ProgramData\chocolatey\lib\mpvio.install\tools\mpv.exe',
      sortMode: SortMode.yearDesc,
      hasCompletedFirstRun: true,
      recent: <RecentPlay>[
        RecentPlay(
          episodePath: r'D:\资源\动画\片名 [01].mkv',
          episodeLabel: '第 01 集',
          title: '片名',
          seriesKey: '2018|片名',
          playedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ),
      ],
    );
    await store.save(saved);

    final AppSettings loaded = await store.load();
    expect(loaded.libraries.length, 2);
    expect(loaded.libraries.first.path, r'D:\资源\[03] 兴趣\动画');
    expect(loaded.libraries[1].customName, '影视');
    expect(loaded.libraries[1].enabled, isFalse);
    expect(loaded.mpvPath, saved.mpvPath);
    expect(loaded.sortMode, SortMode.yearDesc);
    expect(loaded.hasCompletedFirstRun, isTrue);
    expect(loaded.recent.single.title, '片名');
    expect(loaded.recent.single.playedAt.millisecondsSinceEpoch, 1700000000000);
  });

  test('配置损坏时按默认值启动而不是抛异常', () async {
    await store.resolveFile().writeAsString('{ 这不是 JSON');
    final AppSettings settings = await store.load();
    expect(settings.libraries, isEmpty);
  });

  test('播放记录去重并把最新一条放在最前，且不无上限增长', () {
    AppSettings settings = const AppSettings();
    for (int i = 0; i < AppSettings.maxRecent + 5; i++) {
      settings = settings.withRecent(
        RecentPlay(
          episodePath: 'p$i',
          episodeLabel: '第 $i 集',
          title: 't',
          seriesKey: 'k',
          playedAt: DateTime.fromMillisecondsSinceEpoch(i),
        ),
      );
    }
    expect(settings.recent.length, AppSettings.maxRecent);
    expect(settings.recent.first.episodePath, 'p${AppSettings.maxRecent + 4}');

    // 重复播放同一集只保留最新一条。
    settings = settings.withRecent(
      RecentPlay(
        episodePath: 'p${AppSettings.maxRecent + 4}',
        episodeLabel: '第 1 集',
        title: 't',
        seriesKey: 'k',
        playedAt: DateTime.fromMillisecondsSinceEpoch(999),
      ),
    );
    expect(
      settings.recent.where((RecentPlay r) => r.episodePath == 'p${AppSettings.maxRecent + 4}').length,
      1,
    );
    expect(settings.recent.first.playedAt.millisecondsSinceEpoch, 999);
  });

  test('媒体库展示名优先用自定义名，否则取路径末段', () {
    expect(const LibraryConfig(path: r'D:\资源\[03] 兴趣\动画').displayName, '动画');
    expect(const LibraryConfig(path: r'D:\资源\动画\').displayName, '动画');
    expect(
      const LibraryConfig(path: r'D:\资源\[03] 兴趣\动画', customName: '番剧').displayName,
      '番剧',
    );
  });
}
