// ignore_for_file: prefer_initializing_formals
// 导入职责：旧版数据包、资料文件、Markdown/资料文档、分享条目。
// 只负责把文件转成数据并通过仓库/控制器落盘，不处理登录、备份或同步。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../core/logging/run_log.dart';
import '../data/db/app_database.dart';
import '../data/legacy/legacy_importer.dart';
import '../data/models/entry.dart';
import '../data/models/library_file.dart';
import '../data/repositories/entry_repository.dart';
import '../data/repositories/file_repository.dart';
import '../data/share/entry_share.dart';
import '../data/storage/file_store.dart';
import 'entries_controller.dart';
import 'files_controller.dart';
import 'templates_controller.dart';

/// 拖入/选择文档导入后的结果汇总。
class DocumentImportResult {
  const DocumentImportResult({
    required this.documents,
    required this.files,
    required this.failed,
    this.errors = const [],
  });

  final int documents;
  final int files;
  final int failed;
  final List<String> errors;

  int get total => documents + files;
  bool get hasFailures => failed > 0;

  String get label {
    final parts = <String>[];
    if (documents > 0) parts.add('已导入 $documents 篇文档');
    if (files > 0) parts.add('$files 份资料');
    if (parts.isEmpty) return failed > 0 ? '没有导入任何文件' : '没有可导入的文件';
    final head = parts.join('、');
    return failed > 0 ? '$head；$failed 个失败' : head;
  }
}

class ImportCoordinator {
  ImportCoordinator({
    required AppDatabase? Function() database,
    required EntryRepository Function() repository,
    required EntriesController entries,
    required FilesController files,
    required TemplatesController templates,
    required VoidCallback onChanged,
  }) : _database = database,
       _repository = repository,
       _entries = entries,
       _files = files,
       _templates = templates,
       _onChanged = onChanged;

  static const Set<String> markdownImportExtensions = {'.md', '.markdown'};
  static const int maxMarkdownImportBytes = 2 * 1024 * 1024;

  final AppDatabase? Function() _database;
  final EntryRepository Function() _repository;
  final EntriesController _entries;
  final FilesController _files;
  final TemplatesController _templates;
  final VoidCallback _onChanged;

  Future<LegacyInspection> inspectLegacy(File zipFile) {
    final current = _database();
    if (current == null) {
      throw StateError('当前没有可导入的数据库');
    }
    return LegacyImporter(
      entries: _repository(),
      files: SqliteFileRepository(current),
      store: FileStore.instance,
      database: current,
    ).inspect(zipFile);
  }

  Future<LegacyImportReport> importLegacy(File zipFile) async {
    final current = _database();
    if (current == null) {
      throw StateError('当前没有可导入的数据库');
    }
    final report = await LegacyImporter(
      entries: _repository(),
      files: SqliteFileRepository(current),
      store: FileStore.instance,
      database: current,
      templates: _templates,
    ).import(zipFile);
    await _entries.load();
    await _files.load();
    await _templates.load();
    await RunLog.instance.info(
      '导入旧版数据：记录 ${report.records}，资料 ${report.files}，'
      '分类 ${report.categories}，跳过 ${report.skipped}，失败 ${report.failed}',
    );
    _onChanged();
    return report;
  }

  Future<int> importFiles(List<String> paths, {String category = ''}) async {
    final imported = await importFilesDetailed(paths, category: category);
    return imported.length;
  }

  Future<List<LibraryFile>> importFilesDetailed(
    List<String> paths, {
    String category = '',
  }) async {
    final imported = await _files.importPaths(paths, category: category);
    for (final file in imported) {
      await _repository().saveEntry(
        Entry(
          id: 'file_${file.id}',
          title: file.name,
          body: file.note,
          category: file.category,
          tags: file.tags,
          linkedFileIds: [file.id],
          createdAt: file.createdAt,
          updatedAt: file.updatedAt,
          history: const [],
        ),
      );
    }
    await _entries.load();
    if (imported.isNotEmpty) {
      await RunLog.instance.info('导入资料文件 ${imported.length} 个');
    }
    _onChanged();
    return imported;
  }

  /// 拖入/选择文件导入（B23）：
  /// - `.md` / `.markdown` 按 UTF-8 读成正文，创建普通条目（标题取文件名）；
  /// - 其他文件仍作为资料文件复制保存，并生成带关联资料的条目，由系统应用打开。
  Future<DocumentImportResult> importDocumentsDetailed(
    List<String> paths, {
    String category = '',
  }) async {
    var documents = 0;
    var files = 0;
    var failed = 0;
    final errors = <String>[];
    final others = <String>[];
    for (final path in paths) {
      final ext = p.extension(path).toLowerCase();
      if (!markdownImportExtensions.contains(ext)) {
        others.add(path);
        continue;
      }
      try {
        final file = File(path);
        if (!await file.exists()) {
          failed += 1;
          errors.add('${p.basename(path)}：文件不存在');
          continue;
        }
        if (await file.length() > maxMarkdownImportBytes) {
          failed += 1;
          errors.add('${p.basename(path)}：文档超过 2MB，未导入');
          continue;
        }
        final bytes = await file.readAsBytes();
        var text = utf8.decode(bytes, allowMalformed: true);
        if (text.startsWith('\uFEFF')) text = text.substring(1);
        final rawName = p.basenameWithoutExtension(path).trim();
        final now = DateTime.now();
        final entry = Entry(
          id: 'doc_${const Uuid().v4()}',
          title: rawName.isEmpty ? '未命名文档' : rawName,
          body: text,
          category: category,
          tags: const [],
          linkedFileIds: const [],
          createdAt: now,
          updatedAt: now,
          history: [
            EntryHistory(
              at: now,
              delta: text.length,
              size: text.length,
              first: true,
            ),
          ],
        );
        await _repository().saveEntry(entry);
        documents += 1;
      } catch (error) {
        failed += 1;
        errors.add('${p.basename(path)}：$error');
      }
    }
    if (others.isNotEmpty) {
      final imported = await importFilesDetailed(others, category: category);
      files = imported.length;
      failed += others.length - imported.length;
    }
    if (documents > 0) await _entries.load();
    if (documents > 0 || files > 0) {
      await RunLog.instance.info('导入文档 $documents 篇，资料 $files 个');
      _onChanged();
    }
    return DocumentImportResult(
      documents: documents,
      files: files,
      failed: failed,
      errors: errors,
    );
  }

  /// 导入局域网/分享收到的条目包，返回成功导入的缓存路径。
  Future<List<String>> importSharedEntries(List<String> paths) async {
    final imported = <String>[];
    for (final path in paths) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        if (await file.length() > 2 * 1024 * 1024) {
          await RunLog.instance.error('条目分享包过大：$path');
          continue;
        }
        final payload = EntrySharePayload.tryParse(await file.readAsString());
        if (payload == null) {
          await RunLog.instance.error('条目分享包格式不正确：$path');
          continue;
        }
        await _repository().saveEntry(payload.toEntry());
        imported.add(path);
      } catch (error) {
        await RunLog.instance.error('导入分享条目失败：$path $error');
      }
    }
    if (imported.isEmpty) return imported;
    await _entries.load();
    await RunLog.instance.info('导入分享条目 ${imported.length} 条');
    _onChanged();
    return imported;
  }
}
