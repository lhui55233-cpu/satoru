// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../common/brief_notice.dart';
import '../remote/agent_engine_bar.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../plugins/native/native_model.dart' show NativeAction;
import '../../plugins/native/native_state.dart' show nativePluginTitleProvider, nativeSessionActionsProvider;
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../runtime/local_footprint.dart';
import '../../state/agent_backend_state.dart';
import '../../state/chat_mode.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../../state/main_session_state.dart';
import '../../state/proactive_greetings.dart' show pauseBuiltInProactiveGreetings, seedBuiltInProactiveGreetings;
import '../../state/time_zones.dart' show detectDeviceTimeZone;
import '../../state/drawer_view_state.dart';
import '../../state/new_chat_modes.dart' show pendingNewChatModesProvider;
import '../../state/session_attention_state.dart';
import '../../state/session_deletion_state.dart';
import '../../pets/pet_signals.dart' show agentIdentityProvider;
import '../../state/session_list_refresh.dart';
import '../../state/side_chat_state.dart';
import '../../state/spaces_state.dart';
import '../../state/sessions_state.dart';
import '../../state/read_list_cache.dart';
import '../../state/read_list_identity.dart';
import '../../state/workspaces_state.dart';
import '../../state/workbench.dart';
import '../workbench/workbench_page.dart';
import '../chat/media/media_format.dart' show chatTitleShown;
import '../chat/mode_capsule.dart' show ModeCapsule;
import '../common/app_sheet.dart';
import '../common/empty_view.dart';
import '../common/pressable.dart';
import '../common/scroll_edge_fade.dart';
import '../common/smooth_size.dart';
import '../common/read_list_status.dart';
import '../common/status_dot.dart';
import '../engine/file_sharing_actions.dart';
import '../engine/root_maintenance_banner.dart';
import '../onboarding/local_install.dart';
import '../plugins/native/native_drawer_seams.dart' show NativeDrawerShortcuts;
import '../plugins/native/native_taps.dart' show nativeControlKey, nativeWorkOfProvider, runNativeAction;
import '../remote/host_status.dart';
import '../remote/network_details_sheet.dart' show showRemoteNetworkDetails;
import '../safe_mode/engine_failure_card.dart';
import '../safe_mode/safe_mode_banner.dart';
import '../share/share_entry.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../spaces/space_page.dart';
import '../workspace/text_prompt.dart';
import '../workspace/workspace_switcher.dart';
import '../workspace/workspaces_page.dart';
import 'adaptive/adaptive_layout.dart' show WindowClass;
import 'account_notice_card.dart';
import 'auto_resume_banner.dart';
import 'drawer/agent_session_list.dart';
import 'drawer/space_shelf.dart';
import 'drawer/drawer_actions.dart';
import 'drawer/drawer_destination.dart';
import 'drawer/archive_notice.dart';
import 'drawer/drawer_filter_bar.dart';
import 'drawer/drawer_list.dart';
import 'drawer/selection_bars.dart';
import 'drawer/session_deletion.dart';
import 'session_search_page.dart';

export '../../state/drawer_view_state.dart' show SessionDay, sessionDayOf;
export 'drawer/drawer_destination.dart';
export 'drawer/session_tile.dart' show SessionTile;

/// Display title for a session: DSH's generated title (a generation
/// request's header left out), else a neutral fallback.
String sessionTitle(SessionSummary s) {
  final t = s.title?.trim();
  return t == null || t.isEmpty ? appL10n.commonUntitledChat : chatTitleShown(t);
}

/// The soft fill behind the current conversation (drawer and search).
Color sessionSelectionColor(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return scheme.primary.withValues(alpha: scheme.brightness == Brightness.dark ? 0.18 : 0.09);
}

/// The sessions drawer: brand and "新对话" on top, search, the workspace
/// switcher with the list's options, the status filters, the active host's
/// conversations (pinned, folders, then by day), and an identity bar at the
/// bottom (the host's status and switcher on the left, 全部功能 and 设置
/// as round keys on the right). In multi-select the brand row and the
/// identity bar give way to the selection header and its action bar.
class SessionsDrawer extends ConsumerWidget {
  const SessionsDrawer({
    super.key,
    required this.onClose,
    required this.onOpen,
    this.now,
    this.identityBarHeight,
    this.drawerMotion,
  });

  final VoidCallback onClose;
  final ValueChanged<DrawerDestination> onOpen;

  /// Clock override for grouping (tests).
  final DateTime? now;

  /// Told the height of the identity bar (and of the action bar over it in
  /// multi-select) once it is laid out: the pulled-over drawer's notices
  /// stand above it.
  final ValueNotifier<double>? identityBarHeight;

  /// The pulled-over drawer's 0 → 1 animation (null for the persistent
  /// sidebar). While it moves, the panel drops its backdrop blur: a moving
  /// glass surface re-samples the whole chat behind it every frame, which is
  /// the expensive part on mid-range GPUs.
  final Animation<double>? drawerMotion;

  /// Where the content sits in from either edge: the search bar, the rows'
  /// highlights and the identity bar's keys.
  static const contentEdge = 10.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void newChat() {
      if (ref.read(activeAgentBackendProvider) != null) {
        unawaited(ref.read(agentChatProvider.notifier).newChat());
      } else {
        // The folder selected in the drawer keeps the new chat:
        // select(null) clears the pick, so restore it after.
        final folder = ref.read(pendingSessionFolderProvider);
        ref.read(currentSessionProvider.notifier).select(null);
        if (folder != null && ref.read(drawerViewProvider).byId(folder) != null) {
          ref.read(pendingSessionFolderProvider.notifier).select(folder);
        }
      }
      onClose();
    }

    // Chat | Work 切换:老对话模式定死,点另一边是切到另一边最近的对话,
    // 没有就停在新建空状态;新对话按当前模式预设开。模式记住,重启恢复。
    void switchMode(ChatMode mode) {
      switchChatMode(ref, mode);
      onClose();
    }

    // 开关反映当前对话的模式:从搜索等处打开另一边的对话,模式跟过去,
    // 列表才不会把正在看的对话藏起来。
    final currentId = ref.watch(currentSessionProvider);
    final mode = ref.watch(chatModeProvider);
    if (currentId != null && ref.watch(activeAgentBackendProvider) == null) {
      final current = ref.watch(sessionsProvider).value?.where((s) => s.sessionId == currentId).firstOrNull;
      final actual = current == null ? null : knownSessionChatMode(current);
      if (actual != null && actual != mode) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          if (ref.read(currentSessionProvider) != currentId) return;
          ref.read(chatModeProvider.notifier).select(actual);
          ref.read(pendingNewChatModesProvider.notifier).selectPreset(actual.presetId);
        });
      }
    }

    void manageWorkspaces() {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()));
      // Close once the page covers us, so "back" lands on the chat.
      Future<void>.delayed(AppMotion.slow, onClose);
    }

    final selecting =
        ref.watch(drawerSelectionProvider.select((s) => s != null)) && ref.watch(drawerScopeProvider)?.readOnly != true;
    // The drawer stays mounted with the shell: it keeps the unread record
    // following what the person opens and leaves.
    ref.listen(drawerSeenProvider, (_, _) {});
    // Folder membership is never pruned from a session list: a list can be
    // a partial read (archive still landing, reconnect snapshot), and
    // pruning on absence unfiled conversations for good. Confirmed
    // deletions drop their membership in session_deletion_state.dart.
    // Hidden (closed by a tap, a swipe or back): multi-select ends with it.
    if (selecting && !TickerMode.valuesOf(context).enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) ref.read(drawerSelectionProvider.notifier).end();
      });
    }
    final quick = AppMotion.of(context, AppMotion.quick);
    // A phone on its side: the top of the drawer (brand, search, filters)
    // would leave room for two conversations, so it scrolls away with them.
    final short = MediaQuery.sizeOf(context).height < WindowClass.compactHeight;
    // What WorkspaceSwitcher shows anything for: the host's workspaces, or a
    // read-only list it is keeping on screen meanwhile.
    final switcher =
        ref.watch(workspacesProvider.select((s) => s.ready)) || ref.watch(drawerScopeProvider)?.readOnly == true;
    final top = <Widget>[
      AnimatedSwitcher(
        duration: quick,
        child: selecting
            ? DrawerSelectionHeader(key: const ValueKey('selecting'), now: now)
            : _DrawerTop(
                key: const ValueKey('brand'),
                mode: ref.watch(activeAgentBackendProvider) == null ? mode : null,
                onSelectMode: switchMode,
                onClose: onClose,
              ),
      ),
      SafeModeBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onDetails: () => onOpen(DrawerDestination.engine),
      ),
      RootMaintenanceBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onDetails: () => onOpen(DrawerDestination.engine),
      ),
      AutoResumeBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onOpen: (id) {
          ref.read(currentSessionProvider.notifier).select(id);
          onClose();
        },
      ),
      AccountNoticeCard(padding: const EdgeInsets.fromLTRB(10, 0, 10, 8), onLeave: onClose),
      // Whose conversations the list below is.
      AgentEngineBar(onLeave: onClose),
      if (!selecting) NativeDrawerShortcuts(onClose: onClose),
      // The workspace switcher (once the host's workspace list has
      // arrived) and the list's options, then the status filters. With no
      // switcher the options sit beside the search bar instead of alone on an
      // empty row.
      if (switcher)
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: Row(
            children: [
              Expanded(child: WorkspaceSwitcher(onManage: manageWorkspaces)),
              _ViewOptionsKey(onClose: onClose),
            ],
          ),
        ),
      if (ref.watch(activeAgentBackendProvider) == null)
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: const DrawerFilterBar(),
        ),
    ];
    final list = ScrollEdgeFade(
      child: DrawerSessionList(onClose: onClose, now: now),
    );

    const radius = BorderRadius.only(topRight: Radius.circular(AppShape.xl), bottomRight: Radius.circular(AppShape.xl));
    final content = Material(
      type: MaterialType.transparency,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (short)
              Expanded(
                child: NestedScrollView(
                  headerSliverBuilder: (context, _) => [
                    SliverToBoxAdapter(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top),
                    ),
                  ],
                  body: list,
                ),
              )
            else ...[
              ...top,
              Expanded(child: list),
            ],
            // The action bar lies exactly over the identity bar, which
            // keeps its size while hidden: same height at any text size.
            _ReportHeight(
              height: identityBarHeight,
              child: Stack(
                children: [
                  AnimatedOpacity(
                    opacity: selecting ? 0 : 1,
                    duration: quick,
                    child: IgnorePointer(
                      ignoring: selecting,
                      child: ExcludeSemantics(
                        excluding: selecting,
                        child: _DrawerBottomBar(
                          key: const ValueKey('drawer-bottom-bar'),
                          onSettings: () => onOpen(DrawerDestination.settings),
                          onSettingsHold: () => onOpen(DrawerDestination.settingsSearch),
                          onClose: onClose,
                          onNewChat: newChat,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: quick,
                      child: selecting
                          ? SelectionActionBar(
                              key: const ValueKey('selecting'),
                              onMove: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  moveToFolderFlow(
                                    context,
                                    ref,
                                    ref.read(drawerSelectionProvider)?.toList() ?? const [],
                                  );
                                }
                              },
                              onPin: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) pinSelectionFlow(context, ref);
                              },
                              onArchive: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  archiveSelectionFlow(context, ref);
                                }
                              },
                              onDelete: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  unawaited(deleteSelectionFlow(context, ref));
                                }
                              },
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final motion = drawerMotion;
    if (motion == null) {
      return GlassSurface(tier: GlassTier.sheet, borderRadius: radius, child: content);
    }
    return SlidingGlass(motion: motion, tier: GlassTier.sheet, borderRadius: radius, child: content);
  }
}

/// Tells [height] the child's height after each layout that changes it (on
/// the next frame: nothing above is rebuilt while laying out).
class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.height, required super.child});

  final ValueNotifier<double>? height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReportHeight(height);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight renderObject) => renderObject.height = height;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.height);

  ValueNotifier<double>? height;

  @override
  void performLayout() {
    super.performLayout();
    final target = height;
    final value = size.height;
    if (target == null || target.value == value) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached && identical(height, target)) target.value = value;
    });
  }
}

/// "新对话": the drawer's one solid primary element, a 36dp pill.
class NewChatButton extends StatelessWidget {
  const NewChatButton({super.key, required this.onTap, this.compact = false});

  final VoidCallback onTap;

  /// Only the glyph, in a 38dp circle: for a row too narrow for the words.
  final bool compact;

  /// How wide the pill with its words is, in [context]'s text size.
  static double widthOf(BuildContext context) {
    final label = TextPainter(
      text: TextSpan(text: context.l10n.commonNewChat, style: Theme.of(context).textTheme.labelLarge),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = 14 + 20 + 6 + label.width + 17;
    label.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: l10n.commonNewChat,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        child: Material(
          color: scheme.primary,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38, minWidth: 38),
              child: compact
                  ? Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Icon(AppIcons.newChat, size: 20, color: scheme.onPrimary),
                    )
                  : Padding(
                      // The glyph carries ~3dp of its own air on the left: 14 + 3
                      // reads as the 17 on the right.
                      padding: const EdgeInsets.fromLTRB(14, 0, 17, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.newChat, size: 20, color: scheme.onPrimary),
                          const SizedBox(width: 6),
                          Text(
                            l10n.commonNewChat,
                            style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimary),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「对话列表」 options at the end of the workspace row, its circle on the 10
/// line. Always shown: 新建文件夹 must be reachable before the first folder
/// (or the first conversation) exists.
class _ViewOptionsKey extends ConsumerWidget {
  const _ViewOptionsKey({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeAgentBackendProvider) != null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: DrawerViewButton(onTap: () => openDrawerViewOptions(context, ref, onClose: onClose)),
    );
  }
}

/// The active host's conversations as the drawer lists them (also the desktop sidebar's).
class DrawerSessionList extends ConsumerWidget {
  const DrawerSessionList({super.key, required this.onClose, this.now});

  final VoidCallback onClose;
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (ref.watch(activeAgentBackendProvider) != null) return AgentSessionDrawerList(onClose: onClose);
    final sessions = ref.watch(sessionsProvider);
    if (TickerMode.valuesOf(context).enabled && ModalRoute.isCurrentOf(context) != false) {
      ref.watch(sessionListRefreshProvider(SessionArchiveFilter.active));
    }
    final identity = ref.watch(readListIdentityProvider);
    final workspace = ref.watch(selectedWorkspaceProvider);
    // Null while loading, or while a selected workspace's members haven't
    // arrived (rather than flash every conversation).
    final scope = ref.watch(drawerScopeProvider);
    if (scope == null) {
      // A computer whose DSH does not run has no conversations to list: that is no failure.
      if (ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh == false))) {
        return _Centered(child: EmptyView(compact: true, title: l10n.computerNoChatsYet));
      }
      final liveConn = ref.watch(readListLiveConnectionProvider);
      if (liveConn == null && !sessions.isLoading) return const _EmptyState();
      if (sessions.hasError) {
        return _Centered(
          child: EmptyView(
            compact: true,
            icon: AppIcons.offline,
            title: l10n.shellChatsLoadFailed,
            actionLabel: l10n.commonRetry,
            onAction: () => ref.read(sessionsProvider.notifier).refresh(),
          ),
        );
      }
      if (liveConn != null && liveConn.hasDsh && !sessions.isLoading && sessions.hasValue) {
        final prefs = ref.watch(workspacePrefsProvider);
        final registry = ref.watch(workspacesProvider);
        final cache = ref.read(readListCacheProvider);
        final registryCurrent = cache.current(registry, identity, liveConn.client);
        final staleWorkspace =
            prefs.loaded &&
            prefs.selected != null &&
            (registry.status == WorkspacesStatus.failed || (registryCurrent && registry.ready && workspace == null));
        if (staleWorkspace) {
          final staleId = prefs.selected;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            if (ref.read(workspacePrefsProvider).selected == staleId) {
              unawaited(ref.read(workspacePrefsProvider.notifier).select(null));
            }
          });
        }
        // Once the live host confirms zero conversations, settle directly to the
        // empty state: there are no rows that could flash across workspace filters.
        if (sessions.value!.isEmpty && cache.current(sessions.value!, identity, liveConn.client)) {
          return const _EmptyState();
        }
      }
      return const _SkeletonList();
    }
    // 这边还没有对话(另一边的不算):空状态,不露另一边的文件夹空壳。
    final mode = ref.watch(chatModeProvider);
    final folders = ref.watch(drawerViewProvider).folders;
    if (!scope.sessions.any((s) => sessionShowsInMode(s, mode)) && folders.every((f) => f.sessionIds.isNotEmpty)) {
      if (scope.readOnly) return _Centered(child: Text(readListStatusText(scope.status)));
      return workspace == null ? const _EmptyState() : const _WorkspaceEmptyState();
    }
    return DrawerConversationList(
      now: now,
      onNewChat: onClose,
      readOnly: scope.readOnly,
      onOpen: (id) {
        if (ref.read(readListIdentityProvider) != identity ||
            ref.read(drawerScopeProvider)?.sessions.any((s) => s.sessionId == id) != true) {
          return;
        }
        ref.read(currentSessionProvider.notifier).select(id);
        onClose();
      },
      onLongPress: (s) {
        final current = ref.read(drawerScopeProvider);
        if (ref.read(readListIdentityProvider) == identity &&
            current?.readOnly == false &&
            current!.sessions.any((row) => identical(row, s))) {
          showDrawerSessionActions(context, ref, s, onClose: onClose);
        }
      },
    );
  }

  static Future<void> showDrawerSessionActions(
    BuildContext context,
    WidgetRef ref,
    SessionSummary s, {
    required VoidCallback onClose,
  }) async {
    // Consent belongs to the host/generation present before the action sheet.
    final owner = captureSessionDeletionOwner(ref);
    try {
      await _showOwnedActions(context, ref, s, owner, onClose: onClose);
    } finally {
      owner?.close();
    }
  }

  static Future<void> _showOwnedActions(
    BuildContext context,
    WidgetRef ref,
    SessionSummary s,
    SessionDeletionOwner? deletionOwner, {
    required VoidCallback onClose,
  }) async {
    final title = sessionTitle(s);
    final workspaces = ref.read(workspacesProvider);
    final organization = ref.read(drawerOrganizationProvider);
    final pinned = organization.isPinned(s.sessionId);
    final inFolder = organization.folderIdFor(s.sessionId) != null;
    final action = await showAppSheet<Object>(
      context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SheetHeader(title),
                SheetGroup(
                  children: [
                    // Pinning lives in the host's workspace registry.
                    if (workspaces.ready)
                      ListTile(
                        leading: Icon(pinned ? AppIcons.pinActive : AppIcons.pin),
                        title: Text(pinned ? context.l10n.shellUnpin : context.l10n.commonPin),
                        onTap: () => Navigator.pop(sheet, pinned ? 'unpin' : 'pin'),
                      ),
                    ListTile(
                      leading: const Icon(AppIcons.home),
                      title: Text(ref.read(mainSessionProvider) == s.sessionId ? '取消主对话' : '设为主对话'),
                      onTap: () => Navigator.pop(
                        sheet,
                        ref.read(mainSessionProvider) == s.sessionId ? 'unset-main' : 'set-main',
                      ),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.rename),
                      title: Text(context.l10n.commonRename),
                      onTap: () => Navigator.pop(sheet, 'rename'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.moveToFolder),
                      title: Text(inFolder ? context.l10n.shellMoveToOtherFolder : context.l10n.shellMoveToFolder),
                      onTap: () => Navigator.pop(sheet, 'folder'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.share),
                      title: Text(context.l10n.commonShare),
                      onTap: () => Navigator.pop(sheet, 'share'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.multiSelect),
                      title: Text(context.l10n.shellMultiSelect),
                      onTap: () => Navigator.pop(sheet, 'select'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.archive),
                      title: Text(context.l10n.shellArchive),
                      subtitle: Text(context.l10n.shellArchiveStopsTurn),
                      onTap: () => Navigator.pop(sheet, 'archive'),
                    ),
                    SessionDeleteTile(
                      ids: [s.sessionId],
                      owner: deletionOwner,
                      onTap: () {
                        if (deletionOwner?.isCurrent(ref) == true) Navigator.pop(sheet, 'delete');
                      },
                    ),
                    if (ref.read(mainSessionProvider) == s.sessionId)
                      ListTile(
                        key: const ValueKey('main-chat-delete-reopen'),
                        enabled: !s.running,
                        leading: Icon(AppIcons.delete, color: s.running ? null : Theme.of(sheet).colorScheme.error),
                        title: Text(
                          '删掉主聊天，干净重开',
                          style: TextStyle(color: s.running ? null : Theme.of(sheet).colorScheme.error),
                        ),
                        subtitle: Text(s.running ? '正在生成，先停下再删' : '只删这一个主聊天，删完新建一个干净的'),
                        onTap: s.running ? null : () => Navigator.pop(sheet, 'delete-main-reopen'),
                      ),
                  ],
                ),
                _SessionPluginActionGroups(
                  sessionId: s.sessionId,
                  owner: deletionOwner,
                  onPick: (picked) => Navigator.pop(sheet, picked),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action is NativeAction) {
      if (deletionOwner?.isCurrent(ref) != false) {
        // DrawerSessionList stays mounted after the sheet closes and across
        // drawer closes (maintainState) / desktop sidebar folds; never pass
        // an active chat's composer since the tile may be another session.
        unawaited(
          runNativeAction(
            context,
            ref,
            action,
            scope: DshGoScope(sessionId: s.sessionId),
            onReveal: onClose,
          ),
        );
      }
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (action) {
      case 'set-main':
        ref.read(mainSessionProvider.notifier).setMain(s.sessionId);
        messenger?.showBriefNotice('已设为主对话');
        // 主动消息认主对话:播种到它(幂等,已有不重发),失败不挡设置。
        final conn = ref.read(activeConnectionProvider).value;
        if (conn != null && conn.hasDsh) {
          unawaited(() async {
            try {
              await seedBuiltInProactiveGreetings(
                conn.client,
                sessionId: s.sessionId,
                timeZone: await detectDeviceTimeZone(),
              );
            } on Object {
              // 主对话已设好,主动消息下次设时再补。
            }
          }());
        }
      case 'unset-main':
        ref.read(mainSessionProvider.notifier).clearMain();
        messenger?.showBriefNotice('已取消主对话');
        final conn = ref.read(activeConnectionProvider).value;
        if (conn != null && conn.hasDsh) {
          unawaited(pauseBuiltInProactiveGreetings(conn.client, sessionId: s.sessionId).catchError((Object _) {}));
        }
      case 'pin' || 'unpin':
        try {
          final notifier = ref.read(workspacesProvider.notifier);
          for (final id in organization.pinTargets(s.sessionId)) {
            if (!context.mounted || deletionOwner?.isCurrent(ref) != true) return;
            await (action == 'pin' ? notifier.pinSession(id) : notifier.unpinSession(id));
          }
        } catch (_) {
          messenger?.showSnackBar(
            SnackBar(content: Text(action == 'pin' ? appL10n.shellPinFailed : appL10n.shellUnpinFailed)),
          );
        }
      case 'share':
        await shareConversation(context, s.sessionId);
      case 'folder':
        await moveToFolderFlow(context, ref, [s.sessionId]);
      case 'select':
        ref.read(drawerSelectionProvider.notifier).start(s.sessionId);
      case 'rename':
        final next = await _askTitle(context, s.title?.trim() ?? '');
        if (next == null || next.isEmpty || next == s.title) return;
        try {
          await ref.read(sessionsProvider.notifier).rename(s.sessionId, next);
        } catch (_) {
          messenger?.showSnackBar(SnackBar(content: Text(appL10n.shellRenameFailed)));
        }
      case 'delete':
        if (deletionOwner != null && deletionOwner.isCurrent(ref)) {
          await deleteSessionsFlow(context, ref, [s.sessionId], owner: deletionOwner);
        }
      case 'delete-main-reopen':
        if (deletionOwner != null && deletionOwner.isCurrent(ref)) {
          final created = await deleteMainReopenFlow(context, ref, s, owner: deletionOwner);
          if (created != null && context.mounted) {
            onClose();
            messenger?.showBriefNotice('主聊天已干净重开，问候还在');
          }
        }
      case 'archive':
        unawaited(
          scheduleArchiveNotice(context, ref, [
            s.sessionId,
          ], s.running ? appL10n.shellChatStoppedArchived(title) : appL10n.shellChatArchived(title)),
        );
    }
  }

  static Future<String?> _askTitle(BuildContext context, String initial) {
    return showTextPrompt(
      context,
      title: context.l10n.shellRenameChat,
      initial: initial,
      hint: context.l10n.shellChatTitle,
      maxLength: 80,
    );
  }
}

/// Plugin `session.actions` inside a conversation's long-press/context sheet,
/// grouped by plugin under its display title after the built-in actions.
class _SessionPluginActionGroups extends ConsumerWidget {
  const _SessionPluginActionGroups({required this.sessionId, required this.owner, required this.onPick});

  final String sessionId;
  final SessionDeletionOwner? owner;
  final ValueChanged<NativeAction> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pluginActions = ref.watch(nativeSessionActionsProvider);
    if (pluginActions.isEmpty) return const SizedBox.shrink();
    final grouped = <String, List<NativeAction>>{};
    for (final action in pluginActions) {
      (grouped[action.package] ??= []).add(action);
    }
    final current = owner?.isCurrent(ref) != false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final MapEntry(key: pkg, value: actions) in grouped.entries)
          SheetGroup(
            title: ref.watch(nativePluginTitleProvider(pkg)),
            children: [for (final action in actions) _tile(context, ref, action, current: current)],
          ),
      ],
    );
  }

  Widget _tile(BuildContext context, WidgetRef ref, NativeAction action, {required bool current}) {
    final work = action.effects.isEmpty
        ? ref.watch(
            nativeWorkOfProvider(nativeControlKey(action.package, action.surface, action.id, sessionId: sessionId)),
          )
        : null;
    final busy = work != null;
    final enabled = current && !busy;
    return ListTile(
      key: ValueKey('drawer-session-action|${action.package}|${action.id}'),
      enabled: enabled,
      leading: Icon(action.icon ?? AppIcons.plugin),
      title: Text(action.label),
      subtitle: busy ? Text(work.label ?? context.l10n.plugslotsWorking) : null,
      trailing: busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)) : null,
      onTap: enabled
          ? () {
              if (owner?.isCurrent(ref) != false) onPick(action);
            }
          : null,
    );
  }
}

/// Loading: a few quiet placeholder rows on the same grid as the real ones,
/// breathing slowly (still under reduced motion).
class _SkeletonList extends StatefulWidget {
  const _SkeletonList();

  @override
  State<_SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<_SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  late final Animation<double> _opacity = _breath.drive(
    Tween(begin: 0.55, end: 1.0).chain(CurveTween(curve: AppMotion.std)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _breath
        ..stop()
        ..value = 1;
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.09 : 0.07);
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
    );
    const widths = [0.72, 0.5, 0.64, 0.42, 0.58];
    return Semantics(
      label: l10n.shellLoadingChats,
      child: FadeTransition(
        opacity: _opacity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final row = constraints.maxWidth - 40;
            return ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 19, bottom: 9),
                  child: Align(alignment: Alignment.centerLeft, child: bar(28, 8)),
                ),
                for (final w in widths)
                  SizedBox(
                    height: 44,
                    child: Align(alignment: Alignment.centerLeft, child: bar(row * w, 10)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Keeps an empty view in the upper third of the list area.
class _Centered extends StatelessWidget {
  const _Centered({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Align(
            alignment: const Alignment(0, -0.4),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: child),
          ),
        ),
      ),
    );
  }
}

/// The selected workspace has no conversations yet.
class _WorkspaceEmptyState extends ConsumerWidget {
  const _WorkspaceEmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return _Centered(
      child: EmptyView(
        compact: true,
        icon: AppIcons.folderOpen,
        title: l10n.shellWorkspaceNoChats,
        message: l10n.shellWorkspaceNewChatsHint,
        actionLabel: l10n.remoteWorkspaceAllChats,
        onAction: () => ref.read(workspacePrefsProvider.notifier).select(null),
      ),
    );
  }
}

/// No sessions: either the engine (or remote host) isn't up yet, or there
/// simply are none.
class _EmptyState extends ConsumerWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final host = ref.watch(activeHostProvider);
    if (!host.isLocal) return _RemoteEmptyState(host: host);
    final status = ref.watch(localRuntimeProvider.select((s) => s.status));
    if (status.rootMaintenanceEnabled) {
      return _Centered(
        child: EmptyView(
          compact: true,
          icon: AppIcons.tool,
          title: l10n.fileSharingBannerTitle,
          message: l10n.fileSharingBannerBody,
          actionLabel: l10n.fileSharingBannerExitAndStart,
          onAction: () => unawaited(FileSharingActions.disableRootMaintenance(context, restart: true)),
        ),
      );
    }
    if (EngineFailureCard.visibleFor(status)) {
      return const SingleChildScrollView(padding: EdgeInsets.fromLTRB(10, 8, 10, 16), child: EngineFailureCard());
    }
    final view = switch (status.phase) {
      RuntimePhase.running => EmptyView(
        compact: true,
        icon: AppIcons.chat,
        title: l10n.shellNoChatsYet,
        message: l10n.shellNewChatsHint,
      ),
      RuntimePhase.starting => EmptyView(
        compact: true,
        icon: AppIcons.loading,
        title: l10n.shellEngineStarting,
        message: l10n.shellChatsAfterStarting,
      ),
      RuntimePhase.installed || RuntimePhase.error => EmptyView(
        compact: true,
        icon: AppIcons.power,
        title: l10n.shellEngineNotRunning,
        message: l10n.shellChatsAfterStarting,
        actionLabel: l10n.shellStartEngine,
        onAction: () => unawaited(EngineControl.ensureStarted(ProviderScope.containerOf(context))),
      ),
      RuntimePhase.notInstalled when status.runtimeMissing => switch (localMissingCopy(
        l10n,
        available: ref.watch(localRuntimeProvider.select((s) => s.available)),
      )) {
        final copy => EmptyView(
          compact: true,
          icon: AppIcons.thisPhone,
          title: copy.title,
          actionLabel: copy.action,
          onAction: () => unawaited(openLocalInstall(context)),
        ),
      },
      _ => EmptyView(
        compact: true,
        icon: AppIcons.power,
        title: l10n.shellEngineNotRunning,
        message: l10n.shellEngineStatusHint,
      ),
    };
    return _Centered(child: view);
  }
}

/// Empty list on a remote host: connecting, failed (with the reason and a
/// retry), or connected with no conversations yet.
class _RemoteEmptyState extends ConsumerWidget {
  const _RemoteEmptyState({required this.host});

  final HostRef host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(hostNameProvider(host)) ?? l10n.commonRemoteHost;
    final status = ref.watch(hostLinkStatusProvider(host)).value ?? HostLinkStatus.idle;
    final liveConnected = ref.watch(
      activeConnectionProvider.select(
        (c) =>
            !c.isLoading &&
            !c.hasError &&
            c.value != null &&
            c.value!.hasDsh &&
            c.value!.kind == host.kind &&
            c.value!.hostId == host.id,
      ),
    );
    void retry() => ref.read(remoteConnectionProvider(host).notifier).retry();
    final effectivePhase = status.phase == HostLinkPhase.idle && liveConnected ? HostLinkPhase.connected : status.phase;
    final view = switch (effectivePhase) {
      HostLinkPhase.connected => EmptyView(
        compact: true,
        icon: AppIcons.chat,
        title: l10n.shellNoChatsYet,
        message: l10n.shellNewChatsHint,
      ),
      HostLinkPhase.failed => EmptyView(
        compact: true,
        icon: AppIcons.disconnected,
        title: l10n.shellHostUnreachable(name),
        message: status.error?.message ?? l10n.commonConnectionFailed,
        actionLabel: status.error?.retryable ?? true ? l10n.commonRetry : null,
        onAction: retry,
      ),
      HostLinkPhase.reconnecting => EmptyView(
        compact: true,
        icon: AppIcons.reconnecting,
        title: l10n.shellHostReconnecting(name),
        message: status.error?.message,
        actionLabel: l10n.shellRetryNow,
        onAction: retry,
      ),
      _ => EmptyView(
        compact: true,
        icon: AppIcons.reconnecting,
        title: l10n.shellHostConnecting(name),
        message: status.step == null ? l10n.shellHostChatsAfterConnecting : '${status.step!.label}…',
      ),
    };
    return _Centered(child: view);
  }
}

/// Drawer top, Muse-shaped: the name big, 主对话独立一行(照 Muse
/// 主聊天), then spaces (her own list, empty until she creates one),
/// a divider, and the conversation list below. No visit-days line,
/// no fish mark, no big new-chat pill.
class _DrawerTop extends ConsumerStatefulWidget {
  const _DrawerTop({super.key, this.mode, this.onSelectMode, required this.onClose});

  /// Current Chat/Work mode; null hides the toggle (agent backend).
  final ChatMode? mode;
  final ValueChanged<ChatMode>? onSelectMode;
  final VoidCallback onClose;

  @override
  ConsumerState<_DrawerTop> createState() => _DrawerTopState();
}

class _DrawerTopState extends ConsumerState<_DrawerTop> {
  final _store = SpacesStore();
  String? _greetingsEnsuredFor;
  List<SpaceEntry> _spaces = const [];
  String? _selected;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final (spaces, selected) = await _store.load();
    if (mounted) {
      setState(() {
        _spaces = spaces;
        _selected = selected;
      });
    }
  }

  Future<void> _create() async {
    final entry = await showCreateSpaceDialog(context);
    if (entry == null) return;
    await _load();
    if (mounted) await _open(entry);
  }

  Future<void> _open(SpaceEntry entry) async {
    setState(() => _selected = entry.id);
    await _store.save(_spaces, _selected);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SpacePage(space: entry)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = ref.watch(agentIdentityProvider).name;
    // 主对话顶部独立一行:筛选/Agent 后端时不在这露面(筛选时它回列表,
    // 见 drawerBlocks)。引擎重启、列表只读缓存或还没回来时照常露面:
    // 主对话 id 本机已知,摘要走 mainSessionSummaryProvider 的缓存/保留值,
    // 不等全量 session/list。
    final scope = ref.watch(drawerScopeProvider);
    final readOnly = scope?.readOnly == true;
    final showMain = widget.mode != null && ref.watch(drawerFilterProvider) == DrawerFilter.all;
    final main = showMain ? ref.watch(mainSessionSummaryProvider) : null;
    // 问候只认唯一主对话:实时列表确认它在、连接在就幂等核一遍(缺槽补种、
    // 别处的旧问候暂停不删)。播种失败曾静默一次就再没人重试,到点
    // 不发;这里每次新连接/换主对话重试一次。只读缓存不播种,等实时列表。
    final conn = ref.watch(activeConnectionProvider).value;
    if (main != null && !readOnly && scope != null && conn != null && conn.hasDsh) {
      final ensureKey = '${identityHashCode(conn.client)}:${main.sessionId}';
      if (_greetingsEnsuredFor != ensureKey) {
        _greetingsEnsuredFor = ensureKey;
        unawaited(() async {
          try {
            await seedBuiltInProactiveGreetings(
              conn.client,
              sessionId: main.sessionId,
              timeZone: await detectDeviceTimeZone(),
            );
          } on Object {
            if (mounted && _greetingsEnsuredFor == ensureKey) _greetingsEnsuredFor = null;
          }
        }());
      }
    }
    final sideCount = main == null
        ? 0
        : ref.watch(sideChatLinksProvider).values.where((l) => l.parentId == main.sessionId).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              // Chat/Work 单胶囊:显示当前模式,点一下翻到另一边。
              if (widget.mode case final mode?) ...[
                const SizedBox(width: 10),
                ModeCapsule(mode: mode, onSelect: widget.onSelectMode!),
              ],
            ],
          ),
          if (main != null) ...[
            const SizedBox(height: 10),
            DrawerMainChatRow(
              title: sessionTitle(main),
              sideCount: sideCount,
              current: ref.watch(currentSessionProvider) == main.sessionId,
              // 只读缓存的运行/待处理/未读是旧状态,不冒充实时。
              running: !readOnly && main.running,
              pending: readOnly ? null : ref.watch(pendingInteractionsProvider)[main.sessionId],
              unread: !readOnly && ref.watch(unreadSessionIdsProvider).contains(main.sessionId),
              onTap: () {
                ref.read(currentSessionProvider.notifier).select(main.sessionId);
                widget.onClose();
              },
              onLongPress: readOnly
                  ? null
                  : () => DrawerSessionList.showDrawerSessionActions(context, ref, main, onClose: widget.onClose),
            ),
            const SizedBox(height: 12),
          ] else ...[
            const SizedBox(height: 14),
          ],
          _WorkbenchEntryRow(onClose: widget.onClose),
          const SizedBox(height: 12),
          DrawerSpacesSection(
            spaces: _spaces,
            selectedId: _selected,
            onOpen: (space) => unawaited(_open(space)),
            onCreate: () => unawaited(_create()),
          ),
          const Divider(height: 20),
        ],
      ),
    );
  }
}

/// 主对话顶部独立一行,照 Muse 主聊天:图标 +「主对话」大字,
/// 会话名退到副行;空间列表在它下面,不打架。
class DrawerMainChatRow extends StatelessWidget {
  const DrawerMainChatRow({
    super.key,
    required this.title,
    required this.onTap,
    this.onLongPress,
    this.sideCount = 0,
    this.current = false,
    this.running = false,
    this.pending,
    this.unread = false,
  });

  final String title;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final int sideCount;
  final bool current;
  final bool running;
  final PendingKind? pending;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final subtitle = sideCount > 0 ? '$title · 已派 $sideCount 个旁聊' : title;
    final tap = feelTap(onTap);
    final press = feelPress(onLongPress);
    return Semantics(
      selected: current,
      label: '主对话，$subtitle',
      button: true,
      onTap: tap,
      onLongPress: press,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const ValueKey('drawer-main-chat'),
            onTap: tap,
            onLongPress: press,
            enableFeedback: press == null,
            borderRadius: BorderRadius.circular(14),
            child: Ink(
              decoration: BoxDecoration(
                color: current ? sessionSelectionColor(context) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Icon(AppIcons.chat, size: 26, color: scheme.onSurface),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '主对话',
                          maxLines: 1,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 16,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 12,
                            height: 1.25,
                            color: colors.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (pending case final kind?)
                    Text(
                      kind.label,
                      style: theme.textTheme.labelMedium?.copyWith(color: colors.warning, fontWeight: FontWeight.w500),
                    )
                  else if (running)
                    const StatusDot(tone: StatusTone.busy, size: 7)
                  else if (unread)
                    DecoratedBox(
                      decoration: BoxDecoration(color: scheme.onSurfaceVariant, shape: BoxShape.circle),
                      child: const SizedBox.square(dimension: 7),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 抽屉空间区:默认收起,只留一行入口(点开才看书架)+标题行加号创建。
/// 书架展开后每空间一本书,点抽出露封面、再点进空间。
class DrawerSpacesSection extends StatefulWidget {
  const DrawerSpacesSection({
    super.key,
    required this.spaces,
    required this.selectedId,
    required this.onOpen,
    required this.onCreate,
  });

  final List<SpaceEntry> spaces;
  final String? selectedId;
  final ValueChanged<SpaceEntry> onOpen;
  final VoidCallback onCreate;

  @override
  State<DrawerSpacesSection> createState() => _DrawerSpacesSectionState();
}

class _DrawerSpacesSectionState extends State<DrawerSpacesSection> {
  bool _expanded = false;
  bool? _tickerEnabled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    // Drawer closed (TickerMode off): next open starts collapsed again.
    // Desktop persistent sidebar keeps TickerMode on, unaffected.
    if (_tickerEnabled == true && !enabled && _expanded) {
      _expanded = false;
    }
    _tickerEnabled = enabled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 0, 2),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  key: const ValueKey('drawer-spaces-toggle'),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Row(
                    children: [
                      Text(
                        l10n.spacesTitle,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: colors.textTertiary,
                        ),
                      ),
                      if (widget.spaces.isNotEmpty)
                        Text(
                          ' ${widget.spaces.length}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontSize: 12,
                            height: 1.25,
                            color: colors.textTertiary,
                          ),
                        ),
                      AnimatedRotation(
                        turns: _expanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(Icons.chevron_right, size: 16, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('drawer-space-create'),
                tooltip: l10n.spaceCreate,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 32, height: 28),
                icon: Icon(AppIcons.add, size: 18, color: scheme.onSurfaceVariant),
                onPressed: widget.onCreate,
              ),
            ],
          ),
        ),
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: _expanded
              ? widget.spaces.isEmpty
                    ? Padding(
                        key: const ValueKey('drawer-spaces-empty'),
                        padding: const EdgeInsets.fromLTRB(6, 4, 6, 10),
                        child: Text(
                          l10n.spaceEmpty,
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                        ),
                      )
                    : SpaceShelf(
                        books: [
                          for (final space in widget.spaces)
                            SpaceBook(
                              id: space.id,
                              name: space.name,
                              subtitle: space.description,
                              colorSeed: space.id.hashCode,
                            ),
                        ],
                        selectedId: widget.selectedId,
                        onOpenSpace: (id) => widget.onOpen(widget.spaces.firstWhere((s) => s.id == id)),
                      )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// Drawer bottom, Muse-shaped: settings circle, search capsule, new chat
/// circle. 全部功能 lives on the bottom bar's grid, not repeated here;
/// 重启 lives on the profile page.
class _DrawerBottomBar extends StatelessWidget {
  const _DrawerBottomBar({
    super.key,
    required this.onSettings,
    required this.onSettingsHold,
    required this.onClose,
    required this.onNewChat,
  });

  final VoidCallback onSettings;
  final VoidCallback onSettingsHold;
  final VoidCallback onClose;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RoundButton(
            icon: AppIcons.settings,
            tooltip: l10n.commonSettings,
            onTap: onSettings,
            onLongPress: onSettingsHold,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SessionSearchBar(onClose: onClose, padding: EdgeInsets.zero),
          ),
          const SizedBox(width: 10),
          _RoundButton(icon: AppIcons.newChat, tooltip: l10n.commonNewChat, onTap: onNewChat),
        ],
      ),
    );
  }
}

/// The drawer's footer, one row inside the panel: the host's status and
/// switcher on the left (the icon opens its details; the name and dropdown
/// switch hosts), then 设置 as a round key with a caption on the right —
/// the gear is 设置's drawer way in (the bottom bar carries no 设置).
/// 重启 is not repeated here; it is the bottom bar's action key.
class IdentityBar extends ConsumerWidget {
  const IdentityBar({
    super.key,
    required this.onHost,
    required this.onSettings,
    this.onSettingsHold,
    this.onLocalDetails,
  });

  final VoidCallback onHost;

  /// Local hosts have engine details, not a remote network path.
  final VoidCallback? onLocalDetails;

  /// 设置: the gear at the footer's right end.
  final VoidCallback onSettings;

  /// ⚙ held down: straight to settings search.
  final VoidCallback? onSettingsHold;

  /// The round keys, and the host pill's height beside them.
  static const keySize = 44.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? (host.isLocal ? l10n.commonThisPhone : l10n.commonRemoteHost);
    final view = watchHostStatus(ref, host, showRelayPath: true);
    final statusLabel = view.label;
    final tint = hostKindTint(host.kind);
    return Padding(
      // Same 10 / 20 grid as the rows above: the highlight's edge at 10, the
      // avatar on the 20 text line, the last button's edge at 10. The host
      // pill is as tall as the round keys beside it (44; taller only for
      // large text).
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Row(
              key: const ValueKey('identity-host-controls'),
              children: [
                const SizedBox(width: 6),
                IconButton(
                  key: const ValueKey('identity-host-details'),
                  tooltip: host.isLocal ? l10n.phoneEngineTitle : l10n.remoteNetworkDetails,
                  onPressed: host.isLocal ? onLocalDetails : () => showRemoteNetworkDetails(context, host),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints.tightFor(width: keySize, height: keySize),
                  style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  icon: DecoratedBox(
                    decoration: ShapeDecoration(color: colors.identity[tint], shape: const CircleBorder()),
                    child: SizedBox.square(
                      dimension: 36,
                      child: Icon(hostKindIcon(host.kind), size: 19, color: colors.onIdentity[tint]),
                    ),
                  ),
                ),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: l10n.shellCurrentHostLabel(name, statusLabel),
                    onTap: onHost,
                    excludeSemantics: true,
                    child: InkWell(
                      key: const ValueKey('identity-host-switcher'),
                      onTap: onHost,
                      customBorder: Squircle.border(AppShape.md),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: IdentityBar.keySize),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        StatusDot(tone: view.tone, size: 6),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: AnimatedSwitcher(
                                            duration: AppMotion.of(context, AppMotion.quick),
                                            layoutBuilder: (current, previous) => Stack(
                                              alignment: Alignment.centerLeft,
                                              children: [...previous, ?current],
                                            ),
                                            child: Text(
                                              statusLabel,
                                              key: ValueKey(statusLabel),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppType.tabular(
                                                theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(AppIcons.dropdown, size: 18, color: colors.textTertiary),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _RoundButton(
            icon: AppIcons.settings,
            tooltip: l10n.commonSettings,
            label: l10n.commonSettings,
            onTap: onSettings,
            onLongPress: onSettingsHold,
          ),
        ],
      ),
    );
  }
}

/// 44dp pill-glass circle (no blur: the drawer is already glass).
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap, this.label, this.onLongPress});

  final IconData icon;
  final String tooltip;

  /// Caption under the icon (设置), so the key reads at a glance.
  final String? label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hold = onLongPress;
    Widget button = SizedBox.square(
      dimension: IdentityBar.keySize,
      child: GlassSurface(
        tier: GlassTier.pill,
        circle: true,
        onTap: onTap,
        child: Center(
          child: Icon(
            icon,
            size: 22,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: onTap == null ? 0.35 : 1),
          ),
        ),
      ),
    );
    if (hold != null) {
      button = GestureDetector(
        onLongPress: () {
          Feel.press();
          hold();
        },
        child: button,
      );
    }
    final caption = label;
    if (caption != null) {
      button = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          button,
          const SizedBox(height: 2),
          Text(
            caption,
            maxLines: 1,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(fontSize: 10, height: 1.1, color: DshColors.of(context).textTertiary),
          ),
        ],
      );
    }
    return Tooltip(
      message: tooltip,
      // Holding it does something of its own.
      triggerMode: hold == null ? null : TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        label: tooltip,
        onTap: onTap,
        onLongPress: hold,
        excludeSemantics: true,
        child: button,
      ),
    );
  }
}

/// 工作台入口:主对话行下,副标题报干活中/等验收数。
class _WorkbenchEntryRow extends ConsumerWidget {
  const _WorkbenchEntryRow({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(workbenchProvider).value ?? const <WorkTask>[];
    final running = workbenchByStatus(tasks, WorkTaskStatus.running).length;
    final review = workbenchByStatus(tasks, WorkTaskStatus.review).length;
    return ListTile(
      key: const ValueKey('drawer-workbench-entry'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.dashboard_outlined),
      title: const Text('工作台'),
      subtitle: Text(review > 0 ? '等验收 $review · 干活中 $running' : '干活中 $running'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () {
        onClose();
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkbenchPage()));
      },
    );
  }
}
