// Permanent deletion is separate from archive and never has an undo window.
import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/drawer_view_state.dart';
import '../../../state/session_deletion_state.dart';
import '../../../state/connection_state.dart';
import '../../../state/main_session_state.dart';
import '../../../state/proactive_greetings.dart' show seedBuiltInProactiveGreetings;
import '../../../state/sessions_state.dart';
import '../../../state/time_zones.dart' show detectDeviceTimeZone;
import '../../common/app_dialog.dart';
import '../../theme/app_icons.dart';
import '../sessions_drawer.dart' show sessionTitle;

/// A disabled destructive control always explains why it cannot be used.
///
/// Three distinct situations, three different answers: still finding out
/// ("checking" / "temporarily unavailable"), the Host's own refusal, and a
/// deletion that is fine to offer. "Not answered yet" is never reported as
/// "this host does not support it".
String? sessionDeletionDisabledReason(
  BuildContext context, {
  required AsyncValue<SessionDeletionSupport> available,
  required bool busy,
  required Iterable<SessionSummary> sessions,
  required Iterable<String> ids,
}) {
  final l10n = context.l10n;
  if (busy) return l10n.shellDeletingChats;
  if (available.hasError) return l10n.shellDeleteUnavailable;
  if (available.isLoading) return l10n.shellDeleteChecking;
  // Exhaustive on purpose: a new capability state must decide its copy here,
  // and "not asked yet" can never quietly borrow the Host's refusal.
  final String? capability = switch (available.value) {
    null || SessionDeletionSupport.unknown =>
      // No live connection or no ready mux generation: nothing was asked, so
      // say "try again once connected", not "unsupported".
      l10n.shellDeleteUnavailable,
    SessionDeletionSupport.supported => null,
    SessionDeletionSupport.unsupported => l10n.shellDeleteUnsupported,
  };
  if (capability != null) return capability;
  final rows = {for (final row in sessions) row.sessionId: row};
  if (ids.any((id) => rows[id] == null)) return l10n.shellDeleteInventoryChanged;
  if (ids.any((id) => rows[id]!.running)) return l10n.shellDeleteRunning;
  return null;
}

/// 删除校验认的全量清单:抽屉当前筛选(工作区/模式/归档)之外的对话
/// 也能删——来源对话在抽屉里找不到时,删除不能跟着失效。只读(离线
/// 缓存)仍由 scope.readOnly 把关,这里只补行、不放宽。
List<SessionSummary> deletionInventory(WidgetRef ref, {bool archived = false}) {
  final notifier = ref.read(sessionsProvider.notifier);
  if (archived) return notifier.archivedSessions;
  final byId = <String, SessionSummary>{};
  for (final row in [
    ...notifier.allSessions,
    ...notifier.archivedSessions,
    ...?ref.read(drawerScopeProvider)?.sessions,
  ]) {
    byId[row.sessionId] = row;
  }
  return byId.values.toList();
}

class SessionDeleteTile extends ConsumerWidget {
  const SessionDeleteTile({
    super.key,
    required this.ids,
    required this.onTap,
    required this.owner,
    this.archived = false,
  });

  final List<String> ids;
  final VoidCallback onTap;
  final SessionDeletionOwner? owner;

  /// Validate against the live archive instead of the drawer's visible rows.
  final bool archived;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ref.watch(drawerScopeProvider);
    final reason = sessionDeletionDisabledReason(
      context,
      available: ref.watch(sessionDeletionAvailableProvider),
      busy: ref.watch(sessionDeletionBusyProvider),
      sessions: deletionInventory(ref, archived: archived),
      ids: ids,
    );
    final current = owner?.isCurrent(ref) == true;
    final enabled = current && reason == null && scope?.readOnly == false;
    final color = Theme.of(context).colorScheme.error;
    return ListTile(
      key: const ValueKey('session-delete-action'),
      enabled: enabled,
      leading: Icon(AppIcons.delete, color: enabled ? color : null),
      title: Text(context.l10n.shellDeletePermanently, style: TextStyle(color: enabled ? color : null)),
      subtitle: Text(!current ? context.l10n.shellDeleteOwnerChanged : reason ?? context.l10n.shellDeleteNoUndo),
      onTap: enabled ? onTap : null,
    );
  }
}

Future<void> deleteSelectionFlow(BuildContext context, WidgetRef ref) async {
  final chosen = ref.read(drawerSelectionProvider);
  if (chosen == null || chosen.isEmpty) return;
  final owner = captureSessionDeletionOwner(ref);
  if (owner == null) return;
  try {
    await deleteSessionsFlow(context, ref, chosen.toList(), owner: owner, selection: chosen);
  } finally {
    owner.close();
  }
}

/// [owner] must predate every sheet in the intent (including a row's action
/// sheet). Its irrevocable lease prevents A -> B -> A from reviving consent.
Future<void> deleteSessionsFlow(
  BuildContext context,
  WidgetRef ref,
  List<String> ids, {
  required SessionDeletionOwner owner,
  Set<String>? selection,
  bool archived = false,
}) async {
  if (ids.isEmpty || !owner.isCurrent(ref)) return;
  final scope = ref.read(drawerScopeProvider);
  if (scope == null || scope.readOnly) return;
  final rows = deletionInventory(ref, archived: archived);
  final reason = sessionDeletionDisabledReason(
    context,
    available: ref.read(sessionDeletionAvailableProvider),
    busy: ref.read(sessionDeletionBusyProvider),
    sessions: rows,
    ids: ids,
  );
  if (reason != null) return;
  final titles = {for (final row in rows) row.sessionId: sessionTitle(row)};
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => Consumer(
      builder: (context, ref, _) {
        // Rebuild on capability/connection changes; confirmation itself still
        // checks the lease synchronously immediately before it returns consent.
        final available = ref.watch(sessionDeletionAvailableProvider);
        final busy = ref.watch(sessionDeletionBusyProvider);
        final scope = ref.watch(drawerScopeProvider);
        final reason = sessionDeletionDisabledReason(
          context,
          available: available,
          busy: busy,
          sessions: deletionInventory(ref, archived: archived),
          ids: ids,
        );
        final current = owner.isCurrent(ref);
        return AlertDialog(
          key: const ValueKey('session-delete-confirmation'),
          title: Text(
            ids.length == 1
                ? context.l10n.shellDeleteChatConfirmation(titles[ids.single] ?? ids.single)
                : context.l10n.shellDeleteChatsConfirmation(ids.length),
          ),
          content: SingleChildScrollView(
            child: Text(
              current ? [context.l10n.shellDeleteWarning, ?reason].join('\n\n') : context.l10n.shellDeleteOwnerChanged,
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
            FilledButton(
              key: const ValueKey('session-delete-confirm'),
              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: current && reason == null && scope?.readOnly == false
                  ? () => Navigator.pop(dialog, owner.isCurrent(ref))
                  : null,
              child: Text(context.l10n.shellDeletePermanently),
            ),
          ],
        );
      },
    ),
  );
  if (!context.mounted || confirmed != true || !owner.isCurrent(ref)) return;
  // Do not reinterpret an old selection as a newly created selection with the
  // same IDs while the confirmation was open.
  if (selection != null && !identical(ref.read(drawerSelectionProvider), selection)) return;
  // One thud for the lot, however many were picked.
  Feel.thud();
  final navigator = Navigator.of(context, rootNavigator: true);
  final progress = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        key: const ValueKey('session-delete-progress'),
        content: Row(
          children: [
            const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 16),
            Expanded(child: Text(context.l10n.shellDeletingChats)),
          ],
        ),
      ),
    ),
  );
  unawaited(navigator.push(progress));
  List<String> deleted;
  Map<String, String> failures;
  try {
    final result = await ref.read(sessionDeletionProvider.notifier).delete(ids, owner: owner);
    if (!context.mounted || result.retired || !owner.isCurrent(ref)) return;
    deleted = result.deleted;
    failures = result.failures;
  } catch (_) {
    if (!context.mounted || !owner.isCurrent(ref)) return;
    deleted = const [];
    failures = {for (final id in ids) id: 'failed'};
  } finally {
    // Remove only our own route, never a host switcher's or another dialog.
    if (navigator.mounted && progress.isActive) navigator.removeRoute(progress);
  }
  if (!context.mounted || !owner.isCurrent(ref)) return;
  if (selection != null) {
    if (!identical(ref.read(drawerSelectionProvider), selection)) return;
    final notifier = ref.read(drawerSelectionProvider.notifier);
    if (failures.isEmpty) {
      notifier.end();
    } else {
      // Successful rows disappear only after server acknowledgement. Failed
      // rows stay selected so they can be inspected or explicitly retried.
      notifier.setAll(failures.keys);
    }
    if (!context.mounted || !owner.isCurrent(ref)) return;
    final current = ref.read(drawerSelectionProvider);
    final selectionChanged = failures.isEmpty
        ? current != null
        : current == null || current.length != failures.length || !current.containsAll(failures.keys);
    if (selectionChanged) return;
  }
  if (failures.isEmpty) {
    _showDeletionReceipt(context, deleted.length);
    return;
  }
  await showAppDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      key: const ValueKey('session-delete-failures'),
      title: Text(context.l10n.shellDeletePartial(deleted.length, failures.length)),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in failures.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${titles[entry.key] ?? entry.key}\n${entry.key}\n${sessionDeletionFailureText(context, entry.value)} (${entry.value})',
                ),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(context.l10n.commonDone))],
    ),
  );
}

// This receipt belongs at the top: a bottom snackbar covers the composer
// as soon as the person closes the drawer to continue chatting.
void _showDeletionReceipt(BuildContext context, int count) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..clearMaterialBanners()
    ..removeCurrentMaterialBanner();
  var current = true;
  late final ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason> receipt;
  void close() {
    if (current && messenger.mounted) receipt.close();
  }

  receipt = messenger.showMaterialBanner(
    MaterialBanner(
      content: _DeletionReceiptText(text: context.l10n.shellChatsDeleted(count), onTimeout: close),
      actions: [TextButton(onPressed: close, child: Text(context.l10n.commonClose))],
    ),
  );
  unawaited(receipt.closed.then((_) => current = false));
}

class _DeletionReceiptText extends StatefulWidget {
  const _DeletionReceiptText({required this.text, required this.onTimeout});

  final String text;
  final VoidCallback onTimeout;

  @override
  State<_DeletionReceiptText> createState() => _DeletionReceiptTextState();
}

class _DeletionReceiptTextState extends State<_DeletionReceiptText> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 4), widget.onTimeout);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.text);
}

String sessionDeletionFailureText(BuildContext context, String code) => switch (code) {
  'session-active' => context.l10n.shellDeleteRunning,
  'session-related' => context.l10n.shellDeleteRelated,
  'writer-held' => context.l10n.shellDeleteWriterHeld,
  'not-found' => context.l10n.shellDeleteNotFound,
  'unavailable' => context.l10n.shellDeleteUnavailable,
  'connection-lost' => context.l10n.shellDeleteConnectionLost,
  'busy' => context.l10n.shellDeletingChats,
  'archive-pending' => context.l10n.shellDeleteArchivePending,
  'inventory-changed' => context.l10n.shellDeleteInventoryChanged,
  'protocol-error' => context.l10n.shellDeleteProtocolError,
  'not-attempted' => context.l10n.shellDeleteNotAttempted,
  _ => context.l10n.shellDeleteFailed,
};

/// Timing reconstructed from a catalog task, for recreating it on another
/// session. Null when the rule cannot be rebuilt faithfully.
ScheduleTiming? scheduleTimingOf(ScheduleTask task) {
  final tz = task.timeZone ?? 'Asia/Shanghai';
  return switch (task.kind) {
    'daily' when task.time != null => DailyTiming(time: task.time!, timeZone: tz),
    'weekly' when task.time != null && task.weekdays.isNotEmpty => WeeklyTiming(
      time: task.time!,
      timeZone: tz,
      weekdays: task.weekdays,
    ),
    'cron' when task.expression != null => CronTiming(expression: task.expression!, timeZone: tz),
    'every' when task.everySeconds != null => EveryTiming(task.everySeconds!),
    'at' when task.scheduledAt != null && task.scheduledAt!.isAfter(DateTime.now()) => () {
      final utc = task.scheduledAt!.toUtc();
      String two(int v) => v.toString().padLeft(2, '0');
      return AtTiming(
        date: '${utc.year}-${two(utc.month)}-${two(utc.day)}',
        time: '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}',
        timeZone: 'UTC',
      );
    }(),
    _ => null,
  };
}

/// Moves every schedule task bound to [from] onto [to]: retarget patch
/// first, else recreate + delete the old copy. Built-in greetings move the
/// same way, so the new main chat keeps its morning/noon/evening tasks.
/// Returns ids that could not be moved (they still block deletion).
Future<List<String>> migrateScheduleTasks(DshClient client, {required String from, required String to}) async {
  final stuck = <String>[];
  for (final task in await client.scheduleCatalog()) {
    if (task.sessionId != from) continue;
    var moved = false;
    if (task.usesTargetProtocol) {
      try {
        final r = await client.updateTargetSchedule(task, {
          'target': {'kind': 'session', 'sessionId': to},
        });
        moved = r.updated;
      } on Object {
        moved = false;
      }
    }
    if (!moved) {
      final timing = scheduleTimingOf(task);
      if (timing != null) {
        try {
          await client.createSchedule(title: task.title, prompt: task.prompt, timing: timing, targetSessionId: to);
          if (!task.active) {
            // Recreated active; restore paused state on the new copy.
            for (final copy in await client.scheduleCatalog()) {
              if (copy.sessionId == to && copy.title == task.title && copy.prompt == task.prompt && copy.active) {
                await client.setScheduleActive(copy, false);
                break;
              }
            }
          }
          await client.deleteSchedule(task);
          moved = true;
        } on Object {
          moved = false;
        }
      }
    }
    if (!moved) stuck.add(task.id);
  }
  return stuck;
}

/// 删掉被污染的主聊天并干净重开：二次确认后先建新对话、把定时任务
/// （含内置问候）迁过去，再只删旧主聊天，新对话设为主聊天打开。
/// 任务迁不动时停下明说，不拦死也不硬删。返回新主聊天 id 或 null。
Future<String?> deleteMainReopenFlow(
  BuildContext context,
  WidgetRef ref,
  SessionSummary main, {
  required SessionDeletionOwner owner,
}) async {
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      key: const ValueKey('main-delete-reopen-confirmation'),
      title: const Text('删掉主聊天，干净重开？'),
      content: const Text('只删这一个主聊天，其他对话不动。挂在它上面的定时任务（包括早中晚问候）先迁到新主聊天，不会丢。删掉不能恢复。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
        FilledButton(
          key: const ValueKey('main-delete-reopen-confirm'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('删掉并重开'),
        ),
      ],
    ),
  );
  if (!context.mounted || confirmed != true || !owner.isCurrent(ref)) return null;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final conn = ref.read(activeConnectionProvider).value;
  if (conn == null || !conn.hasDsh) return null;
  final String created;
  try {
    created = await ref.read(sessionsProvider.notifier).create();
  } catch (_) {
    messenger?.showSnackBar(const SnackBar(content: Text('新建主聊天失败，旧的没动')));
    return null;
  }
  final stuck = await migrateScheduleTasks(conn.client, from: main.sessionId, to: created);
  if (!context.mounted) return null;
  if (stuck.isNotEmpty) {
    messenger?.showSnackBar(SnackBar(content: Text('${stuck.length} 个定时任务迁不动，旧主聊天没删，去自动化里停掉它们再删')));
    return null;
  }
  final result = await ref.read(sessionDeletionProvider.notifier).delete([main.sessionId], owner: owner);
  if (!context.mounted) return null;
  if (!result.deleted.contains(main.sessionId)) {
    messenger?.showSnackBar(const SnackBar(content: Text('旧主聊天没删掉，定时任务已在新对话上')));
    return null;
  }
  ref.read(mainSessionProvider.notifier).setMain(created);
  ref.read(currentSessionProvider.notifier).select(created);
  unawaited(() async {
    try {
      await seedBuiltInProactiveGreetings(conn.client, sessionId: created, timeZone: await detectDeviceTimeZone());
    } on Object {
      // 问候下次开抽屉再补种。
    }
  }());
  return created;
}
