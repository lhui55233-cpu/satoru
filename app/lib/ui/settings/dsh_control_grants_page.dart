// 设置 › 权限 › AI 操作授权:dsh_control 的免问授权在这里看和撤销。
// 危险操作(删会话、关引擎)从来不进这张表,每次都要确认。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/dsh_control_state.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

class DshControlGrantsPage extends ConsumerWidget {
  const DshControlGrantsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final grants = ref.watch(dshControlGrantsProvider).values.where((g) => g.active).toList()
      ..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    String time(DateTime t) =>
        '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return AppPage.list(
      title: l10n.settingsDshControlGrants,
      children: [
        SettingsSection(
          children: grants.isEmpty
              ? [SettingsTile(title: l10n.settingsDshControlGrantsEmpty)]
              : [
                  for (final grant in grants)
                    SettingsTile(
                      title: grant.label,
                      subtitle: l10n.settingsDshControlExpires(time(grant.expiresAt)),
                      trailing: TextButton(
                        onPressed: () => ref.read(dshControlGrantsProvider.notifier).revoke(grant.action),
                        child: Text(l10n.settingsDshControlRevoke),
                      ),
                    ),
                  SettingsTile(
                    title: l10n.settingsDshControlRevokeAll,
                    danger: true,
                    onTap: () => ref.read(dshControlGrantsProvider.notifier).revokeAll(),
                  ),
                ],
        ),
      ],
    );
  }
}
