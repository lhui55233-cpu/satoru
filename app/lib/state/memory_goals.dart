// Shell-local long-term memory and goals, stored in SharedPreferences
// (the same store the browser accounts use). Memory entries ride into a
// new conversation's first message (chat_state.dart); goals are a plain
// list with progress and a done flag, managed from their page.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'archive_guard.dart';

class MemoryEntry {
  const MemoryEntry({required this.id, required this.text, required this.createdAt});

  final String id;
  final String text;
  final int createdAt;

  Map<String, Object?> toJson() => {'id': id, 'text': text, 'createdAt': createdAt};

  static MemoryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final text = raw['text'];
    if (id is! String || text is! String || text.trim().isEmpty) return null;
    return MemoryEntry(id: id, text: text, createdAt: raw['createdAt'] is int ? raw['createdAt'] as int : 0);
  }
}

class GoalEntry {
  const GoalEntry({
    required this.id,
    required this.title,
    this.progress = 0,
    this.done = false,
    required this.createdAt,
  });

  final String id;
  final String title;

  /// 0..100.
  final int progress;
  final bool done;
  final int createdAt;

  GoalEntry copyWith({String? title, int? progress, bool? done}) => GoalEntry(
    id: id,
    title: title ?? this.title,
    progress: progress ?? this.progress,
    done: done ?? this.done,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'progress': progress,
    'done': done,
    'createdAt': createdAt,
  };

  static GoalEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final title = raw['title'];
    if (id is! String || title is! String || title.trim().isEmpty) return null;
    final progress = raw['progress'] is int ? raw['progress'] as int : 0;
    return GoalEntry(
      id: id,
      title: title,
      progress: progress.clamp(0, 100),
      done: raw['done'] == true,
      createdAt: raw['createdAt'] is int ? raw['createdAt'] as int : 0,
    );
  }
}

class MemoryGoalsStore {
  static const _memoryKey = 'memory.entries.v1';
  static const _goalsKey = 'goals.entries.v1';

  static String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  Future<List<MemoryEntry>> loadMemory() => _load(_memoryKey, MemoryEntry.fromJson);

  Future<void> saveMemory(List<MemoryEntry> entries) =>
      _save(_memoryKey, entries, MemoryEntry.fromJson, (e) => e.toJson());

  Future<List<GoalEntry>> loadGoals() => _load(_goalsKey, GoalEntry.fromJson);

  Future<void> saveGoals(List<GoalEntry> entries) => _save(_goalsKey, entries, GoalEntry.fromJson, (e) => e.toJson());

  /// Absent reads empty; corrupt reads empty in memory but is quarantined
  /// and stays stored, so a later save cannot overwrite it.
  Future<List<T>> _load<T>(String key, T? Function(Object?) fromJson) async {
    final prefs = await SharedPreferences.getInstance();
    final String? raw;
    try {
      raw = prefs.getString(key);
    } catch (_) {
      return [];
    }
    final decoded = decodeArchive(raw, archiveListEntries, fromJson);
    if (decoded.corrupt) await quarantinePrefsArchive(prefs, key, raw!);
    return decoded.entries;
  }

  Future<void> _save<T>(
    String key,
    List<T> entries,
    T? Function(Object?) fromJson,
    Map<String, Object?> Function(T) toJson,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final invalidRaw = await guardPrefsArchiveSave(prefs, key, archiveListEntries, fromJson);
    if (invalidRaw == null) return;
    await prefs.setString(key, jsonEncode([for (final e in entries) toJson(e), ...invalidRaw]));
  }

  /// The block prepended to a new conversation's first message; empty
  /// when there is nothing to remember.
  static String memoryBlock(List<MemoryEntry> entries) {
    if (entries.isEmpty) return '';
    final lines = entries.map((e) => '- ${e.text.trim()}').join('\n');
    return '\u3010\u957f\u671f\u8bb0\u5fc6\u3011\n$lines\n\n';
  }
}
