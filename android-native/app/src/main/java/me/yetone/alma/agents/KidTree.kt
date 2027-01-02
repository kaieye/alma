package me.yetone.alma.agents

import androidx.compose.ui.unit.Dp

/** The agents under a chat of the agents list, as the tree they are: an agent
 *  one of them opened stands under that one, to any depth, and every row with
 *  others under it folds them. The same rules as the desktop's
 *  `hds_unit_tree.go` and iOS `KidTree.swift` (postmortem/917).
 *
 *  [kids]: the rows under [home], in the list's order. [parents]: each tab to
 *  the one that opened it. */
class KidTree(
    val home: String,
    kids: List<Kid>,
    parents: Map<String, String>,
    done: (Kid) -> Boolean,
    kept: (Kid) -> Boolean,
) {
    /** A tab an agent opened, or ([pane]) a further agent of a tab. */
    data class Kid(val tab: HerdrTab, val pane: HerdrPane? = null)

    class Row(
        val kid: Kid,
        /** The row it is under, -1 for the chat's own. */
        val under: Int,
    ) {
        /** The rows after it, up to this one, are under it. */
        var end = 0
            internal set

        /** It has finished, and so has every one under it. */
        var done = false
            internal set

        /** It, or one under it, stays in sight whatever is folded. */
        var kept = false
            internal set
    }

    /** Each after the one it is under. */
    val rows: List<Row>

    init {
        val at = HashMap<String, Int>()
        kids.forEachIndexed { i, kid -> if (kid.pane == null) at[kid.tab.id] = i }
        val below = HashMap<Int, MutableList<Int>>()
        kids.forEachIndexed { i, kid ->
            val up = at[if (kid.pane == null) parents[kid.tab.id] else kid.tab.id]?.takeIf { it != i } ?: -1
            below.getOrPut(up) { mutableListOf() }.add(i)
        }
        val out = ArrayList<Row>(kids.size)
        val placed = BooleanArray(kids.size)
        fun put(i: Int, under: Int) {
            if (placed[i]) return
            placed[i] = true
            val row = Row(kids[i], under)
            val n = out.size
            out.add(row)
            below[i]?.forEach { put(it, n) }
            row.end = out.size
        }
        below[-1]?.forEach { put(it, -1) }
        // None is ever left out of the list, whatever its parents say.
        for (i in kids.indices) put(i, -1)
        // Those under a row come after it.
        for (i in out.indices.reversed()) {
            val row = out[i]
            row.done = done(row.kid)
            row.kept = kept(row.kid)
            var k = i + 1
            while (k < row.end) {
                row.done = row.done && out[k].done
                row.kept = row.kept || out[k].kept
                k = out[k].end
            }
        }
        rows = out
    }

    /** How many agents a fold of row [at] (-1: the chat) puts away. */
    fun hidden(at: Int): Int = (if (at < 0) rows else rows.subList(at + 1, rows[at].end)).count { !it.kept }

    /** What is drawn under the chat, top to bottom: an agent's row ([kid]),
     *  or ([finished]) the one that opens the finished under [key]'s row. */
    data class Line(
        /** The tab of the row it is under; for a tab's own row, that tab: what
         *  its fold is kept by. */
        val key: String,
        val place: KidTreePlace,
        val kid: Kid? = null,
        val finished: Int = 0,
        /** How many agents stand under it. */
        val total: Int = 0,
        /** How many of them its fold puts away, 0 while it is open. */
        val hidden: Int = 0,
        val folded: Boolean = false,
    )

    /** [folded]: the tabs whose agents a fold puts away. [opened]: whether a
     *  tab's finished ones are shown. */
    fun lines(folded: Set<String>, opened: (String) -> Boolean): List<Line> {
        val out = ArrayList<Line>()
        if (rows.isNotEmpty()) draw(-1, 1, home, home in folded, 0, folded, opened, out)
        return out
    }

    /** The rows one step in from row [at]: its own, and at the last step all
     *  the ones under those too. [shut]: a fold, of that row or of one it is
     *  under, puts them away, and only what is kept in sight stays. [rails]:
     *  the steps before this one that go on below it, a bit each. */
    private fun draw(at: Int, step: Int, key: String, shut: Boolean, rails: Int, folded: Set<String>, opened: (String) -> Boolean, out: MutableList<Line>) {
        val flat = step >= MAX_STEP
        val end = if (at < 0) rows.size else rows[at].end
        val group = ArrayList<Int>()
        var finished = 0
        var next = at + 1
        while (next < end) {
            group.add(next)
            if (rows[next].done) finished += if (flat) 1 else rows[next].end - next
            next = if (flat) next + 1 else rows[next].end
        }
        if (finished < AgentKidFold.MIN) finished = 0
        val open = finished == 0 || opened(key)
        val on = BooleanArray(group.size)
        val away = BooleanArray(group.size)
        group.forEachIndexed { n, i ->
            val row = rows[i]
            // At the last step, one's own row stands before it in this group.
            val gone = if (flat && row.under != at) away[row.under - at - 1] else shut
            on[n] = if (gone) row.kept else open || !row.done
            // One that goes with a fold over it keeps its own rows as they are.
            away[n] = gone && (flat || on[n]) || row.end > i + 1 && row.kid.tab.id in folded
        }
        if (shut) finished = 0
        val last = if (finished > 0) -1 else on.indexOfLast { it }
        group.forEachIndexed { n, i ->
            if (!on[n]) return@forEachIndexed
            val row = rows[i]
            val more = n != last
            val parent = row.end > i + 1
            val put = parent && row.kid.tab.id in folded
            val here = out.size
            val line = Line(
                row.kid.tab.id, KidTreePlace(if (more) KidTreeRole.Middle else KidTreeRole.Last, step, rails), row.kid,
                total = row.end - i - 1, hidden = if (put) hidden(i) else 0, folded = put,
            )
            out.add(line)
            if (!parent || flat) return@forEachIndexed
            draw(i, step + 1, row.kid.tab.id, away[n], if (more) rails or (1 shl step) else rails, folded, opened, out)
            if (out.size > here + 1) out[here] = line.copy(place = line.place.copy(stem = true))
        }
        if (finished > 0) out.add(Line(key, KidTreePlace(KidTreeRole.Last, step, rails), finished = finished))
    }

    companion object {
        /** How many steps in from its chat a row is drawn. One further down
         *  stands there too, after the one it is under: the title is what is
         *  left of a phone's width. */
        const val MAX_STEP = 3
    }
}

/** How a row hangs from the one it is under: `├`, or `└` for the last, as on
 *  iOS and the desktop (`hdsKidLink`). */
enum class KidTreeRole { Middle, Last }

/** Where a row stands in the tree under a chat, for the lines drawn to it. */
data class KidTreePlace(
    /** Nothing leads to a chat's own row, step 0. */
    val role: KidTreeRole? = null,
    val step: Int = 0,
    /** The steps before its own whose lines go on below it, a bit each. */
    val rails: Int = 0,
    /** The line down to the rows under it starts here. */
    val stem: Boolean = false,
) {
    /** How far in it stands: each step puts its mark under the title of the
     *  one it is under. */
    val inset: Dp get() = AgentRowMetrics.lead * step

    companion object {
        val Chat = KidTreePlace(stem = true)
    }
}
