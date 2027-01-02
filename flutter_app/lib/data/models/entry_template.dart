class EntryTemplate {
  const EntryTemplate({
    required this.id,
    required this.name,
    required this.title,
    required this.body,
    required this.category,
    required this.tags,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String title;
  final String body;
  final String category;
  final List<String> tags;
  final DateTime createdAt;
  final DateTime updatedAt;

  EntryTemplate copyWith({
    String? name,
    String? title,
    String? body,
    String? category,
    List<String>? tags,
    DateTime? updatedAt,
  }) {
    return EntryTemplate(
      id: id,
      name: name ?? this.name,
      title: title ?? this.title,
      body: body ?? this.body,
      category: category ?? this.category,
      tags: tags ?? this.tags,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'title': title,
    'body': body,
    'category': category,
    'tags': tags,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory EntryTemplate.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final tags = <String>[];
    if (rawTags is List) {
      for (final tag in rawTags) {
        final text = '$tag'.trim();
        if (text.isNotEmpty) tags.add(text);
      }
    }
    final createdAt = DateTime.tryParse('${json['createdAt'] ?? ''}');
    final updatedAt = DateTime.tryParse('${json['updatedAt'] ?? ''}');
    return EntryTemplate(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      title: '${json['title'] ?? ''}',
      body: '${json['body'] ?? ''}',
      category: '${json['category'] ?? ''}',
      tags: tags,
      createdAt: createdAt ?? DateTime.now(),
      updatedAt: updatedAt ?? createdAt ?? DateTime.now(),
    );
  }
}
