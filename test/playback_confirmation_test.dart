import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/services/playback_confirmation.dart';

/// 「交给系统播放」的确认门：进后台才落盘、回前台就丢弃 (见
/// `lib/services/playback_confirmation.dart` 的类注释)。
///
/// 这里钉住的是「待确认的记录不许被无声覆盖」：两次播放之间一次前台事件都没有
/// 时，单槽实现会把前一条直接顶掉，那条播放记录永远不落盘。
void main() {
  test('连续两次播放之间没有前台事件，进后台时两条都落盘', () async {
    final PlaybackConfirmation gate = PlaybackConfirmation();
    final List<String> written = <String>[];

    await gate.expect(() async => written.add('A'));
    await gate.expect(() async => written.add('B'));
    expect(gate.pending, isTrue);
    expect(written, isEmpty, reason: '还没进后台，谁都不该落盘');

    await gate.enteredBackground();

    expect(written, <String>['A', 'B'], reason: '按发起顺序全部落盘，前一条不被顶掉');
    expect(gate.pending, isFalse);
  });

  test('回前台整队丢弃：选择器被取消时一条都不记', () async {
    final PlaybackConfirmation gate = PlaybackConfirmation();
    final List<String> written = <String>[];

    await gate.expect(() async => written.add('A'));
    await gate.expect(() async => written.add('B'));
    gate.returnedToForeground();

    expect(gate.pending, isFalse);
    await gate.enteredBackground();
    expect(written, isEmpty, reason: '取消掉的播放不该记进「继续观看」');
  });

  test('已经在后台时立刻落盘，不再排队', () async {
    final PlaybackConfirmation gate = PlaybackConfirmation();
    final List<String> written = <String>[];

    await gate.enteredBackground();
    await gate.expect(() async => written.add('A'));

    expect(written, <String>['A'], reason: '平台回复晚于 paused 的那处竞态');
    expect(gate.pending, isFalse);
  });

  test('dispose 丢弃整队', () async {
    final PlaybackConfirmation gate = PlaybackConfirmation();
    final List<String> written = <String>[];

    await gate.expect(() async => written.add('A'));
    gate.dispose();

    expect(gate.pending, isFalse);
  });
}
