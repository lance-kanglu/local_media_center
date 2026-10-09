import 'dart:convert';
import 'dart:io';

import '../models/tag_knowledge.dart';

/// 标签知识导出文件的固定名：导出走「选一个文件夹，把名单写进去」，
/// 不给 C++ 壳加保存对话框 (导入用 [FolderPicker.pickFile] 就够了)。
const String tagKnowledgeExportFileName = 'tag_knowledge.json';

/// 导出文件的格式版本；解码时只认这个数，避免未来改格式时旧文件被误读。
const int tagKnowledgeExportVersion = 1;

/// 把名单编成导出文件内容：`{version: 1, tagKnowledge: {...}}`。
///
/// 外层包 [tagKnowledgeExportVersion] 而不是裸的 [TagKnowledge.toJson]：
/// 文件会流落到别的机器上，格式一旦变化要能认出「这是旧版」而不是猜着读。
String encodeTagKnowledgeExport(TagKnowledge knowledge) {
  return jsonEncode(<String, dynamic>{
    'version': tagKnowledgeExportVersion,
    'tagKnowledge': knowledge.toJson(),
  });
}

/// 解析导入文件内容，返回名单；内容不是合法导出文件时抛 [FormatException]。
///
/// **整体替换**语义由调用方保证：这里只负责把字节变成名单，不掺合「怎么合并」——
/// 合并策略 (保留哪边) 是界面决策，写在按钮的处理里。
TagKnowledge decodeTagKnowledgeExport(String content) {
  final Object? decoded;
  try {
    decoded = jsonDecode(content);
  } on FormatException {
    throw const FormatException('文件不是合法的 JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('文件内容不是 JSON 对象');
  }
  final Map<String, dynamic> json = Map<String, dynamic>.from(decoded);
  final Object? version = json['version'];
  if (version != tagKnowledgeExportVersion) {
    throw FormatException('不认识的文件版本：$version');
  }
  final Object? raw = json['tagKnowledge'];
  if (raw is! Map) {
    throw const FormatException('缺少 tagKnowledge 字段');
  }
  return TagKnowledge.fromJson(Map<String, dynamic>.from(raw));
}

/// 读一个导入文件；文件读不动时抛 [FormatException] (统一成一条错误路径)。
TagKnowledge readTagKnowledgeExportFile(String path) {
  final String content;
  try {
    content = File(path).readAsStringSync();
  } on FileSystemException catch (error) {
    throw FormatException('读不出文件：${error.message}');
  }
  return decodeTagKnowledgeExport(content);
}

/// 把名单写进 [directory] 下的 [tagKnowledgeExportFileName]，返回写出的完整路径。
String writeTagKnowledgeExportFile(String directory, TagKnowledge knowledge) {
  final String path =
      '$directory${Platform.pathSeparator}$tagKnowledgeExportFileName';
  File(path).writeAsStringSync(encodeTagKnowledgeExport(knowledge));
  return path;
}
