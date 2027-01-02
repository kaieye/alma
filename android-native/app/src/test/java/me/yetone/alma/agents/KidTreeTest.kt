package me.yetone.alma.agents

import me.yetone.alma.support.JsonValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/** The agents under a chat of the agents list, to any depth: the same cases as
 *  the desktop's `hds_unit_tree_test.go` and iOS `KidTreeTests`
 *  (postmortem/917). */
class KidTreeTest {
    private data class Agent(val tab: String, val parent: String?, val status: String = "working", val id: String = "p$tab")

    private fun snapshot(agents: List<Agent>) = HerdrSnapshot.from(
        JsonValue.of(
            "workspaces" to JsonValue.Arr(listOf(JsonValue.of("workspace_id" to "w1", "label" to "alma"))),
            "tabs" to JsonValue.Arr(agents.map { it.tab }.distinct().map { JsonValue.of("tab_id" to it, "workspace_id" to "w1") }),
            "panes" to JsonValue.Arr(agents.map {
                val p = mutableListOf<Pair<String, Any?>>("pane_id" to it.id, "workspace_id" to "w1", "tab_id" to it.tab, "agent" to "claude", "agent_status" to it.status)
                if (it.parent != null) p += "parent_pane_id" to "p" + it.parent
                JsonValue.of(*p.toTypedArray())
            }),
        ),
    )

    /** The tree under the first of them, as the list makes it. */
    private fun tree(agents: List<Agent>, open: String? = null): KidTree {
        val snap = snapshot(agents)
        val parents = AgentSwarmTeam.parents(snap, emptyList())
        val under = AgentSwarmTeam.under(parents)
        val home = snap.tab(agents[0].tab)!!
        val kids = AgentAttention.kids(home, snap, under)
        assertEquals("every agent is under the chat", agents.size - 1, kids.size)
        return AgentAttention.kidTree(home, kids, snap, parents, under, open?.let { AgentRoute.pane("p$it") })
    }

    /** The tabs drawn, a further agent by its own id and a row of finished
     *  ones as "+n". */
    private fun drawn(lines: List<KidTree.Line>): String =
        lines.joinToString(" ") { l -> l.kid?.let { it.pane?.id ?: it.tab.id } ?: "+${l.finished}" }

    /** A chain of agents, each opened by the one over it, is drawn whole,
     *  however long; the steps in stop at the last one. */
    @Test fun aDeepChainIsDrawnWhole() {
        val names = listOf("c", "w", "h", "g", "k", "m", "n", "o", "q", "r", "s", "u")
        for (status in listOf("working", "blocked", "idle")) {
            val agents = names.mapIndexed { i, name -> Agent(name, names.getOrNull(i - 1), if (i == names.lastIndex) status else "working") }
            val lines = tree(agents).lines(emptySet()) { false }
            assertEquals(status, names.drop(1).joinToString(" "), drawn(lines))
            assertEquals(status, (1..names.lastIndex).map { minOf(it, KidTree.MAX_STEP) }, lines.map { it.place.step })
            assertEquals(status, (0 until names.lastIndex).reversed().toList(), lines.map { it.total })
        }
    }

    private fun family(k: String) = listOf(
        Agent("c", null, "idle"), Agent("w", "c"), Agent("h", "w"), Agent("g", "h"), Agent("k", "g", k), Agent("k2", "g"), Agent("m", "k"), Agent("x", "c"),
    )

    /** Every row with others under it folds them, at every step. What is open
     *  or waits for an answer stays, with the rows it hangs from. */
    @Test fun everyStepFolds() {
        class Case(val name: String, val k: String, val open: String?, val folded: String?, val want: String, val hidden: Int)
        for (c in listOf(
            Case("open", "working", null, null, "w h g k m k2 x", 0),
            Case("first step", "working", null, "w", "w x", 5),
            Case("third step", "working", null, "g", "w h g x", 3),
            Case("last step", "working", null, "k", "w h g k k2 x", 1),
            Case("waiting", "blocked", null, "w", "w h g k x", 2),
            Case("on screen", "working", "m", "h", "w h g k m x", 1),
            Case("chat", "working", null, "c", "", 7),
            Case("chat, waiting", "blocked", null, "c", "w h g k", 3),
        )) {
            val tree = tree(family(c.k), c.open)
            val lines = tree.lines(setOfNotNull(c.folded)) { false }
            assertEquals(c.name, c.want, drawn(lines))
            if (c.folded == "c") {
                assertEquals(c.name, c.hidden, tree.hidden(-1))
            } else {
                assertEquals(c.name, listOfNotNull(c.folded), lines.filter { it.folded }.map { it.key })
                assertEquals(c.name, c.hidden, lines.sumOf { it.hidden })
            }
        }
    }

    /** The finished fold into a row at every step, one with others at work
     *  under it excepted. */
    @Test fun theFinishedFoldAtEveryStep() {
        val tree = tree(
            listOf(
                Agent("c", null, "idle"), Agent("w", "c", "idle"), Agent("h", "w"), Agent("d1", "h", "done"), Agent("d2", "h", "done"),
                Agent("e", "c", "done"), Agent("e1", "e", "done"),
            ),
        )
        assertEquals("w h +2 +2", drawn(tree.lines(emptySet()) { false }))
        assertEquals(listOf("h", "c"), tree.lines(emptySet()) { false }.filter { it.kid == null }.map { it.key })
        assertEquals("w h d1 d2 +2 +2", drawn(tree.lines(emptySet()) { it == "h" }))
        assertEquals("w h d1 d2 +2 e e1 +2", drawn(tree.lines(emptySet()) { true }))
    }

    /** A further agent of a tab stands under that tab's own row, at any step. */
    @Test fun aTabsFurtherAgentsStandUnderIt() {
        val agents = listOf(Agent("c", null), Agent("w", "c"), Agent("w", "w", id = "pw2"), Agent("h", "w"), Agent("c", "c", id = "pc2"))
        val lines = tree(agents).lines(emptySet()) { false }
        assertEquals("pc2 w pw2 h", drawn(lines))
        assertEquals(listOf(1, 1, 2, 2), lines.map { it.place.step })
        assertEquals("pc2 w", drawn(tree(agents).lines(setOf("w")) { false }))
    }

    /** The lines: one goes on past the rows under it while another follows at
     *  its step, and starts at a row only when one is drawn under it. */
    @Test fun theLinesJoinTheRows() {
        val lines = tree(listOf(Agent("c", null), Agent("w", "c"), Agent("h", "w"), Agent("g", "h"), Agent("h2", "w"), Agent("x", "c"))).lines(emptySet()) { false }
        assertEquals("w h g h2 x", drawn(lines))
        assertEquals(
            listOf(
                KidTreePlace(KidTreeRole.Middle, 1, stem = true),
                KidTreePlace(KidTreeRole.Middle, 2, rails = 1 shl 1, stem = true),
                KidTreePlace(KidTreeRole.Last, 3, rails = (1 shl 1) or (1 shl 2)),
                KidTreePlace(KidTreeRole.Last, 2, rails = 1 shl 1),
                KidTreePlace(KidTreeRole.Last, 1),
            ),
            lines.map { it.place },
        )
        assertEquals(listOf(false, false), tree(family("working")).lines(setOf("w")) { false }.map { it.place.stem })
    }

    /** Whatever the parents say (a loop, one that is gone, itself), every agent
     *  is in the tree once, and one that waits for an answer is always drawn. */
    @Test fun noneIsLost() {
        val random = Random(917)
        repeat(400) { round ->
            val n = random.nextInt(1, 13)
            val agents = mutableListOf(Agent("c", null, "idle"))
            val parents = HashMap<String, String>()
            for (i in 0 until n) {
                agents += Agent("t$i", null, listOf("working", "blocked", "idle", "done").random(random))
                parents["t$i"] = listOf("c", "gone", "t${random.nextInt(n)}", "t${random.nextInt(n)}").random(random)
            }
            val snap = snapshot(agents)
            val kids = snap.tabs.filter { it.id != "c" }.map { KidTree.Kid(it) }
            val said = "round $round: $parents"
            val tree = AgentAttention.kidTree(snap.tab("c")!!, kids, snap, parents, kids.associate { it.tab.id to "c" }, null)
            assertEquals(said, kids.map { it.tab.id }.sorted(), tree.rows.map { it.kid.tab.id }.sorted())
            tree.rows.forEachIndexed { i, row -> assertTrue(said, row.under < i && row.end > i && row.end <= tree.rows.size) }
            val folded = agents.map { it.tab }.filter { random.nextInt(4) == 0 }.toSet()
            val shown = tree.lines(folded) { false }.mapNotNull { it.kid?.tab?.id }
            assertEquals(said, shown.distinct(), shown)
            val waiting = agents.filter { it.status == "blocked" }.map { it.tab }
            assertTrue("$said, folded $folded: $waiting in $shown", shown.containsAll(waiting))
        }
    }

    /** Any number of parents up; a tab that comes round to itself stands by
     *  itself. */
    @Test fun theTopChatIsFoundHoweverFar() {
        val under = AgentSwarmTeam.under((1..40).associate { "t$it" to "t${it - 1}" })
        assertEquals(setOf("t0"), under.values.toSet())
        assertEquals(40, under.size)
        assertEquals(mapOf("e" to "f"), AgentSwarmTeam.under(mapOf("a" to "b", "b" to "a", "c" to "a", "d" to "d", "e" to "f")))
    }
}
