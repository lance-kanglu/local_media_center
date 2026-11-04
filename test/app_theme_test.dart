import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/theme/app_theme.dart';

import 'test_helpers.dart';

import 'package:local_media_center/widgets/tag_chip.dart';

/// 取一段文字最终交给引擎的样式。
///
/// `RenderParagraph` 拿到的 `InlineSpan` 已经把 `DefaultTextStyle` 合并进去了，
/// 也就是引擎真正用来选字体的那份样式 —— 只看 `Text.style` 会漏掉被组件主题
/// 整份替换掉的那种情况。
TextStyle resolvedStyle(WidgetTester tester, String text) {
  final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
    find.text(text),
  );
  return paragraph.text.style!;
}

/// 样式里是否带上了「简体 → 繁体 → 日文」这条汉字回退链。
bool hasCjkChain(TextStyle? style) {
  return style?.fontFamily == AppTheme.fontFamily &&
      (style?.fontFamilyFallback?.contains(AppTheme.fontFamilyFallback.first) ??
          false);
}

/// 两个颜色「分得开」的程度：三通道差之和 (0 表示同色)。
///
/// 断言开关滑块与轨道时要看这个而不是 `isNot` —— 滑块若换成比轨道只亮一档的近似色，
/// `isNot` 也算「不同」，可肉眼上那个圆已经糊在轨道里了。
int colorDistance(int a, int b) =>
    ((a >> 16 & 0xff) - (b >> 16 & 0xff)).abs() +
    ((a >> 8 & 0xff) - (b >> 8 & 0xff)).abs() +
    ((a & 0xff) - (b & 0xff)).abs();

/// 滑块与轨道至少差这么多才算「看得见那个圆」。
///
/// 实测：修好后选中态是深色滑块压琥珀金轨道 (距离 ~350)、未选中态是浅灰滑块压深色
/// 轨道 (~390)；坏掉时滑块与轨道同为琥珀金 (距离 ~0)，或只是亮一档的近似色 (~46)。
const int kMinSwitchThumbContrast = 150;

/// 三通道之和，用来判断一个颜色比另一个更深还是更浅。
int channelSum(Color color) {
  final int argb = color.toARGB32();
  return (argb >> 16 & 0xff) + (argb >> 8 & 0xff) + (argb & 0xff);
}

/// 在一张截图里扫出某个颜色的像素外框 (坐标就是图片坐标)。
///
/// [tolerance] 是逐通道容差，用来吸收圆角与边缘的混色；只认不透明像素，因此
/// `RepaintBoundary` 里没画东西的地方 (透明) 不会被算进来。
Rect colorBounds(
  ByteData data,
  int width,
  int height,
  Color color, {
  int tolerance = 24,
}) {
  final int r0 = color.toARGB32() >> 16 & 0xff;
  final int g0 = color.toARGB32() >> 8 & 0xff;
  final int b0 = color.toARGB32() & 0xff;
  int minX = width;
  int minY = height;
  int maxX = -1;
  int maxY = -1;
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final int offset = (y * width + x) * 4;
      if (data.getUint8(offset + 3) < 200) {
        continue;
      }
      if ((data.getUint8(offset) - r0).abs() > tolerance ||
          (data.getUint8(offset + 1) - g0).abs() > tolerance ||
          (data.getUint8(offset + 2) - b0).abs() > tolerance) {
        continue;
      }
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  return maxX < 0
      ? Rect.zero
      : Rect.fromLTRB(
          minX.toDouble(),
          minY.toDouble(),
          (maxX + 1).toDouble(),
          (maxY + 1).toDouble(),
        );
}

void main() {
  test('汉字回退链按「简体 → 繁体 → 日文 → 韩文」排列', () {
    const List<String> chain = AppTheme.fontFamilyFallback;

    int at(String family) {
      final int index = chain.indexOf(family);
      expect(index, isNot(-1), reason: '$family 应当在回退链里');
      return index;
    }

    // 简体字库必须排在繁体、日文、韩文字库前面，否则「海」「画」这类中日字形有别的
    // 字会优先写成日文字形。
    expect(chain.first, 'Microsoft YaHei UI');
    expect(at('Microsoft YaHei UI'), lessThan(at('Microsoft JhengHei UI')));
    // 繁体在日文之前：日文字库里同样有大量汉字，排前面会把繁体字写成日文字形。
    expect(at('Microsoft JhengHei UI'), lessThan(at('Yu Gothic UI')));
    expect(at('Noto Sans CJK TC'), lessThan(at('Yu Gothic UI')));
    // 韩文排在最后：韩文字库同样覆盖汉字，排前面会抢走中日字形。
    expect(at('Yu Gothic UI'), lessThan(at('Malgun Gothic')));
    expect(at('Noto Sans CJK JP'), lessThan(at('Malgun Gothic')));
    expect(at('Malgun Gothic'), lessThan(at('Noto Sans CJK KR')));

    // 每段内部先 Windows 自带、再 Noto 单区 (SC / TC / HK / JP / KR)、最后 Noto CJK。
    expect(at('Microsoft YaHei UI'), lessThan(at('Noto Sans SC')));
    expect(at('Noto Sans SC'), lessThan(at('Noto Sans CJK SC')));
    expect(at('Microsoft JhengHei UI'), lessThan(at('Noto Sans TC')));
    expect(at('Noto Sans TC'), lessThan(at('Noto Sans HK')));
    expect(at('Noto Sans HK'), lessThan(at('Noto Sans CJK TC')));
    expect(at('Noto Sans CJK TC'), lessThan(at('Noto Sans CJK HK')));
    expect(at('Yu Gothic UI'), lessThan(at('Noto Sans JP')));
    expect(at('Noto Sans JP'), lessThan(at('Noto Sans CJK JP')));
    expect(at('Malgun Gothic'), lessThan(at('Noto Sans KR')));
    expect(at('Noto Sans KR'), lessThan(at('Noto Sans CJK KR')));

    // 这几款已经按需求从链上摘掉了 (要么本机没有、要么会让字形走偏)，别再加回来。
    for (final String removed in <String>[
      'DengXian',
      'SimHei',
      'SimSun',
      'MingLiU',
      'PMingLiU',
      'Meiryo UI',
      'Meiryo',
      'MS UI Gothic',
      'MS Gothic',
    ]) {
      expect(chain, isNot(contains(removed)), reason: '$removed 已从回退链移除');
    }
  });

  test('字号只用五档，别再把 12 / 12.5 这类中间档加回来', () {
    // 字号是纯数据，扫源码就能守住：收敛前 10.5 ~ 18 之间挤了六档，0.5 像素的
    // 差别读不出层级；档位表与各档用途写在 AppTheme 的字号阶梯注释里。
    const Set<String> allowed = <String>{'30', '17', '15', '13', '11.5'};
    // 值整个抠出来再分两类：字面数字过档位表，其它写法 (三元、变量) 一律算表外 ——
    // `fontSize: widget.dense ? 10.5 : 11.5` 这种曾靠「正则只认字面数字」漏网。
    final RegExp pattern = RegExp(r'fontSize:\s*([^,\n\\)]+)');
    final List<String> offenders = <String>[];

    // 不写死相对路径：CWD 不一定是包根 (见 test_helpers.projectRoot)。
    final Directory lib = Directory(
      '${projectRoot().path}${Platform.pathSeparator}lib',
    );
    for (final FileSystemEntity entity in lib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final List<String> lines = entity.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        final RegExpMatch? match = pattern.firstMatch(lines[i]);
        if (match == null) {
          continue;
        }
        final String value = match.group(1)!.trim();
        final bool isLiteral = RegExp(r'^[0-9]+(\.[0-9]+)?$').hasMatch(value);
        if (!isLiteral || !allowed.contains(value)) {
          offenders.add('${entity.path}:${i + 1} fontSize: $value');
        }
      }
    }

    expect(offenders, isEmpty, reason: '表外字号：${offenders.join('、')}');
  });

  test('成功绿 / 出错红只有 AppTheme 一个来源，别再散落字面颜色', () {
    // 这两支色曾散在 tag_chip / settings_player / welcome_pane / home_screen /
    // settings_libraries 五个文件里各写一份十六进制，改一支色要满仓库找。
    // 现在只有 AppTheme.okColor / errorColor 一处定义，其余一律引用；这里两头都守：
    // 色值本身 (改了要显式改断言)，以及 lib/ 下不许再出现这两支字面颜色。
    expect(AppTheme.okColor, const Color(0xFF6FCF97));
    expect(AppTheme.errorColor, const Color(0xFFE06C75));
    // 同一支绿的引用点：标签胶囊的「压制 / 字幕组」与播放器就绪共用 okColor。
    expect(tagColorOf(TagKind.group), AppTheme.okColor);

    final RegExp pattern = RegExp(
      r'0xff6fcf97|0xffe06c75',
      caseSensitive: false,
    );
    final List<String> offenders = <String>[];
    for (final FileSystemEntity entity in Directory(
      'lib',
    ).listSync(recursive: true)) {
      if (entity is! File ||
          !entity.path.endsWith('.dart') ||
          entity.path.endsWith('app_theme.dart')) {
        continue;
      }
      final List<String> lines = entity.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        if (pattern.hasMatch(lines[i])) {
          offenders.add('${entity.path}:${i + 1}');
        }
      }
    }

    expect(offenders, isEmpty, reason: '字面颜色：${offenders.join('、')}');
  });

  testWidgets('普通文字、按钮、输入框提示、提示气泡与浮动提示都用同一套字体', (WidgetTester tester) async {
    final GlobalKey<ScaffoldMessengerState> messengerKey =
        GlobalKey<ScaffoldMessengerState>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        scaffoldMessengerKey: messengerKey,
        home: Scaffold(
          body: Column(
            children: <Widget>[
              const Text('普通文字'),
              FilledButton(onPressed: () {}, child: const Text('按钮文字')),
              const TextField(decoration: InputDecoration(hintText: '输入框提示')),
              const Tooltip(message: '提示气泡文字', child: Text('悬停目标')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(hasCjkChain(resolvedStyle(tester, '普通文字')), isTrue);
    expect(hasCjkChain(resolvedStyle(tester, '按钮文字')), isTrue);
    expect(hasCjkChain(resolvedStyle(tester, '输入框提示')), isTrue);

    // 提示气泡的文字在浮层里，长按才会出现。
    await tester.longPress(find.text('悬停目标'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(hasCjkChain(resolvedStyle(tester, '提示气泡文字')), isTrue);

    // 浮动提示 (SnackBar) 的内容样式也是组件主题给的。
    messengerKey.currentState!.showSnackBar(
      const SnackBar(content: Text('浮动提示文字')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(hasCjkChain(resolvedStyle(tester, '浮动提示文字')), isTrue);

    // 让 SnackBar 的自动消失计时器走完，别把它留到测试结束。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  test('开关：滑块颜色不随悬停 / 聚焦 / 按下变，且永远与轨道分得开', () {
    final SwitchThemeData theme = AppTheme.dark().switchTheme;
    final WidgetStateProperty<Color?> thumb = theme.thumbColor!;
    final WidgetStateProperty<Color?> track = theme.trackColor!;

    // 四种「选中」状态：滑块必须是同一个颜色 —— M3 默认会在后三种里把它换成
    // primaryContainer，而本主题没指定容器色 (primaryContainer 回退成 primary 琥珀金)，
    // 于是滑块与轨道同色、圆消失。
    for (final Set<WidgetState> states in <Set<WidgetState>>[
      <WidgetState>{WidgetState.selected},
      <WidgetState>{WidgetState.selected, WidgetState.hovered},
      <WidgetState>{WidgetState.selected, WidgetState.focused},
      <WidgetState>{WidgetState.selected, WidgetState.pressed},
    ]) {
      expect(
        thumb.resolve(states),
        AppTheme.switchThumbOn,
        reason: '选中滑块在 $states 下必须是同一个深色，不能跟着状态换色',
      );
      expect(
        colorDistance(
          thumb.resolve(states)!.toARGB32(),
          track.resolve(states)!.toARGB32(),
        ),
        greaterThan(kMinSwitchThumbContrast),
        reason: '$states：滑块与轨道分不开就等于没有那个圆',
      );
    }

    // 未选中：滑块与轨道同样要分得开 (M3 默认的滑块 outline #232A36 与轨道
    // surfaceContainerHighest #1C2230 几乎同色)。
    for (final Set<WidgetState> states in <Set<WidgetState>>[
      <WidgetState>{},
      <WidgetState>{WidgetState.hovered},
      <WidgetState>{WidgetState.focused},
    ]) {
      expect(thumb.resolve(states), AppTheme.switchThumbOff);
      expect(
        colorDistance(
          thumb.resolve(states)!.toARGB32(),
          track.resolve(states)!.toARGB32(),
        ),
        greaterThan(kMinSwitchThumbContrast),
        reason: '$states：未选中时滑块也要看得见',
      );
    }

    // 状态反馈改在轨道上：悬停压深一档、聚焦再压深一档，两者都能与常态区分。
    const Set<WidgetState> on = <WidgetState>{WidgetState.selected};
    final Color idle = track.resolve(on)!;
    final Color hovered = track.resolve(<WidgetState>{
      WidgetState.selected,
      WidgetState.hovered,
    })!;
    final Color focused = track.resolve(<WidgetState>{
      WidgetState.selected,
      WidgetState.focused,
    })!;
    expect(idle, AppTheme.accent);
    expect(hovered, isNot(idle));
    expect(focused, isNot(idle));
    expect(focused, isNot(hovered), reason: '聚焦要比悬停更明显一点');

    // 反馈方向是「变深」而不是「变浅」，而且深度就是 Material 给填充按钮的悬停
    // 叠加强度 —— 同一个应用里黄色按钮与黄色轨道必须往同一个方向变。
    expect(
      channelSum(hovered),
      lessThan(channelSum(idle)),
      reason: '选中态悬停要压深，不能像以前那样提亮',
    );
    expect(
      channelSum(focused),
      lessThan(channelSum(hovered)),
      reason: '聚焦比悬停再深一点',
    );
    expect(hovered, AppTheme.switchTrackOnHighlight);
    expect(
      hovered,
      Color.lerp(AppTheme.accent, AppTheme.switchThumbOn, 0.08),
      reason: '深度取 M3 填充按钮悬停的 8% onPrimary，与 _FilledButtonDefaultsM3 一致',
    );

    // 焦点一律用一圈描边标出：未选中时是琥珀金环，选中时轨道本身就是琥珀金、
    // 琥珀金环看不出来，改用与滑块同色的深色环。
    final WidgetStateProperty<Color?> outline = theme.trackOutlineColor!;
    expect(
      outline.resolve(<WidgetState>{WidgetState.selected, WidgetState.focused}),
      AppTheme.switchThumbOn.withValues(alpha: 0.75),
    );
    expect(
      outline.resolve(<WidgetState>{WidgetState.focused}),
      AppTheme.accent,
    );
    expect(outline.resolve(on), Colors.transparent);
  });

  testWidgets('开关选中时悬停不会把那个圆弄丢', (WidgetTester tester) async {
    final FocusNode node = FocusNode();
    addTearDown(node.dispose);
    final GlobalKey key = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 120,
                height: 60,
                child: Center(
                  child: Switch(
                    value: true,
                    onChanged: (_) {},
                    focusNode: node,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 量的是「画出来的像素」：盒子 120×60 逻辑像素、DPR 2 → 240×120 物理像素，
    // 开关占正中 52×48，轨道从 x=34 起，滑块圆心约在 x=74。
    const int width = 240;
    const int trackX = 80; // 逻辑 x=40：轨道左段
    const int thumbX = 148; // 逻辑 x=74：滑块圆心
    const int midY = 60;

    Future<int> pixelAt(int x, int y) async {
      final RenderRepaintBoundary boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      late ByteData data;
      await tester.runAsync(() async {
        final ui.Image image = await boundary.toImage(pixelRatio: 2);
        data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        image.dispose();
      });
      final int offset = (y * width + x) * 4;
      return (data.getUint8(offset) << 16) |
          (data.getUint8(offset + 1) << 8) |
          data.getUint8(offset + 2);
    }

    final int idleTrack = await pixelAt(trackX, midY);
    final int idleThumb = await pixelAt(thumbX, midY);
    expect(
      colorDistance(idleThumb, idleTrack),
      greaterThan(kMinSwitchThumbContrast),
      reason: '常态下就应当看得见滑块',
    );

    // 悬停 / 聚焦的高亮回调受 FocusManager.highlightMode 门控，测试环境默认是
    // touch 模式，两个回调都不会触发 —— 先发一个无关按键把模式切成 traditional。
    await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(Switch)));
    await tester.pumpAndSettle();

    final int hoveredTrack = await pixelAt(trackX, midY);
    final int hoveredThumb = await pixelAt(thumbX, midY);
    expect(
      colorDistance(hoveredThumb, hoveredTrack),
      greaterThan(kMinSwitchThumbContrast),
      reason: '悬停时滑块糊进轨道里，就等于那个圆消失了',
    );
    expect(hoveredTrack, isNot(idleTrack), reason: '悬停要看得见反馈，反馈改在轨道上');

    // 聚焦：鼠标移开，只留键盘焦点。
    await mouse.moveTo(const Offset(2, 2));
    node.requestFocus();
    await tester.pumpAndSettle();

    final int focusedTrack = await pixelAt(trackX, midY);
    final int focusedThumb = await pixelAt(thumbX, midY);
    expect(
      colorDistance(focusedThumb, focusedTrack),
      greaterThan(kMinSwitchThumbContrast),
    );
    expect(focusedTrack, isNot(idleTrack));
  });

  testWidgets('填充按钮悬停时的底色就是开关打开时悬停的轨道色', (WidgetTester tester) async {
    // 这条用例把「两处变深同一深度」钉在**真实绘制**上：开关那边的取值写死在主题里
    // (AppTheme.switchTrackOnHighlight)，这里让一个真的 FilledButton 悬停一次，把
    // Material 自己算出来的悬停底色读出来比对 —— Flutter 哪天改了叠加强度，这里会红，
    // 而不是两边一起悄悄漂走。
    final GlobalKey key = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 200,
              height: 120,
              child: Center(
                child: FilledButton(onPressed: () {}, child: const Text('按钮')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    /// 取按钮内部 (避开文字) 那一点画出来的底色。
    Future<int> buttonPixel() async {
      final Finder material = find.descendant(
        of: find.byType(FilledButton),
        matching: find.byType(Material),
      );
      final Rect body = tester.getRect(material);
      final Offset origin = tester.getTopLeft(find.byKey(key));
      final Offset target = Offset(body.left + 8, body.center.dy) - origin;

      final RenderRepaintBoundary boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      late ByteData data;
      await tester.runAsync(() async {
        final ui.Image image = await boundary.toImage();
        data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        image.dispose();
      });
      const int width = 200;
      final int offset = (target.dy.round() * width + target.dx.round()) * 4;
      return (data.getUint8(offset) << 16) |
          (data.getUint8(offset + 1) << 8) |
          data.getUint8(offset + 2);
    }

    final int idle = await buttonPixel();
    expect(idle, AppTheme.accent.toARGB32() & 0xFFFFFF, reason: '常态就是琥珀金底色');

    // 悬停要真鼠标指针停上去；测试环境默认是 touch 模式，先发一个按键切到 traditional。
    await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(FilledButton)));
    await tester.pumpAndSettle();

    final int hovered = await buttonPixel();
    expect(hovered, isNot(idle), reason: '悬停要看得见反馈');
    expect(
      hovered,
      AppTheme.switchTrackOnHighlight.toARGB32() & 0xFFFFFF,
      reason: '开关打开时悬停的轨道必须与黄色按钮悬停同一个颜色',
    );
  });

  test('实心填充按钮的填充区每边内缩 1 像素，且不参与布局', () {
    // v1.30 的这条约定：实心按钮和描边按钮并排时「实心那个看着更大」，两者外框其实
    // 完全等高，差的是可见边界 —— 描边按钮的线画在外框内侧最外一圈，实心色块却铺满
    // 外框。**加一条全透明的 1 像素描边做不到这件事** (色块由 shape.getOuterPath 裁剪，
    // 与 side 无关，实测加前加后逐像素相同)，必须让填充路径本身内缩。
    final ShapeBorder shape = AppTheme.dark().filledButtonTheme.style!.shape!
        .resolve(<WidgetState>{})!;
    const Rect box = Rect.fromLTWH(0, 0, 100, 40);
    expect(
      shape.getOuterPath(box).getBounds(),
      const Rect.fromLTWH(1, 1, 98, 38),
      reason: '色块外沿要比按钮外框每边小 1 像素',
    );
    expect(shape.dimensions, EdgeInsets.zero, reason: '内缩只动填充路径，不许把按钮撑高');
  });

  testWidgets('实心填充按钮画出来的色块每边比外框小 1 像素，且与描边按钮等高', (WidgetTester tester) async {
    // 上一条钉形状，这条钉**真实绘制**：形状内缩了、但要是哪天有人把底色画到形状之外
    // (或换成 RoundedRectangleBorder + 透明描边)，只有真正数像素才看得出来。
    final GlobalKey key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: AppTheme.background,
          body: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 200,
              height: 200,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  FilledButton(onPressed: () {}, child: const Text('按钮')),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: () {}, child: const Text('按钮')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder buttonMaterial(Type type) =>
        find.descendant(of: find.byType(type), matching: find.byType(Material));
    final Rect body = tester.getRect(buttonMaterial(FilledButton));
    expect(
      tester.getSize(buttonMaterial(FilledButton)).height,
      tester.getSize(buttonMaterial(OutlinedButton)).height,
      reason: '两个按钮的外框必须等高 (内缩只动色块，不动布局)',
    );

    final RenderRepaintBoundary boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final Offset origin = tester.getTopLeft(find.byKey(key));
    late Rect ink;
    await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage();
      final ByteData data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      ink = colorBounds(
        data,
        image.width,
        image.height,
        AppTheme.accent,
      ).shift(origin);
      image.dispose();
    });

    // 每边都必须看得出来收了 1 像素。判据写成区间而不是等值：布局落在半像素上时
    // (按钮的 top / left 是 x.5)，最外那一行只有一半被盖住、被下面的混色过滤掉，
    // 量出来就是 1.5 —— 而对照组 (普通 RoundedRectangleBorder，或它加一条全透明的
    // 1 像素描边) 量出来是 0 / 0.5，照样被这条断言拦住。
    final Map<String, double> insets = <String, double>{
      '左': ink.left - body.left,
      '上': ink.top - body.top,
      '右': body.right - ink.right,
      '下': body.bottom - ink.bottom,
    };
    insets.forEach((String side, double value) {
      expect(
        value,
        greaterThanOrEqualTo(1),
        reason: '$side 边要看得出来内缩 (加一条透明描边的话这里是 0)',
      );
      expect(value, lessThan(2.5), reason: '$side 边只许内缩 1 像素，别缩过头');
    });
  });

  test('随包字体的许可原样保留，且列进了分发包', () {
    // HarmonyOS Sans 按 Huawei 的字体许可原样分发：不许子集化、不许改轴，
    // 许可文件要跟着应用一起发出去。「关于」里的字体声明由 settings_screen 的
    // 对话框用例守着 (正文必须写明字体与许可文件名)。
    final File license = File('assets/fonts/LICENSE-HarmonyOS-Sans.txt');
    expect(license.existsSync(), isTrue, reason: '许可文件必须留在 assets/fonts 里');
    expect(license.lengthSync(), greaterThan(0));

    final File font = File('assets/fonts/HarmonyOS_Sans_SC.ttf');
    expect(font.existsSync(), isTrue, reason: '字体文件本身也要在');
    expect(
      font.lengthSync(),
      greaterThan(1024 * 1024),
      reason: '可变字体约 20 MB；换成子集化的小文件说明被改过',
    );

    final String pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      pubspec,
      contains('assets/fonts/LICENSE-HarmonyOS-Sans.txt'),
      reason: '不进 assets 的话分发包里没有许可文件',
    );
  });
}
