import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';
import 'work_account_runtime.dart';
import 'work_accounts.dart';

// Workbench credentials belong to this device, even if chat switches to a remote host.
final workBridgeProvider = Provider<DshClient?>((ref) {
  final host = ref.watch(activeConnectionProvider).value;
  return host != null && host.isThisDevice && host.hasDsh ? host.client : null;
});

final workRuntimeProvider = Provider<WorkAccountRuntime>((ref) {
  final runtime = WorkAccountRuntime();
  ref.onDispose(runtime.close);
  return runtime;
});

final workGatewayProvider = Provider<WorkGateway>((ref) {
  final gateway = WorkGateway();
  ref.onDispose(() => unawaited(gateway.stop()));
  return gateway;
});

final startWorkGatewayProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    final gateway = ref.read(workGatewayProvider);
    final key = await ref.read(workGatewayKeyProvider.future);
    await ref.read(workAccountsProvider.future);
    await ref.read(workPoolConfigProvider.future);
    await gateway.start(
      () => ref.read(workAccountsProvider).value ?? const [],
      key,
      config: () => ref.read(workPoolConfigProvider).value ?? const WorkPoolConfig(),
    );
  };
});

Future<bool> refreshWorkAccount(
  WorkAccountsNotifier notifier,
  WorkAccountRuntime runtime,
  DshClient? bridge,
  String id,
) async {
  final account = notifier.find(id);
  if (account == null) return false;
  final result = await runtime.refreshQuota(
    account,
    bridge: bridge,
    all: notifier.accounts,
    onTokens: (renewed) => notifier.replace(renewed, renewedFrom: account),
  );
  await notifier.replace(result);
  return true;
}

bool _enabled(WorkAccount a) => a.autoRefresh || a.autoWakeup;

/// Reserve the next occurrence before making a possibly billable call. A
/// resumed app runs at most one occurrence, never a backlog of missed hours.
Future<void> runWorkAutomation(
  WorkAccountsNotifier notifier,
  WorkAccountRuntime runtime,
  DshClient? bridge,
  DateTime now,
) async {
  for (final item in notifier.accounts) {
    final a = notifier.find(item.id);
    if (a == null || !_enabled(a)) continue;
    final due = a.nextAutomationAt;
    if (due == null) {
      await notifier.scheduleNext(a.id, now.add(workAutomationInterval));
      continue;
    }
    if (due.isAfter(now)) continue;
    await notifier.scheduleNext(a.id, now.add(workAutomationInterval));
    try {
      if (a.autoRefresh || (a.autoWakeup && isCodexAccount(a))) {
        // Codex uses the same usage call for wakeup and quota refresh.
        await refreshWorkAccount(notifier, runtime, bridge, a.id);
      }
      final current = notifier.find(a.id);
      if (current == null || !current.autoWakeup || isCodexAccount(current)) continue;
      final result = await runtime.wakeup(current, bridge: bridge, all: notifier.accounts, scheduledAt: due);
      await notifier.replace(result);
    } catch (_) {
      final current = notifier.find(a.id);
      if (current != null && current.sameLogin(a)) {
        await notifier.replace(current.copyWith(lastStatus: '自动执行失败，请检查登录态和接口配置'));
      }
    }
  }
}

final workAutomationProvider = Provider<void>((ref) {
  final enabled = ref.watch(workAccountsProvider.select((state) => state.value?.any(_enabled) ?? false));
  if (!enabled) return;
  var running = false;
  Future<void> tick() async {
    if (running || !ref.mounted || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    running = true;
    try {
      await runWorkAutomation(
        ref.read(workAccountsProvider.notifier),
        ref.read(workRuntimeProvider),
        ref.read(workBridgeProvider),
        DateTime.now(),
      );
    } catch (_) {
      // If the next run could not be persisted no upstream request was made.
      debugPrint('工作台自动执行中止，请检查本机存储');
    } finally {
      running = false;
    }
  }

  final timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(tick()));
  ref.onDispose(timer.cancel);
  scheduleMicrotask(tick);
});
