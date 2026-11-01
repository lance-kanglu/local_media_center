import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:local_media_center/models/media_library.dart';
import 'package:local_media_center/models/player_kind.dart';
import 'package:local_media_center/screens/home_screen.dart';
import 'package:local_media_center/services/player_launcher.dart';
import 'package:local_media_center/services/settings_store.dart';
import 'package:local_media_center/state/app_scope.dart';
import 'package:local_media_center/state/app_state.dart';
import 'package:local_media_center/theme/app_theme.dart';
import 'package:local_media_center/utils/app_paths.dart';
import 'package:local_media_center/widgets/poster_card.dart';

/// 真机冒烟：预置一个自己造的媒体库 → 扫出海报墙 → 进详情页 → 点播放。
///
/// 跑法 (需要先在 `flutter devices` 里看到设备)：
///
/// ```
/// flutter test integration_test/android_smoke_test.dart -d <设备序列号>
/// ```
///
/// 与 `test/` 里的 widget 测试的区别在于**真的跑在设备上**：真实 isolate 扫描、
/// 真实文件系统、真实字体与渲染。播放这一环换成记录用的替身 —— 冒烟不该把 VLC
/// 拉起来盖住应用 (那样后续断言也就没法做了)；这里断言的是「请求构造对了」。
///
/// **跑完之后 `build/app/outputs/flutter-apk/app-debug.apk` 会被换成测试入口包**
/// (命令用这个测试当 entrypoint 编译)，而且 `flutter test` 收尾会卸载应用 ——
/// 想在设备上接着手测，先 `flutter build apk --debug` 再装一次，并把
/// 「所有文件访问」重新授权 (卸载会带走进度、收藏与 appop)。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// 1 × 1 的合法 PNG：扫描只读文件头拿宽高比，但显示这张封面时是真的要解码。
  final List<int> onePixelPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==',
  );

  testWidgets('预置库 → 海报墙 → 详情 → 播放请求', (WidgetTester tester) async {
    late Directory sandbox;
    final List<PlayRequest> played = <PlayRequest>[];

    // 库与配置都落在应用私有目录里：不碰用户的真实配置，也不用申请新权限。
    sandbox = Directory(
      '${AppPaths.dataDirectory.path}${Platform.pathSeparator}smoke',
    );
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
    final Directory entry = Directory(
      '${sandbox.path}${Platform.pathSeparator}库'
      '${Platform.pathSeparator}[2021.04] 冒烟作品',
    );
    Directory('${entry.path}${Platform.pathSeparator}Thumbs')
        .createSync(recursive: true);
    File(
      '${entry.path}${Platform.pathSeparator}Thumbs'
      '${Platform.pathSeparator}Cover.png',
    ).writeAsBytesSync(onePixelPng);
    final File video = File(
      '${entry.path}${Platform.pathSeparator}冒烟作品 [01].mp4',
    )..writeAsBytesSync(<int>[0, 0, 0, 0]);
    addTearDown(() {
      if (sandbox.existsSync()) {
        sandbox.deleteSync(recursive: true);
      }
    });

    final AppState state = AppState(
      // 真实设置仓库，但写到临时目录：冒烟不该动用户真正在用的 config.json。
      store: SettingsStore(
        overrideDirectory: Directory('${sandbox.path}/config'),
      ),
      // 播放换成替身：断言请求，不去真的拉起播放器。
      playHandler: (PlayRequest request) async {
        played.add(request);
        return PlayResult.success(
          null,
          request.episodes.length,
          firstPlayedPath: request.episodes.first.path,
        );
      },
      detectHandler: (String preferred) async => null,
      consoleCheckHandler: (String path) async => false,
    );
    addTearDown(state.dispose);

    // 预置成「只有这一个库、系统播放器」，再走真实引导流程 (扫描在 isolate 里)。
    await state.config.load();
    await state.config.update(
      (AppSettings current) => current.copyWith(
        libraries: <LibraryConfig>[LibraryConfig(path: sandbox.path)],
        playerKind: PlayerKind.system,
        hasCompletedFirstRun: true,
      ),
    );
    await state.storage.refresh();
    await state.bootstrap();

    expect(state.library.totalEntryCount, 1, reason: '真实扫描应在这台设备上收下预置的那个入口');

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: AppTheme.dark(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PosterCard), findsOneWidget);
    expect(find.text('冒烟作品'), findsWidgets);

    await tester.tap(find.byType(PosterCard));
    await tester.pumpAndSettle();
    expect(find.text('播放全部'), findsOneWidget, reason: '详情页的操作行');

    await tester.tap(find.text('播放全部'));
    await tester.pumpAndSettle();

    expect(played, hasLength(1), reason: '点播放应该只发一次请求');
    expect(played.single.kind, PlayerKind.system);
    expect(played.single.episodes.single.path, video.path);

    // Android 的播放记录要等应用真的退到后台才落盘 (见 PlaybackConfirmation)：
    // 冒烟里直接推一下生命周期，模拟播放器盖上来。
    await state.onBackground();
    expect(state.player.recentPlays, hasLength(1));
    expect(state.player.recentPlays.single.episodePath, video.path);
  });
}
