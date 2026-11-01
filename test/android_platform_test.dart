import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/services/folder_picker.dart';
import 'package:local_media_center/services/platform_bridge.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/screens/settings/settings_tag_knowledge.dart';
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

    test('路径换算不出来时给中文说明', () async {
      handler = (MethodCall call) async {
        throw PlatformException(code: 'unmappable_path');
      };
      final PickerResult result = await FolderPicker.pickFolder();
      expect(result.ok, isFalse);
      expect(result.error, contains('文件路径'));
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

  group('平台档位', () {
    test('Android 只保留系统默认，旧配置里的 mpv 夹到 system', () {
      expect(PlayerKind.available, <PlayerKind>[PlayerKind.system]);
      expect(PlayerKind.fromName('mpv'), PlayerKind.system);
      expect(PlayerKind.fromName('dandanplay'), PlayerKind.system);
      expect(PlayerKind.fromName(null), PlayerKind.system);
    });

    test('桌面端仍是 mpv / 弹弹 play / 系统默认三档', () {
      AppPlatform.debugSetAndroid(false);
      expect(PlayerKind.available, <PlayerKind>[
        PlayerKind.mpv,
        PlayerKind.dandanplay,
        PlayerKind.system,
      ]);
      expect(PlayerKind.fromName('mpv'), PlayerKind.mpv);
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
  });
}
