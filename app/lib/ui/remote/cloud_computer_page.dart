import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show ExecHostsApi;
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
import '../../state/exec_host_bridge_state.dart';
import '../../state/exec_host_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../session/exec_host_sheet.dart';
import '../common/app_dialog.dart';
import '../engine/engine_screen.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'remote_screen.dart';
import 'ssh_host_form.dart';
import '../../remote/ssh/desktop_address.dart';
import 'cloud_desktop_page.dart';

/// The phone keeps the conversation. Only the session's execution target changes.
class CloudComputerPage extends ConsumerStatefulWidget {
  const CloudComputerPage({super.key, this.embedded = false});

  /// Inside the profile page's 云电脑 tab: the same content, no page frame,
  /// and picking a host stays on the profile page.
  final bool embedded;

  @override
  ConsumerState<CloudComputerPage> createState() => _CloudComputerPageState();
}

class _CloudComputerPageState extends ConsumerState<CloudComputerPage> {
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

  Future<void> _add() => _guarded(() async {
    final saved = await Navigator.of(context)
        .push<SshHostConfig>(MaterialPageRoute(builder: (_) => const SshHostFormPage(forExecution: true)));
    if (saved == null || !mounted) return;
    final session = ref.read(phoneExecSessionProvider);
    if (session != null) ref.invalidate(execHostStateProvider(session));
    showBriefNotice(
      context,
      AppLocale.isChinese ? '已保存，点主机为当前会话选目录' : 'Saved. Tap the host to choose a folder for this chat.',
    );
  });

  Future<void> _choose(String session, SshHostConfig host) => _guarded(() async {
    await showAppSheet<void>(
      context,
      heightFactor: 0.75,
      builder: (_) => ExecHostSheet(sessionId: session, initialHost: host),
    );
  });

  Future<void> _revoke(String session) => _guarded(() async {
    final connection = ref.read(activeConnectionProvider).asData?.value;
    if (connection == null || !connection.isLocal || ref.read(phoneExecSessionProvider) != session) return;
    try {
      await connection.client.clearExecHostSelection(session);
      if (mounted) {
        showBriefNotice(context, AppLocale.isChinese ? '已撤销，后续操作在手机执行' : 'Revoked. Future tools run on this phone.');
      }
    } catch (error) {
      if (mounted) {
        showBriefNotice(
          context,
          execHostProblem(error) == ExecHostProblem.refused
              ? context.l10n.execHostErrRefused
              : context.l10n.execHostFailed,
        );
      }
    } finally {
      if (mounted) ref.invalidate(execHostStateProvider(session));
    }
  });

  /// 本机行:断开云电脑，回到本机（桌面上是这台电脑）。
  Future<void> _useLocal() => _guarded(() async {
    final local = ref.read(defaultHostProvider);
    if (ref.read(activeHostProvider) != local) {
      ref.read(activeHostProvider.notifier).select(local);
    }
    if (mounted && !widget.embedded) await Navigator.of(context).maybePop();
  });

  Future<void> _pickScreen(List<SshHostConfig> hosts, SshHostConfig? selected) async {
    if (hosts.length <= 1) return _openScreen(selected);
    final id = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                AppLocale.isChinese ? '选择要查看的桌面' : 'Choose a desktop',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
            ),
            for (final host in hosts)
              ListTile(
                leading: const Icon(AppIcons.computer),
                title: Text(host.name),
                subtitle: Text(host.address),
                selected: selected?.id == host.id,
                onTap: () => Navigator.of(sheet).pop(host.id),
              ),
          ],
        ),
      ),
    );
    if (!mounted || id == null) return;
    final host = ref.read(hostsProvider).ssh.where((h) => h.id == id).firstOrNull;
    if (host != null) await _openScreen(host);
  }

  Future<void> _openScreen(SshHostConfig? host) async {
    final zh = AppLocale.isChinese;
    if (host != null) {
      final uri = desktopAddress(host.host, host.screenUrl);
      if (uri != null) {
        await openCloudDesktop(context, host, uri);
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
                    ? '先添加 SSH 主机。PC.Place 会自动识别桌面地址，其他主机可填写 noVNC 网页。'
                    : 'No host yet. Add an SSH host first, then give it a screen address.')
              : (zh
                    ? '「${host.name}」需要有效的桌面网页地址。编辑主机，填写不含登录凭据的 noVNC 地址。'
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
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => SshHostFormPage(existing: host, forExecution: true)));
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
    final zh = AppLocale.isChinese;
    final session = ref.watch(phoneExecSessionProvider);
    final result = session == null ? null : ref.watch(execHostStateProvider(session));
    final state = result?.asData?.value;
    final selection = state?.selection;
    final target = ssh.where((h) => h.execHostHandle == selection?.host).firstOrNull;
    final screenHost = target ?? ssh.where((h) => active == HostRef.ssh(h.id)).firstOrNull ?? ssh.firstOrNull;
    final status = !active.isLocal
        ? (zh ? '正在使用远端主机，请先回到手机并打开对话' : 'Return to this phone and open a chat first')
        : session == null
        ? (zh ? '请先打开一个可编辑的手机 DSH 对话' : 'Open a writable DSH chat on this phone first')
        : result?.isLoading == true
        ? (zh ? '正在读取会话授权…' : 'Loading chat access…')
        : state == null
        ? (zh ? '本机执行主机不可用，点按重试' : 'Execution hosts unavailable. Tap to retry')
        : selection == null
        ? (zh ? '当前会话在手机执行，点 SSH 主机选目录' : 'Tools run here. Tap an SSH host to choose a folder')
        : '${target?.name ?? selection.host} · ${selection.cwd}';
    final children = <Widget>[
      _ScreenCard(host: screenHost, onTap: () => unawaited(_pickScreen(ssh, screenHost))),
      SettingsSection(
        title: zh ? '手机 Agent · 当前会话' : 'Phone agent · Current chat',
        footer: Text(
          zh ? '对话留在手机。点主机会通过 SSH 浏览目录，首次可能安装执行工具。确认后，本会话的命令与文件读写在该主机执行。工作目录不限制 SSH 账号的访问范围。' : 'Chat stays on the phone. Browsing folders over SSH may install execution helpers. Once confirmed, this chat runs commands and file operations there. The folder does not restrict SSH account access.',
        ),
        children: [
          if (readFailed)
            SettingsTile(
              key: const ValueKey('retry-cloud-host-list'),
              icon: AppIcons.refresh,
              title: l10n.commonRetry,
              subtitle: l10n.commonFailedTryAgain,
              onTap: () => unawaited(ref.read(hostsProvider.notifier).ready),
            ),
          SettingsTile(
            key: const ValueKey('cloud-local-host'),
            icon: AppIcons.phoneStorage,
            tinted: false,
            title: active != local
                ? (zh ? '回到本机' : 'Return to this device')
                : selection == null
                ? l10n.execHostTitle
                : (zh ? '撤销授权，恢复本机执行' : 'Revoke and run locally'),
            subtitle: status,
            onTap: _busy
                ? null
                : active != local
                ? () => unawaited(_useLocal())
                : session == null || result?.isLoading == true
                ? null
                : selection != null
                ? () => unawaited(_revoke(session))
                : state == null
                ? () => ref.invalidate(execHostStateProvider(session))
                : null,
          ),
          for (final h in ssh)
            _CloudRow(
              config: h,
              selected: target == h,
              onTap: _busy || session == null || state == null ? null : () => unawaited(_choose(session, h)),
              onEdit: () => push(SshHostFormPage(existing: h, forExecution: true)),
              onDelete: () => unawaited(_delete(h)),
            ),
          SettingsTile(
            key: const ValueKey('cloud-add-host'),
            icon: AppIcons.add,
            tinted: false,
            title: l10n.remoteAddSshHost,
            subtitle: zh ? '仅保存连接，不切换 Agent' : 'Save a connection and keep this agent',
            onTap: _busy ? null : () => unawaited(_add()),
          ),
          SettingsTile(
            key: const ValueKey('cloud-host-manage'),
            icon: AppIcons.remoteHosts,
            tinted: false,
            title: zh ? '主机管理 · 切换远端 DSH' : 'Manage hosts · Switch to remote DSH',
            subtitle: zh ? '使用远端对话或 Agent、中转账号、备份与设备' : 'Remote chats or agents, relay, backup and devices',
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
    required this.selected,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final SshHostConfig config;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final zh = AppLocale.isChinese;
    final bridge = ref.watch(execHostBridgeStatusProvider.select((s) => s[config.id]));
    final phase = switch (bridge?.phase) {
      ExecHostBridgePhase.error => switch (bridge?.code) {
        'EXEC_HOST_SSH_AUTH_FAILED' => l10n.execHostErrAuth,
        'EXEC_HOST_SSH_HOST_KEY_CHANGED' => l10n.execHostErrHostKey,
        'EXEC_HOST_APP_OFFLINE' => zh ? '手机执行通道离线' : 'Phone bridge offline',
        _ => l10n.execHostErrUnavailable,
      },
      ExecHostBridgePhase.connecting => zh ? '正在连接' : 'Connecting',
      ExecHostBridgePhase.ready => zh ? 'SSH 就绪' : 'SSH ready',
      _ => null,
    };
    final access = selected ? (zh ? '当前会话已授权' : 'Selected for this chat') : (zh ? '已保存' : 'Saved');
    final hint = config.hostKeyFingerprint?.isNotEmpty == true ? phase : l10n.remoteHostKeyNotConfirmed;
    return Semantics(
      selected: selected,
      child: SettingsTile(
        key: ValueKey('cloud-ssh-${config.id}'),
        icon: selected ? AppIcons.selected : AppIcons.computer,
        tinted: false,
        title: config.name,
        subtitle: [config.address, access, ?hint].join(' · '),
        onTap: onTap,
        onLongPress: onDelete,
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
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EngineScreen())),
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
/// 并引导添加/编辑主机；可按主机打开专用桌面视图。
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
    final ready = host != null && desktopAddress(host!.host, host!.screenUrl) != null;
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
