import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipbook/data/db/app_database.dart';
import 'package:slipbook/data/models/entry.dart';
import 'package:slipbook/data/models/entry_template.dart';
import 'package:slipbook/data/repositories/entry_repository.dart';
import 'package:slipbook/data/repositories/file_repository.dart';
import 'package:slipbook/data/repositories/template_repository.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<sqflite.Database> _createV7Database(String path) async {
  sqfliteFfiInit();
  sqflite.databaseFactory = databaseFactoryFfi;
  final db = await sqflite.openDatabase(
    path,
    options: sqflite.OpenDatabaseOptions(
      version: 7,
      onCreate: (db, version) async {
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
            history TEXT NOT NULL DEFAULT '[]',
            pinned INTEGER NOT NULL DEFAULT 0,
            trashed_at TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_entries_updated_at ON entries(updated_at DESC)',
        );
        await db.execute('''
          CREATE TABLE categories (
            name TEXT PRIMARY KEY,
            created_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE tags (
            name TEXT PRIMARY KEY,
            created_at TEXT NOT NULL
          )
        ''');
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
      },
    ),
  );
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('v7 升级到 v8 后笔记、资料、分类、标签、历史、模板都保留', () async {
    final temp = await Directory.systemTemp.createTemp('shijian-v8-migrate-');
    final path = '${temp.path}/old.db';
    final old = await _createV7Database(path);
    final now = DateTime(2026, 12, 25, 10).toIso8601String();

    await old.insert('categories', {'name': '数学', 'created_at': now});
    await old.insert('categories', {'name': '空分类', 'created_at': now});
    await old.insert('tags', {'name': '空标签', 'created_at': now});

    await old.insert('entries', {
      'id': 'n1',
      'title': '笔记',
      'body': '笔记正文',
      'category': '数学',
      'tags': jsonEncode(['重点', '复习']),
      'linked_file_ids': jsonEncode(['f1', 'gone']),
      'created_at': now,
      'updated_at': now,
      'history': jsonEncode([
        {'at': now, 'delta': 10, 'size': 10, 'first': true},
      ]),
      'pinned': 1,
    });
    await old.insert('files', {
      'id': 'f1',
      'name': '资料名',
      'category': '数学',
      'ext': '.txt',
      'size': 3,
      'stored_name': 'f1_资料名.txt',
      'tags': jsonEncode(['文件标签']),
      'note': '文件库备注',
      'created_at': now,
      'updated_at': now,
    });
    await old.insert('entries', {
      'id': 'file_f1',
      'title': '资料标题',
      'body': '资料备注',
      'category': '旧类',
      'tags': jsonEncode(['重点']),
      'linked_file_ids': jsonEncode(['f1']),
      'created_at': now,
      'updated_at': now,
      'history': '[]',
      'pinned': 1,
    });
    await old.insert('files', {
      'id': 'f2',
      'name': '未上时间轴的资料',
      'category': '数学',
      'ext': '.png',
      'size': 4,
      'stored_name': 'f2_图.png',
      'tags': jsonEncode(['文件标签']),
      'note': '',
      'created_at': now,
      'updated_at': now,
    });
    await old.insert('templates', {
      'id': 't1',
      'name': '模板',
      'title': '模板标题',
      'body': '模板正文',
      'category': '数学',
      'tags': jsonEncode(['重点']),
      'created_at': now,
      'updated_at': now,
    });
    await old.close();

    final db = await AppDatabase.openAt(path);
    final entries = SqliteEntryRepository(db);
    final files = SqliteFileRepository(db);
    final templates = SqliteTemplateRepository(db);

    final list = await entries.listEntries();
    expect(list.map((e) => e.id).toSet(), {'n1', 'file_f1'});
    final note = list.firstWhere((e) => e.id == 'n1');
    expect(note.title, '笔记');
    expect(note.category, '数学');
    expect(note.tags, ['重点', '复习']);
    expect(note.linkedFileIds, ['f1', 'gone']);
    expect(note.history.single.first, isTrue);
    expect(note.history.single.delta, 10);

    final fileEntry = list.firstWhere((e) => e.id == 'file_f1');
    expect(fileEntry.title, '资料标题');
    expect(fileEntry.body, '资料备注');
    expect(fileEntry.category, '旧类');
    expect(fileEntry.tags, ['重点']);
    expect(fileEntry.linkedFileIds, ['f1']);
    expect(fileEntry.pinned, isTrue);

    final library = await files.listFiles();
    expect(library.map((f) => f.id).toSet(), {'f1', 'f2'});
    final f1 = library.firstWhere((f) => f.id == 'f1');
    expect(f1.name, '资料标题');
    expect(f1.note, '资料备注');
    expect(f1.tags, ['重点']);
    expect(f1.storedName, 'f1_资料名.txt');
    final f2 = library.firstWhere((f) => f.id == 'f2');
    expect(f2.name, '未上时间轴的资料');
    expect(f2.tags, ['文件标签']);

    expect(await entries.listCategories(), containsAll(['数学', '旧类', '空分类']));
    final tags = await entries.listTags();
    expect(tags, containsAll(['重点', '复习', '空标签']));
    expect(tags, isNot(contains('文件标签')));

    final templateList = await templates.listTemplates();
    expect(templateList.single.id, 't1');
    expect(templateList.single.category, '数学');
    expect(templateList.single.tags, ['重点']);

    final versions = await db.db.query('schema_migrations');
    expect(versions.map((v) => v['version']).toSet(), contains(8));

    // 删掉资料条目不影响资料本身；回收站只影响时间轴。
    await entries.trashEntry('file_f1');
    expect((await entries.listEntries()).map((e) => e.id), ['n1']);
    expect((await entries.listTrash()).map((e) => e.id), ['file_f1']);
    expect((await files.listFiles()).length, 2);
    await entries.restoreEntry('file_f1');
    expect(
      (await entries.listEntries()).map((e) => e.id).toSet(),
      {'n1', 'file_f1'},
    );
    await entries.deleteEntry('file_f1');
    expect(await entries.getEntry('file_f1'), isNull);
    expect(await files.getFile('f1'), isNotNull);

    // 删除普通笔记时子表随外键级联清理。
    await entries.deleteEntry('n1');
    expect(await db.db.query('doc_bodies', where: 'doc_id = ?', whereArgs: ['n1']), isEmpty);
    expect(await db.db.query('doc_tags', where: 'doc_id = ?', whereArgs: ['n1']), isEmpty);
    expect(await db.db.query('doc_revisions', where: 'doc_id = ?', whereArgs: ['n1']), isEmpty);
    expect(await db.db.query('legacy_file_links', where: 'doc_id = ?', whereArgs: ['n1']), isEmpty);

    await db.close();
    await temp.delete(recursive: true);
  });

  test('v8 升级后模板和资料改名、删除标签仍同步', () async {
    final db = await AppDatabase.openInMemory();
    final entries = SqliteEntryRepository(db);
    final files = SqliteFileRepository(db);
    final templates = SqliteTemplateRepository(db);
    final now = DateTime(2026, 12, 26, 9);
    await entries.saveCategory('旧分类');
    await entries.saveEntry(
      Entry(
        id: 'n1',
        title: 't',
        body: 'b',
        category: '旧分类',
        tags: const ['甲'],
        linkedFileIds: const [],
        createdAt: now,
        updatedAt: now,
        history: const [],
      ),
    );
    await templates.saveTemplate(
      EntryTemplate(
        id: 't1',
        name: '模板',
        title: '',
        body: '',
        category: '旧分类',
        tags: const ['甲'],
        createdAt: now,
        updatedAt: now,
      ),
    );
    await entries.renameCategory('旧分类', '新分类');
    await entries.renameTag('甲', '乙');
    expect((await entries.getEntry('n1'))!.category, '新分类');
    expect((await entries.getEntry('n1'))!.tags, ['乙']);
    expect((await templates.listTemplates()).single.category, '新分类');
    expect((await templates.listTemplates()).single.tags, ['乙']);
    await entries.deleteCategory('新分类');
    await entries.deleteTag('乙');
    expect((await entries.getEntry('n1'))!.category, '');
    expect((await entries.getEntry('n1'))!.tags, isEmpty);
    expect((await templates.listTemplates()).single.category, '');
    expect((await templates.listTemplates()).single.tags, isEmpty);
    expect(await files.listFiles(), isEmpty);
    await db.close();
  });
}
