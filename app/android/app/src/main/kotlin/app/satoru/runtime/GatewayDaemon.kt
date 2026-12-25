package app.satoru.runtime

import java.io.File

/**
 * Detects the user's Magpie gateway daemon inside the engine rootfs:
 * a same-uid process whose cmdline names magpie
 * (`/root/Magpie-Full-v2/.local/bin/magpie web --addr 127.0.0.1:4430`,
 * MAGPIE_ADDR=0.0.0.0:4425), or a same-uid socket listening on 4425/4430.
 * Either hit means the gateway is up and needs the CPU kept awake.
 */
internal object GatewayDaemon {
    private val PORTS = setOf(4425, 4430)

    fun detect(procRoot: File = File("/proc"), uid: Int): Boolean =
        processRunning(procRoot, uid) || portListening(procRoot, uid)

    internal fun cmdlineMatches(cmdline: String): Boolean =
        cmdline.split('\u0000', ' ').any {
            val name = it.substringAfterLast('/')
            name.equals("magpie", ignoreCase = true) ||
                name.equals("neutralize-proxy", ignoreCase = true) ||
                name.equals("neutralize-proxy.mjs", ignoreCase = true)
        }

    private fun processRunning(procRoot: File, uid: Int): Boolean {
        val entries = procRoot.listFiles() ?: return false
        for (entry in entries) {
            if (!entry.name.all { it.isDigit() }) continue
            val cmdline = runCatching { File(entry, "cmdline").readText() }.getOrNull() ?: continue
            if (!cmdlineMatches(cmdline)) continue
            if (processUid(entry) == uid) return true
        }
        return false
    }

    private fun processUid(procEntry: File): Int? {
        val status = runCatching { File(procEntry, "status").readLines() }.getOrNull() ?: return null
        val line = status.firstOrNull { it.startsWith("Uid:") } ?: return null
        return line.removePrefix("Uid:").trim().split(Regex("\\s+")).firstOrNull()?.toIntOrNull()
    }

    private fun portListening(procRoot: File, uid: Int): Boolean {
        for (name in listOf("net/tcp", "net/tcp6")) {
            val lines = runCatching { File(procRoot, name).readLines() }.getOrNull() ?: continue
            if (lines.any { tcpLineMatches(it, uid) }) return true
        }
        return false
    }

    /** /proc/net/tcp row: sl local_address rem_address st ... uid ... ; st 0A = LISTEN. */
    internal fun tcpLineMatches(line: String, uid: Int): Boolean {
        val fields = line.trim().split(Regex("\\s+"))
        if (fields.size < 8) return false
        val port = fields[1].substringAfterLast(':').toIntOrNull(16) ?: return false
        return port in PORTS && fields[3] == "0A" && fields[7].toIntOrNull() == uid
    }
}
