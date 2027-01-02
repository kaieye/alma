import XCTest
@testable import Alma

/// The thread a bot room's member thinks in ("Room lane · …") showed as the
/// first chat of the list (yetone, 2026-12-24; postmortem/450).
@MainActor
final class HiddenThreadTests: XCTestCase {
    private static let lane = #"{"teamChannel":true,"botLane":{"botId":"alma","roomThreadId":"r1"}}"#

    private func json(_ id: String, _ metadata: String, title: String = "Chat", day: Int = 1) -> JSONValue {
        JSONValue.parse(#"{"id":"\#(id)","title":"\#(title)","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-0\#(day)T00:00:00Z","metadata":\#(metadata)}"#)!
    }

    private func event(_ type: String, _ data: JSONValue) -> ThreadEvent {
        ThreadEvent(.object(["type": .string(type), "data": data]))!
    }

    func testWhatIsHidden() {
        for (metadata, hidden) in [
            (Self.lane, true),
            (#"{"botLane":{"botId":"alma","roomThreadId":"r1"}}"#, true),
            (#"{"teamChannel":true}"#, true),
            (#"{"teamChannel":{"id":"x"}}"#, true),
            (#"{"teamChannel":false}"#, false),
            (#"{"teamChannel":null,"botLane":null}"#, false),
            (#"{"teamChannel":0}"#, false),
            (#"{"teamChannel":""}"#, false),
            (#"{"botRoom":true}"#, false),
            ("{}", false),
            ("null", false),
        ] {
            XCTAssertEqual(ChatThread(json("t", metadata))!.isHidden, hidden, metadata)
        }
    }

    /// A lane opened by a link gives way to its room, whether the thread is
    /// known before its page shows or after (GitHub: alma-releases#1060).
    func testAnOpenedLaneGivesWayToItsRoom() {
        for known in [true, false] {
            let app = AppModel()
            let lane = ThreadModel(threadId: "lane", app: app)
            let thread = ChatThread(json("lane", Self.lane))!
            if known { lane.devSeed(thread: thread, messages: [], generating: false) }
            app.visibleThread = lane
            if !known {
                XCTAssertNil(app.requestedThreadId)
                lane.devSeed(thread: thread, messages: [], generating: false)
                app.leaveLane()
            }
            XCTAssertEqual(app.requestedThreadId, "r1", "known first: \(known)")
        }
        let app = AppModel()
        let chat = ThreadModel(threadId: "chat", app: app)
        chat.devSeed(thread: ChatThread(json("chat", "{}"))!, messages: [], generating: false)
        app.visibleThread = chat
        XCTAssertNil(app.requestedThreadId)
    }

    func testEventsNeverListALane() {
        for metadata in [Self.lane, #"{"teamChannel":true}"#, #"{"botLane":{"botId":"alma","roomThreadId":"r1"}}"#] {
            let app = AppModel()
            app.seedThreadsForTesting([ChatThread(json("chat", "{}"))!])
            let lane = json("lane", metadata, title: "Room lane · Alma · Team", day: 5)
            app.handleForTesting(event("thread_created", lane))
            XCTAssertEqual(app.threads.map(\.id), ["chat"], "created \(metadata)")
            app.handleForTesting(event("thread_updated", lane))
            XCTAssertEqual(app.threads.map(\.id), ["chat"], "updated \(metadata)")
        }
    }

    func testAnOrdinaryChatIsStillListed() {
        let app = AppModel()
        app.seedThreadsForTesting([])
        app.handleForTesting(event("thread_created", json("a", #"{"teamChannel":false}"#, day: 1)))
        app.handleForTesting(event("thread_updated", json("b", "{}", day: 2)))
        XCTAssertEqual(app.threads.map(\.id), ["b", "a"])
    }

    /// A row that is listed and turns out to be a lane goes.
    func testAnUpdateTakesOutALeakedRow() {
        let app = AppModel()
        app.seedThreadsForTesting([ChatThread(json("chat", "{}"))!, ChatThread(json("lane", "{}", day: 5))!])
        XCTAssertEqual(app.threads.map(\.id), ["lane", "chat"])
        app.handleForTesting(event("thread_updated", json("lane", Self.lane, day: 6)))
        XCTAssertEqual(app.threads.map(\.id), ["chat"])
    }

    /// The server's answer, and the copy on disk from before this: what the
    /// sidebar, its search, the palette and New Replies read has no lane.
    func testAListWithALaneIsShownWithoutIt() {
        let rows = [ChatThread(json("a", "{}", day: 1))!, ChatThread(json("lane", Self.lane, day: 5))!, ChatThread(json("b", "{}", day: 2))!]
        XCTAssertEqual(AppModel.listed(rows).map(\.id), ["b", "a"])
        let app = AppModel()
        app.seedThreadsForTesting(rows)
        XCTAssertEqual(app.threads.map(\.id), ["b", "a"])
    }
}
