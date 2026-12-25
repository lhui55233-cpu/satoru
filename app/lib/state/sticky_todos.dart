import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'archive_guard.dart';

/// Whole-list JSON in prefs, guarded like memory/goals: a damaged
/// value is quarantined, never read as empty and overwritten.
const String kStickyTodosPrefsKey = 'stickyTodos.entries.v1';

enum StickyTodoCategory {
  personal('personal'),
  life('life'),
  study('study'),
  work('work'),
  reading('reading');

  const StickyTodoCategory(this.storageValue);

  final String storageValue;

  static StickyTodoCategory fromStorage(String? value) {
    return StickyTodoCategory.values.firstWhere(
      (category) => category.storageValue == value,
      orElse: () => StickyTodoCategory.personal,
    );
  }
}

@immutable
class StickyTodo {
  const StickyTodo({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.date,
    required this.timeMinutes,
    required this.reservedMinutes,
    required this.done,
    required this.completedAt,
    required this.createdAt,
    required this.sortOrder,
  });

  final String id;
  final String title;
  final String description;
  final StickyTodoCategory category;

  /// Local calendar date only. Time is stored separately.
  final DateTime date;

  /// Minutes from local midnight, or null when no time is set.
  final int? timeMinutes;

  /// Optional reserved duration in minutes.
  final int? reservedMinutes;
  final bool done;
  final DateTime? completedAt;
  final DateTime createdAt;
  final int sortOrder;

  bool get hasTime => timeMinutes != null;

  DateTime get dateOnly => DateTime(date.year, date.month, date.day);

  StickyTodo copyWith({
    String? id,
    String? title,
    String? description,
    StickyTodoCategory? category,
    DateTime? date,
    int? timeMinutes,
    bool clearTime = false,
    int? reservedMinutes,
    bool clearReservedMinutes = false,
    bool? done,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? createdAt,
    int? sortOrder,
  }) {
    return StickyTodo(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      date: date ?? this.date,
      timeMinutes: clearTime ? null : (timeMinutes ?? this.timeMinutes),
      reservedMinutes: clearReservedMinutes ? null : (reservedMinutes ?? this.reservedMinutes),
      done: done ?? this.done,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      createdAt: createdAt ?? this.createdAt,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'title': title,
      'description': description,
      'category': category.storageValue,
      'date': _formatDate(dateOnly),
      'timeMinutes': timeMinutes,
      'reservedMinutes': reservedMinutes,
      'done': done,
      'completedAt': completedAt?.toIso8601String(),
      'createdAt': createdAt.toIso8601String(),
      'sortOrder': sortOrder,
    };
  }

  static StickyTodo? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }

    final map = raw.map((key, value) => MapEntry(key.toString(), value));

    final id = map['id'];
    final title = map['title'];
    final dateText = map['date'];
    final createdAtText = map['createdAt'];

    if (id is! String || id.isEmpty) {
      return null;
    }
    if (title is! String || title.trim().isEmpty) {
      return null;
    }
    if (dateText is! String) {
      return null;
    }

    final parsedDate = DateTime.tryParse(dateText);
    if (parsedDate == null) {
      return null;
    }

    final createdAt = createdAtText is String ? DateTime.tryParse(createdAtText) : null;
    final completedAtText = map['completedAt'];
    final completedAt = completedAtText is String ? DateTime.tryParse(completedAtText) : null;

    return StickyTodo(
      id: id,
      title: title,
      description: map['description'] is String ? map['description'] as String : '',
      category: StickyTodoCategory.fromStorage(map['category'] is String ? map['category'] as String : null),
      date: DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
      timeMinutes: _readInt(map['timeMinutes']),
      reservedMinutes: _readInt(map['reservedMinutes']),
      done: map['done'] == true,
      completedAt: completedAt,
      createdAt: createdAt ?? DateTime.now(),
      sortOrder: _readInt(map['sortOrder']) ?? 0,
    );
  }

  static int? _readInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value);
    }
    return null;
  }

  static String _formatDate(DateTime value) {
    final year = value.year.toString().padLeft(4, '0');
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is StickyTodo &&
            other.id == id &&
            other.title == title &&
            other.description == description &&
            other.category == category &&
            other.dateOnly == dateOnly &&
            other.timeMinutes == timeMinutes &&
            other.reservedMinutes == reservedMinutes &&
            other.done == done &&
            other.completedAt == completedAt &&
            other.createdAt == createdAt &&
            other.sortOrder == sortOrder;
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    description,
    category,
    dateOnly,
    timeMinutes,
    reservedMinutes,
    done,
    completedAt,
    createdAt,
    sortOrder,
  );
}

class StickyTodoDraft {
  const StickyTodoDraft({
    required this.title,
    required this.description,
    required this.category,
    required this.date,
    required this.timeMinutes,
    required this.reservedMinutes,
  });

  final String title;
  final String description;
  final StickyTodoCategory category;
  final DateTime date;
  final int? timeMinutes;
  final int? reservedMinutes;
}

class StickyTodosRepository {
  StickyTodosRepository({Future<SharedPreferences> Function()? preferencesLoader})
    : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferencesLoader;

  Future<List<StickyTodo>> load() async {
    final preferences = await _preferencesLoader();
    final String? raw;
    try {
      raw = preferences.getString(kStickyTodosPrefsKey);
    } catch (_) {
      return const <StickyTodo>[];
    }
    final decoded = decodeArchive(raw, archiveListEntries, StickyTodo.fromJson);
    if (decoded.corrupt) {
      await quarantinePrefsArchive(preferences, kStickyTodosPrefsKey, raw!);
    }
    return sortStickyTodos(decoded.entries);
  }

  Future<void> save(List<StickyTodo> todos) async {
    final preferences = await _preferencesLoader();
    final invalidRaw = await guardPrefsArchiveSave(
      preferences,
      kStickyTodosPrefsKey,
      archiveListEntries,
      StickyTodo.fromJson,
    );
    if (invalidRaw == null) return;
    await preferences.setString(
      kStickyTodosPrefsKey,
      jsonEncode(<Object?>[for (final todo in sortStickyTodos(todos)) todo.toJson(), ...invalidRaw]),
    );
  }
}

DateTime stickyTodoToday([DateTime? now]) {
  final value = now ?? DateTime.now();
  return DateTime(value.year, value.month, value.day);
}

bool isSameStickyTodoDay(DateTime a, DateTime b) {
  return a.year == b.year && a.month == b.month && a.day == b.day;
}

List<StickyTodo> sortStickyTodos(Iterable<StickyTodo> todos) {
  final sorted = todos.toList(growable: false);
  sorted.sort((a, b) {
    final dateCompare = a.dateOnly.compareTo(b.dateOnly);
    if (dateCompare != 0) {
      return dateCompare;
    }

    final aTime = a.timeMinutes;
    final bTime = b.timeMinutes;
    if (aTime != null && bTime != null) {
      final timeCompare = aTime.compareTo(bTime);
      if (timeCompare != 0) {
        return timeCompare;
      }
    } else if (aTime != null) {
      return -1;
    } else if (bTime != null) {
      return 1;
    }

    final createdCompare = a.createdAt.compareTo(b.createdAt);
    if (createdCompare != 0) {
      return createdCompare;
    }

    final sortCompare = a.sortOrder.compareTo(b.sortOrder);
    if (sortCompare != 0) {
      return sortCompare;
    }

    return a.id.compareTo(b.id);
  });
  return List<StickyTodo>.unmodifiable(sorted);
}

List<StickyTodo> stickyTodosForDay(Iterable<StickyTodo> todos, DateTime day) {
  return sortStickyTodos(todos.where((todo) => isSameStickyTodoDay(todo.date, day)));
}

/// Open items due today; the account entry subtitle counts these.
int stickyTodosRemainingToday(Iterable<StickyTodo> todos, DateTime day) =>
    todos.where((todo) => !todo.done && isSameStickyTodoDay(todo.date, day)).length;

final stickyTodosRepositoryProvider = Provider<StickyTodosRepository>((ref) => StickyTodosRepository());

final stickyTodosProvider = AsyncNotifierProvider<StickyTodosNotifier, List<StickyTodo>>(StickyTodosNotifier.new);

class StickyTodosNotifier extends AsyncNotifier<List<StickyTodo>> {
  @override
  Future<List<StickyTodo>> build() {
    return ref.read(stickyTodosRepositoryProvider).load();
  }

  Future<StickyTodo> add(StickyTodoDraft draft) async {
    final current = await _currentTodos();
    final now = DateTime.now();
    final todo = StickyTodo(
      id: '${now.microsecondsSinceEpoch}_${current.length}',
      title: draft.title.trim(),
      description: draft.description.trim(),
      category: draft.category,
      date: DateTime(draft.date.year, draft.date.month, draft.date.day),
      timeMinutes: draft.timeMinutes,
      reservedMinutes: draft.reservedMinutes,
      done: false,
      completedAt: null,
      createdAt: now,
      sortOrder: _nextSortOrder(current),
    );

    await _replace(<StickyTodo>[...current, todo]);
    return todo;
  }

  Future<void> updateTodo(String id, StickyTodoDraft draft) async {
    final current = await _currentTodos();
    final updated = current
        .map((todo) {
          if (todo.id != id) {
            return todo;
          }
          return todo.copyWith(
            title: draft.title.trim(),
            description: draft.description.trim(),
            category: draft.category,
            date: DateTime(draft.date.year, draft.date.month, draft.date.day),
            timeMinutes: draft.timeMinutes,
            clearTime: draft.timeMinutes == null,
            reservedMinutes: draft.reservedMinutes,
            clearReservedMinutes: draft.reservedMinutes == null,
          );
        })
        .toList(growable: false);

    await _replace(updated);
  }

  Future<void> delete(String id) async {
    final current = await _currentTodos();
    await _replace(current.where((todo) => todo.id != id).toList(growable: false));
  }

  Future<void> setDone(String id, bool done) async {
    final current = await _currentTodos();
    final now = DateTime.now();
    final updated = current
        .map((todo) {
          if (todo.id != id) {
            return todo;
          }
          return todo.copyWith(done: done, completedAt: done ? now : null, clearCompletedAt: !done);
        })
        .toList(growable: false);

    await _replace(updated);
  }

  Future<void> toggleDone(String id) async {
    final current = await _currentTodos();
    final todo = current.where((item) => item.id == id).firstOrNull;
    if (todo == null) {
      return;
    }
    await setDone(id, !todo.done);
  }

  Future<void> moveToToday(String id, {DateTime? now}) async {
    final current = await _currentTodos();
    final today = stickyTodoToday(now);
    final updated = current
        .map((todo) {
          if (todo.id != id) {
            return todo;
          }
          return todo.copyWith(date: today);
        })
        .toList(growable: false);

    await _replace(updated);
  }

  Future<List<StickyTodo>> _currentTodos() async {
    final current = state.value;
    if (current != null) {
      return current;
    }
    return future;
  }

  Future<void> _replace(List<StickyTodo> todos) async {
    final sorted = sortStickyTodos(todos);
    state = AsyncData<List<StickyTodo>>(sorted);
    await ref.read(stickyTodosRepositoryProvider).save(sorted);
  }

  int _nextSortOrder(List<StickyTodo> todos) {
    if (todos.isEmpty) {
      return 0;
    }
    return todos.map((todo) => todo.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
  }
}
