import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/l10n.dart';
import '../../share_code/guest_fs.dart';
import '../../share_code/restore_point.dart';
import '../../state/app_info.dart';
import '../../state/backup_transfer.dart';
import '../../state/config_backup_state.dart';
import '../../state/engine_control.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';

/// 「一键备份」: export conversations, memory, plugin settings and app
/// switches as one zip (never any keys), and import one back after a
/// confirm, with a snapshot of the current state saved first. A shell page
/// rather than a plugin: app switches and file sharing are shell work.
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  final _sections = {...BackupSection.values};
  var _working = false;

  String _label(L10n l10n, BackupSection section) => switch (section) {
    BackupSection.conversations => l10n.backupSectionConversations,
    BackupSection.memory => l10n.backupSectionMemory,
    BackupSection.plugins => l10n.backupSectionPlugins,
    BackupSection.appSwitches => l10n.backupSectionAppSwitches,
  };

  Future<Map<String, Object?>> _prefs() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      for (final key in configBackupKeys)
        if (prefs.containsKey(key)) key: prefs.get(key),
    };
  }

  Future<void> _export() async {
    if (_working || _sections.isEmpty) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _working = true);
    try {
      final fs = await GuestFs.local();
      if (fs == null) throw const BackupProblem('runtime-not-installed');
      final backup = await buildBackup(fs: fs, sections: _sections, prefs: await _prefs(), appVersion: AppInfo.version);
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final name = 'satoru-backup-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}.zip';
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(backup.bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/zip', name: name)],
          subject: name,
        ),
      );
    } on Object catch (error) {
      messenger?.showBriefNotice(l10n.backupTransferFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _import() async {
    if (_working) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _working = true);
    try {
      final picked = (await FilePicker.pickFiles()).firstOrNull;
      final path = picked?.path;
      if (path == null) return;
      final BackupPackage package;
      try {
        package = BackupPackage.parse(await File(path).readAsBytes());
      } on BackupProblem {
        messenger?.showBriefNotice(l10n.backupImportInvalid);
        return;
      }
      if (!mounted) return;
      final sections = package.sections.map((s) => _label(l10n, s)).join('、');
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.backupImport),
          content: Text(l10n.backupImportConfirm(sections)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.backupImport)),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final fs = await GuestFs.local();
      if (fs == null) throw const BackupProblem('runtime-not-installed');
      // Snapshot the current state first: a full export zip beside the app
      // switches snapshot and the profile restore point.
      final snapshot = await buildBackup(
        fs: fs,
        sections: {...BackupSection.values},
        prefs: await _prefs(),
        appVersion: AppInfo.version,
      );
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/backups')..createSync(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await File('${dir.path}/pre-import-$stamp.zip').writeAsBytes(snapshot.bytes, flush: true);
      await ConfigBackupStore(Directory('${support.path}/config-backups')).snapshotPreRestore();
      await RestorePoint(fs).pinCurrentProfile();
      final prefs = await package.apply(fs);
      if (prefs != null) await EngineControl.applyRestoredSwitches(container, prefs);
      messenger?.showBriefNotice(l10n.backupImportDone);
    } on Object catch (error) {
      messenger?.showBriefNotice(l10n.backupTransferFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    return AppPage(
      title: l10n.backupCardTitle,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.backupCardHint,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.textTertiary, height: 1.55),
                ),
                const SizedBox(height: 16),
                ListPageCard(
                  children: [
                    for (final section in BackupSection.values)
                      CheckboxListTile(
                        title: Text(_label(l10n, section)),
                        value: _sections.contains(section),
                        onChanged: _working
                            ? null
                            : (on) => setState(() {
                                if (on ?? false) {
                                  _sections.add(section);
                                } else {
                                  _sections.remove(section);
                                }
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.backupNoSecrets,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.55),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: _working || _sections.isEmpty ? null : () => unawaited(_export()),
                        child: Text(_working ? l10n.backupWorking : l10n.backupExport),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _working ? null : () => unawaited(_import()),
                        child: Text(l10n.backupImport),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
