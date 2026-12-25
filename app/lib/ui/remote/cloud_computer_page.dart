import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../state/config_backup_state.dart' show snapshotGoodConfigBackup;
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../engine/engine_screen.dart';
import '../common/status_dot.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'host_key_dialog.dart';
import 'host_status.dart';
import 'remote_screen.dart';
import 'ssh_host_form.dart';
import '../web/browser_page.dart' show openBrowserPage;

/// 云电脑:接入自己的云电脑 / VPS。机器走现有的 SSH 主机通道——保存的
/// 机器点选后成为当前主机，对话与 Agent 就在那台机器上干活。添加与编辑
/// 用 [SshHostFormPage]（地址/端口/用户名、密码或私钥，密钥只进安全
/// 存储），长按一行删除。
class CloudComputerPage extends ConsumerStatefulWidget {
  const CloudComputerPage({super.key, this.embedded = false});

  /// Inside the profile page's 云电脑 tab: the same content, no page frame,
  /// and picking a host stays on the profile page instead of popping it.
  final bool embedded;

  @override
  ConsumerState<CloudComputerPage> createState() => _CloudComputerPageState();
}

class _CloudComputerPageState extends ConsumerState<CloudComputerPage> {
  /// One connect/add/disconnect at a time: a second tap while the first is
  /// still confirming or connecting must not activate another host or pop
  /// the page twice.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(hostsProvider.notifier).ready);
    });
  }

  Future<void> _guarded(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 点选一台机器:激活为当前主机（首次连接先确认主机密钥），连上后
  /// 回到个人页，那里显示在线。已是当前主机且上次失败时重试。
  Future<void> _use(HostRef host) => _guarded(() => _useInner(host));

  Future<void> _useInner(HostRef host) async {
    final navigator = Navigator.of(context);
    if (ref.read(activeHostProvider) == host) {
      final failed = ref.read(hostLinkStatusProvider(host)).value?.phase == HostLinkPhase.failed;
      if (!failed) {
        if (!widget.embedded) navigator.maybePop();
        return;
      }
      if (await activateHost(context, ref, host)) {
        ref.read(remoteConnectionProvider(host).notifier).retry();
      }
      return;
    }
    final ok = await activateHost(context, ref, host);
    if (ok && navigator.mounted && !widget.embedded) navigator.maybePop();
  }

  /// 添加一台机器；保存后直接连它——从云电脑入口进来就是要接入这台。
  Future<void> _add() => _guarded(() async {
    final saved = await Navigator.of(context)
        .push<SshHostConfig>(MaterialPageRoute(builder: (_) => const SshHostFormPage()));
    if (saved == null || !mounted) return;
    await _useInner(HostRef.ssh(saved.id));
  });

  /// 本机行:断开云电脑，回到本机（桌面上是这台电脑）。
  Future<void> _useLocal() => _guarded(() async {
    final local = ref.read(defaultHostProvider);
    if (ref.read(activeHostProvider) != local) {
      ref.read(activeHostProvider.notifier).select(local);
    }
    if (mounted && !widget.embedded) await Navigator.of(context).maybePop();
  });

  /// 看屏幕卡片:配了 noVNC 地址就进内置浏览器打开；没连主机或没配
  /// 地址明说并引导去添加/编辑主机，不装作有画面。
  Future<void> _openScreen(SshHostConfig? host) async {
    final zh = AppLocale.isChinese;
    final url = host?.screenUrl?.trim();
    if (host != null && url != null && url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri != null && {'http', 'https'}.contains(uri.scheme) && uri.host.isNotEmpty) {
        await openBrowserPage(context, uri);
        return;
      }
    }
    final go = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(zh ? '看屏幕' : 'View screen'),
        content: Text(
          host == null
              ? (zh
                    ? '还没连主机。先添加一台 SSH 主机（比如以后的 VPS），再给它填看屏幕地址，这里就能打开它的桌面。'
                    : 'No host yet. Add an SSH host first, then give it a screen address.')
              : (zh
                    ? '「${host.name}」还没配看屏幕地址。在主机编辑里填它的 noVNC 页面地址，这里就能打开。'
                    : '"${host.name}" has no screen address yet. Add its noVNC page in the host form.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(host == null ? context.l10n.remoteAddSshHost : (zh ? '去填地址' : 'Add address')),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    if (host == null) {
      await _add();
    } else {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SshHostFormPage(existing: host)));
    }
  }

  Future<void> _delete(SshHostConfig config) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.l10n.remoteDeleteHostTitle(config.name)),
        content: Text(context.l10n.remoteDeleteHostBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(context.l10n.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Feel.thud();
    final removed = await ref.read(hostsProvider.notifier).removeSsh(config.id);
    if (!mounted || removed) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.featuresDeleteFailed)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ssh = ref.watch(hostsProvider.select((s) => s.ssh));
    final readFailed = ref.watch(hostsProvider.select((s) => s.readError != null));
    final active = ref.watch(activeHostProvider);
    final local = ref.watch(defaultHostProvider);
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    final screenHost = ssh.where((h) => active == HostRef.ssh(h.id)).firstOrNull ?? ssh.firstOrNull;
    final children = <Widget>[
      _ScreenCard(host: screenHost, onTap: () => unawaited(_openScreen(screenHost))),
      SettingsSection(
        title: AppLocale.isChinese ? '主机' : 'Hosts',
        children: [
          if (readFailed)
            SettingsTile(
              key: const ValueKey('retry-cloud-host-list'),
              icon: AppIcons.refresh,
              title: l10n.commonRetry,
              subtitle: l10n.commonFailedTryAgain,
              onTap: () => unawaited(ref.read(hostsProvider.notifier).ready),
            ),
          Semantics(
            selected: active == local,
            inMutuallyExclusiveGroup: true,
            child: SettingsTile(
              key: const ValueKey('cloud-local-host'),
              icon: AppIcons.phoneStorage,
              tinted: false,
              title: local.isThisComputer ? l10n.computerThisComputer : l10n.commonThisPhone,
              subtitle: local.isLocal ? l10n.remoteThisPhoneDsh : null,
              value: active == local ? const Icon(AppIcons.selected, size: 20) : null,
              onTap: _busy ? null : () => unawaited(_useLocal()),
            ),
          ),
          for (final h in ssh)
            _CloudRow(
              config: h,
              active: active == HostRef.ssh(h.id),
              onTap: () => unawaited(_use(HostRef.ssh(h.id))),
              onEdit: () => push(SshHostFormPage(existing: h)),
              onDelete: () => unawaited(_delete(h)),
            ),
          SettingsTile(
            key: const ValueKey('cloud-add-host'),
            icon: AppIcons.add,
            tinted: false,
            title: l10n.remoteAddSshHost,
            subtitle: ssh.isEmpty ? l10n.remoteSshDirect : null,
            onTap: _busy ? null : () => unawaited(_add()),
          ),
          SettingsTile(
            key: const ValueKey('cloud-host-manage'),
            icon: AppIcons.remoteHosts,
            tinted: false,
            title: AppLocale.isChinese ? '主机管理' : 'Manage hosts',
            subtitle: AppLocale.isChinese ? '中转账号、连接设置、备份与设备' : 'Relay account, connection, backup and devices',
            onTap: () => push(const RemoteScreen()),
          ),
        ],
      ),
      const _LocalEngineSection(),
    ];
    if (widget.embedded) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    }
    return AppPage.list(title: l10n.remoteCloudComputer, children: children);
  }
}

class _CloudRow extends ConsumerWidget {
  const _CloudRow({
    required this.config,
    required this.active,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final SshHostConfig config;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = active ? watchHostStatus(ref, HostRef.ssh(config.id)) : null;
    return Semantics(
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: SettingsTile(
        icon: AppIcons.computer,
        tinted: false,
        title: config.name,
        subtitle: config.address,
        onTap: onTap,
        onLongPress: onDelete,
        value: view == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusDot(tone: view.tone, size: 7),
                  const SizedBox(width: 6),
                  Text(view.label),
                ],
              ),
        trailing: IconButton(
          icon: const Icon(AppIcons.configure, size: 20),
          tooltip: l10n.commonEdit,
          onPressed: onEdit,
        ),
      ),
    );
  }
}

/// 本机引擎, together with the cloud computers in the profile computer
/// tab: live status plus one-tap restart (the drawer footer row is gone).
/// The row itself opens the engine page (status, logs, safe mode,
/// workspace index recovery — the same page 设置 › 本机引擎 opens);
/// without it the recovery switch the guide points at is unreachable
/// from here.
class _LocalEngineSection extends ConsumerStatefulWidget {
  const _LocalEngineSection();

  @override
  ConsumerState<_LocalEngineSection> createState() => _LocalEngineSectionState();
}

class _LocalEngineSectionState extends ConsumerState<_LocalEngineSection> {
  bool _restarting = false;

  Future<void> _restart() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    try {
      await EngineControl.restart(ProviderScope.containerOf(context));
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final phase = ref.watch(localRuntimeProvider.select((s) => s.status.phase));
    final status = switch (phase) {
      RuntimePhase.running => l10n.engineRunning,
      RuntimePhase.starting => l10n.engineStarting,
      RuntimePhase.stopping => l10n.engineStopping,
      RuntimePhase.installing => l10n.engineInstalling,
      RuntimePhase.notInstalled => l10n.engineNotInstalled,
      RuntimePhase.error => l10n.engineError,
      RuntimePhase.installed => l10n.engineStopped,
    };
    return SettingsSection(
      title: l10n.localEngineTitle,
      children: [
        SettingsTile(
          key: const ValueKey('computer-local-engine'),
          icon: AppIcons.phoneStorage,
          tinted: false,
          title: l10n.localEngineTitle,
          subtitle: status,
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const EngineScreen())),
          value: _restarting
              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : TextButton(
                  key: const ValueKey('computer-engine-restart'),
                  onPressed: () => unawaited(_restart()),
                  child: Text(l10n.pluginsRestartEngine),
                ),
        ),
        SettingsTile(
          key: const ValueKey('computer-config-backup'),
          icon: AppIcons.save,
          tinted: false,
          title: l10n.configBackupNow,
          onTap: () async {
            await snapshotGoodConfigBackup();
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.configBackedUp)));
            }
          },
        ),
        SettingsTile(
          key: const ValueKey('computer-config-restore'),
          icon: AppIcons.refresh,
          tinted: false,
          title: l10n.configRestoreNow,
          onTap: () async {
            try {
              await EngineControl.restoreConfigBackup(ProviderScope.containerOf(context));
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.phoneSafeRestoreFailed)));
              }
            }
          },
        ),
      ],
    );
  }
}

/// 看屏幕占位卡（照 Muse 电脑页的大卡）：浅色大卡里一扇桌面窗口，
/// 右下胶囊「看屏幕」。没配地址时是占位，点按由 [_openScreen] 明说
/// 并引导添加/编辑主机；配了 noVNC 地址点按进内置浏览器。
class _ScreenCard extends StatelessWidget {
  const _ScreenCard({required this.host, required this.onTap});

  final SshHostConfig? host;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zh = AppLocale.isChinese;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ready = (host?.screenUrl?.trim().isNotEmpty ?? false);
    final status = host == null
        ? (zh ? '还没连主机' : 'No host yet')
        : ready
        ? host!.name
        : (zh ? '${host!.name} · 还没配地址' : '${host!.name} · no address yet');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      child: Semantics(
        button: true,
        label: zh ? '看屏幕' : 'View screen',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('computer-screen-card'),
            borderRadius: BorderRadius.circular(24),
            onTap: onTap,
            child: Ink(
              height: 196,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    colors.infoContainer.withValues(alpha: dark ? 0.55 : 0.9),
                    scheme.surfaceContainerHighest.withValues(alpha: dark ? 0.7 : 0.55),
                  ],
                ),
                boxShadow: AppShadow.card(scheme.shadow, dark: dark),
              ),
              child: Stack(
                children: [
                  // 桌面窗口示意:白窗、红黄绿三点、中间一枚显示器与骨架条。
                  Center(
                    child: Container(
                      width: 216,
                      height: 124,
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: AppShadow.raised(scheme.shadow, dark: dark),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                            child: Row(
                              children: [
                                for (final c in const [Color(0xFFFF5F57), Color(0xFFFEBC2E), Color(0xFF28C840)])
                                  Container(
                                    width: 8,
                                    height: 8,
                                    margin: const EdgeInsets.only(right: 6),
                                    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                                  ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Icon(AppIcons.computer, size: 34, color: colors.textTertiary),
                          const SizedBox(height: 12),
                          Container(
                            width: 132,
                            height: 14,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                          const Spacer(),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    top: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(status, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: AppShadow.card(scheme.shadow, dark: dark),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            zh ? '看屏幕' : 'View screen',
                            style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurface),
                          ),
                          const SizedBox(width: 6),
                          Icon(AppIcons.openLink, size: 16, color: scheme.onSurface),
                        ],
                      ),
                    ),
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
