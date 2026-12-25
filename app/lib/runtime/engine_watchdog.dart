// The engine gets back up by itself: when a running (or starting) local DSH
// drops to error/stopped without the person asking it to stop, it is started
// again after a growing delay, a bounded number of times per window, so a
// configuration that crashes on boot cannot spin forever. The decision is
// pure; LocalRuntimeController owns the timer and the start call.

import 'runtime_bridge.dart';

abstract final class EngineWatchdog {
  /// Delay before restart attempt 1, 2, 3, ...; the last one repeats.
  static const delays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  /// At most this many automatic restarts per [window]; after that the
  /// failure card waits for the person, like a launch that keeps failing.
  static const maxAttempts = 5;
  static const window = Duration(minutes: 10);

  /// Whether [attempts] automatic restarts since [windowStart] have used up
  /// the budget at [now]. A run that stayed up past its healthy point earns
  /// a fresh budget: the caller resets the count before asking (see
  /// [earnedFreshBudget]).
  static bool budgetSpent({required int attempts, required DateTime? windowStart, required DateTime now}) =>
      attempts >= maxAttempts && windowStart != null && now.difference(windowStart) < window;

  /// The run that just ended had been up long enough to count as healthy
  /// (native `healthyAt`: two minutes after its login line), so its crash
  /// starts a new budget instead of spending the old one.
  static bool earnedFreshBudget(RuntimeStatus previous, DateTime now) {
    final healthyAt = previous.healthyAt;
    return previous.phase == RuntimePhase.running && healthyAt != null && !now.isBefore(healthyAt);
  }

  /// How long to wait before starting the engine again, or null to leave it
  /// down. [previous] is the status before the drop, [next] the one after;
  /// [userStopped] is the person's own stop/reset/uninstall intent, which
  /// always wins. [attempts] counts automatic restarts already made in the
  /// current window.
  static Duration? restartDelay({
    required RuntimeStatus previous,
    required RuntimeStatus next,
    required bool userStopped,
    required int attempts,
    required DateTime? windowStart,
    required DateTime now,
  }) {
    if (userStopped) return null;
    // Only a live engine falling over counts. An error that was already
    // there at launch belongs to launch-time auto start and the failure
    // card; a stop in progress (phase stopping) is somebody's decision.
    if (previous.phase != RuntimePhase.running && previous.phase != RuntimePhase.starting) return null;
    if (next.phase != RuntimePhase.error && next.phase != RuntimePhase.installed) return null;
    // Locked down on purpose, or a reset still finishing: never start.
    if (next.rootMaintenanceEnabled || next.resetPending) return null;
    // The native side cannot tell a crash from the person ending the app
    // (HarmonyOS): guessing "crash" would reopen the app on them.
    if (next.failure?.causeUnknown == true) return null;
    // Two counted failures with automatic safe mode off: the failure card
    // waits for the person (EngineControl.shouldAutoStart says the same for
    // launch). With auto safe on, the next start is the rescue profile.
    if (next.safeState == SafeModeState.off && !next.autoSafe && next.strikes >= 2) return null;
    if (budgetSpent(attempts: attempts, windowStart: windowStart, now: now)) return null;
    final index = attempts < delays.length ? attempts : delays.length - 1;
    return delays[index];
  }
}
