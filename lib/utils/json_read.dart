/// 手改 JSON 的容错读取：类型不对就当「没有这个键」。
///
/// 持久化文件 (`config.json` / `scan_cache.json`) 都可能被人手改过，裸
/// `as String?` / `as num?` 抛出的 `TypeError` 会被上层当成「整份文件损坏」：
/// 配置里一个 `version` 写成 `"11"`，媒体库、收藏、已看完全跟着陪葬；扫描缓存里
/// 一个计数写成字符串，整份缓存作废、全量重解析。这里的读取全部走 `is` 判别 ——
/// 坏的字段退回落值，好的字段照常留下。
///
/// 列表元素本来就按「坏的跳过、好的留下」处理 (见各 `fromJson`)，这些函数只管
/// 标量与列表本身。只服务本应用自己写出去、可能被手改的文件；WebDAV 的 XML
/// 报文有专门的解析器 (`dav_xml.dart`)，不走这套。
library;

/// 字符串；不是字符串时返回 null。
String? readStringOrNull(Map<String, dynamic> json, String key) {
  final Object? value = json[key];
  return value is String ? value : null;
}

/// 字符串；缺失或类型不对时返回 [fallback]。
String readString(Map<String, dynamic> json, String key, String fallback) =>
    readStringOrNull(json, key) ?? fallback;

/// 布尔；不是布尔时返回 [fallback] (`"yes"` / `1` 都不算)。
bool readBool(Map<String, dynamic> json, String key, bool fallback) {
  final Object? value = json[key];
  return value is bool ? value : fallback;
}

/// 整数；`11` 与 `11.0` 都算，字符串 `"11"` 不算 (返回 null)。
int? readIntOrNull(Map<String, dynamic> json, String key) {
  final Object? value = json[key];
  return value is num ? value.toInt() : null;
}

/// 整数；缺失或类型不对时返回 [fallback]。
int readInt(Map<String, dynamic> json, String key, int fallback) =>
    readIntOrNull(json, key) ?? fallback;

/// 浮点；不是数字时返回 null。
double? readDoubleOrNull(Map<String, dynamic> json, String key) {
  final Object? value = json[key];
  return value is num ? value.toDouble() : null;
}

/// 列表；缺失或不是列表时返回空表 (元素类型由调用方逐个判别)。
List<Object?> readList(Map<String, dynamic> json, String key) {
  final Object? value = json[key];
  return value is List ? value : const <Object?>[];
}
