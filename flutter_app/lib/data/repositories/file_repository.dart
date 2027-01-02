import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../db/schema_helpers.dart';
import '../models/library_file.dart';

abstract class FileRepository {
  Future<List<LibraryFile>> listFiles();

  Future<LibraryFile?> getFile(String id);

  Future<void> saveFile(LibraryFile file);

  Future<void> deleteFile(String id);
}

/// v8 实现：资料是 `documents(kind='file')` + `doc_attachment`（1:1）。
class SqliteFileRepository implements FileRepository {
  SqliteFileRepository(this._database);

  final AppDatabase _database;

  Database get _db => _database.db;

  static const String _selectFiles = '''
    SELECT d.id AS id, d.title AS name, d.created_at AS created_at,
           d.updated_at AS updated_at, d.trashed_at AS trashed_at,
           c.name AS category_name,
           b.body AS note,
           a.ext AS ext, a.size AS size, a.stored_name AS stored_name,
           a.sha256 AS sha256
    FROM documents d
    JOIN doc_attachment a ON a.doc_id = d.id
    LEFT JOIN categories c ON c.id = d.category_id
    LEFT JOIN doc_bodies b ON b.doc_id = d.id
  ''';

  @override
  Future<List<LibraryFile>> listFiles() async {
    // 注意：`documents.trashed_at` 表示「时间轴上的条目进了回收站」，
    // 资料本体仍应留在文件库里，所以这里不按 trashed_at 过滤。
    final rows = await _db.rawQuery(
      '$_selectFiles '
      "WHERE d.kind = 'file' "
      'ORDER BY d.updated_at DESC',
    );
    return _mapRows(rows);
  }

  @override
  Future<LibraryFile?> getFile(String id) async {
    final rows = await _db.rawQuery(
      '$_selectFiles '
      "WHERE d.kind = 'file' AND d.id = ? LIMIT 1",
      [id],
    );
    if (rows.isEmpty) return null;
    final mapped = await _mapRows(rows);
    return mapped.first;
  }

  @override
  Future<void> saveFile(LibraryFile file) async {
    await _db.transaction((txn) async {
      final categoryId = await ensureCategoryId(txn, file.category);
      final sha = file.sha256.trim();
      final contentHash = computeDocContentHash(
        title: file.name,
        body: file.note,
        category: file.category,
        tags: file.tags,
        attachmentHashes: sha.isEmpty ? const [] : [sha],
      );
      await txn.rawInsert(
        '''
        INSERT INTO documents
          (id, kind, title, category_id, content_hash, in_stream, pinned,
           created_at, updated_at, trashed_at)
        VALUES (?, 'file', ?, ?, ?, 0, 0, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          kind = 'file',
          title = excluded.title,
          category_id = excluded.category_id,
          content_hash = excluded.content_hash,
          created_at = excluded.created_at,
          updated_at = excluded.updated_at
        ''',
        [
          file.id,
          file.name,
          categoryId,
          contentHash,
          toEpochMs(file.createdAt),
          toEpochMs(file.updatedAt),
          toEpochMsNullable(file.trashedAt),
        ],
      );
      await txn.rawInsert(
        '''
        INSERT INTO doc_bodies (doc_id, body) VALUES (?, ?)
        ON CONFLICT(doc_id) DO UPDATE SET body = excluded.body
        ''',
        [file.id, file.note],
      );
      await txn.rawInsert(
        '''
        INSERT INTO doc_attachment (doc_id, ext, size, stored_name, sha256)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(doc_id) DO UPDATE SET
          ext = excluded.ext,
          size = excluded.size,
          stored_name = excluded.stored_name,
          sha256 = excluded.sha256
        ''',
        [file.id, file.ext, file.size, file.storedName, sha],
      );
      await replaceDocTags(txn, file.id, file.tags);
    });
  }

  @override
  Future<void> deleteFile(String id) async {
    await _db.delete(
      'documents',
      where: "id = ? AND kind = 'file'",
      whereArgs: [id],
    );
  }

  Future<List<LibraryFile>> _mapRows(List<Map<String, Object?>> rows) async {
    if (rows.isEmpty) return const [];
    final ids = rows.map((row) => '${row['id']}').toList();
    final tagsMap = await loadDocTags(_db, ids);
    return rows.map((row) {
      final id = '${row['id']}';
      return LibraryFile(
        id: id,
        name: '${row['name'] ?? ''}',
        category: '${row['category_name'] ?? ''}',
        ext: '${row['ext'] ?? ''}',
        size: (row['size'] as num?)?.toInt() ?? 0,
        storedName: '${row['stored_name'] ?? ''}',
        tags: tagsMap[id] ?? const [],
        note: '${row['note'] ?? ''}',
        createdAt: epochMsToDate(row['created_at']),
        updatedAt: epochMsToDate(row['updated_at']),
        trashedAt: epochMsToDateNullable(row['trashed_at']),
        sha256: '${row['sha256'] ?? ''}',
      );
    }).toList(growable: false);
  }
}
