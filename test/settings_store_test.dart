import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/home_stat.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/naming_rules.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
import 'package:local_media_center/models/watched_mark.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/settings_controller.dart';

/// 读取挂在一个 Future 上的配置仓库：用来把「读着读着控制器被销毁」摆到台面上。
class _PendingLoadStore extends SettingsStore {
  _PendingLoadStore(this.pending);

  final Future<SettingsLoadResult> pending;

  @override
  Future<SettingsLoadResult> load() => pending;
}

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

  test('配置读回来时控制器已销毁：不再通知 (也不炸)', () async {
    // 退出应用 / 测试 teardown 时读配置还在路上是常态：对已销毁的
    // ChangeNotifier 通知会触发 debug 断言。
    final Completer<SettingsLoadResult> pending =
        Completer<SettingsLoadResult>();
    final SettingsController controller = SettingsController(
      store: _PendingLoadStore(pending.future),
    );
    final Future<void> loading = controller.load();
    controller.dispose();
    pending.complete(const SettingsLoadResult(settings: AppSettings()));

    await expectLater(loading, completes);
  });

  group('配置目录的解析 (resolveAppDataDirectory)', () {
    tearDown(() => debugSetEnvironment(null));

    test('APPDATA 优先，落到 local_media_center 子目录', () {
      debugSetEnvironment(<String, String>{
        'APPDATA': r'C:\Users\U\AppData\Roaming',
      });
      expect(
        resolveAppDataDirectory().path,
        '${r'C:\Users\U\AppData\Roaming'}${Platform.pathSeparator}'
        'local_media_center',
      );
    });

    test('没有 APPDATA 时用 XDG_CONFIG_HOME', () {
      debugSetEnvironment(<String, String>{
        'XDG_CONFIG_HOME': '/home/u/.config',
      });
      expect(
        resolveAppDataDirectory().path,
        '/home/u/.config${Platform.pathSeparator}local_media_center',
      );
    });

    test('两个都没有时退回用户主目录下的隐藏目录', () {
      debugSetEnvironment(<String, String>{'USERPROFILE': r'C:\Users\U'});
      expect(
        resolveAppDataDirectory().path,
        '${r'C:\Users\U'}${Platform.pathSeparator}.local_media_center',
      );
    });

    test('空串当作没设，环境变量全空时退回临时目录', () {
      // 空串若被当成有效路径，配置会落到当前盘根目录下，重启后用户找不到。
      debugSetEnvironment(<String, String>{
        'APPDATA': '   ',
        'XDG_CONFIG_HOME': '',
        'USERPROFILE': ' ',
        'HOME': '',
      });
      expect(resolveAppDataDirectory().path, Directory.systemTemp.path);
    });
  });

  test('没有配置文件时返回默认值，且不给任何告警', () async {
    final SettingsLoadResult result = await store.load();
    expect(result.settings.libraries, isEmpty);
    expect(result.settings.mpvPath, '');
    expect(result.settings.sortMode, SortMode.titleAsc);
    expect(result.settings.activeLibraryPath, isEmpty);
    expect(result.settings.recent, isEmpty);
    // mpv 相关选项的默认值：不全屏、自动读取字幕子目录、目录名 Subs。
    expect(result.settings.mpvFullscreen, isFalse);
    expect(result.settings.autoLoadSubtitles, isTrue);
    expect(result.settings.subtitleFolderName, 'Subs');
    // 播放器默认还是 mpv：升级前播放一律交给它，多出来的字段不该换掉用户正在用的播放器。
    expect(result.settings.playerKind, PlayerKind.mpv);
    // 弹弹 play 的路径默认留空 = 按专用链注册项自动识别。
    expect(result.settings.dandanplayPath, '');
    // 首页统计默认四项全显示 (隐去集合为空)，旧配置读出来也是这个状态。
    expect(result.settings.hiddenHomeStats, isEmpty);
    // 长按提示默认没弹过：升级/首次启动后进详情页会提示一次。
    expect(result.settings.watchedHintShown, isFalse);
    expect(result.hasNotice, isFalse);
  });

  test('配置能完整往返', () async {
    final AppSettings saved = AppSettings(
      libraries: const <LibraryConfig>[
        LibraryConfig(path: r'D:\资源\[03] 兴趣\动画'),
        LibraryConfig(
          path: r'D:\资源\[03] 兴趣\影视',
          customName: '影视',
          enabled: false,
        ),
      ],
      playerKind: PlayerKind.dandanplay,
      mpvPath: r'C:\ProgramData\chocolatey\lib\mpvio.install\tools\mpv.exe',
      mpvFullscreen: true,
      autoLoadSubtitles: false,
      subtitleFolderName: 'Subtitles',
      dandanplayPath: r'D:\另一个版本\dandanplay.exe',
      sortMode: SortMode.yearDesc,
      activeLibraryPath: r'D:\资源\[03] 兴趣\影视',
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
      tagKnowledge: const TagKnowledge(
        groups: <String>['Mabors-Raws'],
        studios: <String>['8bit'],
        directors: <String>['新海诚'],
        actors: <String>['花泽香菜'],
        others: <String>['其他组'],
      ),
      favorites: <String>['2018|片名', '2019|别的片'],
      watched: <WatchedMark>[
        WatchedMark(
          hash: 'af63fc4c860222ec',
          markedAt: DateTime.fromMillisecondsSinceEpoch(1712345678000),
          label: '片名 · 第 01 集',
        ),
      ],
      hiddenHomeStats: const <HomeStat>{
        HomeStat.scanElapsed,
        HomeStat.newEntries,
      },
      watchedHintShown: true,
    );
    await store.save(saved);

    final AppSettings loaded = (await store.load()).settings;
    expect(loaded.libraries.length, 2);
    expect(loaded.libraries.first.path, r'D:\资源\[03] 兴趣\动画');
    expect(loaded.libraries[1].customName, '影视');
    expect(loaded.libraries[1].enabled, isFalse);
    expect(loaded.mpvPath, saved.mpvPath);
    expect(loaded.mpvFullscreen, isTrue);
    expect(loaded.autoLoadSubtitles, isFalse);
    expect(loaded.subtitleFolderName, 'Subtitles');
    expect(loaded.playerKind, PlayerKind.dandanplay);
    expect(loaded.dandanplayPath, r'D:\另一个版本\dandanplay.exe');
    expect(loaded.sortMode, SortMode.yearDesc);
    // 上次选中的媒体库跟着配置走，空串表示「全部媒体库」。
    expect(loaded.activeLibraryPath, r'D:\资源\[03] 兴趣\影视');
    expect(loaded.hasCompletedFirstRun, isTrue);
    expect(loaded.recent.single.title, '片名');
    expect(loaded.recent.single.playedAt.millisecondsSinceEpoch, 1700000000000);
    expect(loaded.tagKnowledge.groups, <String>['Mabors-Raws']);
    expect(loaded.tagKnowledge.studios, <String>['8bit']);
    expect(loaded.tagKnowledge.directors, <String>['新海诚']);
    expect(loaded.tagKnowledge.actors, <String>['花泽香菜']);
    expect(loaded.tagKnowledge.others, <String>['其他组']);
    expect(loaded.favorites, <String>['2018|片名', '2019|别的片']);
    // 已看完标记的身份是视频文件的取样指纹，落在配置里。
    expect(loaded.watched, hasLength(1));
    expect(loaded.watched.single.hash, 'af63fc4c860222ec');
    expect(
      loaded.watched.single.markedAt.millisecondsSinceEpoch,
      1712345678000,
    );
    expect(loaded.watched.single.label, '片名 · 第 01 集');
    // 首页统计的显隐一起往返：这里隐去的是「扫描用时」与「新增入口」两项。
    expect(
      loaded.hiddenHomeStats,
      unorderedEquals(<HomeStat>[HomeStat.scanElapsed, HomeStat.newEntries]),
    );
    // 一次性提示的记账也随配置走。
    expect(loaded.watchedHintShown, isTrue);
  });

  test('首页统计全部隐藏时读回来仍是全部隐藏，不会回落到全显示', () async {
    await store.save(
      const AppSettings(
        hiddenHomeStats: <HomeStat>{
          HomeStat.series,
          HomeStat.entries,
          HomeStat.scanElapsed,
          HomeStat.newEntries,
        },
      ),
    );

    final AppSettings loaded = (await store.load()).settings;
    // 空集合是「全显示」，所以全部隐藏必须是四个名字都在，不能被当成「没配置」。
    expect(loaded.hiddenHomeStats, unorderedEquals(HomeStat.values));
  });

  test('旧配置没有首页统计的键时四项全显示，未知项被忽略', () {
    // 版本 9 的配置里没有这个键：升级后不该凭空少掉任何一项。
    final AppSettings legacy = AppSettings.fromJson(<String, dynamic>{
      'version': 9,
    });
    expect(legacy.hiddenHomeStats, isEmpty);

    // 手改配置写进未知项 / 非字符串时只收下当前枚举里有的那个。
    final AppSettings edited = AppSettings.fromJson(<String, dynamic>{
      'version': 10,
      'hiddenHomeStats': <Object?>['series', 'nonsense', 42],
    });
    expect(edited.hiddenHomeStats, <HomeStat>{HomeStat.series});
  });

  test('字幕文件夹名剔除路径与列表分隔符，清空后退回默认名', () {
    expect(AppSettings.normalizeSubtitleFolderName('  Subs  '), 'Subs');
    // 反斜杠、正斜杠、冒号与分号都会毁掉 --sub-file-paths，一并清掉。
    expect(AppSettings.normalizeSubtitleFolderName(r'Sub\s/Subs'), 'SubsSubs');
    expect(AppSettings.normalizeSubtitleFolderName('Subs;Other'), 'SubsOther');
    expect(AppSettings.normalizeSubtitleFolderName(r'  ::\/  '), 'Subs');
    expect(AppSettings.normalizeSubtitleFolderName(''), 'Subs');
    // 中文与空格是合法目录名，保持原样。
    expect(AppSettings.normalizeSubtitleFolderName(' 外挂字幕 '), '外挂字幕');
  });

  test('配置里没有 mpv 选项键 (旧版配置) 时用默认值', () async {
    final Map<String, dynamic> legacy = <String, dynamic>{
      'version': 2,
      'libraries': <Object?>[],
      'mpvPath': r'C:\tools\mpv.exe',
      'recent': <Object?>[],
      'sortMode': 'titleAsc',
      'hasCompletedFirstRun': true,
    };
    await store.resolveFile().writeAsString(jsonEncode(legacy));

    final AppSettings loaded = (await store.load()).settings;
    expect(loaded.mpvPath, r'C:\tools\mpv.exe');
    expect(loaded.mpvFullscreen, isFalse);
    expect(loaded.autoLoadSubtitles, isTrue);
    expect(loaded.subtitleFolderName, 'Subs');
    // 旧版配置里没有「上次选中的媒体库」这个键，按「全部媒体库」处理。
    expect(loaded.activeLibraryPath, isEmpty);
    // 也没有「用哪个播放器」与「弹弹 play 路径」这两个键：播放器退回 mpv，
    // 路径留空 (也就是按专用链注册项自动识别)。
    expect(loaded.playerKind, PlayerKind.mpv);
    expect(loaded.dandanplayPath, isEmpty);
  });

  test('配置里的播放器名字认不出时退回 mpv', () {
    expect(PlayerKind.fromName('dandanplay'), PlayerKind.dandanplay);
    expect(PlayerKind.fromName('system'), PlayerKind.system);
    expect(PlayerKind.fromName('vlc'), PlayerKind.mpv);
    expect(PlayerKind.fromName(null), PlayerKind.mpv);
  });

  test('标量字段类型写坏按「当没有这个键」处理，不拖垮整份配置', () {
    // 手改 config.json 是真实场景：bool 写成字符串、正则写成数字。此前的裸 `as`
    // 强转会把 TypeError 一路抛到「配置损坏」，其余设置全部陪葬。
    final AppSettings settings = AppSettings.fromJson(<String, dynamic>{
      'version': 7,
      'mpvPath': 42,
      'mpvFullscreen': 'yes',
      'autoLoadSubtitles': 1,
      'subtitleFolderName': true,
      'playerKind': 7,
      'dandanplayPath': <String>['x'],
      'activeLibraryPath': false,
      'hasCompletedFirstRun': 'true',
      // 字段类型坏了但别的字段还是好的：好的那些一个都不许丢。
      'namingRules': <String, Object?>{
        'premiere': 123,
        'episodeNumber': r'^(\d+)',
        'episodeNoise': false,
      },
      'libraries': <Object?>[
        <String, Object?>{'path': 17, 'enabled': 'no'},
        <String, Object?>{'path': r'D:\媒体', 'enabled': true},
      ],
    });

    // 坏字段各自回落默认；好字段原样保留。
    expect(settings.mpvPath, '');
    expect(settings.mpvFullscreen, isFalse);
    expect(settings.autoLoadSubtitles, isTrue);
    expect(settings.subtitleFolderName, AppSettings.defaultSubtitleFolderName);
    expect(settings.playerKind, PlayerKind.mpv);
    expect(settings.dandanplayPath, '');
    expect(settings.activeLibraryPath, '');
    expect(settings.hasCompletedFirstRun, isFalse);
    expect(
      settings.namingRules.premierePattern,
      NamingRules.defaultPremierePattern,
    );
    expect(settings.namingRules.episodeNumberPattern, r'^(\d+)');
    expect(
      settings.namingRules.episodeNoisePattern,
      NamingRules.defaultEpisodeNoisePattern,
    );
    // 类型坏掉的媒体库条目被丢掉，好的那条留下。
    expect(settings.libraries, hasLength(1));
    expect(settings.libraries.single.path, r'D:\媒体');
    expect(settings.libraries.single.enabled, isTrue);
  });

  test('版本号写成字符串不拖垮整份配置', () async {
    // 版本号是唯一还在裸 `as num?` 的标量：`"11"` 抛出的 TypeError 会被
    // `_read` 当成「文件损坏」，媒体库 / 收藏 / 已看完全部陪葬。
    final File file = store.resolveFile();
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      jsonEncode(<String, dynamic>{
        'version': '11',
        'favorites': <String>['2018|片名'],
        'libraries': <Object?>[
          <String, Object?>{'path': r'D:\媒体', 'enabled': true},
        ],
      }),
    );

    final SettingsLoadResult result = await store.load();

    expect(result.fellBackToDefaults, isFalse, reason: '一个字段写坏不该整份判损坏');
    expect(result.recoveredFromBackup, isFalse);
    expect(result.settings.favorites, <String>['2018|片名']);
    expect(result.settings.libraries.single.path, r'D:\媒体');
  });

  test('收藏名单清洗空串与重复项，旧版配置读到空表', () async {
    final AppSettings cleaned = AppSettings.fromJson(<String, dynamic>{
      'version': 7,
      'favorites': <Object?>['2018|片名', '', '2018|片名', 42, '2019|别的片'],
    });
    expect(cleaned.favorites, <String>['2018|片名', '2019|别的片']);

    final Map<String, dynamic> legacy = <String, dynamic>{
      'version': 6,
      'libraries': <Object?>[],
      'recent': <Object?>[],
    };
    await store.resolveFile().writeAsString(jsonEncode(legacy));
    expect((await store.load()).settings.favorites, isEmpty);
  });

  test('已看完标记清洗空指纹与重复指纹，旧版配置读到空表', () async {
    final AppSettings cleaned = AppSettings.fromJson(<String, dynamic>{
      'version': 8,
      'watched': <Object?>[
        <String, Object?>{
          'hash': 'aaaa',
          'markedAt': 1,
          'label': '片名 · 第 01 集',
        },
        <String, Object?>{'hash': '', 'markedAt': 2},
        <String, Object?>{'hash': 'aaaa', 'markedAt': 3},
        <String, Object?>{'hash': 'bbbb', 'markedAt': 4},
        'not a map',
      ],
    });
    // 指纹是身份：空指纹丢掉，重复指纹只留第一条。
    expect(cleaned.watched, hasLength(2));
    expect(cleaned.watched.first.hash, 'aaaa');
    expect(cleaned.watched.first.label, '片名 · 第 01 集');
    expect(cleaned.watched[1].hash, 'bbbb');

    final Map<String, dynamic> legacy = <String, dynamic>{
      'version': 7,
      'libraries': <Object?>[],
      'recent': <Object?>[],
    };
    await store.resolveFile().writeAsString(jsonEncode(legacy));
    expect((await store.load()).settings.watched, isEmpty);
  });

  test('配置里没有 tagKnowledge 键 (旧版配置) 时名单为空', () async {
    final Map<String, dynamic> legacy = <String, dynamic>{
      'version': 1,
      'libraries': <Object?>[],
      'mpvPath': '',
      'recent': <Object?>[],
      'sortMode': 'titleAsc',
      'hasCompletedFirstRun': true,
    };
    await store.resolveFile().writeAsString(jsonEncode(legacy));

    final AppSettings loaded = (await store.load()).settings;
    expect(loaded.hasCompletedFirstRun, isTrue);
    expect(loaded.tagKnowledge.groups, isEmpty);
    expect(loaded.tagKnowledge.studios, isEmpty);
  });

  test('升级到配置版本 4 时丢掉旧版写进去的内置名单', () async {
    // 旧版配置里的名单是程序自己写进去的 (默认名单或用户改过的默认名单)，
    // 不是用户一条条归的类，所以整份丢掉，改由用户在设置页里现归。
    final Map<String, dynamic> legacy = <String, dynamic>{
      'version': 3,
      'libraries': <Object?>[],
      'mpvPath': '',
      'recent': <Object?>[],
      'sortMode': 'titleAsc',
      'hasCompletedFirstRun': true,
      'tagKnowledge': <String, dynamic>{
        'groups': <String>['VCB-Studio', 'LoliHouse'],
        'studios': <String>['TRIGGER'],
      },
    };
    await store.resolveFile().writeAsString(jsonEncode(legacy));

    final SettingsLoadResult result = await store.load();
    expect(result.settings.tagKnowledge.groups, isEmpty);
    expect(result.settings.tagKnowledge.studios, isEmpty);
    // 丢掉了名单就要说一声，否则用户会以为标签分类坏了。
    expect(result.tagKnowledgeReset, isTrue);
    expect(result.hasNotice, isTrue);
    expect(result.notice, contains('不再内置标签名单'));
  });

  test('版本 4 的配置不会报告「丢掉了旧名单」', () async {
    await store.save(
      const AppSettings().copyWith(
        tagKnowledge: const TagKnowledge(groups: <String>['VCB-Studio']),
      ),
    );

    final SettingsLoadResult result = await store.load();
    expect(result.settings.tagKnowledge.groups, <String>['VCB-Studio']);
    expect(result.tagKnowledgeReset, isFalse);
    expect(result.hasNotice, isFalse);
  });

  test('配置损坏时按默认值启动，并把损坏暴露给调用方而不是静默吞掉', () async {
    await store.resolveFile().writeAsString('{ 这不是 JSON');
    final SettingsLoadResult result = await store.load();
    expect(result.settings.libraries, isEmpty);
    expect(result.fellBackToDefaults, isTrue);
    expect(result.hasNotice, isTrue);
  });

  test('保存是原子的：不留临时文件，旧配置自动备份', () async {
    final AppSettings first = const AppSettings().copyWith(
      mpvPath: r'C:\a\mpv.exe',
    );
    final AppSettings second = const AppSettings().copyWith(
      mpvPath: r'C:\b\mpv.exe',
    );

    await store.save(first);
    await store.save(second);

    final Directory configDir = store.resolveDirectory();
    expect(
      configDir.listSync().map((FileSystemEntity e) => e.path.endsWith('.tmp')),
      everyElement(isFalse),
    );
    expect(store.resolveBackupFile().existsSync(), isTrue);

    final Map<String, dynamic> mainJson = jsonDecode(
      store.resolveFile().readAsStringSync(),
    ) as Map<String, dynamic>;
    final Map<String, dynamic> backupJson = jsonDecode(
      store.resolveBackupFile().readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(mainJson['mpvPath'], r'C:\b\mpv.exe');
    expect(backupJson['mpvPath'], r'C:\a\mpv.exe');
  });

  test('临时文件改名失败时不抛给调用方，临时文件留着', () async {
    // 把 config.json 建成目录：临时文件改名到它必失败 (File.exists 对目录是
    // false，改名过去照样被目录挡住)。save 只记日志，内容还留在临时文件里。
    Directory(store.resolveFile().path).createSync();
    await store.save(const AppSettings());
    expect(store.resolveTempFile().existsSync(), isTrue);
    expect(store.resolveDirectory().listSync().length, 2);
  });

  test('旧配置挪不进备份位时中止保存，主文件与旧备份都原样留着', () async {
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\old\mpv.exe'));
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\keep\mpv.exe'));
    // 把备份位占成一个目录：主文件改名过去必失败。
    store.resolveBackupFile().deleteSync();
    Directory(store.resolveBackupFile().path).createSync();

    await store.save(const AppSettings().copyWith(mpvPath: r'C:\new\mpv.exe'));

    // 顺序换成「主文件先改名进备份位」之后，这一步失败就是就地中止：
    // 主文件没被删也不再走「先删主文件再改名」的兜底。
    final SettingsLoadResult result = await store.load();
    expect(result.settings.mpvPath, r'C:\keep\mpv.exe');
    expect(result.recoveredFromBackup, isFalse);
    expect(result.recoveredFromTemp, isFalse, reason: '主文件还在，轮不到临时文件');
    expect(store.resolveTempFile().existsSync(), isTrue);
  });

  test('主文件与备份都损坏时，从临时文件恢复最后一次保存', () async {
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\old\mpv.exe'));
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\keep\mpv.exe'));
    // 模拟「写到一半被打断」：主文件与备份都坏了，临时文件里是新写的那份。
    store.resolveFile().writeAsStringSync('garbage');
    store.resolveBackupFile().writeAsStringSync('also garbage');
    store.resolveTempFile().writeAsStringSync(
      jsonEncode(
        const AppSettings().copyWith(mpvPath: r'C:\new\mpv.exe').toJson(),
      ),
    );

    final SettingsLoadResult result = await store.load();
    expect(result.recoveredFromTemp, isTrue);
    expect(result.settings.mpvPath, r'C:\new\mpv.exe');
    expect(result.hasNotice, isTrue);
    expect(result.notice, contains('config.json.tmp'));
  });

  test('主文件损坏但备份完好时，从备份恢复并明确告知', () async {
    // 备份是「上一版」语义：先存两版，破坏的才是有备份的主文件。
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\old\mpv.exe'));
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\keep\mpv.exe'));
    await store.resolveFile().writeAsString('{ 半个 JSO');

    final SettingsLoadResult result = await store.load();
    expect(result.recoveredFromBackup, isTrue);
    // 备份是上一版，恢复出来的是改名前的内容。
    expect(result.settings.mpvPath, r'C:\old\mpv.exe');
    expect(result.hasNotice, isTrue);
  });

  test('主文件缺失但备份完好时 (写盘中断)，从备份恢复', () async {
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\old\mpv.exe'));
    await store.save(const AppSettings().copyWith(mpvPath: r'C:\keep\mpv.exe'));
    store.resolveFile().deleteSync();

    final SettingsLoadResult result = await store.load();
    expect(result.recoveredFromBackup, isTrue);
    expect(result.settings.mpvPath, r'C:\old\mpv.exe');
  });

  test('主文件与备份都损坏时按默认值启动并明确告知', () async {
    await store.resolveFile().writeAsString('garbage');
    await store.resolveBackupFile().writeAsString('also garbage');

    final SettingsLoadResult result = await store.load();
    expect(result.settings.libraries, isEmpty);
    expect(result.fellBackToDefaults, isTrue);
    expect(result.hasNotice, isTrue);
  });

  test('空配置文件视为没有配置而不是损坏', () async {
    await store.resolveFile().writeAsString('');
    final SettingsLoadResult result = await store.load();
    expect(result.hasNotice, isFalse);
    expect(result.settings.libraries, isEmpty);
  });

  test('播放记录去重并把最新一条放在最前，且不无上限增长', () {
    AppSettings settings = const AppSettings();
    // 每一条都来自不同的作品，否则会被「一部作品一条」的去重吃掉 (见下一条用例)。
    for (int i = 0; i < AppSettings.maxRecent + 5; i++) {
      settings = settings.withRecent(
        RecentPlay(
          episodePath: 'p$i',
          episodeLabel: '第 $i 集',
          title: 't',
          seriesKey: 'k$i',
          playedAt: DateTime.fromMillisecondsSinceEpoch(i),
        ),
      );
    }
    expect(settings.recent.length, AppSettings.maxRecent);
    expect(settings.recent.first.episodePath, 'p${AppSettings.maxRecent + 4}');

    // 同一部作品再播一次：旧那条整条去掉，只留最新一条 (位置也回到最前)。
    settings = settings.withRecent(
      RecentPlay(
        episodePath: 'p${AppSettings.maxRecent + 4}',
        episodeLabel: '第 1 集',
        title: 't',
        seriesKey: 'k${AppSettings.maxRecent + 4}',
        playedAt: DateTime.fromMillisecondsSinceEpoch(999),
      ),
    );
    expect(
      settings.recent
          .where(
            (RecentPlay r) => r.episodePath == 'p${AppSettings.maxRecent + 4}',
          )
          .length,
      1,
    );
    expect(settings.recent.first.playedAt.millisecondsSinceEpoch, 999);
  });

  test('播放记录按大小写不敏感去重，同一个文件不留两条', () {
    // 系列 id 为空的旧记录退回文件路径当身份，大小写不同也算同一集
    // (Windows 路径不分大小写，与 watch_later 的归一化键同口径)。
    AppSettings settings = const AppSettings();
    settings = settings.withRecent(
      RecentPlay(
        episodePath: r'D:\lib\片名 [01].mkv',
        episodeLabel: '第 01 集',
        title: 't',
        seriesKey: '',
        playedAt: DateTime.fromMillisecondsSinceEpoch(1),
      ),
    );
    settings = settings.withRecent(
      RecentPlay(
        episodePath: r'd:\lib\片名 [01].MKV',
        episodeLabel: '第 01 集',
        title: 't',
        seriesKey: '',
        playedAt: DateTime.fromMillisecondsSinceEpoch(2),
      ),
    );
    expect(settings.recent, hasLength(1));
    expect(settings.recent.single.episodePath, r'd:\lib\片名 [01].MKV');
    expect(settings.recent.single.playedAt.millisecondsSinceEpoch, 2);
  });

  test('同一部作品只留一条记录：换一集播放不会多出一张一样的卡', () {
    AppSettings settings = const AppSettings();
    settings = settings.withRecent(
      RecentPlay(
        episodePath: r'D:\lib\古立特 [01].mkv',
        episodeLabel: '第 01 集',
        title: '古立特',
        seriesKey: '2018|古立特',
        playedAt: DateTime.fromMillisecondsSinceEpoch(1),
      ),
    );
    settings = settings.withRecent(
      RecentPlay(
        episodePath: r'D:\lib\古立特 [02].mkv',
        episodeLabel: '第 02 集',
        title: '古立特',
        seriesKey: '2018|古立特',
        playedAt: DateTime.fromMillisecondsSinceEpoch(2),
      ),
    );

    // 卡片上画的是作品标题、集名与封面，后两者都由续播点 (watch_later) 给出 ——
    // 同一部作品的第二条记录在首页上与第一条长得一模一样。旧记录整条让位给新的，
    // 而不是只按「单集文件路径」去重 (那样看两集就多出一张重复的卡)。
    expect(settings.recent, hasLength(1));
    expect(settings.recent.single.episodePath, r'D:\lib\古立特 [02].mkv');
    expect(settings.recent.single.episodeLabel, '第 02 集');

    // 别的作品照留，顺序仍是最新在前。
    settings = settings.withRecent(
      RecentPlay(
        episodePath: r'D:\lib\86 -不存在的战区- [01].mkv',
        episodeLabel: '第 01 集',
        title: '86 -不存在的战区-',
        seriesKey: '2021|86 -不存在的战区-',
        playedAt: DateTime.fromMillisecondsSinceEpoch(3),
      ),
    );
    expect(
      settings.recent.map((RecentPlay r) => r.seriesKey).toList(),
      <String>['2021|86 -不存在的战区-', '2018|古立特'],
    );
  });

  test('旧配置里同一部作品攒下的重复记录，读取时收敛成最新那一条', () {
    Map<String, dynamic> entry(String path, String label, int minutes) =>
        <String, dynamic>{
          'episodePath': path,
          'episodeLabel': label,
          'title': '古立特',
          'seriesKey': '2018|古立特',
          'playedAt': minutes * 60000,
        };

    // 列表约定最新在前 (见 [AppSettings.recent])：收敛后留着的应当是第一条。
    final AppSettings settings = AppSettings.fromJson(<String, dynamic>{
      'version': 9,
      'recent': <Map<String, dynamic>>[
        entry('古立特 [02].mkv', '第 02 集', 3),
        entry('古立特 [01].mkv', '第 01 集', 2),
        entry('古立特 [01].mkv', '第 01 集', 1),
      ],
    });

    expect(settings.recent, hasLength(1));
    expect(settings.recent.single.episodePath, '古立特 [02].mkv');
    expect(settings.recent.single.episodeLabel, '第 02 集');
  });

  test('手改配置漏了系列 id 的记录不丢：按空串容错收下，按文件路径去重', () {
    // 应用写出的配置历来都带 seriesKey (toJson 从初版起就写)，缺键只可能是手改
    // config.json —— 这种记录保住比丢掉强：身份退回文件路径 (见 dedupeKey)，
    // 同一集仍然只留最新那一条。
    Map<String, dynamic> entry(String path, int playedAt) => <String, dynamic>{
      'episodePath': path,
      'episodeLabel': '第 01 集',
      'title': '片名',
      'playedAt': playedAt,
    };

    final AppSettings settings = AppSettings.fromJson(<String, dynamic>{
      'version': 9,
      'recent': <Map<String, dynamic>>[
        entry(r'D:\lib\片名 [01].mkv', 2),
        entry(r'd:\lib\片名 [01].MKV', 1),
      ],
    });

    expect(settings.recent, hasLength(1), reason: '退回文件路径身份，同一集只留最新');
    expect(settings.recent.single.episodePath, r'D:\lib\片名 [01].mkv');
    expect(settings.recent.single.seriesKey, '');
  });

  test('媒体库展示名优先用自定义名，否则取路径末段', () {
    expect(const LibraryConfig(path: r'D:\资源\[03] 兴趣\动画').displayName, '动画');
    expect(const LibraryConfig(path: r'D:\资源\动画\').displayName, '动画');
    expect(
      const LibraryConfig(
        path: r'D:\资源\[03] 兴趣\动画',
        customName: '番剧',
      ).displayName,
      '番剧',
    );
  });

  test('TagKnowledge 清理空串与重复项，命中比较不分大小写', () {
    final TagKnowledge knowledge = TagKnowledge.sanitized(
      groups: <String>['  VCB-Studio ', '', 'vcb-studio', 'Mabors-Raws'],
      studios: <String>[],
    );
    expect(knowledge.groups, <String>['VCB-Studio', 'Mabors-Raws']);
    expect(knowledge.studios, isEmpty);
    expect(knowledge.normalizedGroups, contains('vcb-studio'));
    expect(knowledge.containsGroup('vcb-studio'), isTrue);
    expect(knowledge.containsStudio('VCB-Studio'), isFalse);
  });

  test('TagKnowledge 不再内置任何标签', () {
    // 旧实现内置了几十条组名与制作公司名，还能一键恢复；
    // 现在五张名单都从空开始，归类完全交给用户。
    expect(const TagKnowledge().groups, isEmpty);
    expect(const TagKnowledge().studios, isEmpty);
    expect(const TagKnowledge().directors, isEmpty);
    expect(const TagKnowledge().actors, isEmpty);
    expect(const TagKnowledge().others, isEmpty);
    expect(const TagKnowledge().isEmpty, isTrue);
  });
}
