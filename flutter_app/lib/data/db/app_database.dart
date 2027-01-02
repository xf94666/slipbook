import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/app_paths.dart';
import 'schema_helpers.dart';

/// SlipBook 本地数据库。
///
/// v8 结构采用「基础表 + 扩展表」：
/// - 基础表：`documents`（所有文档的统一身份与元数据）、`doc_bodies`（正文）；
/// - 结构表：`categories` / `tags` + `doc_tags` / `template_tags` 关联表；
/// - 扩展表：`doc_attachment`（资料原件，1:1）、`doc_revisions`（编辑历史，1:N）、
///   `legacy_file_links`（旧版 `linkedFileIds` 关联，1:N）；
/// - 系统表：`app_meta`（KV 杂项状态）、`schema_migrations`（已执行迁移登记）。
///
/// 以后加功能原则上只新增扩展表或往 `app_meta` 加 key，不改上面的基础表。
class AppDatabase {
  AppDatabase._(this.db, {this.path});

  final Database db;
  final String? path;

  static const int schemaVersion = kSchemaVersion;

  static Future<AppDatabase> open({String? owner}) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      sqflite.databaseFactory = databaseFactoryFfi;
    }
    final dir = await appSupportDirectory();
    final ownerKey = (owner ?? '').trim();
    final safeOwner = ownerKey
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName = safeOwner.isEmpty
        ? 'slipbook.db'
        : 'slipbook_${safeOwner.substring(0, safeOwner.length > 40 ? 40 : safeOwner.length)}.db';
    final path = p.join(dir.path, fileName);
    return openAt(path);
  }

  static Future<AppDatabase> openAt(String path) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      sqflite.databaseFactory = databaseFactoryFfi;
    }
    final database = await sqflite.openDatabase(
      path,
      version: schemaVersion,
      onConfigure: _configure,
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    );
    return AppDatabase._(database, path: path);
  }

  static Future<AppDatabase> openInMemory() async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: _configure,
        onCreate: _createSchema,
        onUpgrade: _upgradeSchema,
      ),
    );
    return AppDatabase._(database);
  }

  static Future<void> _configure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  static Future<void> _createSchema(Database db, int version) =>
      _migrate(db, 0, version);

  static Future<void> _upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) => _migrate(db, oldVersion, newVersion);

  /// 新库从 0 开始、旧库从当前版本继续，共用同一条迁移链。
  static Future<void> _migrate(Database db, int from, int to) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS schema_migrations (
        version INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        applied_at INTEGER NOT NULL
      )
    ''');
    for (var version = from + 1; version <= to; version++) {
      switch (version) {
        case 1:
          await _toV1(db);
        case 2:
          await _toV2(db);
        case 3:
          await _toV3(db);
        case 4:
          await _toV4(db);
        case 5:
          await _toV5(db);
        case 6:
          await _toV6(db);
        case 7:
          await _toV7(db);
        case 8:
          await _toV8(db);
        default:
          throw StateError('未知的数据库迁移版本：$version');
      }
      await db.insert('schema_migrations', {
        'version': version,
        'name': 'v$version',
        'applied_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  // ---- v1–v7：旧版结构，仅用于让新库和旧库走同一条迁移链 ----

  static Future<void> _toV1(Database db) async {
    await db.execute('''
      CREATE TABLE entries (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL DEFAULT '[]',
        linked_file_ids TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        history TEXT NOT NULL DEFAULT '[]'
      )
    ''');
  }

  static Future<void> _toV2(Database db) async {
    await db.execute(
      'ALTER TABLE entries ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0',
    );
  }

  static Future<void> _toV3(Database db) async {
    await db.execute('ALTER TABLE entries ADD COLUMN trashed_at TEXT');
  }

  static Future<void> _toV4(Database db) async {
    await db.execute('''
      CREATE TABLE files (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        ext TEXT NOT NULL DEFAULT '',
        size INTEGER NOT NULL DEFAULT 0,
        stored_name TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL DEFAULT '[]',
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        trashed_at TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_files_updated_at ON files(updated_at DESC)',
    );
  }

  static Future<void> _toV5(Database db) async {
    await db.execute('''
      CREATE TABLE tags (
        name TEXT PRIMARY KEY,
        created_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _toV6(Database db) async {
    await db.execute('''
      CREATE TABLE templates (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL DEFAULT '',
        title TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _toV7(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_updated_at '
      'ON entries(updated_at DESC)',
    );
  }

  // ---- v8：重构为 基础表 + 扩展表 ----

  static Future<void> _toV8(Database db) async {
    // 旧库可能来自不同历史版本（v1–v7），缺表时按空表处理。
    for (final name in const [
      'entries',
      'categories',
      'tags',
      'templates',
      'files',
    ]) {
      if (await _hasTable(db, name)) {
        await db.execute('ALTER TABLE $name RENAME TO _v7_$name');
      }
    }
    await db.execute('DROP INDEX IF EXISTS idx_entries_updated_at');
    await db.execute('DROP INDEX IF EXISTS idx_files_updated_at');

    await _createV8Tables(db);
    await _copyV7Data(db);

    for (final name in const [
      'entries',
      'categories',
      'tags',
      'templates',
      'files',
    ]) {
      if (await _hasTable(db, '_v7_$name')) {
        await db.execute('DROP TABLE _v7_$name');
      }
    }
    final fkIssues = await db.rawQuery('PRAGMA foreign_key_check');
    if (fkIssues.isNotEmpty) {
      throw StateError('数据库升级后外键校验失败：${fkIssues.length} 行不一致');
    }
  }

  static Future<bool> _hasTable(Database db, String name) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [name],
    );
    return rows.isNotEmpty;
  }

  static Future<void> _createV8Tables(Database db) async {
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE tags (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        created_at INTEGER NOT NULL,
        standalone INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL DEFAULT 'note',
        title TEXT NOT NULL DEFAULT '',
        category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
        content_hash TEXT NOT NULL DEFAULT '',
        in_stream INTEGER NOT NULL DEFAULT 1,
        pinned INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        trashed_at INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_documents_updated_at ON documents(updated_at DESC)',
    );
    await db.execute('CREATE INDEX idx_documents_kind ON documents(kind)');
    await db.execute('''
      CREATE TABLE doc_bodies (
        doc_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
        body TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE doc_attachment (
        doc_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
        ext TEXT NOT NULL DEFAULT '',
        size INTEGER NOT NULL DEFAULT 0,
        stored_name TEXT NOT NULL DEFAULT '',
        sha256 TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE doc_tags (
        doc_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
        position INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (doc_id, tag_id)
      )
    ''');
    await db.execute('CREATE INDEX idx_doc_tags_tag ON doc_tags(tag_id)');
    await db.execute('''
      CREATE TABLE doc_revisions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        doc_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
        at INTEGER NOT NULL,
        delta INTEGER NOT NULL DEFAULT 0,
        size INTEGER NOT NULL DEFAULT 0,
        first INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_doc_revisions_doc ON doc_revisions(doc_id, id)',
    );
    await db.execute('''
      CREATE TABLE legacy_file_links (
        doc_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
        file_id TEXT NOT NULL,
        position INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (doc_id, file_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE templates (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL DEFAULT '',
        title TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL DEFAULT '',
        category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE template_tags (
        template_id TEXT NOT NULL REFERENCES templates(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
        position INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (template_id, tag_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_template_tags_tag ON template_tags(tag_id)',
    );
    await db.execute('''
      CREATE TABLE app_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL DEFAULT ''
      )
    ''');
  }

  static Future<void> _copyV7Data(Database db) async {
    final oldEntries = await _hasTable(db, '_v7_entries')
        ? await db.query('_v7_entries')
        : const <Map<String, Object?>>[];
    final oldFiles = await _hasTable(db, '_v7_files')
        ? await db.query('_v7_files')
        : const <Map<String, Object?>>[];
    final oldCategories = await _hasTable(db, '_v7_categories')
        ? await db.query('_v7_categories')
        : const <Map<String, Object?>>[];
    final oldTags = await _hasTable(db, '_v7_tags')
        ? await db.query('_v7_tags')
        : const <Map<String, Object?>>[];
    final oldTemplates = await _hasTable(db, '_v7_templates')
        ? await db.query('_v7_templates')
        : const <Map<String, Object?>>[];

    final oldFilesById = {for (final file in oldFiles) '${file['id']}': file};
    final shadowByFileId = <String, Map<String, Object?>>{};
    for (final entry in oldEntries) {
      final id = '${entry['id'] ?? ''}';
      if (!id.startsWith('file_')) continue;
      final fileId = id.substring(5);
      if (oldFilesById.containsKey(fileId)) {
        shadowByFileId[fileId] = entry;
      }
    }

    // 1. 分类：旧分类表 ∪ 条目/资料/模板行内分类名。
    final categoryNames = <String>[];
    void addCategory(String raw) {
      final value = raw.trim();
      if (value.isEmpty) return;
      if (!categoryNames.contains(value)) categoryNames.add(value);
    }

    for (final row in oldCategories) {
      addCategory('${row['name'] ?? ''}');
    }
    for (final row in oldEntries) {
      addCategory('${row['category'] ?? ''}');
    }
    for (final row in oldFiles) {
      addCategory('${row['category'] ?? ''}');
    }
    for (final row in oldTemplates) {
      addCategory('${row['category'] ?? ''}');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final categoryIds = <String, int>{};
    for (final name in categoryNames) {
      final id = await db.insert('categories', {
        'name': name,
        'created_at': now,
      });
      categoryIds[name] = id;
    }
    int? categoryIdOf(Object? raw) {
      final value = '${raw ?? ''}'.trim();
      return value.isEmpty ? null : categoryIds[value];
    }

    // 2. 标签：旧 tags 表是手动新建的空标签（standalone=1），
    //    条目/资料/模板里的标签名自动入库（standalone=0）。
    final standaloneTags = <String>{};
    final allTagNames = <String>[];
    void addTag(String raw, {bool standalone = false}) {
      final value = raw.trim();
      if (value.isEmpty) return;
      if (standalone) standaloneTags.add(value);
      if (!allTagNames.contains(value)) allTagNames.add(value);
    }

    for (final row in oldTags) {
      addTag('${row['name'] ?? ''}', standalone: true);
    }
    for (final row in oldEntries) {
      for (final tag in parseJsonStringList(row['tags'])) {
        addTag(tag);
      }
    }
    for (final row in oldFiles) {
      for (final tag in parseJsonStringList(row['tags'])) {
        addTag(tag);
      }
    }
    for (final row in oldTemplates) {
      for (final tag in parseJsonStringList(row['tags'])) {
        addTag(tag);
      }
    }
    final tagIds = <String, int>{};
    for (final name in allTagNames) {
      final id = await db.insert('tags', {
        'name': name,
        'created_at': now,
        'standalone': standaloneTags.contains(name) ? 1 : 0,
      });
      tagIds[name] = id;
    }

    Future<void> writeTags(
      String ownerId,
      String table,
      String ownerColumn,
      List<String> tags,
    ) async {
      final seen = <String>{};
      var position = 0;
      for (final tag in normalizeNames(tags)) {
        final id = tagIds[tag];
        if (id == null || !seen.add(tag)) continue;
        await db.insert(table, {
          ownerColumn: ownerId,
          'tag_id': id,
          'position': position++,
        });
      }
    }

    Future<void> writeHistory(String docId, Object? rawHistory) async {
      if (rawHistory is! String || rawHistory.isEmpty) return;
      List<dynamic> items;
      try {
        final decoded = jsonDecode(rawHistory);
        if (decoded is! List) return;
        items = decoded;
      } catch (_) {
        return;
      }
      for (final item in items) {
        if (item is! Map) continue;
        final at = legacyDateToMs(item['at']) ?? 0;
        await db.insert('doc_revisions', {
          'doc_id': docId,
          'at': at,
          'delta': (item['delta'] as num?)?.toInt() ?? 0,
          'size': (item['size'] as num?)?.toInt() ?? 0,
          'first': item['first'] == true ? 1 : 0,
        });
      }
    }

    // 3. 资料：files 表 + 同名影子条目 file_<id> 合并成 kind='file' 的正式文档。
    final consumedEntryIds = <String>{};
    for (final file in oldFiles) {
      final fileId = '${file['id'] ?? ''}';
      if (fileId.isEmpty) continue;
      final shadow = shadowByFileId[fileId];
      if (shadow != null) consumedEntryIds.add('file_$fileId');

      final title = shadow != null
          ? '${shadow['title'] ?? file['name'] ?? ''}'
          : '${file['name'] ?? ''}';
      final body = shadow != null
          ? '${shadow['body'] ?? file['note'] ?? ''}'
          : '${file['note'] ?? ''}';
      final categoryRaw = shadow != null
          ? '${shadow['category'] ?? file['category'] ?? ''}'
          : '${file['category'] ?? ''}';
      final categoryName = categoryRaw.trim();
      final tags = shadow != null
          ? parseJsonStringList(shadow['tags'])
          : parseJsonStringList(file['tags']);
      final createdAt =
          legacyDateToMs(shadow?['created_at']) ??
          legacyDateToMs(file['created_at']) ??
          now;
      final updatedAt =
          legacyDateToMs(shadow?['updated_at']) ??
          legacyDateToMs(file['updated_at']) ??
          createdAt;
      final trashedAt = shadow != null
          ? legacyDateToMs(shadow['trashed_at'])
          : legacyDateToMs(file['trashed_at']);
      final pinned = shadow != null
          ? ((shadow['pinned'] as num?)?.toInt() ?? 0)
          : 0;
      final storedName = '${file['stored_name'] ?? ''}';
      final sha = '${file['sha256'] ?? ''}';
      final contentHash = computeDocContentHash(
        title: title,
        body: body,
        category: categoryName,
        tags: tags,
        attachmentHashes: sha.isEmpty ? const [] : [sha],
      );
      await db.insert('documents', {
        'id': fileId,
        'kind': 'file',
        'title': title,
        'category_id': categoryIdOf(categoryRaw),
        'content_hash': contentHash,
        'in_stream': shadow != null ? 1 : 0,
        'pinned': pinned,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'trashed_at': trashedAt,
      });
      await db.insert('doc_bodies', {'doc_id': fileId, 'body': body});
      await db.insert('doc_attachment', {
        'doc_id': fileId,
        'ext': '${file['ext'] ?? ''}',
        'size': (file['size'] as num?)?.toInt() ?? 0,
        'stored_name': storedName,
        'sha256': sha,
      });
      await writeTags(fileId, 'doc_tags', 'doc_id', tags);
      await writeHistory(fileId, shadow?['history']);
    }

    // 4. 普通笔记（含找不到对应 files 行的 file_ 条目，按普通笔记保留）。
    for (final entry in oldEntries) {
      final id = '${entry['id'] ?? ''}';
      if (id.isEmpty || consumedEntryIds.contains(id)) continue;
      final title = '${entry['title'] ?? ''}';
      final body = '${entry['body'] ?? ''}';
      final categoryRaw = '${entry['category'] ?? ''}';
      final categoryName = categoryRaw.trim();
      final tags = parseJsonStringList(entry['tags']);
      final createdAt = legacyDateToMs(entry['created_at']) ?? now;
      final updatedAt = legacyDateToMs(entry['updated_at']) ?? createdAt;
      final trashedAt = legacyDateToMs(entry['trashed_at']);
      final pinned = (entry['pinned'] as num?)?.toInt() ?? 0;
      final contentHash = computeDocContentHash(
        title: title,
        body: body,
        category: categoryName,
        tags: tags,
      );
      await db.insert('documents', {
        'id': id,
        'kind': 'note',
        'title': title,
        'category_id': categoryIdOf(categoryRaw),
        'content_hash': contentHash,
        'in_stream': 1,
        'pinned': pinned,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'trashed_at': trashedAt,
      });
      await db.insert('doc_bodies', {'doc_id': id, 'body': body});
      await writeTags(id, 'doc_tags', 'doc_id', tags);
      await writeHistory(id, entry['history']);
      final linked = parseJsonStringList(entry['linked_file_ids']);
      var position = 0;
      for (final fileId in linked) {
        await db.insert('legacy_file_links', {
          'doc_id': id,
          'file_id': fileId,
          'position': position++,
        });
      }
    }

    // 5. 模板。
    for (final row in oldTemplates) {
      final id = '${row['id'] ?? ''}';
      if (id.isEmpty) continue;
      final tags = parseJsonStringList(row['tags']);
      await db.insert('templates', {
        'id': id,
        'name': '${row['name'] ?? ''}',
        'title': '${row['title'] ?? ''}',
        'body': '${row['body'] ?? ''}',
        'category_id': categoryIdOf(row['category']),
        'created_at': legacyDateToMs(row['created_at']) ?? now,
        'updated_at':
            legacyDateToMs(row['updated_at']) ??
            legacyDateToMs(row['created_at']) ??
            now,
      });
      await writeTags(id, 'template_tags', 'template_id', tags);
    }
  }

  Future<void> close() => db.close();
}
