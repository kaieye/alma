import Foundation

/// The chat ends on a reply a failure cut off. The error itself comes once,
/// over the live socket: a phone that was asleep then, or opens the chat
/// later, only has `turnEndReason` to go by. In her conversation and in a
/// bot's, a reply of steps alone draws no bubble, so without this the
/// person's message had nothing under it, for as long as they waited
/// (postmortem/882).
enum CutReply: Equatable {
    /// A step of it finished: go on from there, never do it twice.
    case goOn
    /// Nothing was done yet: answer again.
    case again
    /// A room has no turn to run again; whoever takes the floor speaks next.
    case roomTurn

    /// Her own rows after the cut reply don't count: the hourly "nothing to
    /// report" answers nobody, and would have taken the notice away with it.
    static func of(_ messages: [ChatMessage], generating: Bool, lastError: String?, room: Bool) -> CutReply? {
        guard !generating, lastError == nil, let i = index(messages) else { return nil }
        if room { return .roomTurn }
        // `retryLast` answers the last row again, so it has to be this one.
        if i < messages.count - 1 { return .goOn }
        return messages[i].parts.contains { $0.isTool && $0.state == "output-available" } ? .goOn : .again
    }

    /// Where the cut reply is, when it is the chat's last word.
    static func index(_ messages: [ChatMessage]) -> Int? {
        guard let i = messages.lastIndex(where: { $0.wasCut || !$0.isMachineRow }), messages[i].wasCut else { return nil }
        return i
    }
}

/// Why it was cut, as the computer kept it with the reply
/// (`metadata.turnError`, server-go turns/turnerror.go). A reply from before
/// it was kept has none.
struct CutReason: Equatable {
    /// "Usage limit reached · Resets at 10:23 AM"; nil when only the
    /// provider's own words say what happened.
    let title: String?
    let words: String

    init?(_ message: ChatMessage, now: Date = .now) {
        guard let e = message.metadata.raw["turnError"] else { return nil }
        words = (e["message"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isLimit(e) else {
            if words.isEmpty { return nil }
            title = nil
            return
        }
        if let at = Date.fromISO(e["resetAt"]?.string), at > now {
            title = String(localized: "Usage limit reached · Resets at \(HerdrSnoozeFormat.target(at, now: now))")
        } else {
            title = String(localized: "Usage limit reached")
        }
    }

    /// Same rule as the desktop's ux33Parse (ux33_usage_limit.go).
    private static func isLimit(_ e: JSONValue) -> Bool {
        if e["statusCode"]?.int == 429 || e["code"]?.int == 429 { return true }
        let kind = ((e["code"]?.string ?? "") + " " + (e["type"]?.string ?? "")).lowercased()
        return ["429", "rate_limit", "ratelimit", "usage_limit", "insufficient_quota", "quota_exceeded", "resource_exhausted", "too_many_requests"]
            .contains { kind.contains($0) }
    }
}
