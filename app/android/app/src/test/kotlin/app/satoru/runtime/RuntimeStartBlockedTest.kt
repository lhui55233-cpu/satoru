package app.satoru.runtime

import org.junit.Assert.assertEquals
import org.junit.Test

class RuntimeStartBlockedTest {
    /** The states prepareServiceStart rejects: start() must refuse them up front. */
    @Test fun installingStoppingAndResettingBlockAStart() {
        assertEquals(true, runtimeStartBlocked(RuntimeController.Phase.INSTALLING, resetting = false))
        assertEquals(true, runtimeStartBlocked(RuntimeController.Phase.STOPPING, resetting = false))
        assertEquals(true, runtimeStartBlocked(RuntimeController.Phase.INSTALLED, resetting = true))
        assertEquals(true, runtimeStartBlocked(RuntimeController.Phase.NOT_INSTALLED, resetting = true))
    }

    /** Every other state is dispatched as before, including already starting/running. */
    @Test fun otherPhasesDispatch() {
        for (phase in RuntimeController.Phase.entries) {
            if (phase == RuntimeController.Phase.INSTALLING || phase == RuntimeController.Phase.STOPPING) continue
            assertEquals(phase.wire, false, runtimeStartBlocked(phase, resetting = false))
        }
    }
}
