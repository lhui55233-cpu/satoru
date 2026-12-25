// A new chat with an external agent, before the first message: DSH's own
// new-chat page (ChatEmptyState) — blank, with the agent's options row
// (the engine, the mode, the folder) as quiet items above the composer.
// While the agent starts, the status line says so.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../desktop/platform.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/agent_settings_state.dart';
import '../../../state/session_search.dart' show folderLabel;
import '../../../state/workspaces_state.dart' show selectedWorkspaceProvider, workspaceTitle;
import '../../remote/agent_engine_bar.dart' show showAgentEngineSheet;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../../workspace/workspaces_page.dart';
import '../empty_actions.dart';
import '../empty_state.dart';
import 'agent_mode_sheet.dart' show showAgentModeSheet;

class AgentEmptyState extends ConsumerWidget {
  const AgentEmptyState({super.key, required this.label, required this.opening});

  /// The agent's name, on the engine item.
  final String label;

  /// The agent is starting.
  final bool opening;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Where the session will start, by its folder's name.
    final workspace = ref.watch(selectedWorkspaceProvider);
    final folder = workspace != null
        ? workspaceTitle(workspace)
        : folderLabel(ref.watch(agentNewChatCwdProvider)) ?? l10n.viewEmptyHostDefaultDirectory;
    // What the chat will start on, where DSH's new chat has its preset and
    // permissions: light items in one line.
    final controls = ref.watch(agentChatControlsProvider).view;
    final modes = controls.capabilities.modes;
    final mode = modes.where((m) => m.id == controls.mode).firstOrNull?.label ?? l10n.commonDefault;
    void pickFolder() => showWorkspaceSheet(
      context,
      onManage: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
    );
    final options = Wrap(
      alignment: DshThemeStyle.of(context).emptyState.layout == ThemeEmptyLayout.editorial
          ? WrapAlignment.start
          : WrapAlignment.center,
      spacing: isDesktop ? 6 : 2,
      runSpacing: isDesktop ? 4 : 0,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 190),
          child: SetupItem(
            icon: AppIcons.engine,
            label: label,
            semanticsLabel: '${l10n.agentBackendGroup}: $label',
            onTapHint: l10n.viewNewChatChange,
            onTap: () => showAgentEngineSheet(context),
          ),
        ),
        if (modes.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 190),
            child: SetupItem(
              icon: AppIcons.permissions,
              label: mode,
              semanticsLabel: l10n.agentControlModeSemantics(mode),
              onTapHint: l10n.viewNewChatChange,
              onTap: () => showAgentModeSheet(context),
            ),
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 190),
          child: SetupItem(
            icon: AppIcons.folder,
            label: folder,
            semanticsLabel: l10n.viewEmptyWorkspace(folder),
            onTapHint: l10n.viewEmptySwitchWorkspace,
            onTap: pickFolder,
          ),
        ),
      ],
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: SingleChildScrollView(
        child: ChatEmptyState(connected: !opening, starting: opening, options: options),
      ),
    );
  }
}
