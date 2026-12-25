// The new conversation's options behind the header's 更多: the engine it
// runs on, its permissions and the drawer folder it is filed in. They used
// to stand as a row over the composer; the composer keeps only Chat/Work
// and the plugin capsules. (The model is the header's model chip.) Picks
// are held in pendingNewChatModesProvider and applied when the first
// message creates the session (chat_screen.dart `_ensureSession`).

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/agent_engine_bar.dart' show showAgentEngineSheet;
import '../../l10n/l10n.dart';
import '../../runtime/runtime_state.dart';
import '../../state/agent_backend_state.dart' show agentBackendsConnectionProvider;
import '../../state/connection_state.dart';
import '../../state/features_state.dart';
import '../../state/models_state.dart' show modelSelectionScopeProvider;
import '../../state/new_chat_modes.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../../state/settings_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../features/feature_format.dart';
import '../features/permission_page.dart' show confirmPermission;
import '../theme/app_icons.dart';

/// The preset a new session is created in for [picked] (null: the offered
/// default), given the Host's whole list [all]. A pick the Host no longer
/// offers falls back to the default, as its chip already shows. When the
/// Host's own default is not offered — a hidden preset, or one gone with the
/// plugin that declared it (#3685) — the offered default is named
/// explicitly: the session would otherwise start in the hidden one, or not
/// at all. Null keeps the Host default.
String? newChatPresetToApply(List<AgentPresetInfo>? all, String? picked) {
  if (all == null) return picked;
  final presets = newChatPresets(all);
  if (picked != null && presets.any((p) => p.id == picked && p.broken == null)) return picked;
  if (presets.any((p) => p.isDefault)) return null;
  final fallback = defaultPreset(presets);
  return fallback != null && fallback.broken == null ? fallback.id : null;
}

/// The permission to apply to a new session for [picked]: null (keep the
/// effective default) when nothing is picked or the Host no longer offers it.
String? newChatPermissionToApply(PermissionState? state, String? picked) {
  if (picked == null || state == null) return picked;
  return state.options.any((o) => o.value == picked) ? picked : null;
}

IconData presetIcon(String id) => switch (id) {
  'standard' => AppIcons.presetStandard,
  'ptc' => AppIcons.presetPtc,
  'minimal' => AppIcons.presetMinimal,
  'cordis' => AppIcons.presetCordis,
  _ => AppIcons.configure,
};

/// The permission a new session gets without a pick: on this device with
/// 自动批准命令 on (and outside safe mode) session creation switches to full
/// access (sessions_state.dart `createForConnection`); elsewhere the Host's
/// default for new sessions.
String effectiveNewChatPermission(
  PermissionState state, {
  required bool local,
  required bool autoApprove,
  required bool safeMode,
}) => local && autoApprove && !safeMode ? 'danger-full-access' : state.hostDefault;

/// [effectiveNewChatPermission] for this screen, read once (callbacks).
String _readEffectivePermission(WidgetRef ref, PermissionState state) => effectiveNewChatPermission(
  state,
  local: ref.read(activeConnectionProvider).value?.isLocal ?? false,
  autoApprove: ref.read(settingsProvider).autoApproveCommands,
  safeMode: ref.read(localRuntimeProvider).status.inSafeMode,
);

/// Opens the new chat's options sheet (新对话设置, behind the header's
/// ... on an empty chat).
Future<void> showNewChatOptions(BuildContext context, {String? folderLabel, VoidCallback? onFolder}) =>
    showAppSheet<void>(
      context,
      // Rows open their own sheet from the page's context: this sheet is
      // already popped by then, and its context with it.
      builder: (_) => _NewChatOptionsSheet(hostContext: context, folderLabel: folderLabel, onFolder: onFolder),
    );

/// The options sheet: the engine, the permissions and (with folders) the
/// drawer folder this new chat starts with — one row each, current value
/// on the right. The permission row appears once the Host has said what it
/// offers, and only when there is a real choice.
class _NewChatOptionsSheet extends ConsumerWidget {
  const _NewChatOptionsSheet({required this.hostContext, this.folderLabel, this.onFolder});

  final BuildContext hostContext;

  /// The drawer-folder item, when there are folders.
  final String? folderLabel;
  final VoidCallback? onFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final pending = ref.watch(pendingNewChatModesProvider);

    final permissions = ref.watch(permissionStateProvider(null)).value;
    final hasPermissions = permissions != null && permissions.options.isNotEmpty;
    final local = ref.watch(activeConnectionProvider.select((c) => c.value?.isLocal ?? false));
    final autoApprove = ref.watch(settingsProvider.select((s) => s.autoApproveCommands));
    final safeMode = ref.watch(localRuntimeProvider.select((s) => s.status.inSafeMode));
    final permission = hasPermissions
        ? pending.permission ??
              effectiveNewChatPermission(permissions, local: local, autoApprove: autoApprove, safeMode: safeMode)
        : null;
    String? permissionLabel;
    if (permissions != null && permission != null) {
      String? hostName;
      for (final option in permissions.options) {
        if (option.value == permission) hostName = option.name;
      }
      permissionLabel = permissionName(permission, hostName);
    }

    // A row closes this sheet first, then opens its own: two sheets
    // stacked would leave the picker under the menu it came from.
    void pick(VoidCallback open) {
      Navigator.of(context).pop();
      open();
    }

    Widget row(Key key, IconData icon, String name, String value, VoidCallback onTap) =>
        ListPageRow(key: key, icon: icon, title: name, value: value, onTap: () => pick(onTap));

    final rows = <Widget>[
      // Which engine the chat runs on, where this Host can run agents. Asked
      // of the connection, not the Host: looking for agents starts them.
      if (ref.watch(agentBackendsConnectionProvider.select((c) => c?.client.canReachAgentBackends ?? false)))
        row(
          const ValueKey('new-chat-engine'),
          AppIcons.engine,
          l10n.agentBackendGroup,
          l10n.agentBackendDsh,
          () => unawaited(showAgentEngineSheet(hostContext)),
        ),
      if (permissionLabel != null)
        row(
          const ValueKey('new-chat-permission'),
          AppIcons.permissions,
          l10n.featuresPermissions,
          permissionLabel,
          () => unawaited(_pickPermission(hostContext, ref)),
        ),
      if (folderLabel != null && onFolder != null)
        row(const ValueKey('new-chat-folder'), AppIcons.folder, l10n.viewNewChatFolder, folderLabel!, onFolder!),
    ];
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetTitleBar('新对话设置'),
          SheetGroup(
            margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
            children: rows,
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  /// A pick belongs to the screen it was made on: the same host/connection
  /// and still no session.
  static bool Function() _owner(WidgetRef ref) {
    final scope = ref.read(modelSelectionScopeProvider);
    return () => identical(ref.read(modelSelectionScopeProvider), scope) && ref.read(currentSessionProvider) == null;
  }

  Future<void> _pickPermission(BuildContext context, WidgetRef ref) async {
    final current = _owner(ref);
    final state = ref.read(permissionStateProvider(null)).value;
    if (state == null || state.options.isEmpty) return;
    final fallback = _readEffectivePermission(ref, state);
    final selected = ref.read(pendingNewChatModesProvider).permission ?? fallback;
    final pick = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (sheet) => _ChoiceSheet(
        title: sheet.l10n.viewNewChatPermissionTitle,
        rows: [
          for (final option in state.options)
            _Choice(
              value: option.value,
              icon: option.value == 'danger-full-access' || option.value == 'auto'
                  ? AppIcons.securityWarning
                  : AppIcons.permissions,
              title: permissionName(option.value, option.name),
              subtitle: permissionHint(option.value, option.description),
              meta: option.value == fallback ? sheet.l10n.viewNewChatDefault : null,
            ),
        ],
        selected: selected,
      ),
    );
    if (pick == null || pick == selected || !context.mounted || !current()) return;
    // Full access and auto review ask once, as on the 权限 page.
    if (pick != fallback && !await confirmPermission(context, pick)) return;
    if (!context.mounted || !current()) return;
    ref.read(pendingNewChatModesProvider.notifier).selectPermission(pick == fallback ? null : pick);
  }
}

class _Choice {
  const _Choice({required this.value, required this.icon, required this.title, this.subtitle, this.meta});

  final String value;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? meta;
}

/// One short list to pick from: the rows, a check on the selected one.
class _ChoiceSheet extends StatelessWidget {
  const _ChoiceSheet({required this.title, required this.rows, required this.selected});

  final String title;
  final List<_Choice> rows;
  final String selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(title),
              SheetGroup(
                margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                children: [
                  for (final row in rows)
                    ListPageRow(
                      icon: row.icon,
                      title: row.title,
                      subtitle: row.subtitle,
                      subtitleMaxLines: 2,
                      meta: row.meta,
                      trailing: row.value == selected
                          ? Icon(AppIcons.selected, size: 20, color: scheme.primary)
                          : const SizedBox(width: 20),
                      onTap: () => Navigator.of(context).pop(row.value),
                    ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}
