import Foundation

/// An MCP tool's result as text (GitHub: #1842): its text blocks with their
/// real line breaks, then what its structured content adds, a field a line.
/// The desktop's mcp_result.go reads it the same way; the cases are shared in
/// shared/lib/__fixtures__/mcp-results.json.
enum MCPResult {
    private static let fields: Set<String> = ["content", "structuredContent", "isError", "_meta"]

    /// nil when `output` is no MCP result.
    static func text(_ output: JSONValue) -> String? {
        let blocks: [JSONValue]
        var structured: [String: JSONValue] = [:]
        if let list = output.array {
            guard !list.isEmpty else { return nil }
            blocks = list
        } else if let o = output.object, let list = o["content"]?.array, fields.isSuperset(of: o.keys) {
            blocks = list
            structured = o["structuredContent"]?.object ?? [:]
        } else {
            return nil
        }
        var parts: [String] = []
        for b in blocks {
            guard let s = words(b)?.trimmingCharacters(in: .newlines) else { return nil }
            if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(s) }
        }
        var text = parts.joined(separator: "\n")
        let said = json(text)
        if let said { text = said.prettyText }
        let more = said == .object(structured) ? "" : rest(structured, after: text)
        return [text, more].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// What a block says; nil for one that is no MCP block.
    private static func words(_ b: JSONValue) -> String? {
        guard let type = b["type"]?.string else { return nil }
        func kind(_ mime: String?) -> String { "[\(mime.flatMap { $0.isEmpty ? nil : $0 } ?? type)]" }
        switch type {
        case "text": return b["text"]?.string ?? ""
        case "image", "audio": return kind(b["mimeType"]?.string)
        case "resource_link": return b["uri"]?.string
        case "resource":
            let r = b["resource"]
            for key in ["text", "uri"] {
                if let s = r?[key]?.string, !s.isEmpty { return s }
            }
            return kind(r?["mimeType"]?.string)
        default: return nil
        }
    }

    /// The object or list `s` holds.
    private static func json(_ s: String) -> JSONValue? {
        guard let first = s.first(where: { !$0.isWhitespace }), first == "{" || first == "[" else { return nil }
        return JSONValue.parse(s)
    }

    /// `v` on one line, its keys always in the same order.
    private static func line(_ v: JSONValue) -> String {
        let data = try? JSONSerialization.data(withJSONObject: v.any, options: [.fragmentsAllowed, .withoutEscapingSlashes, .sortedKeys])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    /// The fields `text` doesn't say yet, in the order of their names.
    private static func rest(_ o: [String: JSONValue], after text: String) -> String {
        o.keys.sorted().compactMap { key -> String? in
            guard let v = o[key], !v.isNull else { return nil }
            var s = line(v)
            if let words = v.string {
                s = words.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.isEmpty || text.contains(s) { return nil }
            }
            return key + ":" + (s.contains("\n") ? "\n" : " ") + s
        }.joined(separator: "\n")
    }
}
