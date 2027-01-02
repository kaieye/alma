package me.yetone.alma.agents

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import me.yetone.alma.networking.Backend
import me.yetone.alma.networking.BackendSocket
import me.yetone.alma.networking.HttpResponse
import me.yetone.alma.relay.RelayError
import me.yetone.alma.relay.RelayResponseHead
import me.yetone.alma.relay.TunnelBody
import me.yetone.alma.support.JsonValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Splitting a pane into a plain terminal and closing one terminal of a tab,
 *  from the phone (GitHub: OhYee). Mirrors iOS's AgentTerminalsTests. */
class AgentTerminalsTest {
    /** A computer that notes what it was asked and answers [reply]. */
    private class Mac(var status: Int = 200, var reply: String = """{"ok":true}""") : Backend {
        val asked = mutableListOf<Pair<String, JsonValue>>()
        override val displayName = "mac1"
        override val isEncrypted = true
        override suspend fun request(method: String, path: String, headers: Map<String, String>, body: ByteArray?): HttpResponse {
            asked += path to (body?.let { JsonValue.parse(it) } ?: JsonValue.Null)
            return HttpResponse(status, emptyMap(), reply.toByteArray())
        }
        override suspend fun stream(method: String, path: String, headers: Map<String, String>, body: ByteArray?): Pair<RelayResponseHead, TunnelBody> =
            throw RelayError.NotConnected()
        override suspend fun socket(path: String): BackendSocket = throw RelayError.NotConnected()
        override suspend fun shutdown() {}
    }

    private val snap = HerdrSnapshot.from(
        JsonValue.parse(
            """{"workspaces":[{"workspace_id":"w1","label":"alma","number":1}],
            "tabs":[{"tab_id":"t1","workspace_id":"w1","number":1,"label":"Flaky UI tests"},
                    {"tab_id":"t2","workspace_id":"w1","number":2,"label":"Deploy logs"}],
            "panes":[
              {"pane_id":"p1","tab_id":"t1","workspace_id":"w1","agent":"claude","agent_status":"working","cwd":"/Users/me/alma"},
              {"pane_id":"p2","tab_id":"t1","workspace_id":"w1","agent_status":"unknown","cwd":"/Users/me/alma","terminal_title_stripped":"npm run dev"},
              {"pane_id":"p3","tab_id":"t2","workspace_id":"w1","agent_status":"unknown","cwd":"/Users/me/alma","terminal_title_stripped":"tail"}]}""",
        )!!,
    )

    private fun model(mac: Mac) = AgentsModel(mac, CoroutineScope(Dispatchers.Unconfined)).apply { devShow(snap, live = false) }

    private fun refused(call: suspend () -> Unit): String? = runBlocking {
        try {
            call()
            fail("the computer can't do this")
            null
        } catch (e: AgentError) {
            e.message
        }
    }

    @Test fun aSplitNamesThePaneTheSideAndTheFolder() = runBlocking {
        val mac = Mac(reply = """{"result":{"type":"pane_info","pane":{"pane_id":"p2"}}}""")
        assertEquals("p2", model(mac).splitTerminal("p1", TerminalSide.Down))
        val (path, body) = mac.asked.single()
        assertEquals("/api/herdr/rpc", path)
        assertEquals("pane.split", body["method"]?.string)
        val p = body["params"]
        assertEquals("p1", p?.get("target_pane_id")?.string)
        assertEquals("down", p?.get("direction")?.string)
        assertEquals("/Users/me/alma", p?.get("cwd")?.string)
        assertEquals(false, p?.get("focus")?.bool)
        assertFalse("no folder known: the computer picks it", "cwd" in splitParams("p1", TerminalSide.Right, null))
    }

    @Test fun closingATerminalClosesThatPaneOnly() = runBlocking {
        val mac = Mac()
        model(mac).closeTerminal("p2")
        val (path, body) = mac.asked.single()
        assertEquals("/api/herdr/delete", path)
        assertEquals("p2", body["pane"]?.string)
        assertEquals(false, body["session_record"]?.bool)
    }

    @Test fun anOlderComputerSaysToUpdate() {
        assertEquals(AgentsModel.UPDATE_FOR_TERMINALS, refused { model(Mac(404, "Cannot POST")).closeTerminal("p2") })
        val old = Mac(403, """{"error":{"code":"method_not_allowed","message":"`pane.split` is not available from the phone"}}""")
        assertEquals(AgentsModel.UPDATE_FOR_TERMINALS, refused { model(old).splitTerminal("p1", TerminalSide.Right) })
    }

    /** The tab's name is its agent's: a shell beside it goes by its own. */
    @Test fun aShellBesideAnAgentGoesByItsOwnName() {
        assertEquals("Flaky UI tests", snap.name(snap.pane("p1")!!))
        assertEquals("npm run dev", snap.name(snap.pane("p2")!!))
        assertEquals("Deploy logs", snap.name(snap.pane("p3")!!))
        assertTrue(snap.panes(snap.tab("t1")!!).size == 2)
    }
}
