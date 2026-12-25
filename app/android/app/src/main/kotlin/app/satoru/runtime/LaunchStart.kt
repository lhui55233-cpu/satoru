package app.satoru.runtime

import android.content.BroadcastReceiver
import android.content.Context
import android.os.Handler
import android.os.Looper
import app.satoru.performance.DevicePerformance
import app.satoru.performance.DeviceProfile
import app.satoru.performance.PerformancePolicy
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * 「打开 App 时自动启动」 as soon as the activity is created. The app root (RootGate,
 * app/lib/ui/shell/root_gate.dart) asks for the same start once Flutter is up, settings and the
 * runtime status have loaded and the first frame is out: about half a second later on an
 * emulator, more on a phone. Starting here boots DSH alongside Flutter; RootGate's own start()
 * then finds the engine starting and changes nothing.
 */
object LaunchStart {
    /** Flutter's shared_preferences store and its keys (app/lib/state/settings_state.dart). */
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val K_PHONE_STORAGE = "flutter.phone_storage"
    private const val K_VISUAL_REPLIES = "flutter.visual_replies"

    /**
     * How long a boot broadcast may be held open for the decision. The broadcast
     * window is about ten seconds; finishing inside it even when the probe or
     * the main thread stalls avoids a broadcast ANR, at the cost of the rest
     * of the chain running unprotected, as it did before goAsync.
     */
    private const val BOOT_FINISH_TIMEOUT_MS = 8_000L

    @Volatile private var tried = false
    private val decisionLatch = CountDownLatch(1)
    /** Boot broadcasts waiting on the decision; main thread only, run once when it lands. */
    private val pendingFinishes = ArrayList<() -> Unit>()

    /**
     * This process's own start of the engine: true once it asked for one, false when the rule said
     * no (or it failed, or a pending start was stopped); null before it has decided. The launch screen reads it
     * (launch/LaunchScreen.kt): a start under way is a cold start, worth covering.
     */
    @Volatile var decided: Boolean? = null
        private set

    /** Waits up to [timeoutMs] for [decided] without busy-polling; returns immediately once decided. */
    fun awaitDecision(timeoutMs: Long): Boolean? {
        if (decided != null || !tried || timeoutMs <= 0L) return decided
        runCatching { decisionLatch.await(timeoutMs, TimeUnit.MILLISECONDS) }
        return decided
    }

    /** Service STOP and the decision callback run on main. Retire only a decision already pending. */
    internal fun cancelPending() {
        if (!tried || decided != null) return
        decided = false
        decisionLatch.countDown()
        finishPending()
    }

    /**
     * RootGate's rule: the setting is on, the runtime is installed and idle, and the failure card
     * is not waiting for the user (EngineControl.shouldAutoStart: two failures in a row with
     * automatic safe mode off).
     */
    fun shouldStart(autoStart: Boolean, phase: String?, safeState: String?, autoSafe: Boolean, strikes: Int): Boolean =
        autoStart && phase == RuntimeController.Phase.INSTALLED.wire &&
            !(safeState == SafeState.OFF.wire && !autoSafe && strikes >= 2)

    /**
     * Phone boot (BootStartReceiver): same rule as opening the app — the
     * auto-start switch decides. BOOT_COMPLETED is exempt from the
     * background foreground-service start restrictions, and the engine's
     * service is specialUse, so the start is allowed without opening UI.
     *
     * [pendingResult] is the receiver's goAsync() result: it keeps the process
     * important across the policy thread and the main-thread decision, and is
     * finished once the decision lands — after the foreground-service start
     * has been dispatched, when there is one — or when the broadcast window
     * is about to close, whichever comes first. Returning from onReceive
     * without it left the whole chain killable exactly when boot-time memory
     * pressure is worst, and a kill meant auto-start silently never happened.
     */
    fun onBoot(context: Context, pendingResult: BroadcastReceiver.PendingResult) {
        val finish = FinishOnce { runCatching { pendingResult.finish() } }
        // The decision can block the main thread on the initial probe, so the
        // window guard cannot live on a main-thread handler.
        thread(name = "dsh-boot-finish", isDaemon = true) {
            runCatching { Thread.sleep(BOOT_FINISH_TIMEOUT_MS) }
            finish()
        }
        onActivityCreate(context, finish)
    }

    /** Once per process: a recreated activity, or one reopened later, leaves the engine to the user. */
    fun onActivityCreate(context: Context) = onActivityCreate(context, null)

    private fun onActivityCreate(context: Context, onDecided: (() -> Unit)?) {
        if (decided != null) {
            onDecided?.invoke()
            return
        }
        // A boot broadcast arriving while an earlier chain is still deciding
        // waits on that chain instead of returning unprotected.
        if (onDecided != null) pendingFinishes += onDecided
        if (tried) return
        tried = true
        val app = context.applicationContext
        // The first device probe includes sysfs. Start it beside Flutter, never on the UI thread.
        thread(name = "dsh-launch-policy", isDaemon = true) {
            val profile = runCatching { DevicePerformance.read(app) }.getOrDefault(DeviceProfile())
            Handler(Looper.getMainLooper()).post { startIfAllowed(app, profile) }
        }
    }

    private fun finishPending() {
        val finishes = pendingFinishes.toList()
        pendingFinishes.clear()
        finishes.forEach { runCatching { it() } }
    }

    private fun startIfAllowed(context: Context, profile: DeviceProfile) {
        try {
            // An accepted STOP may have completed while the policy thread was still preparing this callback.
            if (decided != null) return
            val prefs = context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
            val controller = RuntimeController.get(context)
            if (!controller.shouldAutoStart(PerformancePolicy.autoStart(context, profile))) {
                decided = false
                return
            }
            // The same call RootGate makes (runtime_state.dart start()): no env, the current mode.
            controller.start(
                emptyMap(),
                phoneStorage = prefs.getBoolean(K_PHONE_STORAGE, false),
                mode = null,
                visualReplies = prefs.getBoolean(K_VISUAL_REPLIES, true),
            )
            decided = true
        } catch (_: Exception) {
            // RootGate starts it a moment later.
            decided = false
        } finally {
            decisionLatch.countDown()
            finishPending()
        }
    }
}

/** Runs [finish] at most once, from whichever thread gets there first. */
internal class FinishOnce(private val finish: () -> Unit) : () -> Unit {
    private val done = AtomicBoolean(false)

    override fun invoke() {
        if (done.compareAndSet(false, true)) finish()
    }
}
