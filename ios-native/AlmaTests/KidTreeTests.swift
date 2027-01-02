import XCTest
@testable import Alma

/// The agents under a chat of the agents list, to any depth: the same cases
/// as the desktop's `hds_unit_tree_test.go` (postmortem/917).
final class KidTreeTests: XCTestCase {
    private struct Agent {
        let tab: String, parent: String?, status: String
        init(_ tab: String, _ parent: String?, _ status: String = "working") { (self.tab, self.parent, self.status) = (tab, parent, status) }
    }

    private func snapshot(_ agents: [Agent]) -> HerdrSnapshot {
        HerdrSnapshot(.object([
            "workspaces": .array([.object(["workspace_id": "w1", "label": "alma"])]),
            "tabs": .array(agents.map { .object(["tab_id": .string($0.tab), "workspace_id": "w1"]) }),
            "panes": .array(agents.map {
                var pane: [String: JSONValue] = ["pane_id": .string("p" + $0.tab), "workspace_id": "w1", "tab_id": .string($0.tab), "agent": "claude", "agent_status": .string($0.status)]
                if let parent = $0.parent { pane["parent_pane_id"] = .string("p" + parent) }
                return .object(pane)
            }),
        ]))
    }

    /// The tree under the first of them, as the list makes it.
    private func tree(_ agents: [Agent], open: String? = nil) -> KidTree {
        let snap = snapshot(agents)
        let parents = AgentSwarmTeam.parents(snap, []), under = AgentSwarmTeam.under(parents)
        let home = agents[0].tab
        let kids = AgentAttention.furtherAgents(snap.tab(home)!, snap, under: under)
        XCTAssertEqual(kids.count, agents.count - 1, "every agent is under the chat")
        return AgentAttention.kidTree(kids, of: home, snap, parents: parents, under: under, open: open.map { AgentRoute.pane("p" + $0) })
    }

    /// The tabs drawn, a row of finished ones as "+n".
    private func drawn(_ lines: [KidTree.Line]) -> String {
        lines.map { line in
            if case .finished(let n) = line.kind { return "+\(n)" }
            return line.pane!.tabID
        }.joined(separator: " ")
    }

    /// A chain of agents, each opened by the one over it, is drawn whole,
    /// however long; the steps in stop at the last one.
    func testADeepChainIsDrawnWhole() {
        let names = ["c", "w", "h", "g", "k", "m", "n", "o", "q", "r", "s", "u"]
        for status in ["working", "blocked", "idle"] {
            let agents = names.enumerated().map { i, name in Agent(name, i == 0 ? nil : names[i - 1], i == names.count - 1 ? status : "working") }
            let lines = tree(agents).lines(folded: [], opened: [])
            XCTAssertEqual(drawn(lines), names.dropFirst().joined(separator: " "), status)
            XCTAssertEqual(lines.map(\.place.step), names.dropFirst().indices.map { min($0, KidTree.maxStep) }, status)
            XCTAssertEqual(lines.map(\.total), Array((0..<names.count - 1).reversed()))
        }
    }

    private func family(_ k: String) -> [Agent] {
        [Agent("c", nil, "idle"), Agent("w", "c"), Agent("h", "w"), Agent("g", "h"), Agent("k", "g", k), Agent("k2", "g"), Agent("m", "k"), Agent("x", "c")]
    }

    /// Every row with others under it folds them, at every step. What is open
    /// or waits for an answer stays, with the rows it hangs from.
    func testEveryStepFolds() {
        for (name, k, open, folded, want, counts) in [
            ("open", "working", nil, [], "w h g k m k2 x", [:]),
            ("first step", "working", nil, ["w"], "w x", ["w": 5]),
            ("third step", "working", nil, ["g"], "w h g x", ["g": 3]),
            ("last step", "working", nil, ["k"], "w h g k k2 x", ["k": 1]),
            ("waiting", "blocked", nil, ["w"], "w h g k x", ["w": 2]),
            ("on screen", "working", "m", ["h"], "w h g k m x", ["h": 1]),
            ("chat", "working", nil, ["c"], "", ["c": 7]),
            ("chat, waiting", "blocked", nil, ["c"], "w h g k", ["c": 3]),
        ] as [(String, String, String?, Set<String>, String, [String: Int])] {
            let tree = tree(family(k), open: open)
            let lines = tree.lines(folded: folded, opened: [])
            XCTAssertEqual(drawn(lines), want, name)
            for (tab, n) in counts {
                if tab == "c" { XCTAssertEqual(tree.hidden(under: -1), n, name); continue }
                let line = lines.first { $0.pane?.tabID == tab }
                XCTAssertEqual(line?.hidden, n, name)
                XCTAssertEqual(line?.folded, true, name)
            }
            XCTAssertEqual(lines.filter { $0.folded }.count, folded.subtracting(["c"]).count, name)
        }
    }

    /// The finished fold into a row at every step, one with others at work
    /// under it excepted.
    func testTheFinishedFoldAtEveryStep() {
        let tree = tree([Agent("c", nil, "idle"), Agent("w", "c", "idle"), Agent("h", "w"), Agent("d1", "h", "done"), Agent("d2", "h", "done"),
                         Agent("e", "c", "done"), Agent("e1", "e", "done")])
        XCTAssertEqual(drawn(tree.lines(folded: [], opened: [])), "w h +2 +2")
        XCTAssertEqual(tree.lines(folded: [], opened: []).filter { $0.pane == nil }.map(\.key), ["h", "c"])
        XCTAssertEqual(drawn(tree.lines(folded: [], opened: ["h"])), "w h d1 d2 +2 +2")
        XCTAssertEqual(drawn(tree.lines(folded: [], opened: ["h", "c"])), "w h d1 d2 +2 e e1 +2")
    }

    /// The lines: one goes on past the rows under it while another follows at
    /// its step, and starts at a row only when one is drawn under it.
    func testTheLinesJoinTheRows() {
        let lines = tree([Agent("c", nil), Agent("w", "c"), Agent("h", "w"), Agent("g", "h"), Agent("h2", "w"), Agent("x", "c")]).lines(folded: [], opened: [])
        XCTAssertEqual(drawn(lines), "w h g h2 x")
        XCTAssertEqual(lines.map(\.place), [
            KidTreePlace(role: .middle, step: 1, stem: true),
            KidTreePlace(role: .middle, step: 2, rails: 1 << 1, stem: true),
            KidTreePlace(role: .last, step: 3, rails: 1 << 1 | 1 << 2),
            KidTreePlace(role: .last, step: 2, rails: 1 << 1),
            KidTreePlace(role: .last, step: 1),
        ])
        let folded = tree(family("working")).lines(folded: ["w"], opened: [])
        XCTAssertEqual(folded.map(\.place.stem), [false, false])
    }

    /// Whatever the parents say (a loop, one that is gone, itself), every
    /// agent is in the tree once, and one that waits for an answer is always
    /// drawn.
    func testNoneIsLost() {
        var random = SystemRandomNumberGenerator()
        for round in 0..<400 {
            let n = Int.random(in: 1...12, using: &random)
            var agents = [Agent("c", nil, "idle")], parents: [String: String] = [:]
            for i in 0..<n {
                agents.append(Agent("t\(i)", nil, ["working", "blocked", "idle", "done"].randomElement()!))
                parents["t\(i)"] = ["c", "gone", "t\(Int.random(in: 0..<n))", "t\(Int.random(in: 0..<n))"].randomElement()!
            }
            let snap = snapshot(agents), kids = Array(snap.panes.dropFirst())
            let under = Dictionary(uniqueKeysWithValues: kids.map { ($0.tabID, "c") })
            let tree = AgentAttention.kidTree(kids, of: "c", snap, parents: parents, under: under, open: nil)
            XCTAssertEqual(tree.rows.map(\.pane.id).sorted(), kids.map(\.id).sorted(), "round \(round): \(parents)")
            for (i, row) in tree.rows.enumerated() {
                XCTAssertTrue(row.under < i && row.end > i && row.end <= tree.rows.count, "round \(round): \(parents)")
            }
            let folded = Set(agents.map(\.tab).filter { _ in Int.random(in: 0..<4) == 0 })
            let lines = tree.lines(folded: folded, opened: [])
            let shown = lines.compactMap(\.pane?.id)
            XCTAssertEqual(Set(shown).count, shown.count, "round \(round): \(parents)")
            for kid in kids where kid.agentStatus == .blocked {
                XCTAssertTrue(shown.contains(kid.id), "round \(round): \(kid.id) waits and is in no row: \(parents), folded \(folded)")
            }
        }
    }

    /// Any number of parents up; a tab that comes round to itself stands by
    /// itself.
    func testTheTopChatIsFoundHoweverFar() {
        var parents: [String: String] = [:]
        for i in 1...40 { parents["t\(i)"] = "t\(i - 1)" }
        XCTAssertEqual(Set(AgentSwarmTeam.under(parents).values), ["t0"])
        XCTAssertEqual(AgentSwarmTeam.under(parents).count, 40)
        XCTAssertEqual(AgentSwarmTeam.under(["a": "b", "b": "a", "c": "a", "d": "d", "e": "f"]), ["e": "f"])
    }
}
