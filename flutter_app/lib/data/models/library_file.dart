class LibraryFile {
  const LibraryFile({
    required this.id,
    required this.name,
    required this.category,
    required this.ext,
    required this.size,
    required this.storedName,
    required this.tags,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
    this.trashedAt,
    this.sha256 = '',
  });

  final String id;
  final String name;
  final String category;
  final String ext;
  final int size;
  final String storedName;
  final List<String> tags;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? trashedAt;

  /// 原件字节的 sha256（v8 起用于内容指纹；旧数据可能为空串）。
  final String sha256;

  String get displayName => name.trim().isEmpty ? '未命名资料' : name.trim();

  String get typeLabel {
    final value = ext.toLowerCase();
    if (value == '.pdf') return 'PDF';
    if (value == '.doc' || value == '.docx') return 'DOC';
    if (const ['.png', '.jpg', '.jpeg', '.webp', '.gif'].contains(value)) {
      return 'IMG';
    }
    if (value == '.md' || value == '.txt') return 'TXT';
    return value.replaceFirst('.', '').toUpperCase().isEmpty
        ? 'FILE'
        : value.replaceFirst('.', '').toUpperCase();
  }

  LibraryFile copyWith({
    String? name,
    String? category,
    List<String>? tags,
    String? note,
    DateTime? updatedAt,
    Object? trashedAt = _unset,
  }) {
    return LibraryFile(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      ext: ext,
      size: size,
      storedName: storedName,
      tags: tags ?? this.tags,
      note: note ?? this.note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      trashedAt: identical(trashedAt, _unset)
          ? this.trashedAt
          : trashedAt as DateTime?,
      sha256: sha256,
    );
  }

  static const Object _unset = Object();
}
