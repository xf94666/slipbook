import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../models/entry.dart';
import '../models/entry_template.dart';
import '../models/library_file.dart';
import '../storage/file_store.dart';

/// 导出包内单个资料原件的校验信息。
class BackupDoc {
  const BackupDoc({
    required this.path,
    required this.name,
    required this.size,
    required this.sha256,
  });

  final String path;
  final String name;
  final int size;
  final String sha256;

  Map<String, Object?> toJson() => {
    'path': path,
    'name': name,
    'size': size,
    'sha256': sha256,
  };

  factory BackupDoc.fromJson(Map<String, dynamic> map) => BackupDoc(
    path: '${map['path'] ?? ''}',
    name: '${map['name'] ?? ''}',
    size: (map['size'] as num?)?.toInt() ?? 0,
    sha256: '${map['sha256'] ?? ''}',
  );
}

/// 导出清单：记录数量、原件清单与 data.json 校验和，供导入端核对。
class BackupManifest {
  const BackupManifest({
    required this.schema,
    required this.exportedAt,
    required this.entryCount,
    required this.recordCount,
    required this.fileCount,
    required this.originalCount,
    required this.categoryCount,
    required this.templateCount,
    required this.dataSha256,
    required this.docs,
  });

  final int schema;
  final String exportedAt;
  final int entryCount;
  final int recordCount;
  final int fileCount;
  final int originalCount;
  final int categoryCount;
  final int templateCount;
  final String dataSha256;
  final List<BackupDoc> docs;

  Map<String, Object?> toJson() => {
    'schema': schema,
    'exportedAt': exportedAt,
    'counts': {
      'entries': entryCount,
      'records': recordCount,
      'documents': entryCount,
      'files': fileCount,
      'originals': originalCount,
      'categories': categoryCount,
      'templates': templateCount,
    },
    'dataSha256': dataSha256,
    'docs': docs.map((doc) => doc.toJson()).toList(),
  };

  factory BackupManifest.fromJson(Map<String, dynamic> map) {
    final counts = map['counts'] is Map
        ? Map<String, dynamic>.from(map['counts'] as Map)
        : const <String, dynamic>{};
    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    final docs = <BackupDoc>[];
    if (map['docs'] is List) {
      for (final item in map['docs'] as List) {
        if (item is Map) {
          docs.add(BackupDoc.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final hasEntries = counts.containsKey('entries');
    return BackupManifest(
      schema: (map['schema'] as num?)?.toInt() ?? 1,
      exportedAt: '${map['exportedAt'] ?? ''}',
      entryCount: hasEntries ? count('entries') : count('documents'),
      recordCount: count('records'),
      fileCount: count('files'),
      originalCount: count('originals'),
      categoryCount: count('categories'),
      templateCount: count('templates'),
      dataSha256: '${map['dataSha256'] ?? ''}',
      docs: docs,
    );
  }
}

class ExportResult {
  const ExportResult({
    required this.bytes,
    required this.manifest,
    required this.fileName,
    required this.warnings,
  });

  final Uint8List bytes;
  final BackupManifest manifest;
  final String fileName;
  final List<String> warnings;

  bool get ok => warnings.isEmpty;
}

/// 导出格式 v3：把笔记与资料统一成 `data.documents`（每条 `kind` 区分），
/// 资料原件放 `docs/<storedName>`，并附 `manifest.json` 校验清单。
///
/// 旧格式（0.7.x / 8.7.2 的 records + filesCache）仍由 [LegacyImporter] 读取，
/// 但新导出的包只面向 v8 及以后的版本，不再做旧版反投影。
class DataExporter {
  DataExporter({
    required this.entries,
    required this.files,
    required this.categories,
    this.templates = const [],
    required this.store,
    required this.accountName,
  });

  static const int exportFormat = 3;

  final List<Entry> entries;
  final List<LibraryFile> files;
  final List<String> categories;
  final List<EntryTemplate> templates;
  final FileStore store;
  final String accountName;

  String get fileName {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'SlipBook-export-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}.zip';
  }

  Future<Uint8List> build() async => (await buildResult()).bytes;

  Future<ExportResult> buildResult() async {
    final filesById = {for (final file in files) file.id: file};
    final shadowByFileId = <String, Entry>{};
    for (final entry in entries) {
      if (entry.id.startsWith('file_') && entry.id.length > 5) {
        final fileId = entry.id.substring(5);
        if (filesById.containsKey(fileId)) {
          shadowByFileId[fileId] = entry;
        }
      }
    }
    final shadowEntryIds = {for (final entry in shadowByFileId.values) entry.id};

    final documents = <Map<String, Object?>>[];
    final warnings = <String>[];
    final archive = Archive();
    final docs = <BackupDoc>[];

    for (final entry in entries) {
      if (shadowEntryIds.contains(entry.id)) continue;
      documents.add({
        'id': entry.id,
        'kind': 'note',
        'title': entry.title,
        'content': entry.body,
        'category': entry.category,
        'tags': entry.tags,
        'linkedFileIds': entry.linkedFileIds,
        'pinned': entry.pinned,
        'inStream': true,
        'createdAt': entry.createdAt.toIso8601String(),
        'updatedAt': entry.updatedAt.toIso8601String(),
        'history': entry.history.map((item) => item.toJson()).toList(),
      });
    }

    for (final file in files) {
      final shadow = shadowByFileId[file.id];
      var digest = file.sha256;
      try {
        final original = await store.fileFor(file.storedName);
        if (await original.exists()) {
          final bytes = await original.readAsBytes();
          digest = sha256.convert(bytes).toString();
          final path = 'docs/${file.storedName}';
          archive.addFile(ArchiveFile(path, bytes.length, bytes));
          docs.add(
            BackupDoc(
              path: path,
              name: file.name,
              size: bytes.length,
              sha256: digest,
            ),
          );
        } else {
          warnings.add('缺少原件：${file.name}（导入后只保留资料信息）');
        }
      } catch (_) {
        warnings.add('原件读取失败：${file.name}（导入后只保留资料信息）');
      }
      documents.add({
        'id': file.id,
        'kind': 'file',
        'title': shadow != null ? shadow.title : file.name,
        'content': shadow != null ? shadow.body : file.note,
        'category': shadow != null ? shadow.category : file.category,
        'tags': shadow != null ? shadow.tags : file.tags,
        'linkedFileIds': [file.id],
        'pinned': shadow?.pinned ?? false,
        'inStream': shadow != null,
        'createdAt': (shadow?.createdAt ?? file.createdAt).toIso8601String(),
        'updatedAt': (shadow?.updatedAt ?? file.updatedAt).toIso8601String(),
        'history': (shadow?.history ?? const <EntryHistory>[])
            .map((item) => item.toJson())
            .toList(),
        'attachment': {
          'ext': file.ext,
          'size': file.size,
          'storedName': file.storedName,
          'sha256': digest,
        },
      });
    }

    final exportedAt = DateTime.now().toIso8601String();
    final payload = {
      'format': exportFormat,
      'schema': exportFormat,
      'exportedAt': exportedAt,
      'account': {
        'id': 'local',
        'name': accountName.isEmpty ? '本机' : accountName,
      },
      'data': {
        'documents': documents,
        'categories': categories,
        'templates': templates.map((template) => template.toJson()).toList(),
      },
    };
    final dataBytes = utf8.encode(jsonEncode(payload));
    archive.addFile(ArchiveFile('data.json', dataBytes.length, dataBytes));
    final manifest = BackupManifest(
      schema: exportFormat,
      exportedAt: exportedAt,
      entryCount: documents.length,
      recordCount: documents.length,
      fileCount: files.length,
      originalCount: docs.length,
      categoryCount: categories.length,
      templateCount: templates.length,
      dataSha256: sha256.convert(dataBytes).toString(),
      docs: docs,
    );
    final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
    if (archive.files.length != 2 + docs.length) {
      throw StateError('导出包内容数量不一致，已中止导出');
    }
    final encoded = Uint8List.fromList(ZipEncoder().encode(archive));

    // 编码后再解码核对一次，避免写出不完整或损坏的备份包。
    final check = ZipDecoder().decodeBytes(encoded, verify: true);
    final checkedData = _findFile(check, 'data.json');
    final checkedManifest = _findFile(check, 'manifest.json');
    if (checkedData == null || checkedManifest == null) {
      throw StateError('导出包校验失败：缺少 data.json 或 manifest.json');
    }
    final checkedDataHash = sha256
        .convert(List<int>.from(checkedData.content))
        .toString();
    if (checkedDataHash != manifest.dataSha256) {
      throw StateError('导出包校验失败：data.json 校验和不一致');
    }
    final checkedDocs = check.files
        .where((file) => file.isFile && file.name.startsWith('docs/'))
        .length;
    if (checkedDocs != manifest.originalCount) {
      throw StateError('导出包校验失败：原件数量不一致');
    }
    return ExportResult(
      bytes: encoded,
      manifest: manifest,
      fileName: fileName,
      warnings: warnings,
    );
  }

  ArchiveFile? _findFile(Archive archive, String name) {
    for (final file in archive.files) {
      if (file.isFile && file.name == name) return file;
    }
    return null;
  }
}
