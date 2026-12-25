import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../share_code/guest_fs.dart';
import 'config_backup_state.dart';

/// One-tap backup export/import, as a shell feature rather than a plugin:
/// the app switches live in the shell's SharedPreferences (a guest plugin
/// cannot read them), sharing/picking a file is shell work, and the plugin
/// sendFile channel caps at 8 MiB, which conversations outgrow. The card
/// still sits in the market's built-in section with the other three.
///
/// Data locations (guest paths, via [GuestFs]):
/// - conversations: `/root/.dsh/sessions` + `/root/.dsh/storages`
/// - memory: `profiles/web/node_modules/satoru-memory/data`
/// - plugin config: `profiles/web/cordis.patch.yml`, `package.json`, and
///   each installed plugin's `data/` directory
/// - app switches: the [configBackupKeys] SharedPreferences subset
///
/// No secrets leave: credential files are excluded by name, and text files
/// are scanned for key-shaped tokens, which are redacted before packing.
/// The manifest lists what was excluded and redacted.
enum BackupSection { conversations, memory, plugins, appSwitches }

const _profile = '${GuestFs.dshHome}/profiles/web';
const _memoryData = '$_profile/node_modules/satoru-memory/data';

final _secretName = RegExp(
  r'(^|/)(\.env[^/]*|\.credentials[^/]*|state\.json|[^/]*(secret|credential|api[-_]?key)[^/]*|[^/]*\.(key|pem|p12|pfx))$',
  caseSensitive: false,
);

final _secretToken = RegExp(
  r'(msk-[A-Za-z0-9_-]{8,}|sk-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[A-Z0-9]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|Bearer\s+[A-Za-z0-9._-]{16,})',
);

const _textExtensions = {'.json', '.jsonl', '.md', '.yml', '.yaml', '.txt', '.toml', '.ini', '.log'};

class BackupExport {
  const BackupExport(this.bytes, this.manifest);
  final Uint8List bytes;
  final Map<String, Object?> manifest;
}

class BackupProblem implements Exception {
  const BackupProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Builds the backup zip. [prefs] is the already-filtered app switches;
/// [appVersion] is recorded in the manifest for the import side to show.
Future<BackupExport> buildBackup({
  required GuestFs fs,
  required Set<BackupSection> sections,
  required Map<String, Object?> prefs,
  required String appVersion,
  DateTime? now,
}) async {
  final archive = Archive();
  final files = <Map<String, Object?>>[];
  final excluded = <String>[];
  final redacted = <String>[];

  void addBytes(String path, List<int> bytes) {
    archive.add(ArchiveFile.bytes(path, bytes));
    files.add({'path': path, 'bytes': bytes.length});
  }

  void addFile(String zipPath, File file) {
    if (_secretName.hasMatch(zipPath)) {
      excluded.add(zipPath);
      return;
    }
    var bytes = file.readAsBytesSync();
    final dot = zipPath.lastIndexOf('.');
    if (dot >= 0 && _textExtensions.contains(zipPath.substring(dot).toLowerCase())) {
      final text = utf8.decode(bytes, allowMalformed: true);
      if (_secretToken.hasMatch(text)) {
        redacted.add(zipPath);
        bytes = utf8.encode(text.replaceAll(_secretToken, '[密钥已移除]'));
      }
    }
    addBytes(zipPath, bytes);
  }

  void addTree(String zipPrefix, Directory dir) {
    if (!dir.existsSync()) return;
    final entries = dir.listSync(recursive: true, followLinks: false).whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in entries) {
      final rel = file.path.substring(dir.path.length + 1).replaceAll(r'\', '/');
      addFile('$zipPrefix/$rel', file);
    }
  }

  if (sections.contains(BackupSection.conversations)) {
    addTree('conversations/sessions', fs.dir('${GuestFs.dshHome}/sessions'));
    addTree('conversations/storages', fs.dir('${GuestFs.dshHome}/storages'));
  }
  if (sections.contains(BackupSection.memory)) {
    addTree('memory', fs.dir(_memoryData));
  }
  if (sections.contains(BackupSection.plugins)) {
    for (final name in ['cordis.patch.yml', 'package.json']) {
      final file = fs.file('$_profile/$name');
      if (file.existsSync()) addFile('plugins/$name', file);
    }
    final modules = fs.dir('$_profile/node_modules');
    if (modules.existsSync()) {
      for (final entry in modules.listSync(followLinks: false).whereType<Directory>()) {
        final plugin = entry.path.split('/').last;
        if (plugin == 'satoru-memory') continue; // its own section above
        addTree('plugins/data/$plugin', Directory('${entry.path}/data'));
      }
    }
  }
  if (sections.contains(BackupSection.appSwitches)) {
    final kept = {
      for (final key in configBackupKeys)
        if (prefs.containsKey(key)) key: prefs[key],
    };
    addBytes('app/prefs.json', utf8.encode('${jsonEncode(kept)}\n'));
  }

  final manifest = <String, Object?>{
    'format': 1,
    'app': 'Satoru',
    'appVersion': appVersion,
    'createdAt': (now ?? DateTime.now()).toIso8601String(),
    'sections': [
      for (final s in BackupSection.values)
        if (sections.contains(s)) s.name,
    ],
    'files': files,
    'excluded': excluded,
    'redacted': redacted,
    'containsSecrets': false,
  };
  archive.add(ArchiveFile.bytes('manifest.json', utf8.encode('${jsonEncode(manifest)}\n')));
  return BackupExport(Uint8List.fromList(ZipEncoder().encode(archive)), manifest);
}

/// A validated backup, ready to confirm and apply. Validation happens
/// before anything is written: a bad package changes nothing.
class BackupPackage {
  BackupPackage._(this.manifest, this._archive);

  final Map<String, Object?> manifest;
  final Archive _archive;

  List<BackupSection> get sections => [
    for (final name in (manifest['sections'] as List? ?? const [])) ?BackupSection.values.asNameMap()[name],
  ];

  static BackupPackage parse(Uint8List bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } on Object {
      throw const BackupProblem('not-a-zip');
    }
    ArchiveFile? manifestFile;
    var total = 0;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      total += file.size;
      if (total > 512 * 1024 * 1024) throw const BackupProblem('too-large');
      final path = file.name;
      if (path == 'manifest.json') manifestFile = file;
      if (!_safePath(path)) throw BackupProblem('unsafe-path:$path');
    }
    if (manifestFile == null) throw const BackupProblem('no-manifest');
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(manifestFile.content));
    } on Object {
      throw const BackupProblem('bad-manifest');
    }
    if (decoded is! Map || decoded['format'] != 1 || decoded['app'] != 'Satoru') {
      throw const BackupProblem('bad-manifest');
    }
    final manifest = decoded.cast<String, Object?>();
    final sections = manifest['sections'];
    if (sections is! List || sections.isEmpty || sections.any((s) => BackupSection.values.asNameMap()[s] == null)) {
      throw const BackupProblem('bad-sections');
    }
    return BackupPackage._(manifest, archive);
  }

  static bool _safePath(String path) {
    if (path.startsWith('/') || path.contains(r'\')) return false;
    final parts = path.split('/');
    if (parts.any((p) => p.isEmpty || p == '.' || p == '..')) return false;
    return path == 'manifest.json' ||
        path.startsWith('conversations/sessions/') ||
        path.startsWith('conversations/storages/') ||
        path.startsWith('memory/') ||
        path.startsWith('plugins/') ||
        path == 'app/prefs.json';
  }

  String? _guestTarget(GuestFs fs, String path) => switch (path) {
    _ when path.startsWith('conversations/sessions/') =>
      '${GuestFs.dshHome}/sessions/${path.substring('conversations/sessions/'.length)}',
    _ when path.startsWith('conversations/storages/') =>
      '${GuestFs.dshHome}/storages/${path.substring('conversations/storages/'.length)}',
    _ when path.startsWith('memory/') => '$_memoryData/${path.substring('memory/'.length)}',
    'plugins/cordis.patch.yml' => '$_profile/cordis.patch.yml',
    'plugins/package.json' => '$_profile/package.json',
    _ when path.startsWith('plugins/data/') =>
      '$_profile/node_modules/${path.substring('plugins/data/'.length).replaceFirst('/', '/data/')}',
    _ => null,
  };

  /// Writes every file over the current data and returns the app switches
  /// to apply (null when the package has none). The caller snapshots the
  /// current state first; each file lands via temp + rename.
  Future<Map<String, Object?>?> apply(GuestFs fs) async {
    Map<String, Object?>? prefs;
    for (final file in _archive.files) {
      if (!file.isFile || file.name == 'manifest.json') continue;
      if (file.name == 'app/prefs.json') {
        final decoded = jsonDecode(utf8.decode(file.content));
        if (decoded is Map) {
          prefs = {
            for (final entry in decoded.entries)
              if (entry.key is String && configBackupKeys.contains(entry.key)) entry.key as String: entry.value,
          };
        }
        continue;
      }
      final target = _guestTarget(fs, file.name);
      if (target == null) throw BackupProblem('unknown-path:${file.name}');
      final dest = fs.file(target);
      dest.parent.createSync(recursive: true);
      final tmp = File('${dest.path}.backup-tmp');
      tmp.writeAsBytesSync(file.content, flush: true);
      tmp.renameSync(dest.path);
    }
    return prefs;
  }
}
