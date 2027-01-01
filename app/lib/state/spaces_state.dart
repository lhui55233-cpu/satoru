// Spaces （空间）: her own local shelves. A space holds mini apps the AI
// made in a chat (saved from the app card) and plain documents; all of it
// lives in SharedPreferences on this phone. No fake entries: empty until
// she creates a space or saves something into one.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'archive_guard.dart';

class SpaceEntry {
  const SpaceEntry({required this.id, required this.name, this.description = '', this.createdAt = 0});

  final String id;
  final String name;
  final String description;
  final int createdAt;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'description': description, 'createdAt': createdAt};

  static SpaceEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || name is! String || name.trim().isEmpty) return null;
    return SpaceEntry(
      id: id,
      name: name,
      description: raw['description'] is String ? raw['description'] as String : '',
      createdAt: raw['createdAt'] is int ? raw['createdAt'] as int : 0,
    );
  }
}

enum SpaceItemKind { app, doc }

class SpaceItem {
  const SpaceItem({
    required this.id,
    required this.spaceId,
    required this.title,
    required this.kind,
    required this.source,
    this.createdAt = 0,
  });

  final String id;
  final String spaceId;
  final String title;
  final SpaceItemKind kind;

  /// App: the ```dsh-app fence text. Doc: plain text.
  final String source;
  final int createdAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'spaceId': spaceId,
    'title': title,
    'kind': kind.name,
    'source': source,
    'createdAt': createdAt,
  };

  static SpaceItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final spaceId = raw['spaceId'];
    final title = raw['title'];
    final source = raw['source'];
    if (id is! String || spaceId is! String || title is! String || source is! String) return null;
    return SpaceItem(
      id: id,
      spaceId: spaceId,
      title: title,
      kind: raw['kind'] == 'doc' ? SpaceItemKind.doc : SpaceItemKind.app,
      source: source,
      createdAt: raw['createdAt'] is int ? raw['createdAt'] as int : 0,
    );
  }
}

enum SpaceWriteFailure implements Exception { damaged, io, partial }

class SpacesStore {
  static const _key = 'spaces.entries.v1';
  static const _selectedKey = 'spaces.selected.v1';
  static const _itemsKey = 'spaces.items.v1';

  static String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  Future<(List<SpaceEntry>, String?)> load() async {
    final prefs = await SharedPreferences.getInstance();
    final spaces = await _loadList(prefs, _key, SpaceEntry.fromJson);
    String? selected;
    try {
      selected = prefs.getString(_selectedKey);
    } catch (_) {
      selected = null;
    }
    return (spaces, selected);
  }

  // SharedPreferences changes its cache before the platform acknowledges a write.
  // Check both the acknowledgement and the stored snapshot after a failed batch.
  Future<void> _commit(SharedPreferences prefs, Map<String, String?> changes) async {
    final before = <String, String?>{};
    for (final key in changes.keys) {
      final raw = prefs.get(key);
      if (raw != null && raw is! String) throw SpaceWriteFailure.damaged;
      before[key] = raw as String?;
    }
    Future<bool> write(String key, String? value) => value == null ? prefs.remove(key) : prefs.setString(key, value);
    final attempted = <String>[];
    try {
      for (final change in changes.entries) {
        if (before[change.key] == change.value) continue;
        attempted.add(change.key);
        if (!await write(change.key, change.value)) throw SpaceWriteFailure.io;
      }
    } catch (_) {
      try {
        await prefs.reload();
        for (final key in attempted.reversed) {
          if (prefs.get(key) == before[key]) continue;
          if (prefs.get(key) != changes[key] || !await write(key, before[key])) {
            throw SpaceWriteFailure.partial;
          }
        }
      } catch (_) {
        await prefs.reload();
        throw SpaceWriteFailure.partial;
      }
      throw SpaceWriteFailure.io;
    }
  }

  Future<void> select(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await _commit(prefs, {_selectedKey: id});
  }

  Future<String> _encode<T>(
    SharedPreferences prefs,
    String key,
    T? Function(Object?) parse,
    List<Object?> values,
  ) async {
    final invalid = await guardPrefsArchiveSave(prefs, key, archiveListEntries, parse);
    if (invalid == null) throw SpaceWriteFailure.damaged;
    return jsonEncode([...values, ...invalid]);
  }

  Future<void> save(List<SpaceEntry> entries, String? selectedId, {List<SpaceItem>? remaining}) async {
    final prefs = await SharedPreferences.getInstance();
    await _commit(prefs, {
      _key: await _encode(prefs, _key, SpaceEntry.fromJson, [for (final e in entries) e.toJson()]),
      _selectedKey: selectedId,
      if (remaining != null)
        _itemsKey: await _encode(prefs, _itemsKey, SpaceItem.fromJson, [for (final i in remaining) i.toJson()]),
    });
  }

  /// Creates a space and makes it the selected one.
  Future<SpaceEntry> createSpace(String name, {String description = ''}) async {
    final (spaces, _) = await load();
    final entry = SpaceEntry(
      id: newId(),
      name: name.trim(),
      description: description.trim(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await save([...spaces, entry], entry.id);
    return entry;
  }

  /// Deletes the space and everything in it.
  Future<void> deleteSpace(String spaceId) async {
    final (spaces, selected) = await load();
    final items = await loadAllItems();
    await save(
      spaces.where((s) => s.id != spaceId).toList(),
      selected == spaceId ? null : selected,
      remaining: items.where((i) => i.spaceId != spaceId).toList(),
    );
  }

  Future<List<SpaceItem>> loadAllItems() async {
    final prefs = await SharedPreferences.getInstance();
    return _loadList(prefs, _itemsKey, SpaceItem.fromJson);
  }

  /// One space's items, newest first.
  Future<List<SpaceItem>> loadItems(String spaceId) async {
    final items = [
      for (final i in await loadAllItems())
        if (i.spaceId == spaceId) i,
    ];
    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  /// Saves an item; the same source saved into the same space again
  /// replaces the old copy instead of piling up duplicates.
  Future<SpaceItem> addItem({
    required String spaceId,
    required String title,
    required SpaceItemKind kind,
    required String source,
  }) async {
    final (spaces, _) = await load();
    if (!spaces.any((space) => space.id == spaceId)) throw SpaceWriteFailure.damaged;
    final item = SpaceItem(
      id: newId(),
      spaceId: spaceId,
      title: title.trim().isEmpty ? 'Untitled' : title.trim(),
      kind: kind,
      source: source,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final items = await loadAllItems();
    await _saveItems([
      for (final i in items)
        if (!(i.spaceId == spaceId && i.kind == kind && i.source == source)) i,
      item,
    ]);
    return item;
  }

  Future<void> deleteItem(String itemId) async {
    final items = await loadAllItems();
    await _saveItems([
      for (final i in items)
        if (i.id != itemId) i,
    ]);
  }

  Future<void> _saveItems(List<SpaceItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    await _commit(prefs, {
      _itemsKey: await _encode(prefs, _itemsKey, SpaceItem.fromJson, [for (final i in items) i.toJson()]),
    });
  }

  /// Absent reads empty; corrupt reads empty in memory but is quarantined
  /// and stays stored, so a later save cannot overwrite it.
  static Future<List<T>> _loadList<T>(SharedPreferences prefs, String key, T? Function(Object?) fromJson) async {
    final String? raw;
    try {
      raw = prefs.getString(key);
    } catch (_) {
      return const [];
    }
    final decoded = decodeArchive(raw, archiveListEntries, fromJson);
    if (decoded.corrupt) await quarantinePrefsArchive(prefs, key, raw!);
    return decoded.entries;
  }
}
