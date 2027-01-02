// ignore_for_file: prefer_initializing_formals
// 自动备份职责：定时触发、生成 ZIP、记录位置与最近时间。
// 只依赖回调读取当前数据空间，不关心账号切换与同步实现。
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/logging/run_log.dart';
import '../data/backup/auto_backup.dart';
import '../data/backup/backup_bridge.dart';
import '../data/db/app_database.dart';
import '../data/models/entry.dart';
import '../data/models/entry_template.dart';
import '../data/models/library_file.dart';
import '../data/storage/file_store.dart';
import 'settings_controller.dart';

class SessionBackup {
  SessionBackup({
    required SharedPreferences preferences,
    required bool Function() isDisposed,
    required AppDatabase? Function() database,
    required List<Entry> Function() entries,
    required List<LibraryFile> Function() files,
    required List<String> Function() categories,
    required List<EntryTemplate> Function() templates,
    required String? Function() accountName,
    required VoidCallback onChanged,
  }) : _preferences = preferences,
       _isDisposed = isDisposed,
       _database = database,
       _entries = entries,
       _files = files,
       _categories = categories,
       _templates = templates,
       _accountName = accountName,
       _onChanged = onChanged;

  static const String _autoBackupKey = 'auto_backup.v1.last';
  static const String _autoBackupLocationKey = 'auto_backup.v1.location';

  final SharedPreferences _preferences;
  final bool Function() _isDisposed;
  final AppDatabase? Function() _database;
  final List<Entry> Function() _entries;
  final List<LibraryFile> Function() _files;
  final List<String> Function() _categories;
  final List<EntryTemplate> Function() _templates;
  final String? Function() _accountName;
  final VoidCallback _onChanged;

  Timer? _timer;
  bool _running = false;
  DateTime? _lastDoneAt;
  String? _location;

  DateTime? get lastAutoBackupAt => _lastDoneAt;
  bool get autoBackupRunning => _running;
  String? get autoBackupLocation => _location;

  void restoreFromPreferences() {
    _lastDoneAt = DateTime.tryParse(_preferences.getString(_autoBackupKey) ?? '');
    _location = _preferences.getString(_autoBackupLocationKey);
  }

  void start() {
    _timer?.cancel();
    // 每 5 分钟看一次是否到期，周期最短可设到 1 小时。
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      _maybeAutoBackup();
    });
    Future<void>.delayed(const Duration(seconds: 5), _maybeAutoBackup);
  }

  Future<void> _maybeAutoBackup() async {
    if (_isDisposed() || _database() == null || _running) return;
    final hours = SettingsController.readAutoBackupInterval(_preferences);
    if (!AutoBackupService.isDue(_lastDoneAt, DateTime.now(), hours)) {
      return;
    }
    try {
      await backupNow();
    } catch (error) {
      await RunLog.instance.error('自动备份失败：$error');
    }
  }

  /// 立即生成一份带 manifest 校验的 ZIP 自动备份。
  Future<AutoBackupResult?> backupNow() async {
    final current = _database();
    final dbPath = current?.path;
    if (_isDisposed() || current == null || dbPath == null || _running) {
      return null;
    }
    _running = true;
    _onChanged();
    try {
      final hours = SettingsController.readAutoBackupInterval(_preferences);
      final result = await AutoBackupService.run(
        directory: Directory(p.join(p.dirname(dbPath), 'backups')),
        entries: _entries(),
        files: _files(),
        categories: _categories(),
        templates: _templates(),
        store: FileStore.instance,
        accountName: _accountName() ?? '本机',
        keepCount: AutoBackupService.keepCountFor(hours),
      );
      _lastDoneAt = DateTime.now();
      final location = Platform.isAndroid
          ? (result.publicPath != null
                ? BackupBridge.androidPublicLocation
                : p.dirname(result.path))
          : p.dirname(result.path);
      _location = location;
      await _preferences.setString(
        _autoBackupKey,
        _lastDoneAt!.toIso8601String(),
      );
      await _preferences.setString(_autoBackupLocationKey, location);
      await RunLog.instance.info(
        '自动备份完成：${result.export.manifest.entryCount} 条条目，'
        '${result.export.manifest.originalCount} 份原件，位置：$location',
      );
      return result;
    } finally {
      _running = false;
      _onChanged();
    }
  }

  Future<List<AutoBackupEntry>> listAutoBackups() async {
    if (Platform.isAndroid) {
      final public = await BackupBridge.list();
      if (public.isNotEmpty) return public;
    }
    final dbPath = _database()?.path;
    if (dbPath == null) return const [];
    return AutoBackupService.list(
      Directory(p.join(p.dirname(dbPath), 'backups')),
    );
  }

  Future<String> directoryDisplay() async {
    if (Platform.isAndroid) {
      final public = await BackupBridge.list();
      if (public.isNotEmpty) return BackupBridge.androidPublicLocation;
      final dbPath = _database()?.path;
      if (dbPath != null) {
        final local = Directory(p.join(p.dirname(dbPath), 'backups'));
        if ((await AutoBackupService.list(local)).isNotEmpty) {
          return local.path;
        }
      }
      return BackupBridge.androidPublicLocation;
    }
    final dbPath = _database()?.path;
    if (dbPath == null) return _location ?? '';
    return p.join(p.dirname(dbPath), 'backups');
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
