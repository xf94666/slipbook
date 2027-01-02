import '../../core/utils/formatters.dart';

class EntryHistory {
  const EntryHistory({
    required this.at,
    required this.delta,
    required this.size,
    this.first = false,
  });

  final DateTime at;
  final int delta;
  final int size;
  final bool first;

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'delta': delta,
    'size': size,
    'first': first,
  };

  factory EntryHistory.fromJson(Map<String, dynamic> json) => EntryHistory(
    at: DateTime.tryParse('${json['at'] ?? ''}') ?? DateTime.now(),
    delta: (json['delta'] as num?)?.toInt() ?? 0,
    size: (json['size'] as num?)?.toInt() ?? 0,
    first: json['first'] == true,
  );
}

class Entry {
  const Entry({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    required this.tags,
    required this.linkedFileIds,
    required this.createdAt,
    required this.updatedAt,
    required this.history,
    this.pinned = false,
    this.trashedAt,
  });

  static const Object _unset = Object();

  final String id;
  final String title;
  final String body;
  final String category;
  final List<String> tags;
  final List<String> linkedFileIds;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<EntryHistory> history;
  final bool pinned;
  final DateTime? trashedAt;

  String get displayTitle => title.trim().isEmpty ? '无标题' : title.trim();

  String get snippet => snippetOf(body);

  Entry copyWith({
    String? id,
    String? title,
    String? body,
    String? category,
    List<String>? tags,
    List<String>? linkedFileIds,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<EntryHistory>? history,
    bool? pinned,
    Object? trashedAt = _unset,
  }) {
    return Entry(
      id: id ?? this.id,
      title: title ?? this.title,
      body: body ?? this.body,
      category: category ?? this.category,
      tags: tags ?? this.tags,
      linkedFileIds: linkedFileIds ?? this.linkedFileIds,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      history: history ?? this.history,
      pinned: pinned ?? this.pinned,
      trashedAt: identical(trashedAt, _unset)
          ? this.trashedAt
          : trashedAt as DateTime?,
    );
  }

  EntryHistory? get lastHistory => history.isEmpty ? null : history.last;

  static String dateKeyOf(Entry entry) => dateKey(entry.updatedAt);
}
