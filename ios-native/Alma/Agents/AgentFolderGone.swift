import SwiftUI

/// Over the composer of a chat whose folder was taken away (a worktree
/// removed, a drive put out): which folder, and the chat put away. Without
/// it the chat looked like every other one, and its next command ran
/// somewhere else (GitHub: #1802). An agent that took its own worktree away
/// may still be asked for the next thing, so the line can be closed. As the
/// desktop's hdcFolderGoneBar.
struct FolderGoneStrip: View {
    let path: String
    /// Puts the chat away; nil where the computer or the agent can't.
    let archive: (() async throws -> Void)?
    let close: () -> Void
    @State private var failure: String?
    @State private var busy = false

    /// A folder's own name, of a path of any system.
    static func name(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
    }

    /// Whether the line stands over `pane`'s composer, `closed` being the
    /// folder it was last closed for.
    static func shows(_ pane: HerdrPane, closed: String?) -> Bool {
        guard let path = pane.folderGone else { return false }
        return path != closed
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.badge.questionmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.Text.secondary)
            Text(failure ?? String(localized: "The folder \(Self.name(path)) is gone"))
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.Text.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let archive {
                Button("Archive") {
                    Haptics.selection()
                    busy = true
                    failure = nil
                    Task {
                        do { try await archive() } catch {
                            Haptics.notify(.error)
                            failure = error.localizedDescription
                        }
                        busy = false
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .disabled(busy)
            }
            Button {
                Haptics.selection()
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 38)
        .floatingChrome(Capsule(), interactive: false)
        .accessibilityIdentifier("folderGoneStrip")
    }
}
