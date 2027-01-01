// The drawer's conversation list once it has loaded:
// DS Bot's row, 置顶, the folders (opening and closing in place), then the
// rest by day; or, under a status filter, just the matches. Loading, error
// and empty-host states stay with the drawer (sessions_drawer.dart).

import 'package:dsh_client/dsh_client.dart' show SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/drawer_view_state.dart';
import '../../../state/session_attention_state.dart';
import '../../../state/session_created_state.dart';
import '../../../state/main_session_state.dart';
import '../../../state/side_chat_state.dart';
import '../../../state/sessions_state.dart';
import '../../common/empty_view.dart';
import '../../common/fluid_bits.dart';
import '../../plugins/native/native_drawer_seams.dart' show NativeSessionBadgeSlot;
import '../../theme/app_icons.dart';
import '../../theme/motion.dart';
import '../sessions_drawer.dart' show sessionTitle;
import 'drawer_actions.dart';
import 'folder_header.dart';
import 'session_tile.dart';

class DrawerConversationList extends ConsumerWidget {
  const DrawerConversationList({
    super.key,
    required this.onOpen,
    required this.onLongPress,
    this.onNewChat,
    this.leading,
    this.now,
    this.readOnly = false,
  });

  /// Opens a conversation (and closes the drawer).
  final ValueChanged<String> onOpen;

  /// Closes the drawer after choosing a folder for a new conversation.
  final VoidCallback? onNewChat;

  /// A conversation's actions.
  final void Function(SessionSummary session) onLongPress;

  /// Above everything when nothing is filtered or chosen (DS Bot's row).
  final Widget? leading;

  /// Clock override for the day groups (tests).
  final DateTime? now;
  final bool readOnly;

  /// The list's padding: rows' edges on the drawer's 10 line.
  static const padding = EdgeInsets.fromLTRB(10, 4, 10, 16);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final blocks = watchDrawerBlocks(ref, now: now);
    if (blocks == null) return const SizedBox.shrink();
    final selecting = !readOnly && ref.watch(drawerSelectionProvider.select((s) => s != null));
    final filter = ref.watch(drawerFilterProvider);
    final current = ref.watch(currentSessionProvider);
    final versions = ref.watch(drawerReplyVersionsProvider);
    String rowId(String id) => versions?.drawerGroupId(id) ?? id;
    final currentGroup = current == null || readOnly ? null : rowId(current);
    final pending = ref.watch(pendingInteractionsProvider);
    final unread = ref.watch(unreadSessionIdsProvider);
    final sort = ref.watch(drawerViewProvider.select((v) => v.sort));
    if (!readOnly && sort == DrawerSort.created) {
      final ids = [
        for (final block in blocks)
          for (final s in block.items) s.sessionId,
      ];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) ref.read(sessionCreatedProvider.notifier).ensure(ids);
      });
    }
    final selectionNotifier = ref.read(drawerSelectionProvider.notifier);
    final pendingFolder = readOnly ? null : ref.watch(pendingSessionFolderProvider);
    final sideChats = readOnly ? const <String, SideChatLink>{} : ref.watch(sideChatLinksProvider);
    final mainSession = readOnly ? null : ref.watch(mainSessionProvider);

    Widget tile(SessionSummary s, {bool inFolder = false, bool pinned = false}) {
      final id = s.sessionId;
      final title = sessionTitle(s);
      return Consumer(
        key: ValueKey('session-${rowId(id)}'),
        builder: (context, ref, _) => SessionTile(
          title: title,
          updatedAt: s.updatedAt,
          running: s.running,
          current: id == current || rowId(id) == currentGroup,
          pending: readOnly ? null : pending[id],
          unread: !readOnly && unread.contains(id),
          pinned: pinned,
          indent: (inFolder ? SessionTile.folderIndent : 0) + (sideChats.containsKey(id) ? 18 : 0),
          relationLabel: (versions?.isOrphaned(id) ?? false)
              ? '分支 · 未打开'
              : mainSession != null && (versions?.sessionIdsFor(mainSession).contains(id) ?? id == mainSession)
              ? (sideChats.values.any((l) => l.parentId == mainSession)
                    ? '主对话 · 已派 ${sideChats.values.where((l) => l.parentId == mainSession).length} 个旁聊'
                    : '主对话')
              : sideChats.containsKey(id)
              ? sideChatRelationLabel(sideChats[id]!.status)
              : sideChats.values.any((l) => l.parentId == id)
              ? '已派 ${sideChats.values.where((l) => l.parentId == id).length} 个旁聊'
              : null,
          selecting: selecting,
          selected: ref.watch(drawerSelectionProvider.select((s) => s?.contains(id) ?? false)),
          badge: readOnly ? null : NativeSessionBadgeSlot(sessionId: id),
          onTap: selecting ? () => selectionNotifier.toggle(id) : () => onOpen(id),
          onLongPress: readOnly
              ? null
              : selecting
              ? () => selectionNotifier.toggle(id)
              : () => onLongPress(s),
        ),
      );
    }

    // Keep only builders for off-screen rows: preparing a title and a tile for
    // every conversation makes even a selection change scale with the history.
    final rows = <({Key key, WidgetBuilder builder})>[];
    void add(Key key, WidgetBuilder builder) => rows.add((key: key, builder: builder));
    void addSessions(List<SessionSummary> items) {
      for (final s in items) {
        add(ValueKey('session-${rowId(s.sessionId)}'), (_) => tile(s));
      }
    }

    final showLeading = leading != null && filter == DrawerFilter.all && !selecting;
    if (showLeading) {
      const key = ValueKey('leading');
      add(key, (_) => KeyedSubtree(key: key, child: leading!));
    }
    var foldersLabelled = false;
    void addFoldersLabel() {
      if (foldersLabelled) return;
      foldersLabelled = true;
      const key = ValueKey('folders-label');
      add(
        key,
        (_) => DrawerEyebrow(
          l10n.shellFolders,
          key: key,
          addLabel: l10n.shellNewFolder,
          onAdd: readOnly || selecting ? null : () => createFolderFlow(context, ref),
        ),
      );
    }

    for (final block in blocks) {
      switch (block) {
        case FilteredBlock(filter: final matching, :final items) when items.isEmpty:
          const key = ValueKey('filter-empty');
          add(key, (_) => _FilterEmpty(matching, key: key));
        case FilteredBlock(:final items):
          addSessions(items);
        case PinnedBlock(:final items):
          const key = ValueKey('pinned-label');
          add(key, (_) => DrawerEyebrow(l10n.commonPin, key: key));
          addSessions(items);
        case MainBlock(:final items):
          // 平时主对话在抽屉顶部独立一行;多选/只读回列表时排最前。
          addSessions(items);
        case FolderBlock(:final folder, :final items, :final pinnedIds):
          addFoldersLabel();
          final headerKey = ValueKey('folder-${folder.id}');
          add(
            headerKey,
            (_) => DrawerFolderHeader(
              key: headerKey,
              folder: folder,
              count: items.length,
              selected: pendingFolder == folder.id,
              previewTitle: items.isEmpty ? null : sessionTitle(items.first),
              onTap: () {
                Feel.tick();
                // Selecting a folder files a new chat started from the
                // drawer there. Opening one also selects it; an open,
                // unselected folder is selected by the first tap (not
                // closed under the finger); tapping the open, selected
                // folder closes and deselects it.
                if (readOnly || selecting) {
                  ref.read(drawerViewProvider.notifier).toggleCollapsed(folder.id);
                  return;
                }
                final pending = ref.read(pendingSessionFolderProvider.notifier);
                if (!folder.collapsed && ref.read(pendingSessionFolderProvider) != folder.id) {
                  pending.select(folder.id);
                  return;
                }
                pending.select(folder.collapsed ? folder.id : null);
                ref.read(drawerViewProvider.notifier).toggleCollapsed(folder.id);
              },
              onLongPress: () {
                if (readOnly) return;
                Feel.unlessFelt(() => folderActionsFlow(context, ref, folder, onNewChat: onNewChat), Haptic.press);
              },
            ),
          );
          final bodyKey = ValueKey('folder-body-${folder.id}');
          add(
            bodyKey,
            (_) => DrawerFolderBody(
              key: bodyKey,
              open: !folder.collapsed,
              previewTitles: [for (final s in items) sessionTitle(s)],
              childrenBuilder: () => [
                for (final s in items) tile(s, inFolder: true, pinned: pinnedIds.contains(s.sessionId)),
              ],
            ),
          );
        case DayBlock(:final day, :final items):
          // No folder yet: the 文件夹 title row (with its ＋) still shows, so
          // the first folder can be created directly, without selecting a
          // conversation first.
          if (filter == DrawerFilter.all) addFoldersLabel();
          final key = ValueKey('day-${day.name}');
          add(key, (_) => DrawerEyebrow(sessionDayLabels[day]!, key: key));
          addSessions(items);
      }
    }
    if (filter == DrawerFilter.all && !selecting) addFoldersLabel();
    // Preserve keyed row/folder state when pinning, sorting or hiding the
    // leading row changes indices. A new filter still starts at the top.
    final indices = {for (var i = 0; i < rows.length; i++) rows[i].key: i};
    return FluidFadeIn(
      key: ValueKey(filter),
      child: ListView.builder(
        physics: AppMotion.scrollPhysics(context),
        padding: padding,
        itemCount: rows.length,
        itemBuilder: (context, index) => rows[index].builder(context),
        findChildIndexCallback: (key) => indices[key],
      ),
    );
  }
}

/// A status filter with no matches.
class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty(this.filter, {super.key});

  final DrawerFilter filter;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, title) = switch (filter) {
      DrawerFilter.running => (AppIcons.running, l10n.shellNoRunningChats),
      DrawerFilter.pending => (AppIcons.toConfirm, l10n.shellNoPendingChats),
      DrawerFilter.unread => (AppIcons.allRead, l10n.shellNoUnreadChats),
      DrawerFilter.all => (AppIcons.chat, l10n.shellNoChatsYet),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 56),
      child: EmptyView(compact: true, icon: icon, title: title),
    );
  }
}
