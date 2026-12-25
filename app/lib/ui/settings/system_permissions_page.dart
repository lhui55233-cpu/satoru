// 设置 › 权限: the one entry for what the system lets this app do in the
// background and which system permissions its features hold. Each opens its
// own page; nothing here loosens a safeguard.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_state.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'background_guide_page.dart';
import 'control_permissions_page.dart';
import 'dsh_control_grants_page.dart';
import 'index/spots.dart' show Spots;
import 'settings_widgets.dart';
import 'system_access_page.dart';

class SystemPermissionsPage extends ConsumerWidget {
  const SystemPermissionsPage({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // HarmonyOS has no battery exemption to report.
    final exempt = ref.watch(batteryExemptProvider).value;
    return AppPage.list(
      title: l10n.featuresPermissions,
      children: [
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.keepAlive,
              tinted: false,
              spot: SettingsIndex.entry(SettingsPageId.background),
              value: exempt == null
                  ? null
                  : Text(
                      exempt ? l10n.hubValueAllowed : l10n.hubValueNeedsSetup,
                      style: exempt ? null : TextStyle(color: DshColors.of(context).warning),
                    ),
              onTap: () => _push(context, const BackgroundGuidePage()),
            ),
            SettingsTile(
              icon: AppIcons.phoneControl,
              tinted: false,
              spot: Spots.controlPermissions,
              onTap: () => _push(context, const ControlPermissionsPage()),
            ),
            SettingsTile(
              icon: AppIcons.approval,
              tinted: false,
              spot: Spots.dshControlGrants,
              onTap: () => _push(context, const DshControlGrantsPage()),
            ),
            SettingsTile(
              icon: AppIcons.systemAccess,
              tinted: false,
              spot: SettingsIndex.entry(SettingsPageId.systemAccess),
              onTap: () => _push(context, const SystemAccessPage()),
            ),
          ],
        ),
      ],
    );
  }
}
