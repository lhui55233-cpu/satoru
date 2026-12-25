// The app-side half of "恢复上次正常的配置". The engine-side half already
// exists natively: after a healthy normal run, LastKnownGood pins the main
// profile's enabled plugin bundles and its settings layer (`cordis.patch.yml`,
// which is where plugin configuration and engine settings such as the default
// model live), and EngineControl.restoreLastKnownGood puts them back.
//
// What that record does not cover is this app's own switches
// (settings_state.dart, in SharedPreferences). Those are snapshotted here,
// into the app's private support directory, whenever the engine gets up in
// normal mode. No secrets: API keys live in secure storage and are never
// read here, and nothing leaves the device — there is no export.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The SharedPreferences keys a snapshot keeps: the person's switches, by
/// their stored names in settings_state.dart. Anything not listed (keys,
/// tokens, onboarding state) is neither backed up nor restored.
const configBackupKeys = [
  'theme_mode',
  'auto_start_local',
  'auto_approve_commands',
  'automatic_diagnostics',
  'phone_storage',
  'web_phone_layout',
  'hardware_enter_sends',
  'chat_text_scale',
  'fold_completed_turns',
  'visual_replies',
  'hive_across',
];

class ConfigBackupStore {
  ConfigBackupStore(this.dir);

  final Directory dir;

  File get _good => File('${dir.path}/good.json');
  File get _preRestore => File('${dir.path}/pre-restore.json');

  /// When the good snapshot was taken, or null when there is none yet.
  Future<DateTime?> goodAt() async => (await _read(_good))?.$1;

  /// Records the current switches as the good configuration. Called when the
  /// engine reaches running in normal mode: this configuration boots.
  Future<void> snapshotGood({DateTime? now}) => _snapshot(_good, now: now);

  /// Records the current switches aside, before a restore overwrites them,
  /// so a restore that turns out wrong is itself undoable by hand.
  Future<void> snapshotPreRestore({DateTime? now}) => _snapshot(_preRestore, now: now);

  Future<void> _snapshot(File target, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String, Object?>{
      for (final key in configBackupKeys)
        if (prefs.containsKey(key)) key: prefs.get(key),
    };
    await dir.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(
      '${jsonEncode({'at': (now ?? DateTime.now()).millisecondsSinceEpoch, 'prefs': values})}\n',
      flush: true,
    );
    await tmp.rename(target.path);
  }

  /// Puts the good snapshot's switches back into SharedPreferences and
  /// returns them (key to value, absent keys removed), or null when there is
  /// no snapshot. The caller applies them to the live settings state.
  Future<Map<String, Object?>?> restoreGood() async {
    final record = await _read(_good);
    if (record == null) return null;
    final values = record.$2;
    final prefs = await SharedPreferences.getInstance();
    for (final key in configBackupKeys) {
      final value = values[key];
      switch (value) {
        case final bool v:
          await prefs.setBool(key, v);
        case final double v:
          await prefs.setDouble(key, v);
        case final int v:
          await prefs.setInt(key, v);
        case final String v:
          await prefs.setString(key, v);
        case null:
          await prefs.remove(key);
        default:
          break; // A shape this build does not write: leave the key alone.
      }
    }
    return values;
  }

  Future<(DateTime, Map<String, Object?>)?> _read(File file) async {
    try {
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return null;
      final at = json['at'];
      final prefs = json['prefs'];
      if (at is! num || prefs is! Map) return null;
      return (
        DateTime.fromMillisecondsSinceEpoch(at.toInt()),
        {
          for (final entry in prefs.entries)
            if (entry.key is String && configBackupKeys.contains(entry.key)) entry.key as String: entry.value,
        },
      );
    } catch (_) {
      return null;
    }
  }
}

final configBackupStoreProvider = FutureProvider<ConfigBackupStore>((ref) async {
  final root = await getApplicationSupportDirectory();
  return ConfigBackupStore(Directory('${root.path}/config-backups'));
});

/// Best-effort snapshot for the engine-up hook: a backup that cannot be
/// written must never disturb the start that triggered it.
Future<void> snapshotGoodConfigBackup() async {
  try {
    final root = await getApplicationSupportDirectory();
    await ConfigBackupStore(Directory('${root.path}/config-backups')).snapshotGood();
  } catch (_) {}
}
