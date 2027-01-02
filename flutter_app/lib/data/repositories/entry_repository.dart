import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../db/schema_helpers.dart';
import '../models/entry.dart';

abstract class EntryRepository {
  Future<List<Entry>> listEntries();

  Future<List<Entry>> listTrash();

  Future<Entry?> getEntry(String id);

  Future<void> saveEntry(Entry entry);

  Future<void> deleteEntry(String id);

  Future<void> trashEntry(String id);

  Future<void> restoreEntry(String id);

  Future<void> purgeExpiredTrash({Duration keep = const Duration(days: 30)});

  Future<List<String>> listCategories();

  Future<void> saveCategory(String name);

  Future<List<String>> listTags();

  Future<void> saveTag(String name);

  Future<void> renameCategory(String from, String to);

  Future<void> deleteCategory(String name);

  Future<void> renameTag(String from, String to);

  Future<void> deleteTag(String name);
}

/// v8 实现：条目视图建立在统一文档表上。
///
/// - 普通笔记：`documents(kind='note')`，Entry.id 即文档 id；
/// - 资料条目（旧版 `file_<id>` 影子条目）：`documents(kind='file', in_stream=1)`，
///   Entry.id 仍是 `file_<资料id>`，linkedFileIds 固定为 `[资料id]`。
class SqliteEntryRepository implements EntryRepository {
  SqliteEntryRepository(this._database);

  final AppDatabase _database;

  Database get _db => _database.db;

  static const String _selectDocs = '''
    SELECT d.*, c.name AS category_name, b.body AS body
    FROM documents d
    LEFT JOIN categories c ON c.id = d.category_id
    LEFT JOIN doc_bodies b ON b.doc_id = d.id
  ''';

  @override
  Future<List<Entry>> listEntries() async {
    final rows = await _db.rawQuery(
      '$_selectDocs '
      'WHERE d.in_stream = 1 AND d.trashed_at IS NULL '
      'ORDER BY d.pinned DESC, d.updated_at DESC',
    );
    return _mapRows(rows);
  }

  @override
  Future<List<Entry>> listTrash() async {
    final rows = await _db.rawQuery(
      '$_selectDocs '
      'WHERE d.in_stream = 1 AND d.trashed_at IS NOT NULL '
      'ORDER BY d.trashed_at DESC',
    );
    return _mapRows(rows);
  }

  @override
  Future<Entry?> getEntry(String id) async {
    String? docId;
    var expectFile = false;
    if (id.startsWith('file_') && id.length > 5) {
      final fileId = id.substring(5);
      final fileRows = await _db.rawQuery(
        '$_selectDocs WHERE d.id = ? AND d.kind = ? AND d.in_stream = 1 LIMIT 1',
        [fileId, 'file'],
      );
      if (fileRows.isNotEmpty) {
        docId = fileId;
        expectFile = true;
      }
    }
    if (docId == null) {
      final rows = await _db.rawQuery('$_selectDocs WHERE d.id = ? LIMIT 1', [
        id,
      ]);
      if (rows.isEmpty) return null;
      final row = rows.first;
      if ('${row['kind']}' == 'file' && (row['in_stream'] as num?)?.toInt() != 1) {
        return null;
      }
      final mapped = await _mapRows(rows);
      return mapped.first;
    }
    final rows = await _db.rawQuery(
      '$_selectDocs WHERE d.id = ? LIMIT 1',
      [docId],
    );
    if (rows.isEmpty) return null;
    if (expectFile && (rows.first['in_stream'] as num?)?.toInt() != 1) {
      return null;
    }
    final mapped = await _mapRows(rows);
    return mapped.first;
  }

  @override
  Future<void> saveEntry(Entry entry) async {
    final id = entry.id;
    await _db.transaction((txn) async {
      final categoryId = await ensureCategoryId(txn, entry.category);

      if (id.startsWith('file_') && id.length > 5) {
        final fileId = id.substring(5);
        final existing = await txn.query(
          'documents',
          columns: ['id', 'kind'],
          where: 'id = ? AND kind = ?',
          whereArgs: [fileId, 'file'],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          await _updateFileDocFromShadow(txn, fileId, entry, categoryId);
          return;
        }
      }

      final contentHash = computeDocContentHash(
        title: entry.title,
        body: entry.body,
        category: entry.category,
        tags: entry.tags,
      );
      await txn.rawInsert(
        '''
        INSERT INTO documents
          (id, kind, title, category_id, content_hash, in_stream, pinned,
           created_at, updated_at, trashed_at)
        VALUES (?, 'note', ?, ?, ?, 1, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          title = excluded.title,
          category_id = excluded.category_id,
          content_hash = excluded.content_hash,
          pinned = excluded.pinned,
          created_at = excluded.created_at,
          updated_at = excluded.updated_at,
          trashed_at = excluded.trashed_at
        ''',
        [
          id,
          entry.title,
          categoryId,
          contentHash,
          entry.pinned ? 1 : 0,
          toEpochMs(entry.createdAt),
          toEpochMs(entry.updatedAt),
          toEpochMsNullable(entry.trashedAt),
        ],
      );
      await _upsertBody(txn, id, entry.body);
      await replaceDocTags(txn, id, entry.tags);
      await _replaceRevisions(txn, id, entry.history);
      await txn.delete(
        'legacy_file_links',
        where: 'doc_id = ?',
        whereArgs: [id],
      );
      final seen = <String>{};
      var position = 0;
      for (final raw in entry.linkedFileIds) {
        final fileId = raw.trim();
        if (fileId.isEmpty || !seen.add(fileId)) continue;
        await txn.insert('legacy_file_links', {
          'doc_id': id,
          'file_id': fileId,
          'position': position++,
        });
      }
    });
  }

  Future<void> _updateFileDocFromShadow(
    Transaction txn,
    String fileId,
    Entry entry,
    int? categoryId,
  ) async {
    final attachment = await txn.query(
      'doc_attachment',
      columns: ['sha256'],
      where: 'doc_id = ?',
      whereArgs: [fileId],
      limit: 1,
    );
    final sha = attachment.isEmpty ? '' : '${attachment.first['sha256'] ?? ''}';
    final contentHash = computeDocContentHash(
      title: entry.title,
      body: entry.body,
      category: entry.category,
      tags: entry.tags,
      attachmentHashes: sha.isEmpty ? const [] : [sha],
    );
    await txn.update(
      'documents',
      {
        'title': entry.title,
        'category_id': categoryId,
        'content_hash': contentHash,
        'in_stream': 1,
        'pinned': entry.pinned ? 1 : 0,
        'created_at': toEpochMs(entry.createdAt),
        'updated_at': toEpochMs(entry.updatedAt),
        'trashed_at': toEpochMsNullable(entry.trashedAt),
      },
      where: 'id = ?',
      whereArgs: [fileId],
    );
    await _upsertBody(txn, fileId, entry.body);
    await replaceDocTags(txn, fileId, entry.tags);
    await _replaceRevisions(txn, fileId, entry.history);
  }

  Future<void> _upsertBody(
    DatabaseExecutor db,
    String docId,
    String body,
  ) async {
    await db.rawInsert(
      '''
      INSERT INTO doc_bodies (doc_id, body) VALUES (?, ?)
      ON CONFLICT(doc_id) DO UPDATE SET body = excluded.body
      ''',
      [docId, body],
    );
  }

  Future<void> _replaceRevisions(
    DatabaseExecutor db,
    String docId,
    List<EntryHistory> history,
  ) async {
    await db.delete(
      'doc_revisions',
      where: 'doc_id = ?',
      whereArgs: [docId],
    );
    for (final item in history) {
      await db.insert('doc_revisions', {
        'doc_id': docId,
        'at': toEpochMs(item.at),
        'delta': item.delta,
        'size': item.size,
        'first': item.first ? 1 : 0,
      });
    }
  }

  @override
  Future<void> deleteEntry(String id) async {
    if (id.startsWith('file_') && id.length > 5) {
      final fileId = id.substring(5);
      final updated = await _db.update(
        'documents',
        {'in_stream': 0, 'trashed_at': null},
        where: 'id = ? AND kind = ?',
        whereArgs: [fileId, 'file'],
      );
      if (updated > 0) return;
    }
    await _db.delete('documents', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> trashEntry(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (id.startsWith('file_') && id.length > 5) {
      final fileId = id.substring(5);
      final updated = await _db.update(
        'documents',
        {'trashed_at': now},
        where: 'id = ? AND kind = ? AND in_stream = 1',
        whereArgs: [fileId, 'file'],
      );
      if (updated > 0) return;
    }
    await _db.update(
      'documents',
      {'trashed_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> restoreEntry(String id) async {
    if (id.startsWith('file_') && id.length > 5) {
      final fileId = id.substring(5);
      final updated = await _db.update(
        'documents',
        {'trashed_at': null},
        where: 'id = ? AND kind = ? AND in_stream = 1',
        whereArgs: [fileId, 'file'],
      );
      if (updated > 0) return;
    }
    await _db.update(
      'documents',
      {'trashed_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> purgeExpiredTrash({
    Duration keep = const Duration(days: 30),
  }) async {
    final cutoff = DateTime.now().subtract(keep).millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      // 普通笔记：过期后物理删除，子表随外键级联清理。
      await txn.delete(
        'documents',
        where: "kind = 'note' AND trashed_at IS NOT NULL AND trashed_at < ?",
        whereArgs: [cutoff],
      );
      // 资料文档：只移除时间轴上的条目表现，资料本体仍留在文件库。
      await txn.update(
        'documents',
        {'in_stream': 0, 'trashed_at': null},
        where: "kind = 'file' AND trashed_at IS NOT NULL AND trashed_at < ?",
        whereArgs: [cutoff],
      );
    });
  }

  @override
  Future<List<String>> listCategories() async {
    final rows = await _db.query('categories', columns: ['name']);
    final names = rows
        .map((row) => '${row['name'] ?? ''}'.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  @override
  Future<void> saveCategory(String name) async {
    final value = name.trim();
    if (value.isEmpty) return;
    await ensureCategoryId(_db, value);
  }

  @override
  Future<void> renameCategory(String from, String to) async {
    final source = from.trim();
    final target = to.trim();
    if (source.isEmpty || source == target) return;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'categories',
        columns: ['id'],
        where: 'name = ?',
        whereArgs: [source],
        limit: 1,
      );
      if (rows.isEmpty) {
        if (target.isNotEmpty) await ensureCategoryId(txn, target);
        return;
      }
      final sourceId = (rows.first['id'] as num).toInt();
      final now = DateTime.now().millisecondsSinceEpoch;
      if (target.isEmpty) {
        await txn.update(
          'documents',
          {'category_id': null},
          where: 'category_id = ?',
          whereArgs: [sourceId],
        );
        await txn.update(
          'templates',
          {'category_id': null, 'updated_at': now},
          where: 'category_id = ?',
          whereArgs: [sourceId],
        );
        await txn.delete('categories', where: 'id = ?', whereArgs: [sourceId]);
        return;
      }
      final targetId = await ensureCategoryId(txn, target);
      if (targetId == null) return;
      if (targetId != sourceId) {
        await txn.update(
          'documents',
          {'category_id': targetId},
          where: 'category_id = ?',
          whereArgs: [sourceId],
        );
        await txn.update(
          'templates',
          {'category_id': targetId, 'updated_at': now},
          where: 'category_id = ?',
          whereArgs: [sourceId],
        );
        await txn.delete('categories', where: 'id = ?', whereArgs: [sourceId]);
      }
    });
  }

  @override
  Future<void> deleteCategory(String name) async {
    final target = name.trim();
    if (target.isEmpty) return;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'categories',
        columns: ['id'],
        where: 'name = ?',
        whereArgs: [target],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final categoryId = (rows.first['id'] as num).toInt();
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.update(
        'documents',
        {'category_id': null},
        where: 'category_id = ?',
        whereArgs: [categoryId],
      );
      await txn.update(
        'templates',
        {'category_id': null, 'updated_at': now},
        where: 'category_id = ?',
        whereArgs: [categoryId],
      );
      await txn.delete(
        'categories',
        where: 'id = ?',
        whereArgs: [categoryId],
      );
    });
  }

  @override
  Future<List<String>> listTags() async {
    final tags = <String>{};
    final stored = await _db.query(
      'tags',
      columns: ['name'],
      where: 'standalone = 1',
    );
    for (final row in stored) {
      final text = '${row['name'] ?? ''}'.trim();
      if (text.isNotEmpty) tags.add(text);
    }
    final attached = await _db.rawQuery('''
      SELECT DISTINCT t.name AS name
      FROM tags t
      JOIN doc_tags dt ON dt.tag_id = t.id
      JOIN documents d ON d.id = dt.doc_id
      WHERE d.in_stream = 1 AND d.trashed_at IS NULL
    ''');
    for (final row in attached) {
      final text = '${row['name'] ?? ''}'.trim();
      if (text.isNotEmpty) tags.add(text);
    }
    final list = tags.toList();
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  @override
  Future<void> saveTag(String name) async {
    final value = name.trim();
    if (value.isEmpty) return;
    await ensureTagId(_db, value, standalone: true);
  }

  @override
  Future<void> renameTag(String from, String to) async {
    final source = from.trim();
    final target = to.trim();
    if (source.isEmpty || target.isEmpty || source == target) return;
    await _db.transaction((txn) async {
      final sourceRows = await txn.query(
        'tags',
        columns: ['id', 'standalone'],
        where: 'name = ?',
        whereArgs: [source],
        limit: 1,
      );
      if (sourceRows.isEmpty) {
        await ensureTagId(txn, target);
        return;
      }
      final sourceId = (sourceRows.first['id'] as num).toInt();
      final sourceStandalone =
          (sourceRows.first['standalone'] as num?)?.toInt() == 1;
      final targetRows = await txn.query(
        'tags',
        columns: ['id', 'standalone'],
        where: 'name = ?',
        whereArgs: [target],
        limit: 1,
      );
      int targetId;
      if (targetRows.isEmpty) {
        targetId = await txn.insert('tags', {
          'name': target,
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'standalone': sourceStandalone ? 1 : 0,
        });
      } else {
        targetId = (targetRows.first['id'] as num).toInt();
        if (sourceStandalone &&
            (targetRows.first['standalone'] as num?)?.toInt() != 1) {
          await txn.update(
            'tags',
            {'standalone': 1},
            where: 'id = ?',
            whereArgs: [targetId],
          );
        }
      }
      await _mergeTagLinks(txn, 'doc_tags', 'doc_id', sourceId, targetId);
      await _mergeTagLinks(
        txn,
        'template_tags',
        'template_id',
        sourceId,
        targetId,
      );
      await txn.delete('tags', where: 'id = ?', whereArgs: [sourceId]);
    });
  }

  Future<void> _mergeTagLinks(
    Transaction txn,
    String table,
    String ownerColumn,
    int sourceId,
    int targetId,
  ) async {
    final rows = await txn.query(
      table,
      columns: [ownerColumn, 'position'],
      where: 'tag_id = ?',
      whereArgs: [sourceId],
    );
    for (final row in rows) {
      final owner = '${row[ownerColumn]}';
      final existing = await txn.query(
        table,
        columns: [ownerColumn],
        where: '$ownerColumn = ? AND tag_id = ?',
        whereArgs: [owner, targetId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await txn.delete(
          table,
          where: '$ownerColumn = ? AND tag_id = ?',
          whereArgs: [owner, sourceId],
        );
      } else {
        await txn.update(
          table,
          {'tag_id': targetId},
          where: '$ownerColumn = ? AND tag_id = ?',
          whereArgs: [owner, sourceId],
        );
      }
    }
  }

  @override
  Future<void> deleteTag(String name) async {
    final target = name.trim();
    if (target.isEmpty) return;
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'tags',
        columns: ['id'],
        where: 'name = ?',
        whereArgs: [target],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final tagId = (rows.first['id'] as num).toInt();
      await txn.delete('doc_tags', where: 'tag_id = ?', whereArgs: [tagId]);
      await txn.delete(
        'template_tags',
        where: 'tag_id = ?',
        whereArgs: [tagId],
      );
      await txn.delete('tags', where: 'id = ?', whereArgs: [tagId]);
    });
  }

  Future<List<Entry>> _mapRows(List<Map<String, Object?>> rows) async {
    if (rows.isEmpty) return const [];
    final ids = rows.map((row) => '${row['id']}').toList();
    final tagsMap = await loadDocTags(_db, ids);
    final linksMap = await _loadLegacyLinks(ids);
    final historyMap = await _loadHistory(ids);
    final result = <Entry>[];
    for (final row in rows) {
      final docId = '${row['id']}';
      final kind = '${row['kind'] ?? 'note'}';
      final isFile = kind == 'file';
      result.add(
        Entry(
          id: isFile ? 'file_$docId' : docId,
          title: '${row['title'] ?? ''}',
          body: '${row['body'] ?? ''}',
          category: '${row['category_name'] ?? ''}',
          tags: tagsMap[docId] ?? const [],
          linkedFileIds: isFile ? [docId] : (linksMap[docId] ?? const []),
          createdAt: epochMsToDate(row['created_at']),
          updatedAt: epochMsToDate(row['updated_at']),
          history: historyMap[docId] ?? const [],
          pinned: (row['pinned'] as num?)?.toInt() == 1,
          trashedAt: epochMsToDateNullable(row['trashed_at']),
        ),
      );
    }
    return result;
  }

  Future<Map<String, List<String>>> _loadLegacyLinks(List<String> ids) async {
    final placeholders = List.filled(ids.length, '?').join(',');
    final rows = await _db.rawQuery(
      'SELECT doc_id, file_id FROM legacy_file_links '
      'WHERE doc_id IN ($placeholders) '
      'ORDER BY doc_id, position, rowid',
      ids,
    );
    final result = <String, List<String>>{};
    for (final row in rows) {
      final docId = '${row['doc_id']}';
      (result[docId] ??= <String>[]).add('${row['file_id']}');
    }
    return result;
  }

  Future<Map<String, List<EntryHistory>>> _loadHistory(List<String> ids) async {
    final placeholders = List.filled(ids.length, '?').join(',');
    final rows = await _db.rawQuery(
      'SELECT doc_id, at, delta, size, first FROM doc_revisions '
      'WHERE doc_id IN ($placeholders) '
      'ORDER BY doc_id, id',
      ids,
    );
    final result = <String, List<EntryHistory>>{};
    for (final row in rows) {
      final docId = '${row['doc_id']}';
      (result[docId] ??= <EntryHistory>[]).add(
        EntryHistory(
          at: epochMsToDate(row['at']),
          delta: (row['delta'] as num?)?.toInt() ?? 0,
          size: (row['size'] as num?)?.toInt() ?? 0,
          first: (row['first'] as num?)?.toInt() == 1,
        ),
      );
    }
    return result;
  }
}
