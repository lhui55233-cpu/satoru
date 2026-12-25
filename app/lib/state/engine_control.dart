import 'dart:async';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';
import 'android_features.dart' show operatingSystemProvider;
import 'config_backup_state.dart';
import 'settings_state.dart';

/// Multi-step engine actions built on [localRuntimeProvider].
///
/// They take the [ProviderContainer] (not a WidgetRef) so they keep working after
/// the screen that started them is popped.
abstract final class EngineControl {
  /// Stops the local DSH, waits for exit, then requests a new start.
  /// An incomplete stop leaves the engine stopping; no new start is requested.
  /// [mode] null keeps the current mode (a restart in safe mode stays in safe mode).
  /// Returns false when the stop did not finish, so no start was requested.
  static Future<bool> restart(ProviderContainer container, {EngineMode? mode}) => _restart(container, mode: mode);

  /// The engine is mid-transition: a restart key shows a ring, not its glyph.
  static bool restartBusy(RuntimePhase phase) =>
      phase == RuntimePhase.starting || phase == RuntimePhase.stopping || phase == RuntimePhase.installing;

  /// Whether the shell's one-tap restart （底栏） may fire: this phone's own
  /// engine only, installed, not busy, not under root maintenance. No
  /// confirmation, as before; the gate is the guard.
  static bool canRestart({required bool isLocalHost, required LocalRuntimeState runtime}) =>
      isLocalHost &&
      runtime.available &&
      runtime.status.phase != RuntimePhase.notInstalled &&
      !restartBusy(runtime.status.phase) &&
      !runtime.status.rootMaintenanceEnabled;

  static Future<bool> _restart(ProviderContainer container, {EngineMode? mode}) async {
    final status = container.read(localRuntimeProvider).status;
    if (status.rootMaintenanceEnabled) return false;
    final runtime = container.read(localRuntimeProvider.notifier);
    final phase = status.phase;
    if (phase == RuntimePhase.running || phase == RuntimePhase.starting || phase == RuntimePhase.stopping) {
      if (!await _stopAndWait(container)) return false;
    }
    if (mode == null) {
      await runtime.start();
    } else {
      await runtime.startIn(mode);
    }
    return true;
  }

  /// Toggles SAF workspace sharing; allowed while the engine is running.
  static Future<void> setWorkspaceShare(ProviderContainer container, {required bool enabled}) =>
      container.read(runtimeBridgeProvider).setWorkspaceShare(enabled);

  /// Toggles Ubuntu rootfs maintenance mode.
  /// Enabling first stops the engine cleanly and waits for exit; disabling can
  /// optionally request a fresh start right after the lock clears.
  static Future<void> setRootMaintenance(
    ProviderContainer container, {
    required bool enabled,
    bool restartAfterDisable = false,
  }) async {
    if (enabled) {
      if (!await _stopAndWait(container)) throw PlatformException(code: 'runtime_not_stopped');
      await container.read(runtimeBridgeProvider).setRootMaintenance(true);
      return;
    }
    await container.read(runtimeBridgeProvider).setRootMaintenance(false);
    if (restartAfterDisable) {
      await container.read(localRuntimeProvider.notifier).start();
    }
  }

  /// Changes the local index mode only after stopping, then requests a start
  /// in the existing normal/safe profile. A rejected stop or write cannot start.
  static Future<void> setWorkspaceRecovery(ProviderContainer container, {required bool enabled}) async {
    if (container.read(localRuntimeProvider).status.rootMaintenanceEnabled) {
      throw PlatformException(code: 'root_maintenance_active');
    }
    if (!await _stopAndWait(container)) throw PlatformException(code: 'runtime_not_stopped');
    await container.read(runtimeBridgeProvider).setWorkspaceRecovery(enabled);
    if (!await _restart(container)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
  }

  /// Starts the engine unless it is already starting, running, or locked by
  /// rootfs maintenance mode.
  static Future<void> ensureStarted(ProviderContainer container) async {
    final status = container.read(localRuntimeProvider).status;
    if (status.rootMaintenanceEnabled) return;
    final phase = status.phase;
    if (phase == RuntimePhase.installed || phase == RuntimePhase.error) {
      await container.read(localRuntimeProvider.notifier).start();
    }
  }

  /// Whether the launch-time auto start should run. After two failures in a row with
  /// automatic safe mode turned off, the failure card waits for the user instead.
  /// Rootfs maintenance mode also holds launch-time auto start until turned off.
  static bool shouldAutoStart(RuntimeStatus status) =>
      !status.rootMaintenanceEnabled &&
      !(status.safeState == SafeModeState.off && !status.autoSafe && status.strikes >= 2);

  /// What the launch-time start goes by. A run that merely didn't end cleanly
  /// (HarmonyOS, [RuntimeFailure.causeUnknown]: the system reclaiming the app
  /// reads the same) doesn't stop the next one until [shouldAutoStart] says so.
  static bool startsAtLaunch(RuntimeStatus status) {
    final unclean =
        status.phase == RuntimePhase.error &&
        status.error == null &&
        status.failure?.kind == FailureKind.killed &&
        status.failure!.causeUnknown;
    return (status.phase == RuntimePhase.installed || unclean) && shouldAutoStart(status);
  }

  /// Stops before renaming home-level files, then starts the safe profile.
  static Future<void> enterSafeMode(ProviderContainer container, {List<String> moveAside = const []}) async {
    if (moveAside.isEmpty) {
      if (!await _restart(container, mode: EngineMode.safe)) throw PlatformException(code: 'runtime_not_stopped');
      return;
    }
    if (!await _stopAndWait(container)) throw PlatformException(code: 'runtime_not_stopped');
    await container.read(runtimeBridgeProvider).moveAside(moveAside);
    if (!await _restart(container, mode: EngineMode.safe)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
  }

  /// Back to the user's own profile; failing again within two minutes returns to safe mode.
  static Future<void> leaveSafeMode(ProviderContainer container) => restart(container, mode: EngineMode.normal);

  /// Puts the main profile back to its last good plugin set, then starts in normal mode
  /// (from safe mode that is the two-minute trial). Needs no model, key or network.
  static Future<LastKnownGood> restoreLastKnownGood(ProviderContainer container) async {
    final status = container.read(localRuntimeProvider).status;
    final busy =
        status.phase == RuntimePhase.running ||
        status.phase == RuntimePhase.starting ||
        status.phase == RuntimePhase.stopping;
    // Only a currently running safe profile may keep running during this write.
    // OH must observe the embedded Node's exit even when its safe profile runs.
    final safeRunning =
        status.inSafeMode && status.phase == RuntimePhase.running && container.read(operatingSystemProvider) != 'ohos';
    if (busy && !safeRunning && !await _stopAndWait(container)) {
      throw PlatformException(code: 'runtime_not_stopped');
    }
    final changed = await container.read(runtimeBridgeProvider).restoreLastKnownGood();
    if (!await _restart(container, mode: EngineMode.normal)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
    return changed;
  }

  /// One-tap way back to the last configuration that ran normally: the app
  /// switches from the local snapshot (config_backup_state.dart) and the
  /// main profile's plugin set + settings layer from the native
  /// LastKnownGood record, then a normal start. The current switches are
  /// snapshotted aside first, so the restore itself can be undone by hand.
  /// With no native record (never ran healthily), the switches still go
  /// back and the engine restarts on them. Returns what was restored.
  static Future<({bool switchesRestored, LastKnownGood? profile})> restoreConfigBackup(
    ProviderContainer container,
  ) async {
    final phase = container.read(localRuntimeProvider).status.phase;
    if (phase == RuntimePhase.notInstalled || phase == RuntimePhase.installing) {
      throw PlatformException(code: 'runtime_not_installed');
    }
    final store = await container.read(configBackupStoreProvider.future);
    await store.snapshotPreRestore();
    final restored = await store.restoreGood();
    if (restored != null) await applyRestoredSwitches(container, restored);
    LastKnownGood lkg;
    try {
      lkg = await container.read(runtimeBridgeProvider).lastKnownGood();
    } catch (_) {
      lkg = const LastKnownGood.none();
    }
    if (lkg.available) {
      final changed = await restoreLastKnownGood(container);
      return (switchesRestored: restored != null, profile: changed);
    }
    if (!await restart(container, mode: EngineMode.normal)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
    return (switchesRestored: restored != null, profile: null);
  }

  /// Applies restored switch values to the live settings state through its
  /// own setters, so the UI and the next engine start agree with the
  /// snapshot. Keys absent from the snapshot keep their current value in
  /// state (SharedPreferences already dropped them; the next launch reads
  /// the default).
  static Future<void> applyRestoredSwitches(ProviderContainer container, Map<String, Object?> values) async {
    final settings = container.read(settingsProvider.notifier);
    bool? flag(String key) => values[key] is bool ? values[key] as bool : null;
    if (values['theme_mode'] case final String name) {
      await settings.setThemeMode(ThemeMode.values.firstWhere((m) => m.name == name, orElse: () => ThemeMode.system));
    }
    if (flag('auto_start_local') case final v?) await settings.setAutoStartLocal(v);
    if (flag('auto_approve_commands') case final v?) await settings.setAutoApproveCommands(v);
    if (flag('automatic_diagnostics') case final v?) {
      try {
        await settings.setAutomaticDiagnostics(v);
      } catch (_) {
        // Fail-closed in the setter; the rest of the restore still applies.
      }
    }
    if (flag('phone_storage') case final v?) await settings.setPhoneStorage(v);
    if (flag('web_phone_layout') case final v?) await settings.setWebPhoneLayout(v);
    if (flag('hardware_enter_sends') case final v?) await settings.setHardwareEnterSends(v);
    if (values['chat_text_scale'] case final double v) await settings.setChatTextScale(v);
    if (flag('fold_completed_turns') case final v?) await settings.setFoldCompletedTurns(v);
    if (flag('visual_replies') case final v?) await settings.setVisualReplies(v);
    if (flag('hive_across') case final v?) await settings.setHiveAcross(v);
  }

  /// Disables enabled third-party bundles in profile `web`, then starts in normal mode.
  static Future<List<String>> disableThirdPartyPlugins(ProviderContainer container) async {
    final status = container.read(localRuntimeProvider).status;
    final busy =
        status.phase == RuntimePhase.running ||
        status.phase == RuntimePhase.starting ||
        status.phase == RuntimePhase.stopping;
    final safeRunning =
        status.inSafeMode && status.phase == RuntimePhase.running && container.read(operatingSystemProvider) != 'ohos';
    if (busy && !safeRunning && !await _stopAndWait(container)) {
      throw PlatformException(code: 'runtime_not_stopped');
    }
    final disabled = await container.read(runtimeBridgeProvider).disableThirdPartyPlugins();
    if (!await _restart(container, mode: EngineMode.normal)) {
      throw PlatformException(code: 'runtime_not_stopped_after_recovery');
    }
    return disabled;
  }

  static Future<bool> _stopAndWait(ProviderContainer container) async {
    bool stoppedNow() {
      final phase = container.read(localRuntimeProvider).status.phase;
      return !phase.isBusy && phase != RuntimePhase.running;
    }

    final stopped = Completer<bool>();
    final sub = container.listen<RuntimePhase>(localRuntimeProvider.select((s) => s.status.phase), (_, next) {
      if (!next.isBusy && next != RuntimePhase.running && !stopped.isCompleted) {
        stopped.complete(true);
      }
    });
    try {
      if (stoppedNow()) return true;
      if (container.read(localRuntimeProvider).status.phase != RuntimePhase.stopping) {
        await container.read(localRuntimeProvider.notifier).stop();
      }
      if (stoppedNow()) return true;
      // This bounds the UI wait, not native cleanup. Native recovery rechecks ownership.
      return await stopped.future.timeout(const Duration(seconds: 20), onTimeout: () => false);
    } finally {
      sub.close();
    }
  }
}
