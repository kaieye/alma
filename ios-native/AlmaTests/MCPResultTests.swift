import XCTest
@testable import Alma

/// The cases the desktop and Android read too (GitHub: #1842).
final class MCPResultTests: XCTestCase {
    func testResultsReadAsTheirWords() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/lib/__fixtures__/mcp-results.json")
        let cases = try XCTUnwrap(JSONValue.parse(Data(contentsOf: file))?.array)
        XCTAssertGreaterThan(cases.count, 9)
        for c in cases {
            let name = c["name"]?.string ?? "?"
            let got = MCPResult.text(c["output"] ?? .null), want = c["text"]?.string
            // Apple's pretty JSON spaces its colons its own way.
            if want?.contains("{") == true {
                XCTAssertEqual(got?.filter { !$0.isWhitespace }, want?.filter { !$0.isWhitespace }, name)
            } else {
                XCTAssertEqual(got, want, name)
            }
        }
    }
}
