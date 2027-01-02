package me.yetone.alma.agents

import me.yetone.alma.support.JsonValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** X: C2hhh1992761 — a lead that started many agents filled the list with
 *  them after they finished. Finished ones fold under one row; the open
 *  chat, one at work or asking, and agents a person opened stay rows. */
class AgentKidFoldTest {
    private data class K(val tab: String, val status: String, val parent: String? = null)

    private fun snapshot(kids: List<K>): HerdrSnapshot {
        val all = listOf(K("lead", "idle")) + kids
        val tabs = all.map { JsonValue.of("tab_id" to it.tab, "workspace_id" to "w1") }
        val panes = all.map {
            val p = mutableListOf<Pair<String, Any?>>("pane_id" to it.tab + "p", "workspace_id" to "w1", "tab_id" to it.tab, "agent" to "claude", "agent_status" to it.status)
            if (it.parent != null) p += "parent_pane_id" to it.parent
            JsonValue.of(*p.toTypedArray())
        }
        return HerdrSnapshot.from(
            JsonValue.of(
                "workspaces" to JsonValue.Arr(listOf(JsonValue.of("workspace_id" to "w1", "label" to "alma"))),
                "tabs" to JsonValue.Arr(tabs), "panes" to JsonValue.Arr(panes),
            ),
        )
    }

    private fun tree(snap: HerdrSnapshot, kids: List<HerdrTab>, under: Map<String, String>, open: String? = null): KidTree =
        AgentAttention.kidTree(snap.tab("lead")!!, kids.map { KidTree.Kid(it) }, snap, under, under, open)

    @Test fun foldsFinishedChildren() {
        val snap = snapshot(
            listOf(
                K("w1", "done"),
                K("w2", "working"),
                K("w3", "idle"),
                K("w4", "blocked"),
                K("h1", "done", parent = "leadp"), // hc run --bg helper
                K("s1", "idle"), // a tab a person opened
                K("w5", "done"), // the open chat
            ),
        )
        val under = mapOf("w1" to "lead", "w2" to "lead", "w3" to "lead", "w4" to "lead", "w5" to "lead")
        val kids = listOf("w1", "w2", "w3", "w4", "h1", "s1", "w5").map { snap.tab(it)!! }
        val openTab = AgentKidFold.openTab(AgentRoute.pane("w5p"), snap)
        assertEquals("w5", openTab)
        val tree = tree(snap, kids, under, AgentRoute.pane("w5p"))
        val shut = tree.lines(emptySet()) { false }
        assertEquals(3, shut.last().finished)
        assertEquals(listOf("w2", "w4", "s1", "w5"), shut.mapNotNull { it.kid?.tab?.id })

        val all = tree.lines(emptySet()) { true }
        assertEquals(3, all.last().finished)
        assertEquals(kids.size, all.count { it.kid != null })

        // One finished child stays a row: a fold row would save nothing.
        assertEquals(listOf("w1", "w2"), tree(snap, kids.take(2), under).lines(emptySet()) { false }.map { it.kid?.tab?.id })
    }

    @Test fun aChildAtWorkAgainUnfolds() {
        val under = mapOf("w1" to "lead", "w2" to "lead")
        val idle = snapshot(listOf(K("w1", "done"), K("w2", "idle")))
        assertTrue(AgentKidFold.done(idle.tab("w1")!!, idle, under, null))
        val back = snapshot(listOf(K("w1", "working"), K("w2", "idle")))
        assertFalse(AgentKidFold.done(back.tab("w1")!!, back, under, null))
        val lines = tree(back, listOf("w1", "w2").map { back.tab(it)!! }, under).lines(emptySet()) { false }
        assertEquals(listOf("w1", "w2"), lines.map { it.kid?.tab?.id })
    }

    @Test fun parsesParentPane() {
        val snap = snapshot(listOf(K("h1", "done", parent = "leadp")))
        assertEquals("leadp", snap.pane("h1p")!!.parentPaneID)
        assertEquals(null, snap.pane("leadp")!!.parentPaneID)
    }

    @Test fun label() {
        assertEquals("3 finished", AgentKidFold.label(3, lang = "en"))
        assertEquals("3 个已完成", AgentKidFold.label(3, lang = "zh"))
        assertEquals("완료 3개", AgentKidFold.label(3, lang = "ko"))
    }

    @Test fun fiveAgentTreeMixedTabsAndLeadPanePriority() {
        fun pane(id: String, tab: String, ws: String = "w1", agent: String? = "omp", status: String = "idle", parent: String? = null): JsonValue {
            val fields = mutableListOf<Pair<String, Any?>>(
                "pane_id" to id, "workspace_id" to ws, "tab_id" to tab, "agent_status" to status,
            )
            if (agent != null) fields += "agent" to agent
            if (parent != null) fields += "parent_pane_id" to parent
            return JsonValue.of(*fields.toTypedArray())
        }
        val snap = HerdrSnapshot.from(
            JsonValue.of(
                "workspaces" to JsonValue.Arr(listOf(
                    JsonValue.of("workspace_id" to "w1", "label" to "proj"),
                    JsonValue.of("workspace_id" to "w2", "label" to "other"),
                )),
                "tabs" to JsonValue.Arr(listOf(
                    JsonValue.of("tab_id" to "t-c3", "workspace_id" to "w1"),
                    JsonValue.of("tab_id" to "t-c4", "workspace_id" to "w2"),
                    JsonValue.of("tab_id" to "t-main", "workspace_id" to "w1"),
                )),
                "panes" to JsonValue.Arr(listOf(
                    pane("p-c1", "t-main", status = "working", parent = "p-main"),
                    pane("p-main", "t-main", status = "idle"),
                    pane("p-c2", "t-main", status = "done", parent = "p-main"),
                    pane("p-c3", "t-c3", status = "working", parent = "p-main"),
                    pane("p-c4", "t-c4", ws = "w2", status = "done", parent = "p-main"),
                )),
            ),
        )
        val mainTab = snap.tab("t-main")!!
        assertEquals("p-main", snap.leadPane(mainTab)?.id)

        val under = AgentSwarmTeam.under(snap, emptyList())
        assertEquals(mapOf("t-c3" to "t-main", "t-c4" to "t-main"), under)

        val sameTabKids = AgentAttention.furtherPanes(mainTab, snap)
        assertEquals(listOf("p-c1", "p-c2"), sameTabKids.map { it.id })
        val workerTabs = AgentAttention.workers(mainTab, snap, under)
        assertEquals(listOf("t-c3", "t-c4"), workerTabs.map { it.id })

        val (working, settled) = AgentAttention.split(snap, snap.workspaces, AgentSort.Herdr, emptyList(), null, emptySet(), under)
        assertEquals(listOf("t-main"), working.map { it.id })
        assertTrue(settled.isEmpty())

        // Finished same-tab helper + finished separate-tab child fold together (2 finished -> folded=2).
        val kids = AgentAttention.kids(mainTab, snap, under)
        val lines = AgentAttention.kidTree(mainTab, kids, snap, under, under, null).lines(emptySet()) { false }
        assertEquals(listOf("p-c1", "t-c3", null), lines.map { it.kid?.pane?.id ?: it.kid?.tab?.id })
        assertEquals(2, lines.last().finished)
    }

    @Test fun parentFoldHidesWorkingAndDoneKeepsBlockedAndOpen() {
        val snap = snapshot(
            listOf(
                K("w1", "working"),
                K("w2", "working"),
                K("w3", "done"),
                K("w4", "blocked"),
                K("w5", "done"),
                K("s1", "idle"),
            ),
        )
        val under = listOf("w1", "w2", "w3", "w4", "w5").associateWith { "lead" }
        val kids = listOf("w1", "w2", "w3", "w4", "w5", "s1").map { snap.tab(it)!! }
        val tree = tree(snap, kids, under, AgentRoute.pane("w5p"))

        // Expanded parent keeps existing finished-fold behavior.
        assertEquals(kids.map { it.id }, tree.lines(emptySet()) { false }.map { it.kid?.tab?.id })

        // Collapsed parent hides working, done, and split children, keeping only blocked and open.
        assertEquals(4, tree.hidden(-1))
        assertEquals(listOf("w4", "w5"), tree.lines(setOf("lead")) { false }.map { it.kid?.tab?.id })

        // Single working child collapses completely.
        val single = tree(snap, kids.take(1), under)
        assertTrue(single.lines(setOf("lead")) { false }.isEmpty())
        assertEquals(1, single.hidden(-1))

        // Storage round-trip.
        val encoded = AgentKidFold.encodeFoldedParents(setOf("t2", "t1", ""))
        assertEquals("t1\nt2", encoded)
        assertEquals(setOf("t1", "t2"), AgentKidFold.decodeFoldedParents(encoded))
        assertEquals(null, AgentKidFold.encodeFoldedParents(emptySet()))
    }
}
