import 'dart:ffi';
import 'dart:io';

import 'app_platform.dart';
import 'pinyin_collator.dart';

/// 文本排序用的比较器，替代 [String.compareTo] 的码点比较。
///
/// `String.compareTo` 按 UTF-16 码点排序，中文标题会排出与拼音无关的顺序
/// （「败」比「新」码点靠后，但拼音 b < x）。Windows 上改调系统的
/// `CompareStringEx`，用 zh-CN locale 比较，得到符合拼音直觉的顺序，
/// 且大小写不敏感；Android 上没有可用的系统 collator，改走 [PinyinCollator]
/// 的拼音表 (同样是拼音序)；其它平台或 API 不可用时退回小写码点比较。
///
/// `CompareStringEx` 需要 NUL 结尾的 UTF-16 缓冲，而本项目不引第三方包
/// （dart:ffi 只提供 Allocator 接口，具体的 malloc 在 package:ffi 里），
/// 因此内存直接向 `ucrtbase.dll` 的 malloc/free 申请，用完即还。
///
/// 比较结果相等时再按码点决出次序，保证排序结果是确定的全序，
/// 同一批数据重复排序不会抖动。
class TextCollator {
  const TextCollator._();

  /// `NORM_IGNORECASE`，与原实现「小写后再比」的行为保持一致。
  static const int _ignoreCase = 0x00000001;

  /// `CompareStringEx` 的返回值。
  static const int _lessThan = 1;
  static const int _greaterThan = 3;

  static bool? _available;
  static _CompareStringExDart? _compareEx;
  static _MallocDart? _malloc;
  static _FreeDart? _free;
  static Pointer<Uint16>? _localeName;

  /// 按当前平台的排序规则比较两段文本。
  static int compare(String a, String b) {
    if (a == b) {
      return 0;
    }
    if (AppPlatform.isAndroid) {
      return PinyinCollator.compare(a, b);
    }
    if (Platform.isWindows) {
      final int? result = _compareNative(a, b);
      if (result != null) {
        return result;
      }
    }
    return _fallback(a, b);
  }

  static int _fallback(String a, String b) {
    final int result = a.toLowerCase().compareTo(b.toLowerCase());
    if (result != 0) {
      return result;
    }
    return a.compareTo(b);
  }

  static int? _compareNative(String a, String b) {
    final _CompareStringExDart? fn = _load();
    if (fn == null || _localeName == null) {
      return null;
    }

    Pointer<Uint16>? left;
    Pointer<Uint16>? right;
    try {
      left = _toUtf16(a);
      right = _toUtf16(b);
      final int rc = fn(
        _localeName!,
        _ignoreCase,
        left,
        -1,
        right,
        -1,
        nullptr,
        nullptr,
        0,
      );
      if (rc == _lessThan) {
        return -1;
      }
      if (rc == _greaterThan) {
        return 1;
      }
      // 排序等值时退回码点决出确定次序。
      return a.compareTo(b) < 0 ? -1 : 1;
    } on Object {
      return null;
    } finally {
      if (left != null) {
        _release(left);
      }
      if (right != null) {
        _release(right);
      }
    }
  }

  /// 惰性加载 CompareStringEx 与 malloc/free；任一失败就记住结果，
  /// 之后直接走码点回退。
  static _CompareStringExDart? _load() {
    if (_available != null) {
      return _available! ? _compareEx : null;
    }
    try {
      final DynamicLibrary kernel32 = DynamicLibrary.open('kernel32.dll');
      final DynamicLibrary crt = DynamicLibrary.open('ucrtbase.dll');
      _compareEx = kernel32
          .lookupFunction<_CompareStringExNative, _CompareStringExDart>(
            'CompareStringEx',
          );
      _malloc = crt.lookupFunction<_MallocNative, _MallocDart>('malloc');
      _free = crt.lookupFunction<_FreeNative, _FreeDart>('free');
      _localeName = _toUtf16('zh-CN');
      _available = true;
    } on Object {
      _available = false;
    }
    return _available! ? _compareEx : null;
  }

  /// 分配 NUL 结尾的 UTF-16 缓冲，手动按 codeUnit 写入。
  static Pointer<Uint16> _toUtf16(String value) {
    final List<int> units = value.codeUnits;
    final int address = _malloc!((units.length + 1) * 2);
    if (address == 0) {
      throw StateError('native memory allocation failed');
    }
    final Pointer<Uint16> pointer = Pointer<Uint16>.fromAddress(address);
    for (int i = 0; i < units.length; i++) {
      pointer[i] = units[i];
    }
    pointer[units.length] = 0;
    return pointer;
  }

  static void _release(Pointer<Uint16> pointer) {
    try {
      _free!(pointer.address);
    } on Object {
      // 释放失败只影响一次比较的内存，不值得让排序失败。
    }
  }
}

typedef _CompareStringExNative = Int32 Function(
  Pointer<Uint16> localeName,
  Uint32 flags,
  Pointer<Uint16> string1,
  Int32 length1,
  Pointer<Uint16> string2,
  Int32 length2,
  Pointer<Void> versionInfo,
  Pointer<Void> reserved,
  IntPtr lParam,
);

typedef _CompareStringExDart = int Function(
  Pointer<Uint16> localeName,
  int flags,
  Pointer<Uint16> string1,
  int length1,
  Pointer<Uint16> string2,
  int length2,
  Pointer<Void> versionInfo,
  Pointer<Void> reserved,
  int lParam,
);

typedef _MallocNative = IntPtr Function(IntPtr bytes);
typedef _MallocDart = int Function(int bytes);

typedef _FreeNative = Void Function(IntPtr address);
typedef _FreeDart = void Function(int address);
