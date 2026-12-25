// 右边栏:只有文件。从右边滑出,里面是素材箱入口(顶部,不跟对话走)与
// 当前对话产出的文件、工作区文件(搜索/路径/文件夹,跟着对话走);
// 其他功能一律不在这里,在个人页五页签。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show activeAgentBackendProvider;
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../common/empty_view.dart';
import '../files/drop_box_page.dart' show DropBoxEntryRow;
import '../session/workspace_files.dart' show WorkspaceFilesTab;
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// The right files drawer panel. Opening/closing (scrim, swipe, back) is
/// the shell's, mirroring the left drawer.
class FilesDrawer extends ConsumerWidget {
  const FilesDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    // An external agent's chat is no DSH conversation to list files for.
    final sessionId = ref.watch(activeAgentBackendProvider) != null ? null : ref.watch(currentSessionProvider);
    const radius = BorderRadius.only(topLeft: Radius.circular(AppShape.xl), bottomLeft: Radius.circular(AppShape.xl));
    return GlassSurface(
      tier: GlassTier.sheet,
      borderRadius: radius,
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          left: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                child: Text(
                  l10n.botsFiles,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: DropBoxEntryRow(),
              ),
              Expanded(
                child: sessionId == null
                    ? EmptyView(
                        compact: true,
                        icon: AppIcons.files,
                        title: l10n.catalogNoOpenChat,
                        message: l10n.catalogOpenChatFirst,
                      )
                    : WorkspaceFilesTab(key: ValueKey(sessionId), sessionId: sessionId),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
