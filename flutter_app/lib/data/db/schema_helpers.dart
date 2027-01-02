import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// v8 数据库的公共辅助：时间戳换算、规范化指纹、分类/标签关联读写。
///
/// v8 约定：
/// - 时间统一存 UTC 毫秒整数（`INTEGER`）；
/// - 标签/分类用 id 关联表，不再在行内塞 JSON 字符串；
/// - 指纹只由基础字段 + 附件 sha256 白名单计算，扩展表字段默认不进指纹。

const int kSchemaVersion = 8;

int toEpochMs(DateTime value) => value.millisecondsSinceEpoch;

int? toEpochMsNullable(DateTime? value) => value?.millisecondsSinceEpoch;

/// 读取 `documents` 等表里的毫秒时间戳；兼容测试或旧迁移留下的文本值。
DateTime epochMsToDate(Object? raw, {DateTime? fallback}) {
  if (raw is num) return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
  if (raw is String && raw.isNotEmpty) {
    final asInt = int.tryParse(raw);
    if (asInt != null) return DateTime.fromMillisecondsSinceEpoch(asInt);
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
  }
  return fallback ?? DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? epochMsToDateNullable(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
  if (raw is String && raw.isNotEmpty) {
    final asInt = int.tryParse(raw);
    if (asInt != null) return DateTime.fromMillisecondsSinceEpoch(asInt);
    return DateTime.tryParse(raw);
  }
  return null;
}

/// 迁移时把旧库的 ISO 文本（本地时间，无时区）转成毫秒整数。
int? legacyDateToMs(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return raw.toInt();
  if (raw is String && raw.trim().isNotEmpty) {
    final text = raw.trim();
    final asInt = int.tryParse(text);
    if (asInt != null) return asInt;
    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed.millisecondsSinceEpoch;
  }
  return null;
}

List<String> parseJsonStringList(Object? raw) {
  if (raw is! String || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return normalizeNames(decoded.map((e) => '$e'));
    }
    debugPrint('SchemaHelpers: 标签/分类 JSON 不是数组，已忽略');
  } catch (error) {
    debugPrint('SchemaHelpers: 标签/分类 JSON 解析失败，已忽略：$error');
  }
  return const [];
}

/// 去空白、去空串、去重并保持先后顺序。
List<String> normalizeNames(Iterable<String> raw) {
  final result = <String>[];
  for (final item in raw) {
    final value = item.trim();
    if (value.isEmpty) continue;
    if (!result.contains(value)) result.add(value);
  }
  return result;
}

/// 单篇文档的内容指纹（sha256）：标题 + 正文 + 分类 + 排序后的标签 + 附件哈希。
String computeDocContentHash({
  required String title,
  required String body,
  required String category,
  required List<String> tags,
  List<String> attachmentHashes = const [],
}) {
  final sortedTags = normalizeNames(tags)..sort();
  final sortedAttachments =
      attachmentHashes.map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
        ..sort();
  final payload = {
    'v': 1,
    'title': title,
    'body': body,
    'category': category.trim(),
    'tags': sortedTags,
    'attachments': sortedAttachments,
  };
  return sha256.convert(utf8.encode(jsonEncode(payload))).toString();
}

/// 确保分类存在并返回 id；空分类返回 null。
Future<int?> ensureCategoryId(DatabaseExecutor db, String rawName) async {
  final name = rawName.trim();
  if (name.isEmpty) return null;
  await db.insert('categories', {
    'name': name,
    'created_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  final rows = await db.query(
    'categories',
    columns: ['id'],
    where: 'name = ?',
    whereArgs: [name],
    limit: 1,
  );
  return rows.isEmpty ? null : (rows.first['id'] as num).toInt();
}

/// 确保标签存在并返回 id；[standalone] 为 true 表示手动新建的空标签。
Future<int> ensureTagId(
  DatabaseExecutor db,
  String rawName, {
  bool standalone = false,
}) async {
  final name = rawName.trim();
  await db.insert('tags', {
    'name': name,
    'created_at': DateTime.now().millisecondsSinceEpoch,
    'standalone': standalone ? 1 : 0,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  if (standalone) {
    await db.update(
      'tags',
      {'standalone': 1},
      where: 'name = ?',
      whereArgs: [name],
    );
  }
  final rows = await db.query(
    'tags',
    columns: ['id'],
    where: 'name = ?',
    whereArgs: [name],
    limit: 1,
  );
  return (rows.first['id'] as num).toInt();
}

/// 重写一个文档的标签关联（保留传入顺序）。
Future<void> replaceDocTags(
  DatabaseExecutor db,
  String docId,
  List<String> tags,
) async {
  await db.delete('doc_tags', where: 'doc_id = ?', whereArgs: [docId]);
  final names = normalizeNames(tags);
  for (var i = 0; i < names.length; i++) {
    final tagId = await ensureTagId(db, names[i]);
    await db.insert('doc_tags', {
      'doc_id': docId,
      'tag_id': tagId,
      'position': i,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

/// 重写一个模板的标签关联（保留传入顺序）。
Future<void> replaceTemplateTags(
  DatabaseExecutor db,
  String templateId,
  List<String> tags,
) async {
  await db.delete(
    'template_tags',
    where: 'template_id = ?',
    whereArgs: [templateId],
  );
  final names = normalizeNames(tags);
  for (var i = 0; i < names.length; i++) {
    final tagId = await ensureTagId(db, names[i]);
    await db.insert('template_tags', {
      'template_id': templateId,
      'tag_id': tagId,
      'position': i,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

/// 批量读取文档标签：docId → 标签名（按 position 排序）。
Future<Map<String, List<String>>> loadDocTags(
  DatabaseExecutor db,
  List<String> docIds,
) async {
  if (docIds.isEmpty) return const {};
  final placeholders = List.filled(docIds.length, '?').join(',');
  final rows = await db.rawQuery(
    'SELECT dt.doc_id, t.name FROM doc_tags dt '
    'JOIN tags t ON t.id = dt.tag_id '
    'WHERE dt.doc_id IN ($placeholders) '
    'ORDER BY dt.doc_id, dt.position, dt.tag_id',
    docIds,
  );
  final result = <String, List<String>>{};
  for (final row in rows) {
    final id = '${row['doc_id']}';
    (result[id] ??= <String>[]).add('${row['name']}');
  }
  return result;
}

/// 读取模板标签：templateId → 标签名。
Future<Map<String, List<String>>> loadTemplateTags(
  DatabaseExecutor db,
  List<String> templateIds,
) async {
  if (templateIds.isEmpty) return const {};
  final placeholders = List.filled(templateIds.length, '?').join(',');
  final rows = await db.rawQuery(
    'SELECT tt.template_id, t.name FROM template_tags tt '
    'JOIN tags t ON t.id = tt.tag_id '
    'WHERE tt.template_id IN ($placeholders) '
    'ORDER BY tt.template_id, tt.position, tt.tag_id',
    templateIds,
  );
  final result = <String, List<String>>{};
  for (final row in rows) {
    final id = '${row['template_id']}';
    (result[id] ??= <String>[]).add('${row['name']}');
  }
  return result;
}
