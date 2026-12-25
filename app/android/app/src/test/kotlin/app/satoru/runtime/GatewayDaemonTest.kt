package app.satoru.runtime

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GatewayDaemonTest {
    private fun proc(entries: Map<String, Map<String, String>>): File {
        val root = Files.createTempDirectory("proc").toFile()
        for ((pid, files) in entries) {
            val dir = File(root, pid).apply { mkdirs() }
            for ((name, text) in files) {
                val file = File(dir, name)
                file.parentFile?.mkdirs()
                file.writeText(text)
            }
        }
        return root
    }

    @Test
    fun `magpie process of same uid detected`() {
        val root = proc(
            mapOf(
                "123" to mapOf(
                    "cmdline" to "/root/Magpie-Full-v2/.local/bin/magpie\u0000web\u0000--addr\u0000127.0.0.1:4430\u0000",
                    "status" to "Name:\tmagpie\nUid:\t10123\t10123\t10123\t10123\n",
                ),
            ),
        )
        assertTrue(GatewayDaemon.detect(root, uid = 10123))
        assertFalse(GatewayDaemon.detect(root, uid = 10000))
    }

    @Test
    fun `neutralize proxy process detected, unrelated not`() {
        val root = proc(
            mapOf(
                "124" to mapOf(
                    "cmdline" to "node\u0000neutralize-proxy.mjs\u0000",
                    "status" to "Uid:\t10123\t10123\t10123\t10123\n",
                ),
                "125" to mapOf(
                    "cmdline" to "node\u0000server.mjs\u0000",
                    "status" to "Uid:\t10123\t10123\t10123\t10123\n",
                ),
            ),
        )
        assertTrue(GatewayDaemon.detect(root, uid = 10123))
        val onlyUnrelated = proc(mapOf("125" to mapOf("cmdline" to "node\u0000server.mjs\u0000", "status" to "Uid:\t10123\n")))
        assertFalse(GatewayDaemon.detect(onlyUnrelated, uid = 10123))
    }

    @Test
    fun `listening gateway port of same uid detected`() {
        // 4425 = 0x1149, 4430 = 0x1156; st 0A = LISTEN, uid is field 8.
        val root = proc(
            mapOf(
                "net" to mapOf(
                    "tcp" to "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid\n" +
                        "   0: 00000000:1149 00000000:0000 0A 00000000:00000000 00:00000000 00000000 10123\n" +
                        "   1: 0100007F:1156 00000000:0000 01 00000000:00000000 00:00000000 00000000 10123\n",
                ),
            ),
        )
        assertTrue(GatewayDaemon.detect(root, uid = 10123))
        assertFalse(GatewayDaemon.detect(root, uid = 10000))
    }

    @Test
    fun `nothing running means no keep alive`() {
        val root = proc(mapOf("net" to mapOf("tcp" to "  sl  local_address rem_address   st\n")))
        assertFalse(GatewayDaemon.detect(root, uid = 10123))
    }
}
