import CoreGraphics

/// The agents under a chat of the agents list, as the tree they are: an agent
/// one of them opened stands under that one, to any depth, and every row with
/// others under it folds them. The same rules as the desktop's
/// `hds_unit_tree.go` and Android's `KidTree.kt` (postmortem/917).
struct KidTree {
    /// How many steps in from its chat a row is drawn. One further down stands
    /// there too, after the one it is under: a step takes 31 of a phone's 390,
    /// and the title is what is left.
    static let maxStep = 3

    struct Row {
        let pane: HerdrPane
        /// The row it is under, -1 for the chat's own.
        let under: Int
        /// The rows after it, up to this one, are under it.
        var end: Int
        /// It has finished, and so has every one under it.
        var done = false
        /// It, or one under it, stays in sight whatever is folded.
        var kept = false
    }

    /// The chat's tab, whose row all of them are under.
    let home: String
    /// Each after the one it is under.
    private(set) var rows: [Row] = []

    /// `kids`: the agents under `home`, in the list's order
    /// (`AgentAttention.furtherAgents`). `parents`: each tab to the one that
    /// opened it. `leads`: each tab's own agent, which the tab's others stand
    /// under and which the tabs it opened do too.
    init(_ kids: [HerdrPane], home: String, parents: [String: String], lead: (String) -> String?, done: (HerdrPane) -> Bool, kept: (HerdrPane) -> Bool) {
        self.home = home
        guard !kids.isEmpty else { return }
        // Each tab to its lead's place in `kids`.
        var at: [String: Int] = [:]
        for (i, kid) in kids.enumerated() where kid.tabID != home {
            if at[kid.tabID] == nil || lead(kid.tabID) == kid.id { at[kid.tabID] = i }
        }
        let top = -1
        var below: [Int: [Int]] = [:]
        for (i, kid) in kids.enumerated() {
            let tab = at[kid.tabID] == i ? parents[kid.tabID] : kid.tabID
            let up = tab.flatMap { at[$0] } ?? top
            below[up == i ? top : up, default: []].append(i)
        }
        rows.reserveCapacity(kids.count)
        var placed = [Bool](repeating: false, count: kids.count)
        func put(_ i: Int, under: Int) {
            guard !placed[i] else { return }
            placed[i] = true
            let row = rows.count
            rows.append(Row(pane: kids[i], under: under, end: row + 1))
            for kid in below[i] ?? [] { put(kid, under: row) }
            rows[row].end = rows.count
        }
        for i in below[top] ?? [] { put(i, under: -1) }
        // None is ever left out of the list, whatever its parents say.
        for i in kids.indices { put(i, under: -1) }
        // Those under a row come after it.
        for i in rows.indices.reversed() {
            var all = done(rows[i].pane), any = kept(rows[i].pane)
            var k = i + 1
            while k < rows[i].end {
                all = all && rows[k].done
                any = any || rows[k].kept
                k = rows[k].end
            }
            rows[i].done = all
            rows[i].kept = any
        }
    }

    /// How many agents a fold of row `at` (-1: the chat) puts away.
    func hidden(under at: Int) -> Int {
        (at < 0 ? rows[...] : rows[(at + 1)..<rows[at].end]).reduce(0) { $0 + ($1.kept ? 0 : 1) }
    }

    /// What is drawn under the chat, top to bottom.
    struct Line: Equatable {
        enum Kind: Equatable {
            case agent(HerdrPane)
            /// Opens the finished agents under `key`'s row, and folds them.
            case finished(Int)
        }
        let kind: Kind
        /// The tab of the row it is under; for an agent others stand under,
        /// its own: what its fold is kept by.
        let key: String
        var place: KidTreePlace
        /// How many agents stand under it.
        var total = 0
        /// How many of them its fold puts away, 0 while it is open.
        var hidden = 0
        var folded = false

        var pane: HerdrPane? { if case .agent(let pane) = kind { pane } else { nil } }
        var canFold: Bool { total > 0 }
    }

    /// `folded`: the tabs whose agents a fold puts away. `opened`: those
    /// whose finished ones are shown.
    func lines(folded: Set<String>, opened: Set<String>) -> [Line] {
        var out: [Line] = []
        if !rows.isEmpty { draw(under: -1, step: 1, key: home, shut: folded.contains(home), rails: 0, folded, opened, into: &out) }
        return out
    }

    /// The rows one step in from row `at`: its own, and at the last step all
    /// the ones under those too. `shut`: a fold, of that row or of one it is
    /// under, puts them away, and only what is kept in sight stays. `rails`:
    /// the steps before this one that go on below it, a bit each.
    private func draw(under at: Int, step: Int, key: String, shut: Bool, rails: Int, _ folded: Set<String>, _ opened: Set<String>, into out: inout [Line]) {
        let flat = step >= Self.maxStep
        var group: [Int] = []
        var i = at + 1
        let end = at < 0 ? rows.count : rows[at].end
        var finished = 0
        while i < end {
            group.append(i)
            if rows[i].done { finished += flat ? 1 : rows[i].end - i }
            i = flat ? i + 1 : rows[i].end
        }
        if finished < AgentAttention.kidFoldMin { finished = 0 }
        let open = finished == 0 || opened.contains(key)
        var on: [Bool] = [], away: [Bool] = []
        for i in group {
            // At the last step, one's own row stands before it in this group.
            let up = rows[i].under
            let shut = flat && up != at ? away[up - at - 1] : shut
            let shown = shut ? rows[i].kept : open || !rows[i].done
            on.append(shown)
            // One that goes with a fold over it keeps its own rows as they are.
            away.append(shut && (flat || shown) || rows[i].end > i + 1 && folded.contains(rows[i].pane.tabID))
        }
        if shut { finished = 0 }
        let last = finished > 0 ? nil : on.lastIndex(of: true)
        for (n, i) in group.enumerated() where on[n] {
            let row = out.count, more = n != last
            let parent = rows[i].end > i + 1
            let shutHere = parent && folded.contains(rows[i].pane.tabID)
            out.append(Line(kind: .agent(rows[i].pane), key: rows[i].pane.tabID,
                            place: KidTreePlace(role: more ? .middle : .last, step: step, rails: rails),
                            total: rows[i].end - i - 1, hidden: shutHere ? hidden(under: i) : 0, folded: shutHere))
            guard parent, !flat else { continue }
            draw(under: i, step: step + 1, key: rows[i].pane.tabID, shut: away[n], rails: more ? rails | 1 << step : rails, folded, opened, into: &out)
            out[row].place.stem = out.count > row + 1
        }
        if finished > 0 { out.append(Line(kind: .finished(finished), key: key, place: KidTreePlace(role: .last, step: step, rails: rails))) }
    }
}

/// Where a row stands in the tree under a chat, for the lines drawn to it.
struct KidTreePlace: Equatable {
    /// Nothing leads to a chat's own row, step 0.
    var role: KidTreeRole?
    var step = 0
    /// The steps before its own whose lines go on below it, a bit each.
    var rails = 0
    /// The line down to the rows under it starts here.
    var stem = false

    static let chat = KidTreePlace(stem: true)
    /// How far in it stands.
    var inset: CGFloat { CGFloat(step) * AgentRowMetrics.lead }
}
