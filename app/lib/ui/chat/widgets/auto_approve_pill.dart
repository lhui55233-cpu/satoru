// The visible switch for per-conversation auto-approve.

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'permission_pill.dart' show PermissionPillMetrics;

/// 「自动允许中」:浮在输入条左上方的警示色圆钮,和权限胶囊同形同高
/// ([PermissionPillMetrics.height]),图标 ✓✓。
///
/// 自动允许意味着命令不再逐条询问,所以它必须一直看得见,而且一点就关。
/// 只露图标让胶囊行一排装得下;「自动允许中」在语义标签里念全。
class AutoApprovePill extends StatelessWidget {
  const AutoApprovePill({super.key, required this.onDisable});

  final VoidCallback onDisable;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final fg = dsh.onWarningContainer;
    return Semantics(
      button: true,
      label: '${l10n.chatAutoApproving} · ${l10n.chatAutoApproveCommands}',
      onTapHint: l10n.commonClose,
      onTap: onDisable,
      excludeSemantics: true,
      child: Material(
        color: Color.alphaBlend(dsh.warningContainer.withValues(alpha: 0.94), theme.colorScheme.surface),
        shape: CircleBorder(side: BorderSide(color: dsh.warning.withValues(alpha: 0.35), width: 0.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onDisable,
          child: SizedBox.square(
            dimension: PermissionPillMetrics.height,
            child: Center(
              child: Icon(AppIcons.autoApprove, size: PermissionPillMetrics.icon, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}
