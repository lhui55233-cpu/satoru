package app.satoru.runtime

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Phone boot / app update: pull the local engine up without opening the UI,
 * when the auto-start switch is on (LaunchStart applies the same rule as an
 * app launch, including the repeated-crash hold). Needs
 * RECEIVE_BOOT_COMPLETED, already declared; some OEM ROMs additionally gate
 * boot receivers behind their own autostart permission, which the
 * background-running guide page covers.
 */
class BootStartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            // The decision runs on a policy thread, then the main thread;
            // goAsync keeps the process important until LaunchStart finishes
            // it (inside the broadcast window), instead of the chain being
            // killable from the moment onReceive returns.
            LaunchStart.onBoot(context, goAsync())
        }
    }
}
