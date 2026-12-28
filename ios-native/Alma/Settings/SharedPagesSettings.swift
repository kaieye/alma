// Settings → Shared Web Pages: manage interactive cards published to
// share.alma.now (or a self-hosted share-server) and configure the share
// server URL and optional API token for the active computer.

import SwiftUI
import UIKit

enum ShareServerURLValidator {
    /// Normalizes a user-entered share server URL. Empty resets to default ("").
    /// Returns nil when non-empty input is not a valid http:// or https:// URL with a host.
    static func normalize(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return trimmed
    }
}

struct SharedPagesSettings: View {
    @AppEnvironment private var app
    @State private var loading = false
    @State private var listError: String?
    @State private var copiedSlug: String?
    @State private var activityURL: URL?
    @State private var managing: CardShareInfo?
    @State private var stopping: CardShareInfo?

    @State private var serverURLInput = ""
    @State private var tokenInput = ""
    @State private var clearTokenRequested = false
    @State private var savingConfig = false
    @State private var configNotice: String?
    @State private var localConfigError: String?
    @State private var configSynced = false

    private var computer: String? { app.pairing?.id }
    private var backend: (any Backend)? { app.api?.backend }

    var body: some View {
        let store = CardShareStore.shared
        let items = store.sortedShares(for: computer)
        let config = store.config(for: computer)
        let configError = localConfigError ?? store.configError(for: computer)
        let hasToken = (config?.hasToken == true) && !clearTokenRequested

        List {
            if let listError {
                Section {
                    Text(listError)
                        .font(.footnote)
                        .foregroundStyle(Theme.Text.destructive)
                }
            }

            Section {
                if loading && items.isEmpty && !store.isLoaded(computer: computer) {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                } else if items.isEmpty {
                    VStack(alignment: .leading, spacing: SettingsGrid.subtitleGapY) {
                        Text("No shared web pages yet")
                            .font(.body)
                            .foregroundStyle(Theme.Text.secondary)
                        Text("Share an interactive card from a chat to publish it as a web link.")
                            .font(.footnote)
                            .foregroundStyle(Theme.Text.tertiary)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(items) { share in
                        shareRow(share)
                            .swipeActions(edge: .trailing) {
                                Button("Stop Sharing", role: .destructive) {
                                    stopping = share
                                }
                                .tint(Theme.Swipe.destructive)
                            }
                    }
                }
            } header: {
                Text("Shared Pages")
            }

            Section {
                VStack(alignment: .leading, spacing: SettingsGrid.subtitleGapY) {
                    Text("Server URL")
                        .font(.caption)
                        .foregroundStyle(Theme.Text.secondary)
                    TextField(config?.defaultShareServerUrl ?? CardShareConfig.defaultURL, text: $serverURLInput)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .onSubmit { saveServerConfig() }
                        .accessibilityIdentifier("sharedPages.serverUrl")
                }

                VStack(alignment: .leading, spacing: SettingsGrid.subtitleGapY) {
                    HStack(spacing: SettingsGrid.inlineGapX) {
                        Text("API Token")
                            .font(.caption)
                            .foregroundStyle(Theme.Text.secondary)
                        if hasToken {
                            Text("Configured")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Theme.Status.done)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Theme.Status.done.opacity(0.14), in: Capsule())
                        } else if clearTokenRequested {
                            Text("Token will be cleared on Save")
                                .font(.caption2)
                                .foregroundStyle(Theme.Status.waiting)
                        }
                    }
                    SecureField(
                        hasToken ? String(localized: "Configured") : String(localized: "API Token (optional)"),
                        text: $tokenInput
                    )
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit { saveServerConfig() }
                    .onChange(of: tokenInput) {
                        if !tokenInput.isEmpty { clearTokenRequested = false }
                    }
                    .accessibilityIdentifier("sharedPages.apiToken")
                }

                if hasToken {
                    Button(role: .destructive) {
                        Haptics.selection()
                        tokenInput = ""
                        clearTokenRequested = true
                        configNotice = nil
                        localConfigError = nil
                    } label: {
                        Label("Clear Token", systemImage: "xmark.circle")
                    }
                    .disabled(savingConfig)
                    .accessibilityIdentifier("sharedPages.clearToken")
                }

                Button {
                    saveServerConfig()
                } label: {
                    HStack {
                        Text("Save")
                        Spacer()
                        if savingConfig { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(savingConfig || !hasConfigChanges(config))
                .accessibilityIdentifier("sharedPages.saveConfig")

                if canResetConfig(config) {
                    Button(role: .destructive) {
                        resetServerConfig()
                    } label: {
                        Text("Reset to Default")
                    }
                    .disabled(savingConfig)
                    .accessibilityIdentifier("sharedPages.resetConfig")
                }

                if let configNotice {
                    Text(configNotice)
                        .font(.footnote)
                        .foregroundStyle(Theme.Status.done)
                }
                if let configError {
                    Text(configError)
                        .font(.footnote)
                        .foregroundStyle(Theme.Text.destructive)
                }
            } header: {
                Text("Share Server")
            } footer: {
                Text("Default is https://share.alma.now. Leave blank to use the default server, or enter your self-hosted share server URL.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.Surface.grouped)
        .listRowBackground(Theme.Surface.cell)
        .navigationTitle("Shared Web Pages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    if store.isRefreshing(computer: computer) {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(store.isRefreshing(computer: computer) || backend == nil)
                .accessibilityLabel(Text("Refresh"))
            }
        }
        .refreshable {
            await reload()
        }
        .task(id: computer) {
            configSynced = false
            await reload()
        }
        .sheet(item: $managing) { share in
            WidgetShareManageSheet(
                title: displayTitle(share),
                sourceKey: share.sourceKey,
                computer: computer,
                backend: backend,
                hasUpdate: share.hasUpdate(),
                onUpdate: nil,
                onSystemShare: { url in
                    managing = nil
                    activityURL = url
                }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(
            get: { activityURL.map { ExportedFiles(urls: [$0]) } },
            set: { if $0 == nil { activityURL = nil } }
        )) { item in
            ActivitySheet(urls: item.urls)
        }
        .confirmationDialog(
            String(localized: "Stop sharing \"\(stopping.map(displayTitle) ?? "")\"?"),
            isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
            titleVisibility: .visible,
            presenting: stopping
        ) { share in
            Button("Stop Sharing", role: .destructive) {
                guard let b = backend else { return }
                Task {
                    let ok = await CardShareStore.shared.unshare(
                        backend: b,
                        computer: computer,
                        sourceKey: share.sourceKey,
                        slug: share.slug
                    )
                    Haptics.notify(ok ? .success : .error)
                }
            }
        } message: { _ in
            Text("Anyone with the link will no longer be able to view this page.")
        }
    }

    private func displayTitle(_ share: CardShareInfo) -> String {
        let t = share.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(localized: "Interactive Card") : t
    }

    @ViewBuilder
    private func shareRow(_ share: CardShareInfo) -> some View {
        let store = CardShareStore.shared
        let isBusy = store.isBusy(share.sourceKey, computer: computer)
        let rowError = store.error(for: share.sourceKey, computer: computer)
        let url = URL(string: share.shareUrl)

        VStack(alignment: .leading, spacing: SettingsGrid.stackGapY) {
            Button {
                Haptics.selection()
                managing = share
            } label: {
                VStack(alignment: .leading, spacing: SettingsGrid.subtitleGapY) {
                    HStack(spacing: 6) {
                        Text(displayTitle(share))
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.Text.primary)
                            .lineLimit(1)

                        if share.isPasscodeProtected {
                            HStack(spacing: 3) {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                Text("Passcode")
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(Theme.Status.waiting)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.Status.waiting.opacity(0.14), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        if share.hasUpdate() {
                            HStack(spacing: 3) {
                                Circle().fill(Theme.Status.waiting).frame(width: 5, height: 5)
                                Text("Update")
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(Theme.Status.waiting)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.Status.waiting.opacity(0.14), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        Spacer(minLength: 0)

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.Text.tertiary)
                    }

                    Text(share.shareUrl)
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.Text.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            Image(systemName: "eye")
                                .font(.caption)
                            Text(CardShareFormat.views(share.viewCount))
                                .font(.caption)
                        }
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.caption)
                            Text(CardShareFormat.expiry(share.expiresAt))
                                .font(.caption)
                        }
                    }
                    .foregroundStyle(Theme.Text.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let rowError {
                Text(rowError)
                    .font(.caption)
                    .foregroundStyle(Theme.Text.destructive)
            }

            HStack(spacing: 14) {
                Button {
                    UIPasteboard.general.string = share.shareUrl
                    Haptics.notify(.success)
                    copiedSlug = share.slug
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        if copiedSlug == share.slug { copiedSlug = nil }
                    }
                } label: {
                    Label(
                        copiedSlug == share.slug ? "Copied" : "Copy",
                        systemImage: copiedSlug == share.slug ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.borderless)

                if let url {
                    Button {
                        Haptics.selection()
                        activityURL = url
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.borderless)

                    Button {
                        Haptics.selection()
                        UIApplication.shared.open(url)
                    } label: {
                        Label("Open", systemImage: "safari")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.borderless)
                }

                Spacer(minLength: 0)

                Button(role: .destructive) {
                    Haptics.selection()
                    stopping = share
                } label: {
                    if isBusy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("Stop Sharing", systemImage: "trash")
                            .labelStyle(.iconOnly)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.Text.destructive)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isBusy)
                .accessibilityLabel(Text("Stop Sharing"))
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private func hasConfigChanges(_ config: CardShareConfig?) -> Bool {
        let currentURL = config?.shareServerUrl ?? ""
        let trimmedInput = serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedInput != currentURL || !tokenInput.isEmpty || clearTokenRequested
    }

    private func canResetConfig(_ config: CardShareConfig?) -> Bool {
        let hasSavedCustomURL = !(config?.shareServerUrl.isEmpty ?? true)
        let hasInputURL = !serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasSavedToken = config?.hasToken == true
        return hasSavedCustomURL || hasInputURL || hasSavedToken || !tokenInput.isEmpty
    }

    private func reload() async {
        guard let b = backend else {
            listError = RelayError.notConnected.localizedDescription
            return
        }
        loading = true
        defer { loading = false }

        async let sharesErr = CardShareStore.shared.refresh(backend: b, computer: computer)
        async let loadedConfig = CardShareStore.shared.loadConfig(backend: b, computer: computer)
        listError = await sharesErr
        if let cfg = await loadedConfig, !configSynced {
            serverURLInput = cfg.shareServerUrl
            tokenInput = ""
            clearTokenRequested = false
            configSynced = true
        }
    }

    private func saveServerConfig() {
        guard let b = backend else {
            localConfigError = RelayError.notConnected.localizedDescription
            return
        }
        guard let normalized = ShareServerURLValidator.normalize(serverURLInput) else {
            localConfigError = String(localized: "Enter a valid http:// or https:// URL.")
            configNotice = nil
            Haptics.notify(.error)
            return
        }
        localConfigError = nil
        configNotice = nil
        savingConfig = true
        let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let clear = clearTokenRequested

        Task {
            defer { savingConfig = false }
            if let updated = await CardShareStore.shared.saveConfig(
                backend: b,
                computer: computer,
                shareServerUrl: normalized,
                shareToken: token.isEmpty ? nil : token,
                clearToken: clear
            ) {
                serverURLInput = updated.shareServerUrl
                tokenInput = ""
                clearTokenRequested = false
                configSynced = true
                configNotice = String(localized: "Saved")
                Haptics.notify(.success)
            } else {
                Haptics.notify(.error)
            }
        }
    }

    private func resetServerConfig() {
        guard let b = backend else {
            localConfigError = RelayError.notConnected.localizedDescription
            return
        }
        localConfigError = nil
        configNotice = nil
        savingConfig = true
        let hadToken = CardShareStore.shared.config(for: computer)?.hasToken == true

        Task {
            defer { savingConfig = false }
            if let updated = await CardShareStore.shared.saveConfig(
                backend: b,
                computer: computer,
                shareServerUrl: "",
                shareToken: nil,
                clearToken: hadToken
            ) {
                serverURLInput = updated.shareServerUrl
                tokenInput = ""
                clearTokenRequested = false
                configSynced = true
                configNotice = String(localized: "Saved")
                Haptics.notify(.success)
            } else {
                Haptics.notify(.error)
            }
        }
    }
}
