import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/media_episode.dart';
import '../models/watched_mark.dart';
import '../services/settings_store.dart';
import '../services/video_fingerprint.dart';
import '../utils/app_log.dart';
import 'settings_controller.dart';

/// 一次「标记 / 取消已看完」的结果。
enum WatchedToggleResult {
  /// 这一集现在被标成已看完。
  marked,

  /// 这一集现在不再是已看完。
  unmarked,

  /// 视频文件读不出来 (被删 / 被占用)，什么都没改。
  unreadable,
}

/// 「已看完」标记：用户对**单个分集**的纯标记行为。
///
/// 与续播逻辑没有任何交集 —— 标记不推进续播点，续播也不读写标记；两者的数据与
/// 代码路径都是分开的 (标记只看文件指纹，续播只看 mpv 的 watch_later 与应用内的
/// 播放记录)。
///
/// 标记的身份是视频文件的取样指纹 (见 [VideoFingerprint])，落在配置里
/// (`AppSettings.watched`)：文件挪了目录、改了名，标记还在。指纹只在**真的有标记
/// 存在**时才去算，而且是按需的 —— 打开某一版的详情页时后台算这一版的、会话内
/// 缓存；一条标记都没有时连文件都不碰，没用上这个功能的用户零成本。
class WatchedController extends ChangeNotifier {
  WatchedController(this._settings, {VideoFingerprintHandler? fingerprint})
    : _fingerprint = fingerprint ?? VideoFingerprint.of;

  final SettingsController _settings;

  /// 读指纹的动作，测试里替换成不读盘的替身。
  final VideoFingerprintHandler _fingerprint;

  /// 会话内的指纹缓存：`路径|扫描时的大小` → 指纹。
  final Map<String, String> _fingerprints = <String, String>{};

  /// 正在读的指纹，避免同一集被重复读盘 (详情页的 build 会反复调用 [prefetch])。
  final Map<String, Future<String>> _inFlight = <String, Future<String>>{};

  /// 排队等着算的集数 (键同上)。
  final Map<String, MediaEpisode> _queued = <String, MediaEpisode>{};

  bool _draining = false;

  /// 已经销毁：后台那条 [prefetch] 链跑完之后不许再 [notifyListeners]。
  bool _disposed = false;

  /// 全部「已看完」标记，最新的在最后。
  List<WatchedMark> get marks => _settings.settings.watched;

  /// 有没有标记过任何一集；没有时 [prefetch] 直接返回，不读盘。
  bool get hasMarks => marks.isNotEmpty;

  /// 触摸端「长按选集可标记已看完」的一次性提示是否已经弹过。
  bool get hintShown => _settings.settings.watchedHintShown;

  /// 记下提示已经弹过，立即落盘 (整个应用只弹一次)。
  ///
  /// 这条只服务于触摸端的可发现性，和标记本身的数据无关；单独存一个布尔，
  /// 不碰 [marks]。
  Future<void> markHintShown() {
    if (_settings.settings.watchedHintShown) {
      return Future<void>.value();
    }
    return _settings.update(
      (AppSettings current) => current.copyWith(watchedHintShown: true),
    );
  }

  /// 这一集是不是已看完。
  ///
  /// 指纹还没算出来时按「没看过」算 —— 详情页因此会晚一拍变暗，而不是先暗后亮。
  bool isWatched(MediaEpisode episode) {
    final String? hash = _fingerprints[_keyOf(episode)];
    return hash != null && _hashes.contains(hash);
  }

  /// 详情页用：把这一版还没算过指纹的集数排进后台队列，算完通知界面重画。
  ///
  /// 在 build 里调用是幂等的 (重复调用只补队列里缺的那几集)，副作用与
  /// `DetailScreen._prefetchCovers` 同类：都是不参与绘制的后台 I/O。
  void prefetch(Iterable<MediaEpisode> episodes) {
    if (!hasMarks) {
      return;
    }
    // 先按文件大小粗筛：指纹里本来就混了大小，大小对不上的集数不必打开文件 ——
    // 标记过 A 作品之后打开 B 作品，绝大多数集数都在这里短路。
    final Set<int> sizes = _markSizes;
    bool added = false;
    for (final MediaEpisode episode in episodes) {
      final String? key = _keyOf(episode);
      if (key == null ||
          _fingerprints.containsKey(key) ||
          _inFlight.containsKey(key) ||
          _queued.containsKey(key)) {
        continue;
      }
      if (sizes.isNotEmpty &&
          episode.sizeBytes != 0 &&
          !sizes.contains(episode.sizeBytes)) {
        continue;
      }
      _queued[key] = episode;
      added = true;
    }
    if (added) {
      unawaited(_drain());
    }
  }

  /// 切换某一集的「已看完」状态，结果立即落盘。
  ///
  /// [label] 是写进标记里的人话说明 (`作品名 · 第 N 集`)，只为人看 JSON 用。
  Future<WatchedToggleResult> toggle(
    MediaEpisode episode, {
    String label = '',
  }) async {
    final String hash;
    try {
      hash = await _resolve(episode);
    } on Object catch (error) {
      AppLog.log('读视频文件指纹失败 (${episode.path})：$error');
      return WatchedToggleResult.unreadable;
    }
    final bool nowWatched = !_hashes.contains(hash);
    await _settings.update((AppSettings current) {
      final List<WatchedMark> next = <WatchedMark>[
        for (final WatchedMark mark in current.watched)
          if (mark.hash != hash) mark,
        if (nowWatched)
          WatchedMark(
            hash: hash,
            markedAt: DateTime.now(),
            label: label,
            sizeBytes: episode.sizeBytes,
          ),
      ];
      return current.copyWith(watched: List<WatchedMark>.unmodifiable(next));
    });
    return nowWatched
        ? WatchedToggleResult.marked
        : WatchedToggleResult.unmarked;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// 排队里的集数依次读完 (串行，别一口气打开十几个文件句柄)，最后通知一次。
  ///
  /// 每一步之间都有 await：销毁发生在这条链跑到一半时，剩下的队列不读完、
  /// 也不 [notifyListeners] —— 对着已销毁的 ChangeNotifier 通知是断言错误。
  Future<void> _drain() async {
    if (_draining || _disposed) {
      return;
    }
    _draining = true;
    bool changed = false;
    while (_queued.isNotEmpty && !_disposed) {
      final MapEntry<String, MediaEpisode> next = _queued.entries.first;
      _queued.remove(next.key);
      if (_fingerprints.containsKey(next.key)) {
        continue;
      }
      try {
        _fingerprints[next.key] = await _resolve(next.value);
        changed = true;
      } on Object catch (error) {
        AppLog.log('读视频文件指纹失败 (${next.value.path})：$error');
      }
    }
    // 这里与上面的 while 之间没有 await，新的排队请求只会在下一次事件循环进来。
    _draining = false;
    if (changed && !_disposed) {
      notifyListeners();
    }
  }

  /// 取指纹：命中缓存直接返回，否则读一次 (同一集的并发请求合并成一个)。
  Future<String> _resolve(MediaEpisode episode) {
    final String key = _keyOf(episode)!;
    final String? cached = _fingerprints[key];
    if (cached != null) {
      return Future<String>.value(cached);
    }
    final Future<String>? pending = _inFlight[key];
    if (pending != null) {
      return pending;
    }
    final Future<String> started = _read(episode, key);
    _inFlight[key] = started;
    return started;
  }

  Future<String> _read(MediaEpisode episode, String key) async {
    try {
      final String hash = await _fingerprint(episode.path);
      _fingerprints[key] = hash;
      return hash;
    } finally {
      _inFlight.remove(key);
    }
  }

  /// 指纹缓存的键：路径 + 扫描读到的大小。
  ///
  /// 带上大小是为了让「同名文件被换成另一个」重扫后自然失效 (重扫会更新
  /// [MediaEpisode.sizeBytes])；不用 mtime 是因为它要额外 stat 一次，而这里
  /// 只是会话内的缓存。
  String? _keyOf(MediaEpisode episode) =>
      episode.path.isEmpty ? null : '${episode.path}|${episode.sizeBytes}';

  /// 已看完的指纹集合，按 [marks] 的实例身份记忆化 (配置一换就整份重算)。
  Set<String> get _hashes {
    final List<WatchedMark> current = marks;
    if (!identical(_hashSource, current)) {
      _hashSource = current;
      _hashCache = <String>{for (final WatchedMark mark in current) mark.hash};
    }
    return _hashCache!;
  }

  List<WatchedMark>? _hashSource;
  Set<String>? _hashCache;

  /// 标记里记下的文件大小；有一条标记不知道大小就返回空集 (等于不筛)。
  Set<int> get _markSizes {
    final List<WatchedMark> current = marks;
    if (!identical(_sizeSource, current)) {
      _sizeSource = current;
      final Set<int> sizes = <int>{};
      bool unknown = false;
      for (final WatchedMark mark in current) {
        if (mark.sizeBytes <= 0) {
          unknown = true;
          break;
        }
        sizes.add(mark.sizeBytes);
      }
      _sizeCache = unknown ? const <int>{} : sizes;
    }
    return _sizeCache!;
  }

  List<WatchedMark>? _sizeSource;
  Set<int>? _sizeCache;
}
