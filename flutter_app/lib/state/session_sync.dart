// ignore_for_file: prefer_initializing_formals
// 同步指针职责：计算数据指纹/摘要，向服务端检查与提交同步指针。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../data/api/api_client.dart';
import '../data/models/account.dart';
import '../data/models/entry.dart';
import '../data/models/library_file.dart';

class SessionSync {
  SessionSync({
    required Account? Function() account,
    required String Function() deviceId,
    required String Function() deviceName,
    required String Function() contentHash,
    required Map<String, int> Function() summary,
    required VoidCallback onChanged,
  }) : _account = account,
       _deviceId = deviceId,
       _deviceName = deviceName,
       _contentHash = contentHash,
       _summary = summary,
       _onChanged = onChanged;

  final Account? Function() _account;
  final String Function() _deviceId;
  final String Function() _deviceName;
  final String Function() _contentHash;
  final Map<String, int> Function() _summary;
  final VoidCallback _onChanged;

  SyncState _state = const SyncState();
  bool _busy = false;
  String _error = '';

  SyncState get state => _state;
  bool get busy => _busy;
  String get error => _error;

  void reset() {
    _state = const SyncState();
    _error = '';
  }

  Future<void> check() async {
    final current = _account();
    if (current == null || _busy) return;
    _busy = true;
    _error = '';
    _onChanged();
    final client = ApiClient(current.server);
    try {
      final snapshot = await client.syncCheck(
        current.token,
        deviceId: _deviceId(),
        deviceName: _deviceName(),
        hash: _contentHash(),
        summary: _summary(),
      );
      _state = SyncState.fromSnapshot(snapshot);
    } catch (error) {
      _state = SyncState(status: 'offline', error: '$error');
      _error = '$error';
    } finally {
      _busy = false;
      client.close();
      _onChanged();
    }
  }

  Future<void> commit({bool force = false}) async {
    final current = _account();
    if (current == null || _busy) return;
    _busy = true;
    _error = '';
    _onChanged();
    final client = ApiClient(current.server);
    try {
      final snapshot = await client.syncCommit(
        current.token,
        deviceId: _deviceId(),
        deviceName: _deviceName(),
        hash: _contentHash(),
        baseSeq: _state.seq,
        summary: _summary(),
        force: force,
      );
      _state = SyncState.fromSnapshot(snapshot);
    } catch (error) {
      _state = _state.copyWith(status: 'offline', error: '$error');
      _error = '$error';
    } finally {
      _busy = false;
      client.close();
      _onChanged();
    }
  }
}

/// 生成整库同步指纹；fields 顺序固定，版本变化时只改这里。
String computeLibrarySyncHash({
  required List<Entry> entries,
  required List<Entry> trash,
  required List<LibraryFile> files,
  required List<String> categories,
}) {
  final list = [...entries]..sort((a, b) => a.id.compareTo(b.id));
  final trashList = [...trash]..sort((a, b) => a.id.compareTo(b.id));
  Map<String, Object?> payloadOf(Entry entry) => {
    'id': entry.id,
    'title': entry.title,
    'body': entry.body,
    'category': entry.category,
    'tags': entry.tags,
    'createdAt': entry.createdAt.toIso8601String(),
    'updatedAt': entry.updatedAt.toIso8601String(),
    'pinned': entry.pinned,
    'files': entry.linkedFileIds,
  };
  final payload = {
    'version': 3,
    'entries': list.map(payloadOf).toList(),
    'trash': trashList
        .map(
          (entry) => {
            ...payloadOf(entry),
            'trashedAt': entry.trashedAt?.toIso8601String(),
          },
        )
        .toList(),
    'files': ([...files]..sort((a, b) => a.id.compareTo(b.id)))
        .map(
          (file) => {
            'id': file.id,
            'name': file.name,
            'category': file.category,
            'ext': file.ext,
            'size': file.size,
            'storedName': file.storedName,
            'tags': file.tags,
            'createdAt': file.createdAt.toIso8601String(),
            'updatedAt': file.updatedAt.toIso8601String(),
          },
        )
        .toList(),
    'categories': categories,
  };
  return sha256.convert(utf8.encode(jsonEncode(payload))).toString();
}
