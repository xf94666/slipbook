import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../db/schema_helpers.dart';
import '../models/entry_template.dart';

abstract class TemplateRepository {
  Future<List<EntryTemplate>> listTemplates();

  Future<void> saveTemplate(EntryTemplate template);

  Future<void> deleteTemplate(String id);
}

/// v8 实现：模板分类走 `category_id`，标签走 `template_tags` 关联表。
class SqliteTemplateRepository implements TemplateRepository {
  SqliteTemplateRepository(this._database);

  final AppDatabase _database;

  Database get _db => _database.db;

  @override
  Future<List<EntryTemplate>> listTemplates() async {
    final rows = await _db.rawQuery('''
      SELECT t.id, t.name, t.title, t.body, t.created_at, t.updated_at,
             c.name AS category_name
      FROM templates t
      LEFT JOIN categories c ON c.id = t.category_id
      ORDER BY t.updated_at DESC
    ''');
    if (rows.isEmpty) return const [];
    final ids = rows.map((row) => '${row['id']}').toList();
    final tagsMap = await loadTemplateTags(_db, ids);
    return rows.map((row) {
      final id = '${row['id']}';
      return EntryTemplate(
        id: id,
        name: '${row['name'] ?? ''}',
        title: '${row['title'] ?? ''}',
        body: '${row['body'] ?? ''}',
        category: '${row['category_name'] ?? ''}',
        tags: tagsMap[id] ?? const [],
        createdAt: epochMsToDate(row['created_at']),
        updatedAt: epochMsToDate(row['updated_at']),
      );
    }).toList(growable: false);
  }

  @override
  Future<void> saveTemplate(EntryTemplate template) async {
    await _db.transaction((txn) async {
      final categoryId = await ensureCategoryId(txn, template.category);
      await txn.rawInsert(
        '''
        INSERT INTO templates
          (id, name, title, body, category_id, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          name = excluded.name,
          title = excluded.title,
          body = excluded.body,
          category_id = excluded.category_id,
          created_at = excluded.created_at,
          updated_at = excluded.updated_at
        ''',
        [
          template.id,
          template.name,
          template.title,
          template.body,
          categoryId,
          toEpochMs(template.createdAt),
          toEpochMs(template.updatedAt),
        ],
      );
      await replaceTemplateTags(txn, template.id, template.tags);
    });
  }

  @override
  Future<void> deleteTemplate(String id) async {
    await _db.delete('templates', where: 'id = ?', whereArgs: [id]);
  }
}
