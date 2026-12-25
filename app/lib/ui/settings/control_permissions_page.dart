// 设置 › 权限 › 操控权限: the five control switches in one place, each
// wired to the logic that already owned it — 手机操控 and its policies
// (确认方式, 始终允许) on the native side, 悬浮窗 on the native side,
// 后台浏览器操作 in prefs (control_permissions_state.dart). The old pages
// keep their rows; this page only aggregates, and loosens nothing:
// approval cards, 解除限制 and banking steps still ask one by one, and
// turning 逐次确认 off lands on 本任务免确认, never 始终免确认.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../pets/overlay_channel.dart';
import '../../state/control_permissions_state.dart';
import '../../state/phone_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/risk_notice.dart';
import '../phone/always_allow_page.dart' show phoneAlwaysAllowSummary;
import '../phone/phone_control_screen.dart';
import '../phone/phone_disclosure_sheet.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'settings_widgets.dart';
import 'system_access_page.dart';

class ControlPermissionsPage extends ConsumerStatefulWidget {
  const ControlPermissionsPage({super.key});

  @override
  ConsumerState<ControlPermissionsPage> createState() => _ControlPermissionsPageState();
}

class _ControlPermissionsPageState extends ConsumerState<ControlPermissionsPage> {
  late final AppLifecycleListener _lifecycle;

  PhoneController get _phone => ref.read(phoneProvider.notifier);

  @override
  void initState() {
    super.initState();
    // Back from system settings (悬浮窗 permission): read everything again.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(_phone.refresh());
        unawaited(ref.read(petOverlayProvider.notifier).refresh());
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_phone.refresh());
      unawaited(ref.read(petOverlayProvider.notifier).refresh());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _failed() {
    if (mounted) showBriefNotice(context, context.l10n.controlPermSaveFailed);
  }

  /// 手机操控: the same disclosure gate and toggle as 设置 › 手机操控.
  Future<void> _setPhone(bool next) async {
    if (next && !ref.read(phoneProvider).disclosureAccepted) {
      final ok = await showPhoneDisclosure(context);
      if (!ok || !mounted) return;
      await _phone.acceptDisclosure();
    }
    final result = await _phone.setEnabled(next);
    if (!result.ok) _failed();
  }

  /// 逐次确认 on is 每次都询问; off is 本任务免确认. 始终免确认 is only
  /// reachable from 手机操控 › 确认方式, behind its own risk notice.
  Future<void> _setConfirmEach(bool on) async {
    final ok = await _phone.setConfirmMode(on ? PhoneConfirmMode.ask : PhoneConfirmMode.task);
    if (!ok) _failed();
  }

  /// 始终允许: turning it on asks once, the same warning as its own page.
  Future<void> _setAlwaysAllow(bool on) async {
    final policies = ref.read(phoneProvider).policies;
    if (policies == null) return;
    if (on) {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          content: Text(context.l10n.phoneAlwaysAllowWarning),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(context.l10n.phoneAlwaysAllowConfirm),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final current = ref.read(phoneProvider).policies;
    if (current == null) return;
    final ok = await _phone.setAlwaysAllow(enabled: on, packages: current.alwaysAllowPackages);
    if (!ok) _failed();
  }

  Future<void> _setBrowser(bool on) async {
    try {
      await ref.read(browserAgentEnabledProvider.notifier).set(on);
    } catch (_) {
      _failed();
    }
  }

  /// 悬浮窗: the same turn-on as 宠物设置 › App 外显示, risk notice first
  /// when the permission is still to grant.
  Future<void> _setOverlay(bool on) async {
    final overlay = ref.read(petOverlayProvider.notifier);
    if (!on) {
      await overlay.turnOff();
      return;
    }
    if (!ref.read(petOverlayProvider).permission.usable && !await confirmRisk(context, RiskNotices.petOverlay)) {
      return;
    }
    if (!mounted) return;
    await overlay.turnOn();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final phone = ref.watch(phoneProvider);
    final blocker = ref.watch(phoneBlockerProvider);
    final policies = phone.policies;
    final browser = ref.watch(browserAgentEnabledProvider).value;
    final overlay = ref.watch(petOverlayProvider);
    // Mirrors 手机操控's own switch: safe mode may turn off, not on.
    final phoneSwitchable =
        phone.loaded &&
        !phone.toggling &&
        blocker != PhoneBlocker.notReady &&
        !(blocker == PhoneBlocker.safeMode && !phone.status.enabled);
    return AppPage.list(
      title: l10n.controlPermTitle,
      subtitle: Text(l10n.controlPermSubtitle),
      children: [
        SettingsSection(
          footer: Text(l10n.controlPermFootnote),
          children: [
            SettingsSwitchTile(
              key: const ValueKey('control-perm-phone'),
              icon: AppIcons.phoneControl,
              tinted: false,
              title: l10n.phoneControlTitle,
              subtitle: l10n.phoneControlSubtitle,
              value: phone.status.enabled,
              onChanged: phoneSwitchable ? (v) => unawaited(_setPhone(v)) : null,
            ),
            SettingsSwitchTile(
              key: const ValueKey('control-perm-confirm-each'),
              icon: AppIcons.askFirst,
              tinted: false,
              title: l10n.controlPermConfirmEach,
              subtitle: policies == null
                  ? l10n.phoneControlLoading
                  : policies.confirmMode == PhoneConfirmMode.always
                  ? policies.confirmMode.label
                  : l10n.controlPermConfirmEachHint,
              value: policies?.confirmMode == PhoneConfirmMode.ask,
              onChanged: policies == null ? null : (v) => unawaited(_setConfirmEach(v)),
            ),
            SettingsSwitchTile(
              key: const ValueKey('control-perm-always-allow'),
              icon: AppIcons.allowed,
              tinted: false,
              title: l10n.phoneAlwaysAllowTitle,
              subtitle: phoneAlwaysAllowSummary(l10n, policies) ?? l10n.phoneControlLoading,
              value: policies?.alwaysAllowEnabled ?? false,
              onChanged: policies == null ? null : (v) => unawaited(_setAlwaysAllow(v)),
            ),
            SettingsSwitchTile(
              key: const ValueKey('control-perm-browser'),
              icon: AppIcons.browser,
              tinted: false,
              title: l10n.controlPermBrowser,
              subtitle: l10n.controlPermBrowserHint,
              value: browser ?? true,
              onChanged: browser == null ? null : (v) => unawaited(_setBrowser(v)),
            ),
            SettingsSwitchTile(
              key: const ValueKey('control-perm-overlay'),
              icon: AppIcons.overlayBall,
              tinted: false,
              title: l10n.botsPetOutsideApp,
              subtitle: overlay.refused || (overlay.enabled && !overlay.permission.usable)
                  ? l10n.botsPetNotAuthorized
                  : l10n.controlPermOverlayHint,
              value: overlay.working,
              onChanged: overlay.native ? (v) => unawaited(_setOverlay(v)) : null,
            ),
          ],
        ),
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.phoneControl,
              tinted: false,
              spot: SettingsIndex.entry(SettingsPageId.phone),
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneControlScreen())),
            ),
            SettingsTile(
              icon: AppIcons.systemAccess,
              tinted: false,
              spot: SettingsIndex.entry(SettingsPageId.systemAccess),
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SystemAccessPage())),
            ),
          ],
        ),
      ],
    );
  }
}
