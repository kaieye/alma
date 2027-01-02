import SwiftUI
import UIKit

/// Which side of a pane its new terminal opens on, in herdr's words.
enum TerminalSide: String, CaseIterable {
    case right, down

    var title: String {
        self == .right ? String(localized: "Split Right") : String(localized: "Split Down")
    }

    var symbol: String { self == .right ? "rectangle.split.2x1" : "rectangle.split.1x2" }
}

/// What a new terminal beside a pane, or one being closed, has to show. Its
/// own object, so the lists that offer them aren't drawn again for it. Panes
/// are named as the merged list knows them (HerdrScope.scoped).
@MainActor @Observable
final class TerminalActions {
    struct Closing: Equatable {
        let id: String
        let name: String
    }

    /// The terminal that waits for a yes before it closes.
    var closing: Closing?
    var splitError: String?
    var closeError: String?
    @ObservationIgnored private var busy = false

    /// Opens a plain shell beside the pane, in its folder, and its page.
    func split(_ id: String, _ side: TerminalSide, app: AppModel) {
        let (scope, local) = HerdrScope.split(id)
        guard let agents = app.agents(on: scope), !busy else { return }
        busy = true
        Haptics.impact(.light)
        Task {
            defer { busy = false }
            do {
                guard let made = try await agents.splitTerminal(beside: local, side) else { return }
                app.requestedPush = true
                app.requestedThreadId = AgentRoute.pane(HerdrScope.scoped(made, scope))
            } catch {
                Haptics.notify(.error)
                splitError = error.localizedDescription
            }
        }
    }

    func close(_ id: String, app: AppModel, closed: @escaping () -> Void = {}) {
        let (scope, local) = HerdrScope.split(id)
        guard let agents = app.agents(on: scope) else { return }
        Haptics.notify(.warning)
        Task {
            do {
                try await agents.closeTerminal(local)
                closed()
            } catch {
                Haptics.notify(.error)
                closeError = error.localizedDescription
            }
        }
    }
}

extension AgentsModel {
    /// What herdr is asked for a plain shell beside a pane. The pane stays
    /// the one in front on the Mac: only this phone opens the new one.
    nonisolated static func splitParams(beside paneID: String, _ side: TerminalSide, cwd: String?) -> [String: JSONValue] {
        var p: [String: JSONValue] = ["target_pane_id": .string(paneID), "direction": .string(side.rawValue), "focus": .bool(false)]
        if let cwd, !cwd.isEmpty { p["cwd"] = .string(cwd) }
        return p
    }

    /// Opens a plain shell beside the pane in its folder, and returns it
    /// once the snapshot shows it, so a page can open on it.
    func splitTerminal(beside paneID: String, _ side: TerminalSide) async throws -> String? {
        let res: JSONValue
        do {
            res = try await rpc("pane.split", Self.splitParams(beside: paneID, side, cwd: snapshot.pane(paneID)?.cwd))
        } catch let e as AgentError where Self.lacksMethod(e) {
            throw Self.needsUpdate
        }
        guard let made = Self.first("pane_id", in: res) else { return nil }
        try await waitForPane(made)
        return made
    }

    /// Closes this one terminal; the rest of its tab stays. Alma's own
    /// call, as herdr's `pane.close` isn't open to a phone.
    func closeTerminal(_ paneID: String) async throws {
        let r = try await backend.post("/api/herdr/delete", json: ["pane": .string(paneID), "session_record": .bool(false)])
        // An older Alma doesn't know the route.
        if r.status == 404, r.json?["error"] == nil { throw Self.needsUpdate }
        try Self.archiveError(r)
    }

    nonisolated static var needsUpdate: AgentError {
        AgentError(message: String(localized: "Update Alma on your computer to do this from here."))
    }
}

/// New Terminal ▸ Split Right / Split Down, beside a pane.
struct NewTerminalMenu: View {
    let pick: (TerminalSide) -> Void

    var body: some View {
        Menu("New Terminal", systemImage: "terminal") {
            ForEach(TerminalSide.allCases, id: \.self) { side in
                Button(side.title, systemImage: side.symbol) { pick(side) }
            }
        }
    }

    /// The same for a menu UIKit draws.
    static func uiMenu(_ pick: @escaping (TerminalSide) -> Void) -> UIMenu {
        UIMenu(title: String(localized: "New Terminal"), image: UIImage(systemName: "terminal"),
               children: TerminalSide.allCases.map { side in
                   UIAction(title: side.title, image: UIImage(systemName: side.symbol)) { _ in pick(side) }
               })
    }
}

/// The question before a terminal closes, and what went wrong.
struct TerminalDialogs: ViewModifier {
    @AppEnvironment private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var actions: TerminalActions
    /// On the terminal's own page, which goes with it.
    var leaves = false

    func body(content: Content) -> some View {
        content
            .alert("Close “\(actions.closing?.name ?? "")”?", isPresented: shown(\.closing)) {
                Button("Cancel", role: .cancel) {}
                Button("Close Terminal", role: .destructive) {
                    if let t = actions.closing { actions.close(t.id, app: app) { if leaves { dismiss() } } }
                }
            } message: {
                Text("What runs in this terminal stops. Everything else in its tab stays open.")
            }
            .alert("Couldn't open a terminal", isPresented: shown(\.splitError)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actions.splitError ?? "")
            }
            .alert("Couldn't close the terminal", isPresented: shown(\.closeError)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actions.closeError ?? "")
            }
    }

    private func shown<T>(_ key: ReferenceWritableKeyPath<TerminalActions, T?>) -> Binding<Bool> {
        Binding(get: { actions[keyPath: key] != nil }, set: { if !$0 { actions[keyPath: key] = nil } })
    }
}
