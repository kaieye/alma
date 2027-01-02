import XCTest
@testable import Alma

/// Splitting a pane into a plain terminal and closing one terminal of a tab,
/// from the phone (GitHub: OhYee).
@MainActor
final class AgentTerminalsTests: XCTestCase {
    /// A computer that notes what it was asked and answers `reply`.
    private final class Mac: Backend, @unchecked Sendable {
        var asked: [(path: String, body: JSONValue)] = []
        var status = 200
        var reply: JSONValue? = ["ok": true]
        var displayName: String { "mac1" }
        var isEncrypted: Bool { true }
        func request(_ method: String, _ path: String, headers: [String: String], body: Data?) async throws -> HTTPResponse {
            asked.append((path, body.flatMap { JSONValue.parse($0) } ?? .null))
            return HTTPResponse(status: status, headers: [:], body: reply?.encoded() ?? Data("Cannot POST".utf8))
        }
        func stream(_ method: String, _ path: String, headers: [String: String], body: Data?) async throws -> (RelayResponseHead, AsyncThrowingStream<Data, Error>) {
            throw RelayError.notConnected
        }
        func socket(path: String) async throws -> any BackendSocket { throw RelayError.notConnected }
        func shutdown() async {}
    }

    private func snapshot() -> HerdrSnapshot {
        HerdrSnapshot([
            "workspaces": [["workspace_id": "w1", "label": "alma", "number": 1]],
            "tabs": [
                ["tab_id": "t1", "workspace_id": "w1", "number": 1, "label": "Flaky UI tests"],
                ["tab_id": "t2", "workspace_id": "w1", "number": 2, "label": "Deploy logs"],
            ],
            "panes": [
                ["pane_id": "p1", "tab_id": "t1", "workspace_id": "w1", "agent": "claude", "agent_status": "working", "cwd": "/Users/me/alma"],
                ["pane_id": "p2", "tab_id": "t1", "workspace_id": "w1", "agent_status": "unknown", "cwd": "/Users/me/alma", "terminal_title_stripped": "npm run dev"],
                ["pane_id": "p3", "tab_id": "t2", "workspace_id": "w1", "agent_status": "unknown", "cwd": "/Users/me/alma", "terminal_title_stripped": "zsh"],
            ],
        ] as JSONValue)
    }

    func testASplitNamesThePaneTheSideAndTheFolder() {
        let p = AgentsModel.splitParams(beside: "p1", .down, cwd: "/Users/me/alma")
        XCTAssertEqual(p["target_pane_id"]?.string, "p1")
        XCTAssertEqual(p["direction"]?.string, "down")
        XCTAssertEqual(p["cwd"]?.string, "/Users/me/alma")
        XCTAssertNil(AgentsModel.splitParams(beside: "p1", .right, cwd: nil)["cwd"], "no folder known: the computer picks it")
    }

    func testClosingATerminalClosesThatPaneOnly() async throws {
        let mac = Mac()
        try await AgentsModel(backend: mac).closeTerminal("p2")
        XCTAssertEqual(mac.asked.map(\.path), ["/api/herdr/delete"])
        XCTAssertEqual(mac.asked.first?.body["pane"]?.string, "p2")
        XCTAssertEqual(mac.asked.first?.body["session_record"]?.bool, false)
    }

    func testAnOlderComputerSaysToUpdate() async {
        let mac = Mac()
        mac.status = 404
        mac.reply = nil
        let model = AgentsModel(backend: mac)
        do { try await model.closeTerminal("p2"); XCTFail("closed on a computer that can't") } catch {
            XCTAssertEqual((error as? AgentError)?.message, AgentsModel.needsUpdate.message)
        }
        mac.status = 403
        mac.reply = ["error": ["code": "method_not_allowed", "message": "`pane.split` is not available from the phone"]]
        do { _ = try await model.splitTerminal(beside: "p1", .right); XCTFail("split on a computer that can't") } catch {
            XCTAssertEqual((error as? AgentError)?.message, AgentsModel.needsUpdate.message)
        }
    }

    /// The tab's name is its agent's: a shell beside it goes by its own.
    func testAShellBesideAnAgentGoesByItsOwnName() throws {
        let s = snapshot()
        XCTAssertEqual(s.name(of: try XCTUnwrap(s.pane("p1"))), "Flaky UI tests")
        XCTAssertEqual(s.name(of: try XCTUnwrap(s.pane("p2"))), "npm run dev")
        XCTAssertEqual(s.name(of: try XCTUnwrap(s.pane("p3"))), "Deploy logs", "alone in its tab: the tab's name is its own")
    }
}
