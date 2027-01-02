// ignore_for_file: prefer_initializing_formals

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/logging/run_log.dart';
import '../data/api/api_client.dart';
import '../data/backup/auto_backup.dart';
import '../data/db/app_database.dart';
import '../data/legacy/legacy_importer.dart';
import '../data/models/account.dart';
import '../data/models/entry.dart';
import '../data/models/library_file.dart';
import '../data/repositories/entry_repository.dart';
import '../data/repositories/file_repository.dart';
import '../data/repositories/template_repository.dart';
import 'entries_controller.dart';
import 'files_controller.dart';
import 'import_coordinator.dart';
import 'inbox_controller.dart';
import 'session_backup.dart';
import 'session_sync.dart';
import 'templates_controller.dart';

export 'import_coordinator.dart' show DocumentImportResult;

/// 会话门面：账号、数据空间生命周期与设备信息。
/// 自动备份、同步指针、导入分别委托给 SessionBackup / SessionSync / ImportCoordinator。
class SessionController extends ChangeNotifier {
  SessionController._({
    required SharedPreferences preferences,
    required AppDatabase database,
    required EntryRepository repository,
    required EntriesController entries,
    required FilesController files,
    required InboxController inbox,
    required TemplatesController templates,
  }) : _preferences = preferences,
       _database = database,
       _repository = repository,
       _entries = entries,
       _files = files,
       _inbox = inbox,
       _templates = templates;

  SessionController.test({
    required SharedPreferences preferences,
    required EntriesController entries,
    required EntryRepository repository,
    FilesController? files,
    InboxController? inbox,
    TemplatesController? templates,
  }) : _preferences = preferences,
       _database = null,
       _repository = repository,
       _entries = entries,
       _files = files ?? FilesController.empty(),
       _inbox = inbox ?? InboxController.empty(),
       _templates = templates ?? TemplatesController.empty();

  static const String _accountKey = 'account.v1';
  static const String _deviceKey = 'device.v1';

  final SharedPreferences _preferences;
  AppDatabase? _database;
  EntryRepository _repository;
  EntriesController _entries;
  FilesController _files;
  final InboxController _inbox;
  final TemplatesController _templates;
  Account? _account;
  bool _disposed = false;

  late final SessionBackup _backup = SessionBackup(
    preferences: _preferences,
    isDisposed: () => _disposed,
    database: () => _database,
    entries: () => _entries.all,
    files: () => _files.files,
    categories: () => _entries.categories,
    templates: () => _templates.templates,
    accountName: () => _account?.name,
    onChanged: notifyListeners,
  );

  late final SessionSync _syncService = SessionSync(
    account: () => _account,
    deviceId: () => deviceId,
    deviceName: () => deviceName,
    contentHash: () => syncHash,
    summary: () => syncSummary,
    onChanged: notifyListeners,
  );

  late final ImportCoordinator _imports = ImportCoordinator(
    database: () => _database,
    repository: () => _repository,
    entries: _entries,
    files: _files,
    templates: _templates,
    onChanged: notifyListeners,
  );

  static Future<SessionController> create(SharedPreferences preferences) async {
    final database = await AppDatabase.open();
    final repository = SqliteEntryRepository(database);
    final entries = EntriesController(repository);
    await entries.load();
    final fileRepository = SqliteFileRepository(database);
    final files = FilesController(fileRepository);
    await files.load();
    final inbox = InboxController();
    await inbox.load();
    final templateRepository = SqliteTemplateRepository(database);
    final templates = TemplatesController(templateRepository);
    await templates.load();
    final controller = SessionController._(
      preferences: preferences,
      database: database,
      repository: repository,
      entries: entries,
      files: files,
      inbox: inbox,
      templates: templates,
    );
    await controller._restoreAccount();
    controller._backup.restoreFromPreferences();
    controller._backup.start();
    return controller;
  }

  Account? get account => _account;
  bool get loggedIn => _account != null;
  EntriesController get entries => _entries;
  FilesController get files => _files;
  InboxController get inbox => _inbox;
  TemplatesController get templates => _templates;
  EntryRepository get repository => _repository;
  SyncState get sync => _syncService.state;
  bool get syncBusy => _syncService.busy;
  String get syncError => _syncService.error;
  String get draftPrefix => _account?.id ?? 'local';
  DateTime? get lastAutoBackupAt => _backup.lastAutoBackupAt;
  bool get autoBackupRunning => _backup.autoBackupRunning;
  String? get autoBackupLocation => _backup.autoBackupLocation;

  Future<AutoBackupResult?> backupNow() => _backup.backupNow();
  Future<List<AutoBackupEntry>> listAutoBackups() => _backup.listAutoBackups();
  Future<String> autoBackupDirectoryDisplay() => _backup.directoryDisplay();

  String get deviceName {
    final raw = _preferences.getString(_deviceKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = jsonDecode(raw);
        if (data is Map && '${data['name'] ?? ''}'.isNotEmpty) {
          return '${data['name']}';
        }
      } catch (_) {}
    }
    return Platform.isWindows ? 'Windows 电脑' : 'Android 设备';
  }

  String get deviceId {
    final raw = _preferences.getString(_deviceKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = jsonDecode(raw);
        if (data is Map && '${data['id'] ?? ''}'.isNotEmpty) {
          return '${data['id']}';
        }
      } catch (_) {}
    }
    final id = 'dev_${const Uuid().v4()}';
    _preferences.setString(
      _deviceKey,
      jsonEncode({'id': id, 'name': deviceName}),
    );
    return id;
  }

  Future<void> renameDevice(String value) async {
    final name = value.replaceAll(RegExp(r'[\r\n\t]'), ' ').trim();
    if (name.isEmpty) return;
    final safe = name.length > 24 ? name.substring(0, 24) : name;
    await _preferences.setString(
      _deviceKey,
      jsonEncode({'id': deviceId, 'name': safe}),
    );
    notifyListeners();
  }

  String get syncHash => computeLibrarySyncHash(
    entries: _entries.all,
    trash: _entries.trash,
    files: _files.files,
    categories: _entries.categories,
  );

  Map<String, int> get syncSummary => {
    'records': _entries.all.length,
    'files': _files.files.length,
    'categories': _entries.categoryCount,
  };

  Future<void> _restoreAccount() async {
    final raw = _preferences.getString(_accountKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return;
      final account = Account.fromJson(Map<String, dynamic>.from(data));
      if (!account.isValid) return;
      await _activate(account);
    } catch (_) {
      await _preferences.remove(_accountKey);
    }
  }

  Future<void> login({
    required String server,
    required String name,
    required String password,
  }) async {
    final client = ApiClient(server);
    try {
      final result = await client.login(name.trim(), password);
      final account = _accountFromResult(client.baseUrl, result);
      await _preferences.setString(_accountKey, jsonEncode(account.toJson()));
      await _activate(account);
      await RunLog.instance.info('登录成功：${account.name}');
    } catch (error) {
      await RunLog.instance.error('登录失败：$error');
      rethrow;
    } finally {
      client.close();
    }
  }

  Future<void> register({
    required String server,
    required String name,
    required String password,
    String invite = '',
  }) async {
    final client = ApiClient(server);
    try {
      final result = await client.register(
        name.trim(),
        password,
        invite: invite,
      );
      final account = _accountFromResult(client.baseUrl, result);
      await _preferences.setString(_accountKey, jsonEncode(account.toJson()));
      await _activate(account);
      await RunLog.instance.info('注册成功：${account.name}');
    } catch (error) {
      await RunLog.instance.error('注册失败：$error');
      rethrow;
    } finally {
      client.close();
    }
  }

  Account _accountFromResult(String server, AuthResult result) {
    final user = result.user;
    return Account(
      id: '${user['id'] ?? ''}',
      name: '${user['name'] ?? user['username'] ?? ''}',
      server: server,
      token: result.token,
      user: user,
    );
  }

  Future<void> logout() async {
    final current = _account;
    if (current != null) {
      final client = ApiClient(current.server);
      try {
        await client.logout(current.token);
      } catch (error) {
        await RunLog.instance.error('退出账号时通知服务器失败：$error');
      } finally {
        client.close();
      }
    }
    await _preferences.remove(_accountKey);
    await _activate(null);
    await RunLog.instance.info('已退出账号');
  }

  Future<void> _activate(Account? account) async {
    final database = await AppDatabase.open(owner: account?.id);
    final repository = SqliteEntryRepository(database);
    final entries = EntriesController(repository);
    await entries.load();
    final fileRepository = SqliteFileRepository(database);
    final files = FilesController(fileRepository);
    await files.load();
    final oldFiles = _files;
    final oldDatabase = _database;
    _database = database;
    _repository = repository;
    _entries = entries;
    _files = files;
    _account = account;
    _syncService.reset();
    notifyListeners();
    if (oldDatabase != null && oldDatabase != database) {
      await oldDatabase.close();
    }
    if (oldFiles != files) oldFiles.dispose();
    if (account != null) {
      // 登录后静默检查一次指针，失败不影响进入应用。
      Future<void>.microtask(checkSync);
    }
  }

  Future<void> checkSync() => _syncService.check();
  Future<void> commitSync({bool force = false}) =>
      _syncService.commit(force: force);

  List<Entry> get allEntries => _entries.all;

  Future<LegacyInspection> inspectLegacy(File zipFile) =>
      _imports.inspectLegacy(zipFile);

  Future<LegacyImportReport> importLegacy(File zipFile) =>
      _imports.importLegacy(zipFile);

  Future<int> importFiles(List<String> paths, {String category = ''}) =>
      _imports.importFiles(paths, category: category);

  Future<List<LibraryFile>> importFilesDetailed(
    List<String> paths, {
    String category = '',
  }) => _imports.importFilesDetailed(paths, category: category);

  Future<DocumentImportResult> importDocumentsDetailed(
    List<String> paths, {
    String category = '',
  }) => _imports.importDocumentsDetailed(paths, category: category);

  Future<List<String>> importSharedEntries(List<String> paths) =>
      _imports.importSharedEntries(paths);

  @override
  void dispose() {
    _disposed = true;
    _backup.dispose();
    _entries.dispose();
    _files.dispose();
    _inbox.dispose();
    _templates.dispose();
    _database?.close();
    super.dispose();
  }
}
