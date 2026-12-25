package app.satoru.runtime

import org.junit.Assert.assertEquals
import org.junit.Test

class DshServicePromoteTest {
    /** Idle: the placeholder is the incoming work's own notification. */
    @Test fun idlePlaceholderFollowsTheIncomingAction() {
        assertEquals(true, dshPlaceholderIsInstall(running = false, installing = false, installAction = true))
        assertEquals(false, dshPlaceholderIsInstall(running = false, installing = false, installAction = false))
    }

    /**
     * Busy: the placeholder is the running work's notification, so a guard
     * rejecting the new command leaves it untouched instead of demoting it.
     * An install in flight wins over the engine, as its accepted install
     * already replaced the engine notification.
     */
    @Test fun busyPlaceholderKeepsTheRunningWork() {
        assertEquals(false, dshPlaceholderIsInstall(running = true, installing = false, installAction = true))
        assertEquals(false, dshPlaceholderIsInstall(running = true, installing = false, installAction = false))
        assertEquals(true, dshPlaceholderIsInstall(running = false, installing = true, installAction = false))
        assertEquals(true, dshPlaceholderIsInstall(running = true, installing = true, installAction = false))
        assertEquals(true, dshPlaceholderIsInstall(running = true, installing = true, installAction = true))
    }
}
