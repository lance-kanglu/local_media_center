import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/player_kind.dart';

import 'dart:async';
import 'dart:io';

import 'package:local_media_center/services/explorer.dart';
import 'package:local_media_center/screens/settings/settings_player.dart';
import 'package:local_media_center/services/android_player_launcher.dart';
import 'package:local_media_center/services/dandanplay_launcher.dart';
import 'package:local_media_center/services/folder_picker.dart';
import 'package:local_media_center/services/mpv_launcher.dart';
import 'package:local_media_center/services/platform_bridge.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/screens/home/storage_permission_pane.dart';
import 'package:local_media_center/screens/settings/settings_tag_knowledge.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

import 'package:local_media_center/services/shell_open.dart';
import 'package:local_media_center/services/storage_access.dart';
import 'package:local_media_center/utils/app_paths.dart';
import 'package:local_media_center/utils/app_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Future<Object?>? Function(MethodCall call) handler;

  setUp(() {
    AppPlatform.debugSetAndroid(true);
    handler = (MethodCall call) async => null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformBridge.channel, (MethodCall call) {
          return handler(call);
        });
  });

  tearDown(() {
    AppPlatform.debugSetAndroid(null);
    AppPaths.debugSetDataDirectory(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformBridge.channel, null);
  });

  group('FolderPicker (Android)', () {
    test('选目录把 SAF 换算出的真实路径带回来', () async {
      handler = (MethodCall call) async {
        expect(call.method, 'pickFolder');
        return '/storage/emulated/0/Download/动画';
      };
      final PickerResult result = await FolderPicker.pickFolder();
      expect(result.ok, isTrue);
      expect(result.path, '/storage/emulated/0/Download/动画');
    });

    test('取消时不算失败', () async {
      handler = (MethodCall call) async => null;
      final PickerResult result = await FolderPicker.pickFolder();
      expect(result.cancelled, isTrue);
      expect(result.error, isNull);
    });

    test('选择器一直不回时按「结果丢了」返回，不永久挂着', () async {
      // 原生侧把 Result 挂在 Activity 上等 onActivityResult；Activity 被系统回收
      // 重建之后那条回复可能永远不来。没有超时的话这个 Future 不完成，
      // 「添加媒体库」就永久卡在等选择器上。
      final Completer<Object?> never = Completer<Object?>();
      handler = (MethodCall call) => never.future;
      FolderPicker.timeout = const Duration(milliseconds: 20);
      addTearDown(() => FolderPicker.timeout = const Duration(seconds: 90));

      final PickerResult result = await FolderPicker.pickFolder();

      expect(result.ok, isFalse);
      expect(result.code, 'picker_lost');
      expect(result.error, contains('没有返回结果'));
    });

    test('路径换算不出来时给中文说明', () async {
      handler = (MethodCall call) async {
        throw PlatformException(code: 'unmappable_path');
      };
      final PickerResult result = await FolderPicker.pickFolder();
      expect(result.ok, isFalse);
      expect(result.error, contains('文件路径'));
      // 界面按码分流的依据：只有这一档能退回「手动输入路径」。
      expect(result.code, 'unmappable_path');
    });

    test('壳开选择器时抛的异常收成 picker_failed，不是无解的 busy', () async {
      // 原生侧以前只 catch ActivityNotFoundException：SecurityException 之流逃出去后
      // reply 不发出 (Dart 侧挂到超时)，而 pending 不清会让之后每次选择都回 busy。
      // 现在壳把它收成 picker_failed 并照常回复。
      handler = (MethodCall call) async {
        throw PlatformException(
          code: 'picker_failed',
          message: 'SecurityException',
        );
      };
      final PickerResult result = await FolderPicker.pickFolder();
      expect(result.ok, isFalse);
      expect(result.code, 'picker_failed');
      expect(result.error, '打不开系统选择器，请重试');
    });

    test('选文件返回缓存里的路径', () async {
      handler = (MethodCall call) async {
        expect(call.method, 'pickFile');
        return '/data/user/0/com.lmc.localmediacenter/cache/imports/tag.json';
      };
      final PickerResult result = await FolderPicker.pickFile();
      expect(result.path, endsWith('tag.json'));
    });
  });

  group('ShellOpen (Android)', () {
    test('用 openFile 通道把视频交给系统，容器按扩展名给 MIME', () async {
      MethodCall? seen;
      handler = (MethodCall call) async {
        seen = call;
        return null;
      };
      final String? error = await ShellOpen.open('/sdcard/动画/[01].mkv');
      expect(error, isNull);
      expect(seen?.method, 'openFile');
      expect(seen?.arguments['path'], '/sdcard/动画/[01].mkv');
      expect(seen?.arguments['mime'], 'video/x-matroska');
    });

    test('没有能播放的应用时把原因带出来', () async {
      handler = (MethodCall call) async {
        throw PlatformException(code: 'no_handler');
      };
      final String? error = await ShellOpen.open('/sdcard/动画/[01].mp4');
      expect(error, contains('播放器'));
    });

    test('指定包名时把 package 一起发下去', () async {
      MethodCall? seen;
      handler = (MethodCall call) async {
        seen = call;
        return null;
      };
      final String? error = await ShellOpen.openInPackage(
        '/sdcard/动画/[01].mp4',
        dandanplayAndroidPlayer.packageName,
      );
      expect(error, isNull);
      expect(seen?.method, 'openFile');
      expect(seen?.arguments['mime'], 'video/mp4');
      expect(seen?.arguments['package'], 'com.xyoye.dandanplay');
    });

    test('startActivity 抛别的异常时收成 open_failed', () async {
      handler = (MethodCall call) async {
        throw PlatformException(
          code: 'open_failed',
          message: 'SecurityException',
        );
      };
      expect(await ShellOpen.open('/sdcard/动画/[01].mkv'), '无法调起播放器，请重试');
    });

    test('目标应用没装时给一句人话', () async {
      handler = (MethodCall call) async {
        throw PlatformException(code: 'package_missing');
      };
      final String? error = await ShellOpen.openInPackage(
        '/sdcard/动画/[01].mp4',
        dandanplayAndroidPlayer.packageName,
      );
      expect(error, contains('没有安装'));
    });

    test('指定包名只在 Android 上成立，桌面端不碰通道', () async {
      AppPlatform.debugSetAndroid(false);
      bool called = false;
      handler = (MethodCall call) async {
        called = true;
        return null;
      };
      final String? error = await ShellOpen.openInPackage(
        '/sdcard/动画/[01].mp4',
        dandanplayAndroidPlayer.packageName,
      );
      expect(error, contains('Android'));
      expect(called, isFalse);
    });

    test('查包名走 isPackageInstalled 通道', () async {
      MethodCall? seen;
      handler = (MethodCall call) async {
        seen = call;
        return true;
      };
      expect(
        await AndroidPlayerLauncher.isInstalled(dandanplayAndroidPlayer),
        isTrue,
      );
      expect(seen?.method, 'isPackageInstalled');
      expect(seen?.arguments['package'], 'com.xyoye.dandanplay');
    });

    test('查包名的通道出错时按没装处理，不把异常抛给界面', () async {
      handler = (MethodCall call) async {
        throw PlatformException(code: 'unavailable');
      };
      expect(
        await AndroidPlayerLauncher.isInstalled(dandanplayAndroidPlayer),
        isFalse,
      );
    });

    test('空目标不碰通道', () async {
      bool called = false;
      handler = (MethodCall call) async {
        called = true;
        return null;
      };
      expect(await ShellOpen.open('  '), '没有可打开的目标');
      expect(called, isFalse);
    });
  });

  // 平台分支必须走 `AppPlatform` (见它的类注释)：直接读 `Platform.isWindows`
  // 的话 `debugSetAndroid` 覆盖不到，下面这些分支在 widget 测试里根本验不了 ——
  // 而它们正是「Windows 专属动作在 Android 上不该发生」的那类判据。
  group('平台分支只走 AppPlatform (Android)', () {
    test('控制台子系统检查不读 PE 头，直接给 false', () async {
      // 需要一个「宿主机上确实是控制台程序」的对照物，否则 false 说明不了问题。
      final File cmd = File(
        '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}'
        '${Platform.pathSeparator}System32${Platform.pathSeparator}cmd.exe',
      );
      if (!cmd.existsSync()) {
        return;
      }
      expect(await MpvLauncher.isConsoleSubsystem(cmd.path), isFalse);
    });

    test('弹弹 play 的注册表探测不跑 reg.exe', () async {
      final Future<String?> Function(List<String>) original =
          DandanplayLauncher.debugRegQuery;
      bool called = false;
      DandanplayLauncher.debugRegQuery = (List<String> arguments) async {
        called = true;
        return null;
      };
      addTearDown(() => DandanplayLauncher.debugRegQuery = original);

      final String? command = await DandanplayLauncher.protocolCommand();
      expect(command, isNull);
      expect(called, isFalse, reason: 'Android 上没有注册表可查');
    });

    test('桌面端仍会跑注册表查询，并把解析出的命令带回来', () async {
      // 对照组：同一条链路在 Windows 上照样动 reg.exe —— 上面那条 false 才有意义。
      AppPlatform.debugSetAndroid(false);
      final Future<String?> Function(List<String>) original =
          DandanplayLauncher.debugRegQuery;
      List<String>? arguments;
      DandanplayLauncher.debugRegQuery = (List<String> value) async {
        arguments = value;
        return r'    (默认)    REG_SZ    "C:\dandanplay\dandanplay.exe" "%1"';
      };
      addTearDown(() => DandanplayLauncher.debugRegQuery = original);

      final String? command = await DandanplayLauncher.protocolCommand();
      expect(arguments, isNotNull);
      expect(arguments!.first, 'query');
      expect(command, contains(r'C:\dandanplay\dandanplay.exe'));
    });

    test('打开目录不拉起资源管理器', () async {
      bool called = false;
      debugExplorerRunner = (String executable, List<String> arguments) async {
        called = true;
        return ProcessResult(0, 0, '', '');
      };
      addTearDown(() => debugExplorerRunner = Process.run);

      openInExplorer('/sdcard/动画');
      await Future<void>.delayed(Duration.zero);
      expect(called, isFalse, reason: 'Android 上没有资源管理器');
    });
  });

  group('平台档位', () {
    test(
      'Android 可选概念版 / MX 专业版 / VLC 与系统默认，旧配置里的 mpv / 弹弹 play 夹到 system',
      () {
        expect(PlayerKind.available, <PlayerKind>[
          PlayerKind.dandanplayAndroid,
          PlayerKind.mxPlayerPro,
          PlayerKind.vlcAndroid,
          PlayerKind.system,
        ]);
        expect(
          PlayerKind.fromName('dandanplayAndroid'),
          PlayerKind.dandanplayAndroid,
        );
        expect(PlayerKind.fromName('mxPlayerPro'), PlayerKind.mxPlayerPro);
        expect(PlayerKind.fromName('vlcAndroid'), PlayerKind.vlcAndroid);
        expect(PlayerKind.fromName('mpv'), PlayerKind.system);
        expect(PlayerKind.fromName('dandanplay'), PlayerKind.system);
        expect(PlayerKind.fromName(null), PlayerKind.system);
        // 默认档位没有跟着改：升级前的 Android 配置读出来都是 system。
        expect(PlayerKind.fallback, PlayerKind.system);
      },
    );

    test('桌面端仍是 mpv / 弹弹 play / 系统默认三档，认不出 Android 档位', () {
      AppPlatform.debugSetAndroid(false);
      expect(PlayerKind.available, <PlayerKind>[
        PlayerKind.mpv,
        PlayerKind.dandanplay,
        PlayerKind.system,
      ]);
      expect(PlayerKind.fromName('mpv'), PlayerKind.mpv);
      expect(PlayerKind.fromName('dandanplayAndroid'), PlayerKind.mpv);
      expect(PlayerKind.fromName('mxPlayerPro'), PlayerKind.mpv);
      expect(PlayerKind.fromName('vlcAndroid'), PlayerKind.mpv);
    });
  });

  group('播放器面板 (Android)', () {
    testWidgets('可选「弹弹 play 概念版」，选中后报装没装且没有路径输入', (tester) async {
      final AppState state = testAppState(
        settings: const AppSettings(playerKind: PlayerKind.system),
        installedAndroidPlayers: <PlayerKind>{PlayerKind.dandanplayAndroid},
      );
      await state.config.load();
      await state.player.detect();
      addTearDown(state.dispose);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: PlayerSection()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 下拉里多出概念版，并排在系统默认前面。
      expect(find.byType(DropdownButton<PlayerKind>), findsOneWidget);
      await tester.tap(find.byType(DropdownButton<PlayerKind>));
      await tester.pumpAndSettle();
      expect(find.text('弹弹 play 概念版'), findsOneWidget);
      await tester.tap(find.text('弹弹 play 概念版'));
      await tester.pumpAndSettle();

      expect(state.config.settings.playerKind, PlayerKind.dandanplayAndroid);
      // 设备上的应用，本程序指定不了路径：没有 mpv / 弹弹 play 那一行的输入框。
      expect(
        find.byKey(const ValueKey<String>('mpv-path-input')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('dandanplay-path-input')),
        findsNothing,
      );
      expect(find.textContaining('已找到弹弹 play 概念版'), findsOneWidget);
      expect(find.textContaining('DanDanPlayForAndroid'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlayerSection),
          matching: find.widgetWithText(TextButton, '验证'),
        ),
        findsOneWidget,
      );
      expect(find.text('续播位置由本程序的播放记录给出。'), findsOneWidget);
    });

    testWidgets('没装时现状行说没找到，并给安装提示', (tester) async {
      final AppState state = testAppState(
        settings: const AppSettings(playerKind: PlayerKind.dandanplayAndroid),
      );
      await state.config.load();
      await state.player.detect();
      addTearDown(state.dispose);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: PlayerSection()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('没有找到弹弹 play 概念版'), findsOneWidget);
      expect(state.player.ready, isFalse);
    });

    testWidgets('可选「MX 播放器专业版」，说明与包名都跟着这一档走', (tester) async {
      final AppState state = testAppState(
        settings: const AppSettings(playerKind: PlayerKind.mxPlayerPro),
        installedAndroidPlayers: <PlayerKind>{PlayerKind.mxPlayerPro},
      );
      await state.config.load();
      await state.player.detect();
      addTearDown(state.dispose);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: PlayerSection()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('已找到MX 播放器专业版'), findsOneWidget);
      expect(
        find.textContaining('com.mxtech.videoplayer.pro'),
        findsOneWidget,
        reason: '包名写错时这一档会永远「没装」',
      );
      expect(find.textContaining('MX Player Pro'), findsOneWidget);
      // 与概念版同一种布局：设备上的应用，本程序指定不了路径。
      expect(
        find.byKey(const ValueKey<String>('dandanplay-path-input')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(PlayerSection),
          matching: find.widgetWithText(TextButton, '验证'),
        ),
        findsOneWidget,
      );
      expect(find.text('续播位置由本程序的播放记录给出。'), findsOneWidget);
    });

    testWidgets('可选「VLC」，说明与包名都跟着这一档走', (tester) async {
      final AppState state = testAppState(
        settings: const AppSettings(playerKind: PlayerKind.vlcAndroid),
        installedAndroidPlayers: <PlayerKind>{PlayerKind.vlcAndroid},
      );
      await state.config.load();
      await state.player.detect();
      addTearDown(state.dispose);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: PlayerSection()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('已找到VLC'), findsOneWidget);
      expect(
        find.textContaining('org.videolan.vlc'),
        findsOneWidget,
        reason: '包名写错时这一档会永远「没装」',
      );
      expect(find.textContaining('VideoLAN'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('dandanplay-path-input')),
        findsNothing,
      );
      expect(find.text('续播位置由本程序的播放记录给出。'), findsOneWidget);
    });

    testWidgets('换到 MX 专业版时下拉里四档都在', (tester) async {
      final AppState state = testAppState(
        settings: const AppSettings(playerKind: PlayerKind.system),
        installedAndroidPlayers: <PlayerKind>{
          PlayerKind.dandanplayAndroid,
          PlayerKind.mxPlayerPro,
        },
      );
      await state.config.load();
      await state.player.detect();
      addTearDown(state.dispose);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: PlayerSection()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(DropdownButton<PlayerKind>));
      await tester.pumpAndSettle();
      expect(find.text('弹弹 play 概念版'), findsOneWidget);
      expect(find.text('MX 播放器专业版'), findsOneWidget);
      expect(find.text('VLC'), findsOneWidget);
      expect(find.text('系统默认'), findsWidgets);

      await tester.tap(find.text('MX 播放器专业版'));
      await tester.pumpAndSettle();
      expect(state.config.settings.playerKind, PlayerKind.mxPlayerPro);
      expect(find.textContaining('已找到MX 播放器专业版'), findsOneWidget);
    });
  });

  group('应用目录', () {
    test('Android 上从 filesDir 取，并且配置目录跟着走', () async {
      handler = (MethodCall call) async {
        expect(call.method, 'getDataDirectory');
        return '/data/user/0/com.lmc.localmediacenter/files';
      };
      await AppPaths.initialize();
      expect(
        AppPaths.dataDirectory.path,
        '/data/user/0/com.lmc.localmediacenter/files',
      );
      const SettingsStore store = SettingsStore();
      expect(
        store.resolveDirectory().path,
        '/data/user/0/com.lmc.localmediacenter/files',
      );
    });
  });

  group('标签胶囊的 Tooltip', () {
    test('触摸端改成手动触发，不去抢标签拖拽的长按', () {
      expect(tagTooltipTriggerMode(), TooltipTriggerMode.manual);
    });

    test('桌面端仍用长按触发，悬停截断名有处可看', () {
      AppPlatform.debugSetAndroid(false);
      expect(tagTooltipTriggerMode(), TooltipTriggerMode.longPress);
    });
  });

  group('StorageAccess', () {
    test('权限从无到有只通知一次，request 之后变已授权', () async {
      bool granted = false;
      int notifications = 0;
      final StorageAccess access = StorageAccess(
        hasAccess: () async => granted,
        request: () async => granted = true,
      );
      access.addListener(() => notifications++);

      await access.refresh();
      expect(access.granted, isFalse);
      expect(access.checked, isTrue);
      expect(notifications, 1);

      await access.refresh();
      expect(notifications, 1, reason: '状态没变不该再通知');

      await access.request();
      expect(access.granted, isTrue);
      expect(notifications, 2);
    });

    test('设置页打不开时返回 false，权限状态不变', () async {
      // 国产 ROM 上三个 Intent 都可能没人接：这时「去开启」什么都不会发生，
      // 界面要据此改成教用户手动去找，所以 request 得把结果带回来。
      final StorageAccess access = StorageAccess(
        hasAccess: () async => false,
        request: () async => false,
      );
      await access.refresh();

      expect(await access.request(), isFalse);
      expect(access.granted, isFalse);
    });
  });

  group('权限引导', () {
    Future<AppState> pumpPane(
      WidgetTester tester, {
      required Future<bool> Function() request,
    }) async {
      final AppState state = testAppState(
        storageAccess: StorageAccess(
          hasAccess: () async => false,
          request: request,
        ),
      );
      await state.config.load();
      await state.storage.refresh();
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: StoragePermissionPane()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return state;
    }

    testWidgets('系统里没有直达入口时，说明手动去找的路径', (tester) async {
      await pumpPane(tester, request: () async => false);

      await tester.tap(find.text('去开启'));
      await tester.pumpAndSettle();

      expect(find.text('系统里没有直达入口'), findsOneWidget);
      expect(find.textContaining('所有文件访问'), findsWidgets);
    });

    testWidgets('设置页能打开时不弹这段说明', (tester) async {
      await pumpPane(tester, request: () async => true);

      await tester.tap(find.text('去开启'));
      await tester.pumpAndSettle();

      expect(find.text('系统里没有直达入口'), findsNothing);
    });
  });
}
