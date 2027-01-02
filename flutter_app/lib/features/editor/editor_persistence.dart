// ignore_for_file: prefer_initializing_formals
import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../data/models/entry.dart';
import '../../state/draft_store.dart';

bool sameTagSet(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  final left = [...a]..sort();
  final right = [...b]..sort();
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

bool sameStringList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 没有内容变化时返回 true：不写库、不刷新 updatedAt、不加编辑历史。
bool isSavedEntryUnchanged({
  required Entry? base,
  required String title,
  required String body,
  required String category,
  required List<String> sortedTags,
  required List<String> linkedFileIds,
}) {
  if (base == null) return false;
  return base.title == title &&
      base.body == body &&
      base.category == category &&
      sameTagSet(base.tags, sortedTags) &&
      sameStringList(base.linkedFileIds, linkedFileIds);
}

/// 根据编辑页当前内容构造待保存条目（纯函数，方便单测）。
Entry buildEntryForSave({
  required Entry? base,
  required String title,
  required String body,
  required String category,
  required List<String> tags,
  required List<String> linkedFileIds,
  required bool pinned,
  required DateTime now,
}) {
  final sortedTags = [...tags]..sort();
  final history = [...?base?.history];
  if (base == null) {
    history.add(
      EntryHistory(at: now, delta: body.length, size: body.length, first: true),
    );
  } else {
    history.add(
      EntryHistory(
        at: now,
        delta: body.length - base.body.length,
        size: body.length,
      ),
    );
  }
  if (history.length > 60) {
    history.removeRange(0, history.length - 60);
  }
  if (base != null) {
    return base.copyWith(
      title: title,
      body: body,
      category: category,
      tags: sortedTags,
      linkedFileIds: [...linkedFileIds],
      pinned: pinned,
      updatedAt: now,
      history: history,
    );
  }
  return Entry(
    id: const Uuid().v4(),
    title: title,
    body: body,
    category: category,
    tags: sortedTags,
    linkedFileIds: [...linkedFileIds],
    pinned: pinned,
    createdAt: now,
    updatedAt: now,
    history: history,
  );
}

/// 编辑页草稿自动保存：输入停顿 700ms 写入，离开/保存时清理。
class EditorDraftManager {
  EditorDraftManager({
    required DraftStore Function() store,
    required String Function() draftKey,
    required DraftData Function() snapshot,
    required bool Function() isMounted,
    required bool Function() isSaving,
  }) : _store = store,
       _draftKey = draftKey,
       _snapshot = snapshot,
       _isMounted = isMounted,
       _isSaving = isSaving;

  final DraftStore Function() _store;
  final String Function() _draftKey;
  final DraftData Function() _snapshot;
  final bool Function() _isMounted;
  final bool Function() _isSaving;

  Timer? _timer;

  Future<DraftData?> read() => _store().read(_draftKey());

  void schedule() {
    if (_isSaving()) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 700), _write);
  }

  Future<void> _write() async {
    if (!_isMounted() || _isSaving()) return;
    await _store().write(_draftKey(), _snapshot());
  }

  Future<void> clear() async {
    _timer?.cancel();
    await _store().clear(_draftKey());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
