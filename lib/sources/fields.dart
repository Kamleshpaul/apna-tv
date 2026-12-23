/// Lenient reading of JSON from public lists, where a field may be missing or of the wrong type.
extension Fields on Map<dynamic, dynamic> {
  /// Trimmed text, or '' when there is none.
  String text(String key) => switch (this[key]) {
    final String s => s.trim(),
    final num n => '$n',
    _ => '',
  };

  int? number(String key) => switch (this[key]) {
    final num n => n.toInt(),
    final String s => int.tryParse(s.trim()),
    _ => null,
  };

  bool flag(String key) => switch (this[key]) {
    final bool b => b,
    final num n => n != 0,
    final String s => const {'1', 'true', 'yes'}.contains(s.trim().toLowerCase()),
    _ => false,
  };

  Map<dynamic, dynamic> object(String key) => this[key] is Map ? this[key] as Map : const {};

  Iterable<Map<dynamic, dynamic>> objects(String key) =>
      this[key] is List ? (this[key] as List).whereType<Map<dynamic, dynamic>>() : const [];

  List<String> texts(String key) => [
    if (this[key] case final List<dynamic> list)
      for (final item in list)
        if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}
