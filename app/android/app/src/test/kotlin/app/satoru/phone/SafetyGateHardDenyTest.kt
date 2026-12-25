package app.satoru.phone

import org.junit.Assert.*
import org.junit.Test

/** Bank / payment / broker: entry once + password once, red danger authorization. */
class SafetyGateHardDenyTest {
    private val bank = "com.icbc"

    private class Fixture(policy: PhonePolicies = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)) {
        val tasks = PhoneTasks().apply { begin() }
        val decisions = ArrayDeque<Decision>()
        val requests = mutableListOf<ConfirmRequest>()
        val gate = SafetyGate({ policy }, tasks, {
            object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision {
                    requests += request
                    return decisions.removeFirstOrNull() ?: Decision.DENY
                }
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                override fun status(text: String?) = Unit
            }
        })
        val scope = SerialWorker.Scope()
    }

    @Test fun entryAndPasswordEachAskOncePerTask() {
        val f = Fixture()
        // Before entry: read/open filtered, write asks danger entry (not hard refuse).
        assertEquals("bank-entry", f.gate.checkRead(bank, "ICBC")?.rule)
        assertEquals("bank-entry", f.gate.checkOpen(bank, "ICBC")?.rule)
        val entry = f.gate.checkEntry(bank, "ICBC") as SafetyGate.Verdict.Confirm
        assertTrue(entry.request.danger)
        assertFalse(entry.request.allowRound)
        f.decisions += Decision.ALLOW_ONCE
        assertTrue(f.gate.resolve(entry, f.scope) is SafetyGate.Result.Go)
        // Entry granted for this task: read/open/write ordinary no longer ask entry.
        assertNull(f.gate.checkRead(bank, "ICBC"))
        assertNull(f.gate.checkOpen(bank, "ICBC"))
        assertSame(SafetyGate.Verdict.Allow, f.gate.checkEntry(bank, "ICBC"))
        val ordinary = TargetInfo("s1", 1, "按钮", "查询", bank, "ICBC", false, false, false)
        assertSame(SafetyGate.Verdict.Allow, f.gate.checkWrite(WriteKind.TAP, ordinary, bank, "ICBC"))
        // Password asks its own danger authorization, once per task.
        val secret = TargetInfo("s1", 2, "密码", "登录密码", bank, "ICBC", true, true, true)
        val password = f.gate.checkWrite(WriteKind.TYPE, secret, bank, "ICBC", typed = "123456")
            as SafetyGate.Verdict.Confirm
        assertEquals(SafetyGate.BANK_PASSWORD, password.reason)
        assertTrue(password.request.danger)
        assertFalse(password.request.sentence.contains("123456"))
        f.decisions += Decision.ALLOW_ONCE
        assertTrue(f.gate.resolve(password, f.scope) is SafetyGate.Result.Go)
        assertSame(SafetyGate.Verdict.Allow,
            f.gate.checkWrite(WriteKind.TYPE, secret, bank, "ICBC", typed = "123456"))
        assertEquals(2, f.requests.size)
        // New task asks again.
        f.tasks.endTask(); f.tasks.begin()
        assertTrue(f.gate.checkEntry(bank, "ICBC") is SafetyGate.Verdict.Confirm)
    }

    @Test fun userDenyListStillRefusesAndPoliciesAreConfigurable() {
        val read = PhonePolicies.fromMap(mapOf(
            "denyPackages" to listOf(bank),
            "confirmEveryWritePackages" to listOf(bank),
            "alwaysAllowPackages" to listOf(bank),
        ))
        assertTrue(bank in read.denyPackages)
        assertTrue(bank in read.confirmEveryWritePackages)
        val f = Fixture(PhonePolicies(denyPackages = listOf(bank)))
        assertTrue(f.gate.checkEntry(bank, "ICBC") is SafetyGate.Verdict.Refuse)
        assertEquals("deny-list", f.gate.checkRead(bank, "ICBC")?.rule)
    }

    @Test fun bankScreenFilteredUntilEntryAuthorized() {
        val f = Fixture()
        val snap = ScreenSnapshot("s1", "余额 100", "ICBC", bank)
        val filtered = f.gate.filterScreen(snap)
        assertFalse(filtered.text.contains("余额"))
        assertTrue(filtered.text.contains("尚未授权进入"))
    }

    @Test fun ordinaryAppsUnaffected() {
        val f = Fixture()
        assertNull(f.gate.checkRead("example.app", "Example"))
        assertNull(f.gate.checkOpen("example.app", "Example"))
        assertSame(SafetyGate.Verdict.Allow, f.gate.checkEntry("example.app", "Example"))
    }
}
