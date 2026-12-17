/// A folder that groups workouts and blocks in their lists.
library;

class Folder {
  const Folder({required this.id, required this.name});

  factory Folder.fromJson(Map<String, dynamic> json) =>
      Folder(id: json['id'] as String, name: json['name'] as String);

  /// From an item's "folder", which is null when it's in none.
  static Folder? maybe(Object? json) =>
      json is Map<String, dynamic> ? Folder.fromJson(json) : null;

  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}
