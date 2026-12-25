// Whole-table JSON archives in prefs / secure storage (browser accounts,
// spaces, memory/goals, hosted share links, SSH hosts, paired computers):
// one key holds the whole list, so reading a damaged value as "empty" and
// then saving the in-memory list back destroys the only copy. This guard is
// the one place that tells the cases apart:
//
// - absent (no value, or an empty string): a fresh archive, saving is fine;
// - readable: entries decode, some entries may not — those raw entries are
//   kept verbatim and re-emitted on the next save, never silently dropped;
// - corrupt (non-empty value that does not decode, has the wrong top-level
//   shape, or whose entries are all unreadable): the original value is
//   quarantined under `<key>.corrupt.<timestamp>` and whole-table saves are
//   refused, so the original stays put for recovery instead of being
//   overwritten by an empty/default list.
//
// Callers decide how a refusal surfaces (no-op, false, throw); the guard only
// classifies, quarantines and reports what a save may carry.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../secrets/secure_storage.dart';

/// The outcome of decoding one whole-table archive value.
class ArchiveDecode<T> {
  const ArchiveDecode({required this.entries, required this.invalidRaw, required this.absent, required this.corrupt});

  /// Entries that decoded, in stored order.
  final List<T> entries;

  /// Raw entries that did not decode. Empty unless the archive is readable
  /// but partly damaged; a save re-emits these verbatim after the entries.
  final List<Object?> invalidRaw;

  /// Nothing was stored: a fresh archive, not damage.
  final bool absent;

  /// A non-empty value exists but cannot be read as this archive. Saves must
  /// not overwrite it.
  final bool corrupt;
}

/// Decodes [raw] as a whole-table archive. [entriesOf] extracts the entry
/// list from the decoded top level (a bare list for most archives, the
/// `accounts` list inside a map for browser accounts); returning null means
/// the top-level shape is wrong. An entry whose [fromJson] returns null or
/// throws is invalid, not fatal — unless every entry is invalid, which is
/// corrupt: a non-empty archive that reads as empty is damage, not a fresh
/// start.
ArchiveDecode<T> decodeArchive<T>(
  String? raw,
  List<Object?>? Function(Object? decoded) entriesOf,
  T? Function(Object? raw) fromJson,
) {
  if (raw == null || raw.trim().isEmpty) {
    return const ArchiveDecode(entries: [], invalidRaw: [], absent: true, corrupt: false);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const ArchiveDecode(entries: [], invalidRaw: [], absent: false, corrupt: true);
  }
  final items = entriesOf(decoded);
  if (items == null) {
    return const ArchiveDecode(entries: [], invalidRaw: [], absent: false, corrupt: true);
  }
  final entries = <T>[];
  final invalidRaw = <Object?>[];
  for (final item in items) {
    T? entry;
    try {
      entry = fromJson(item);
    } catch (_) {
      entry = null;
    }
    if (entry == null) {
      invalidRaw.add(item);
    } else {
      entries.add(entry);
    }
  }
  if (items.isNotEmpty && entries.isEmpty) {
    return const ArchiveDecode(entries: [], invalidRaw: [], absent: false, corrupt: true);
  }
  return ArchiveDecode(entries: entries, invalidRaw: invalidRaw, absent: false, corrupt: false);
}

/// [entriesOf] for archives stored as a bare JSON list.
List<Object?>? archiveListEntries(Object? decoded) => decoded is List ? decoded : null;

/// Copies a corrupt [raw] value to `<key>.corrupt.<timestamp>` in prefs,
/// once per distinct value: repeated loads of the same damage do not pile
/// up copies. Best effort — a failed copy never licenses overwriting the
/// original, which stays where it was either way.
Future<void> quarantinePrefsArchive(SharedPreferences prefs, String key, String raw) async {
  try {
    final prefix = '$key.corrupt.';
    for (final existing in prefs.getKeys()) {
      if (!existing.startsWith(prefix)) continue;
      try {
        if (prefs.getString(existing) == raw) return;
      } catch (_) {
        // A quarantine key holding another type is not this value's copy.
      }
    }
    var stamp = DateTime.now().millisecondsSinceEpoch;
    while (prefs.containsKey('$prefix$stamp')) {
      stamp++;
    }
    await prefs.setString('$prefix$stamp', raw);
  } catch (_) {
    // The original is still in place and saves stay refused; that is the
    // protection that matters.
  }
}

/// [quarantinePrefsArchive] for secure storage.
Future<void> quarantineSecureArchive(AppSecureStorage storage, String key, String raw) async {
  try {
    final prefix = '$key.corrupt.';
    try {
      final all = await storage.readAll();
      for (final entry in all.entries) {
        if (entry.key.startsWith(prefix) && entry.value == raw) return;
      }
    } catch (_) {
      // No dedupe scan: still quarantine below.
    }
    var stamp = DateTime.now().millisecondsSinceEpoch;
    while (await storage.read(key: '$prefix$stamp') != null) {
      stamp++;
    }
    await storage.write(key: '$prefix$stamp', value: raw);
  } catch (_) {
    // As above: the original stays, saves stay refused.
  }
}

/// The save-side check for a prefs archive: re-reads the stored value right
/// before a whole-table save, so a save built from an empty/default in-memory
/// list (or a fresh store instance that never loaded) cannot overwrite
/// damage. Returns the invalid raw entries the save must re-emit verbatim,
/// or null when the save is refused because the stored value is corrupt
/// (quarantined here) or unreadable as a string.
Future<List<Object?>?> guardPrefsArchiveSave<T>(
  SharedPreferences prefs,
  String key,
  List<Object?>? Function(Object? decoded) entriesOf,
  T? Function(Object? raw) fromJson,
) async {
  final String? raw;
  try {
    raw = prefs.getString(key);
  } catch (_) {
    return null;
  }
  final decoded = decodeArchive(raw, entriesOf, fromJson);
  if (!decoded.corrupt) return decoded.invalidRaw;
  await quarantinePrefsArchive(prefs, key, raw!);
  return null;
}
