# Alma for HarmonyOS — port baseline and parity checklist

This is the acceptance list for the HarmonyOS client, and the freeze point the
plan asks for before any behaviour is written: what each existing client
actually does, captured from their source, so a later round can prove it either
matched or knowingly diverged.

Behaviour reference, in order of authority:

1. `shared/` — the contracts every client is held to (`lib/threadStateLedger.ts`
   and its test table; `types/`; `locales/`).
2. `ios-native/Alma/` — the interaction and visual baseline.
3. `android-native/…/me/yetone/alma/` — how the same task lands on a non-Apple
   platform (permissions, intents, camera, storage).

Where the two disagree, the row below says so and names the reason. A HarmonyOS
capability is not assumed absent because one client lacks it.

Legend: `[x]` done and verified in `harmony-native/` · `[~]` partial · `[ ]` not
started · `[—]` deliberately not ported, reason given.

Captured 2026-12-26 against `main` at `72061c973`.

## 0. Foundation

- [x] DevEco Studio project builds: `assembleHap` green, unsigned HAP produced
- [x] App opens a window (`EntryAbility` → `pages/Index` → `app/AppShell`)
- [x] Layer boundaries the plan asks for: `app/` wiring, `features/` per task,
      `core/` network+relay+ledger, `platform/`, `design/`
- [x] `app/Dependencies.ets` owns the long-lived collaborators (transport,
      socket, ledger) for the process; the shell asks it instead of holding
      them per screen
- [x] `shared/` is read-only for this client; nothing in it is written
- [x] Root repo lint/prettier/pre-commit configured to skip `harmony-native/`
      (its `hvigorfile.ts` belongs to hvigor, its sources are `.ets`)
- [x] App icon and start window are the product's own: `AppScope/app_icon.png`
      and the ability's `icon_foreground`/`startIcon` are the Alma mark
      (`ios-native/.../AppIcon.appiconset`), replacing DevEco's placeholder
- [x] `ohos.permission.INTERNET` + `GET_NETWORK_INFO` declared; without `INTERNET`
      every host request fails at runtime with no obvious cause
- [x] Signing resolves the "installable but not committable" conflict: the
      machine-local block lives in git-ignored `build-profile.local.json5`
      (`scripts/signing-config.mjs`), a pre-commit `guard` refuses secrets, and a
      signed HAP passes `hap-sign-tool verify-app` (`Verify success`)
- [x] HarmonyOS CI job that runs the ArkTS ledger tests (parity with the
      `android-chat-fences` job): `harmony-chat-fences` in
      `.github/workflows/tests.yml` runs `hvigorw test` on the host previewer
      and gates on `Failure: 0` in the harness log. The hosted macOS runner
      has no DevEco toolchain; the job says so explicitly and expects either
      a runner with DevEco / command-line tools installed or `DEVECO_HOME` set
      (see the job's first step).

## 1. Pairing — "phone to host"

Reference: `ios-native/Alma/Pairing/` (4 files), `android-native/…/pairing/`
(4 files), plus `AppModel` on both sides.

### 1.1 Link format (identical on both clients — port as-is)

Two shapes, both on the `alma` scheme:

```
plain (LAN / direct):  alma://connect?u=<https connect URL>
E2E (encrypted relay): alma://connect?u=<relay origin>&k=<connect code>&e2e=1
```

Parse rules (`ios-native/Alma/Pairing/PairingLink.swift:18-32`,
`android-native/…/pairing/PairingLink.kt:23-42`):

- `u` is required and its scheme must be `http` or `https`.
- `e2e` counts only when the value is exactly `"1"` **and** `k` is non-empty;
  `e2e=1` with no `k` silently downgrades to a direct pairing (both clients).
- The origin's path prefix is kept (self-hosted relay behind a reverse proxy).
- Any failure collapses into one message: "That isn't an Alma pairing link."
  Neither client distinguishes malformed-percent from wrong-scheme from missing `u`.

- [x] `PairingLink` parse + 14 local unit cases: plaintext, E2E, `e2e=1`
      without `k`, relay origin carrying a path prefix, route written as a path,
      whitespace, missing `u`, non-http(s) target, wrong scheme, wrong route,
      malformed percent-encoding, garbage, repeated parameter, a value with `+`
      (`entry/src/test/pairing/PairingLinkTest.ets`; 14/14 pass)
- [x] A deliberately broken `e2e` downgrade makes exactly that case fail,
      confirmed by flipping the rule and re-running

### 1.2 Entries to the pairing screen

| Entry | iOS | Android | HarmonyOS |
|---|---|---|---|
| First launch, not paired | `RootView.swift:68-69` renders `PairingView` as the root | `RootView.kt:56-61`, `pairing == null` | `[x]` `app/AppShell.ets` root gate |
| Settings → Add a Device | `SettingsView.swift:167`, sheet `:520-521` | `SettingsView.kt:262-264`, sheet `:179-185` | `[x]` Settings → Add a Device opens `PairingView` with its close button |
| Mac switcher menu → Add a Device | `MacSwitcher.swift:43`, sheet `:74-88` | `ComputerSwitcher.kt:50`, sheet `:110-119` | `[x]` list header's computer name opens the switcher (all pairings, the active one ticked, Add a Device); switching persists `pairings.active` and reconnects (`features/threads/ThreadListView.ets`, `AppShell.switchHost`) |
| Scan QR | `PairingView.swift:33-42` → `QRScannerView` | `PairingView.kt:66-68` → `QRScannerView` | `[x]` via Scan Kit |
| Paste a link (typed into an alert field) | `PairingView.swift:74-80` | `PairingView.kt:91-101` | `[x]` bottom sheet |
| Deep link `alma://connect?…` | `AlmaApp.swift:81-83` → confirm alert `RootView.swift:123-133` | `AlmaActivity.kt:255-256` → confirm alert `RootView.kt:136-149` | `[x]` scheme + `viewData` in `module.json5`, confirm dialog in `AppShell` |
| Local-network discovery | **absent** | **absent** | `[—]` neither client has it; LAN is a post-pairing route only |

Two facts worth keeping: "Paste a pairing link" does **not** read the clipboard
on either client — it is a text field the user pastes into. And the pairing
screen performs **no** network work: it parses, saves, switches state, and the
root swaps to the thread list. All connecting happens after.

- [x] Pairing screen built: icon, title/subtitle, both buttons, bottom hint,
      88px icon with radius 22, 34 bold title, 50-high prominent button
      (`features/pairing/PairingView.ets`)
- [x] Scan route through HarmonyOS Scan Kit (`@kit.ScanKit`,
      `startScanForResult` with `QR_CODE`), not a hand-rolled camera; no
      `CAMERA` permission of its own
- [x] Paste route as a bottom sheet with a plain `TextInput`; the clipboard is
      not read, matching both clients
- [x] Every string in en + zh-Hans, taken from the two clients
      (`PairingStrings.ets`)
- [x] `Alma` / `Add a Device` root gate: no host paired → pairing page, else
      the next screen (`app/AppShell.ets`)
- [x] Confirm alert before a deep-link pairing, with the host and the
      "End-to-end encrypted." / "Not end-to-end encrypted." line
- [x] Cancel on the confirm alert does nothing (both clients)

### 1.3 Pairing screen (port the geometry, not just the strings)

Top-to-bottom: app icon 88px with radius 22, 28px below it; title at 34,
bold (`Alma` on first launch, `Add a Device` when opened from elsewhere);
subtitle `.body`/secondary, 6px above; then two buttons 12px apart and 24px
horizontal padding: a prominent `Scan QR code` (height ~50–64, radius 14) and a
plain-text `Paste a pairing link` (`.subheadline`/medium/secondary); a
`.footnote`/tertiary line at the bottom, 18/24 padding: "On your computer, open
Alma → Settings → Remote Access."; a 30px circular close button at top-right,
only when opened as a sheet.

| String (en) | zh-Hans |
|---|---|
| `Alma` / `Add a Device` | — / `添加设备` |
| `Your computer's agent, in your pocket.` | `把电脑上的 Agent 装进口袋。` |
| `Scan QR code` | `扫描二维码` |
| `Paste a pairing link` | `粘贴配对链接` |
| `On your computer, open Alma → Settings → Remote Access.` | `在电脑上打开 Alma → 设置 → 远程访问。` |
| `Paste pairing link` | `粘贴配对链接` |
| `alma://connect?…` (placeholder) | untranslated on both |
| `Connect` / `Cancel` / `OK` / `Close` | `连接` / `取消` / `好` / `关闭` |
| `Couldn't pair` | `无法配对` |
| `That isn't an Alma pairing link.` | `这不是 Alma 配对链接。` |
| `Camera access is off` | `相机权限已关闭` |
| `Allow the camera in Settings, or paste the pairing link instead.` | `请在设置中允许使用相机，或改为粘贴配对链接。` |
| `Open Settings` | `打开设置` |
| `Scan the QR in Alma → Settings → Remote Access` | `扫描 Alma → 设置 → 远程访问 中的二维码` |
| `Connect Alma to this computer?` | `要把 Alma 连接到这台电脑吗？` |
| `End-to-end encrypted.` / `Not end-to-end encrypted.` | `端到端加密。` / `未进行端到端加密。` |
| `The pairing link is invalid.` | `配对链接无效。` |
| `This computer's pairing code was changed. Pair again.` | `这台电脑的配对码已更改，请重新配对。` |

**Known divergence, subtitle on the "add a device" screen:**

- iOS: "Switch between your devices from the title of your chats."
  (`PairingView.swift:27`)
- Android: "Switch between your devices in Settings." (`PairingView.kt:59`),
  which is an Android-only localization key
  (`assets/l10n/zh-Hans.android.strings:16`) because Android's switcher lives in
  Settings *and* the title. HarmonyOS should pick whichever is true for its own
  navigation once that exists, and say so here.

### 1.4 Storage after a successful pairing (identical keys, port as-is)

| What | Key | Where |
|---|---|---|
| All pairings, JSON rows `id/target/e2e/pairedAt/name/deviceId/noDisplay` | `pairings.v2` | `UserDefaults` (iOS) / `SharedPreferences` (Android) |
| Active pairing id | `pairings.active` | same |
| Connect code, **E2E only** | `connectCode.<pairingId>` | Keychain (iOS) / Keystore-wrapped prefs (Android) |
| Device identity | `deviceId.<sha256("target|code")[:24]>` | Keychain, value `x-alma-device` |

Rules to keep: a direct (non-E2E) pairing stores **no** code; an E2E row whose
code cannot be read back is **dropped** on load; a rows are reused when
`isSameMac` (`target` and `code` both equal) so re-pairing the same host does
not duplicate.

- [x] Rows persisted under the same keys (`pairings.v2`, `pairings.active`)
      via `@ohos.data.preferences` (`features/pairing/PairingStore.ets`), with
      same-host re-pairing reusing the row (`isSameMac`)
- [x] Restart keeps the pairing: `PairingStore` reads the saved rows with
      `preferences.getSync` (the async `get` returns a Promise, which `String()`
      turned into `[object Promise]` and every launch dropped the saved
      pairings — caught on the emulator: the file had the row, the app went
      back to the pairing screen). Verified on the emulator: after a restart
      the app opens the thread list and reconnects with the stored pairing.
      A `PairingStore.decodeForTests` seam covers the persisted-row JSON codec
      in `test/pairing/PairingStoreDecodeTest.ets`.
- [x] The connect code in `@ohos.security.asset` (`features/pairing/SecretStore.ets`):
      stored on save, restored on load, removed on forget; a row whose code is
      gone is dropped on load, as both clients do

### 1.5 Connection sequence after pairing, and the status machine

State (`AppModel.swift:9-16`, `AppModel.kt:66-73`): `unpaired → connecting →
online`, plus `offline(reason)` and a reconnect path with backoff
(2s → 4s → … → 30s). A reconnect note appears only when paired, silent for 3s,
then "Connecting…" / "Connection lost · Reconnecting", and after 10s
"Reconnecting · <N>s · Tap to retry".

Order (`AppModel.swift:499-590`, `AppModel.kt:630-689`): pick backend
(`RelayBackend` when E2E, else `DirectBackend`) → attach translator → construct
API client and thread socket → `status = connecting` → start `/ws/threads`, then
`/ws/handoff/user-questions` and `/ws/handoff/tool-approvals` → restore cached
thread list before the network answers → construct agents → bootstrap
(settings, models, threads, workspaces, thread labels in parallel) → on success
`status = online`, then learn the host name from `/api/health`, register push,
ask for notifications once.

Timeouts to reuse rather than invent (`RelayTunnel.kt:259-338`): relay handshake
20s, LAN probe 700ms, LAN handshake 3s, tunnel probe 1.5s, tunnel handshake 6s,
pong 10s, presence probe 8s. Socket redial 1s → 2s → 4s → 8s, reset after a
healthy ≥5s session.

### Built since the tunnel crypto was proven (2026-12-27)

- [x] `core/relay/AeadStream.ets` — AES-256-GCM seal/open with the 12-byte
      counter nonce, the 1024-frame replay window and the `nonce||ct||tag`
      frame layout
- [x] `core/relay/InnerFrame.ets` — JSON and binary inner-frame codec
- [x] `core/relay/E2ESession.ets` — the initiator handshake (`hi`/`ok`,
      confirm-tag verification, key derivation, outbox)
- [x] `core/relay/RelayClient.ets` — one encrypted WebSocket, HTTP-over-tunnel
      (`hreq`/`hres`/`hchunk`/`hend`), and the tunneled WebSocket bridge
- [x] `core/networking/AlmaApi.ets` — `/api/health`, `/api/threads`,
      `/api/threads/:id`
- [x] `core/networking/ThreadSocket.ets` — `/ws/threads` and `generate_response`
- [x] `core/ledger/ThreadLedger.ets` + `ChatModels.ets` — the full ledger port
      (merge precedence, reconcile recency fence, vanish guard, fetch
      sequencing, path ordering, cache metadata, entry fence, handshake claim)
- [x] 45 local unit cases (PairingLink 14, RelayCrypto 5, ThreadLedger 26),
      all green; the ledger suite was shown to catch a deliberately broken
      recency fence
- [x] `features/pairing/SecretStore.ets` — the connect code in the platform
      keystore (`@ohos.security.asset`), restored on load
- [x] `features/chat/ChatView.ets` — messages, composer, send through the
      ledger (optimistic bubble claimed by `optimisticId`)
- [x] Deep-link `alma://connect` scheme in `module.json5` (`viewData` +
      `alma`/`connect`), `EntryAbility` accepts `want.uri` on create and
      `onNewWant`, and the shell shows the confirm dialog before pairing
      (`platform/DeepLink.ets`, `AppShell.confirmDeepLink`)
- [x] Settings screen: the paired-host list and the Forget confirmation
      (`features/settings/SettingsView.ets`), reachable from the list header
- [x] New conversation: `POST /api/threads` from the list header
- [x] Conversation list shows the host's threads and opens one on tap
- [x] Plaintext (non-E2E) pairing transport: `DirectClient` dials the connect
      URL as-is (HTTP + WebSocket, no tunnel), and `AlmaApi`/`ThreadSocket` take
      a `HostTransport` interface so both kinds of pairing work
      (`core/networking/DirectClient.ets`, `HostTransport.ets`)
- [x] Thread favourite toggle in the list (`PUT /api/threads/:id`
      `isFavorited`) and `renameThread`/`deleteThread` in the API client
- [x] `/ws/threads` redial after a drop: 1s -> 2s -> 4s -> 8s, reset after a
      healthy >=5s session (`ThreadSocket.scheduleRedial`, same as
      `ThreadSocket.kt:109-147`); `close()` stops the timer
- [x] Pending text sends follow iOS and Android `SendOutbox` / `SendSettle`.
      The outbox saves by pairing and thread before the composer clears.
      A server echo or snapshot with the original optimistic ID settles the
      send. After a disconnect, a fresh snapshot on the replacement socket
      waits out the five-second grace period before a bounded resend.
      The HarmonyOS emulator verified a dropped write, a saved row with no
      echo, and a process restart with a manual retry. Each retry kept the
      same send identity and produced one stored message on the test host.
      Text, reply and quote survive restart. Attachment bytes stay in memory.
- [x] The ordinary chat uses an ArkUI lazy data source with send-key identity.
      The emulator opened an empty thread, displayed its first live user
      message, and rendered the assistant's text delta without reopening.
- [x] Sequenced text and reasoning deltas respect the host's stream
      watermark. A gap triggers a bounded refetch, and the current
      snapshot fills it before buffered fragments are applied. The emulator
      test host skipped a fragment and sent the following fragment twice.
      The open chat recovered the missing text and displayed the reply once
      in the correct order.
- [x] Thread actions in the UI: long-press a row opens a sheet with Rename
      (a title sheet, not a suffix), Archive and Delete (through
      `PUT`/`DELETE /api/threads/:id`), plus the favourite star
- [x] Thread search: a search field in the list header calls
      `GET /api/search/threads?q=…`; an empty query shows the full list again
- [x] Projects: `GET /api/workspaces` loaded on connect; a new chat opens a
      project picker (`POST /api/threads` with `workspaceId`)
- [x] `threadLabels()` and `models()` on the API client; `models()` now feeds
      the Settings background-model picker and Providers model counts
- [x] Workspace grouping in the list: `core/threads/ThreadGrouping.ets` with 11
      local cases (bucket by workspace root, worktrees under their parent,
      favorites lead, "No project" last, project order then name); the list
      renders one `ListItemGroup` per project with a header
- [x] Archive: `ThreadSummary.gtdStatus` read from `metadata.gtdStatus`; archived
      chats stay off the list, and the long-press sheet toggles Archive/Unarchive
      through `PUT /api/threads/:id` `metadata.gtdStatus`
- [x] Archived chats view: a header toggle switches the list between active and
      archived chats (`metadata.gtdStatus == "archived"`), with its own empty
      state; the long-press sheet's Archive/Unarchive moves a chat between them
- [x] "Show all" fold inside a group: `ThreadGrouping.folded` (5 rows by
      default, the open chat stays visible, "Show all" reveals the rest;
      3 local cases)
- [x] Search respects the current view: the Archived page searches archived
      chats, the main list searches active ones (a search used to show
      archived chats in the active list)
- [x] Chat list parity with iOS/Android (`features/threads/ThreadListView.ets`, wired from `AppShell.ets`):
      Recents (chats by calendar day via `core/threads/ChatDays.ets` — Today/Yesterday/前天/date titles,
      hour/weekday/date row tails), Projects (sections per workspace, "No project" last, fold + Show all,
      Pinned/Recent/Manual sort backed by `settings.ui.projectThreadSort` and `ui.projectThreadOrder`,
      plus host project order with a per-pairing phone override),
      GTD (`Favorites`, statuses from `metadata.gtdStatus` with live `in_progress` via
      `ThreadGrouping.effectiveGtdStatus`, labels from `/api/thread-labels`); layout switch
      (Recents/Projects/GTD) and sort sheet at the top; per-phone picks persisted under
      `threads.layout`, `threads.sort.projects`, `threads.sort.gtd`, `threads.collapsedProjects`
      (`features/threads/ListPrefs.ets`)
- [x] Row content parity: title, `Working…` when generating, the ChatDays tail, favourite star, archived
      filter (header toggle), row long-press sheet adds Set Status (GTD statuses via `metadata.gtdStatus`)
- [~] Mobile home and launch parity (`app/AppShell.ets`, `features/threads/ThreadListView.ets`,
      `core/threads/ThreadHome.ets`, `ThreadHomeBots.ets`): layout titles, Bots and Rooms strip,
      recents grouped by local date, GTD Archived, Use and Open at Launch preferences, list scroll
      retention, and wide-screen selection. Day grouping and launch choices have host test coverage.
      System back, wide-screen layout and avatar sizing still need device verification.
      A herdr startup opens the Agents home. The last opened pane is persisted by pairing in
      `ListPrefs` and passed back into `AgentsView` on the next Agents visit; this restore path
      still needs a device check.
- [x] `ThreadGrouping.ets` extended: `ChatListSort` (`core/threads/ChatSort.ets`), `dragOrdered` favorites bit,
      `pinned`, Lead `nested`/`foldLeads`, GTD `effectiveGtdStatus`/`gtdSections`; 20 new local cases
      (`entry/src/test/threads/ThreadGroupingTest.ets`, `ChatDaysTest.ets`, `ChatSortTest.ets`)
- [x] Recently Deleted page (`features/threads/RecentlyDeletedView.ets`): `GET /api/trash/threads`, days-left
      per row, tap asks Restore / Delete Now (second confirm), reachable from the list's foot row
- [x] Manual chat order inside a project reads and applies the host's
      `ui.projectThreadOrder` when Projects uses Manual sort
      (`ThreadGrouping.dragOrdered`, `ProjectThreadOrder`). iOS `ThreadsView.swift`
      and Android `ThreadsView.kt` also read this field but do not write it from
      the phone. Harmony therefore exposes no chat reorder controls.
- [x] Switching hosts: `pair()` drops the previous transport/socket/threads
      when the link is a different host (otherwise the new pairing talked to
      the old host); `forget()` clears workspaces/models/search too
- [x] Socket listener lifecycle: `ThreadSocket.onEvent` returns an unsubscribe
      and `ChatView` drops its listener in `aboutToDisappear` (without it,
      re-entering a chat registered another listener and every event was
      handled twice); `ChatView.thread` is `@Prop @Watch` so opening another
      thread reloads instead of reusing the old messages
- [x] HTTP-over-tunnel timeout: a request the host never answers rejects after
      120s and sends `hcancel` instead of hanging forever; `RelayClient.connect`
      rejects on a failed dial instead of resolving in the error state
- [x] Regenerate: the composer's ↻ sends `generate_response` with
      `regenerate: true` (the server's retry-from-the-end path, verified
      against `electron/server.ts:22655-22670`); the send path stays for a
      normal message
- [x] Reasoning effort: when the chosen model is a reasoning model the chat
      header shows an `Effort` picker (Low / Medium / High / Default);
      `generate_response` carries `reasoningEffort` (`ThreadSocket.sendMessage`),
      the field the desktop reads (`electron/server.ts:14616`)
- [x] Stop a running turn: while a turn generates the composer shows a `Stop`
      button in place of `Send`, sending `stop_generation {threadId}` over
      `/ws/threads` (`ThreadSocket.stopGeneration`, Android's
      `stopGeneration`; the server stops the thread's subagents too,
      `electron/server.ts:22883`)
- [x] `message_delta` parses the real `data.deltas: [{type, text}]` shape
      (`text_append` joined), and `generation_completed`/`generation_error`
      stop the spinner (a string `delta` field was wrong — no stream text
      would have shown)
- [x] Markdown block splitting (`core/markdown/MarkdownSplitter.ets`) with 15
      local cases: prose/code/list split, unclosed fence stays code while
      streaming, blank lines inside a fence, Windows line ends; the chat view
      renders code blocks in a monospace surface and lists with bullets
- [x] Inline Markdown marks (`core/markdown/InlineMarkdown.ets`) with 13
      local cases: bold, italic, inline code, links; an unclosed mark stays
      plain while streaming. The chat view renders each span with its style
- [~] Chat following, links, and drafts (`features/chat/ChatView.ets`,
      `ChatBrowser.ets`, `ComposerDrafts.ets`): scrolling up pauses following
      and reveals the floating return-to-bottom button. HTTP(S) Markdown links
      open a browser with native floating close and more buttons. The
      floating surfaces fall back to a solid background when blur or motion
      is disabled. Multiline drafts persist by pairing and thread. ArkTS
      compilation passed. Device checks still cover scroll and keyboard
      interaction, material appearance and the full browser button hit area.
- [~] Reply, quote and edit (`core/chat/MessageReply.ets`,
      `features/chat/ChatView.ets`, `core/networking/ThreadSocket.ets`):
      a long-press Reply puts a quote strip above the composer and the send
      carries `userMessageMetadata.replyTo`; a quoted passage rides beside it
      as `metadata.cite`. The sent bubble draws the original's first two lines
      with an accent bar and jumps back to it. Editing a sent message takes its
      text into the field and resends as `replaceMessageId` with no optimistic
      id, so the host's `message_added` replaces the row through the ledger's
      slot; the edit keeps the reply the original carried, and a failed edit
      puts its words back in the field still as an edit. 16 host cases in
      `MessageReplyTest` cover the excerpt cap, an optimistic id being
      refused, an edit owning the field, and the wire shape. Behaviour
      reference: `shared/lib/messageReply.ts`, `ThreadModel.swift:1335`,
      `ThreadModel.kt:1290`. Device checks still cover the quote strip, the
      two-line bubble quote and a tap-to-jump while the list has scrolled.
- [x] Message parts: reasoning text and a tool-call marker render above the
      answer (`ChatMessageDto.reasoning` / `hasTool` / `toolName`)
- [x] GFM tables: `core/markdown/TableParser.ets` (8 local cases) detects a
      header + delimiter + body rows, parses cells and alignment; the splitter
      emits a Table block (2 cases) and the chat view draws a grid
- [x] Mermaid: a `mermaid` fence keeps its source under a "mermaid (source)"
      label instead of pretending to be a drawn diagram (no native renderer yet)
- [x] Math, footnotes and `<details>` blocks (`core/markdown/MarkdownExtras.ets`,
      `MarkdownSplitter.ets`, `InlineMarkdown.ets`; 16 + 1 local cases in
      `test/markdown/MarkdownExtrasTest.ets`): `$$…$$` and `\[…\]` display math
      blocks keep their LaTeX (`\[…\]` only when `TeXProse` says the body is
      TeX, not escaped prose brackets); unclosed math/details stay that block
      while streaming (as a fence does); `<details><summary>…</summary>…`
      becomes a Details block with its summary and body (nested depth tracked);
      `[^id]` definitions move into a Footnotes block numbered by first mention
      with references turned into superscripts (inside fences/code spans left
      alone, undefined references stay literal); inline `$…$` follows Pandoc's
      rule so prices stay prices. `ChatView` draws math as labelled monospace
      LaTeX, details as a tap-to-toggle collapsible block, and footnotes as a
      numbered list under a rule. **Not done:** no native TeX rasterizer
      (JLaTeXMath/SwiftMath have no HarmonyOS counterpart yet), so math shows
      its source
- [x] Tool call details (`AlmaApi.ets` `ToolCallPart` + `formatToolPayload`,
      5 local cases in `test/markdown/MessagePartsTest.ets`): `ChatMessageDto`
      parses every `dynamic-tool` / `tool-<name>` part into `tools` with
      `toolName`, `state`, `inputText` (input/rawInput, JSON pretty-printed),
      `outputText` (output/result) and `errorText`; `ChatView` draws one
      tap-to-expand card per tool call (name · state, then Input / Output /
      Error panels in monospace), and message events parse through the same
      `ChatMessageDto.from` so live streamed tool parts reach the cards
- [x] Attachment upload (`platform/ImagePicker.ets`, `AlmaApi.uploadImage`,
      `ThreadSocket.sendMessage` attachments): the composer has a 📎 button that
      opens HarmonyOS `photoAccessHelper.PhotoViewPicker` (images only, no
      storage permission needed — the picker URI grants temporary read), reads
      the bytes with `fileIo`, keeps a pending chip that can be removed, and on
      Send uploads via `POST /api/attachments/image` with the image's
      `content-type` (same raw-bytes request as Android `AlmaApi.uploadImage` /
      iOS `uploadAPI.uploadImage`) then sends `generate_response` with a `file`
      part `{type, mediaType, url, filename}` ahead of the text part — the
      image can go with text or alone. Image bytes are fetched behind the
      paired transport (`AlmaApi.imageData` + `design/RemoteImage.ets`): a
      `data:` base64 URL decodes with `core/images/Base64.ets`, a host-local
      `http://localhost:…/api/…` or `/api/…` URL is fetched over the tunnel
      (so a gallery-cache preview loads on the phone), a Mac file path goes
      through `/api/files-abs-binary?path=`, a remote URL straight HTTP — the
      same rules as Android's `AlmaApi.imageData`; 7 local cases
      (`test/images/Base64Test.ets`). The chunked upload route
      (`/api/attachments/chunk`) and non-image files are not ported (neither
      client's picker path uses them for chat photos)
- [x] Message actions: long press opens a sheet with Copy (system clipboard,
      `@ohos.pasteboard`), three reactions 👍/❤️/😂 (`POST
      /api/messages/:messageId/reactions`), Branch from here (`POST
      /api/threads/:id/branch`) and Delete (`DELETE /api/messages/:messageId`)
- [x] Thread load orders messages by `metadata.activePath` through
      `ThreadLedger.orderedByPath` when the host sends one
- [x] Tool part detection fixed: the host's parts are `dynamic-tool` (with a
      `toolName`) or `tool-<name>`, not a plain `tool` type
      (`Models.kt:296-297`); the message shows the tool name and its `state`
- [x] Message attachments: a `file` part renders as an image preview (image/*)
      or a filename chip (`ChatMessageDto.attachments`)
- [x] Model picker in the chat header (`GET /api/models`, `ModelInfo` with
      provider and reasoning flag); the chosen model goes out on
      `generate_response`
- [x] Agents home (`features/agents/AgentsView.ets`): `GET /api/agents` shows
      discovered CLIs, running tasks and recent ones, reachable from the list
      header
- [x] Agent task detail (`GET /api/agents/tasks/:taskId`): tapping a task in
      the Agents screen shows its status, prompt and transcript
- [x] Agent task Resume: `POST /api/agents/tasks/:taskId/resume` from the
      task detail (shown when the task is not already running)
- [~] Agent panes (herdr Agents home + one pane's chat) — ported from
      `ios-native/Alma/Agents/` and `android-native/.../agents/`:
  - [x] `core/herdr/HerdrModels.ets`: the herdr wire models the two screens read
        (`HerdrInfo`, `HerdrWorkspace` with `folder`/`title`/`shortFolder`,
        `HerdrTab`, `HerdrPane`, `HerdrSnapshot` + `fold`, `AgentStatus` ranks
        and labels, `AgentChatItem`, `HerdrChatPage` / `HerdrChatAnswer`,
        `HerdrChatTurns`, `PromptReceipt`, `HerdrRpcError`), parsed
        defensively with `Record<string, Object>` helpers (`Wire`)
  - [x] `core/herdr/HerdrModel.ets`: snapshot decode, `HerdrSnapshotDelta.apply`
        (the `/ws/herdr?delta=1` delta shape, ports Android's
        `HerdrSnapshotDelta.kt`), `HerdrFeed` (snapshot → snapshot_delta →
        herdr online/offline, `seq` checked so a gap redials for a whole
        snapshot), home ordering `AgentAttention.homeOrder` (Needs You → Pinned
        → Working → Settled; questions before agents that quit before finished
        ones; a busy shell is not "working"), `byWorkspace` grouping,
        `AgentStatusView` wording (needs you / working / idle / gone),
        `ChatPageMerge` (older page prepended, live page upserted, dedupe by
        id) and `BoardContextFold` (`[Board context]` shown as the words
        before the marker)
  - [x] `core/networking/HerdrClient.ets`: REST over `HostTransport` (both the
        encrypted relay tunnel and `DirectClient`): `GET /api/herdr/info`,
        `/api/herdr/chat?pane=&limit=[&before=][&since=]`,
        `/api/herdr/chat/turns`, `/api/herdr/workspaces`, `/api/herdr/pins`,
        `POST /api/herdr/rpc` (keyed with `X-Alma-Idempotency-Key` for
        `agent.prompt` / `pane.send_text` / `pane.send_keys`), plus
        `/ws/herdr?delta=1` with the same redial schedule as `ThreadSocket`
        (1s → 2s → 4s → 8s, reset after a 5s session) and an error-while-
        connecting path so the home leaves its spinner
  - [x] Agents home (`features/agents/AgentsView.ets`): Needs You / Pinned /
        Working / Settled sections and a By-Workspace layout (workspace label +
        `~/…` folder, its chats with title, agent, status "needs you / working
        / done / gone" and dot), sort toggle (Needs You First ↔ As on
        Computer); `GET /api/herdr/info` not online (404 or `online:false`)
        falls back to the existing `GET /api/agents` view (installed CLIs +
        subagent tasks + task detail/resume), which is still reachable; herdr
        offline shows the reason
  - [x] Agent chat view (`features/agents/AgentChatView.ets`): one pane's
        messages via `/api/herdr/chat?pane=…&limit=…`, older pages via
        `before=`, a composer sending
        `agent.prompt` (paste fallback `pane.send_text` + Enter when herdr says
        the agent is still starting) and a Stop button (`pane.send_keys` Esc,
        repeated while the pane still reads `working`)
  - [~] Live pane feeds (`core/herdr/PaneFeeds.ets`, `HerdrClient.ets`):
        `/ws/herdr/chat` updates the transcript by ID and byte offset, using
        REST `since=` after a gap or reconnect. A changed transcript session
        reloads the latest page. `/ws/herdr/screen` supplies ordered terminal
        frames with `pane.read` as a fallback. Feed callbacks are scoped to
        the active pane and host. Six new `HerdrModelTest` cases cover cursor
        and screen state. Direct and relay connections still need device
        validation for these streams.
  - [x] Shell wiring: `Dependencies` owns the `HerdrClient`, `AppShell`
        starts it after connect, opens the home on `Agents` and mirrors
        availability/online for the home
  - [x] Tests: `entry/src/test/herdr/HerdrModelTest.ets` (snapshot parsing,
        delta apply + refusals, the real 80-delta fixture from
        `desktop-native/internal/herdr/testdata/snapshot_deltas.json` ending at
        the Mac's snapshot, feed seq-gap, home ordering, pins, by-workspace,
        status wording, chat page merge/dedupe, board-context folding; 31 cases
        in `HerdrModels`/`HerdrSnapshotDelta`/`Agents home ordering`/
        `ChatPageMerge`/`BoardContext folding` and pane-feed suites) registered in
        `List.test.ets`
  - [x] Terminal screen (`core/herdr/TerminalScreen.ets`,
        `features/agents/TerminalPaneView.ets`, `HerdrClient.screen` /
        `sendText` / `sendKeys`): ANSI screen frames from the live feed or
        `pane.read`, with ANSI escape
        sequences stripped, tabs/backspace/CR applied, rows reflowed to a
        column width and capped; a monospace scroll view, a text field that
        types via `pane.send_text`, and Esc / Ctrl-C / Enter keys via
        `pane.send_keys`; opened from the agent chat header's Terminal button.
        11 local cases (`entry/src/test/herdr/TerminalScreenTest.ets`); the
        Terminal button is in the agent chat header (shown on the emulator
        with the live pane)
  - [~] Agent Dock (`Apps` in an agent chat) has Files, Changes, Git, Terminal,
        and Outputs, including the main pane/subagent picker, day grouping,
        sent-file handling and file preview routing in `AgentDockView.ets` and
        `core/herdr/AgentDockOutputs.ets`.
        Files reads one directory at a time from the pane's own folder and
        uses the shared file preview. Git resolves the repository from the
        pane's working directory, shows status, diffs and recent commits,
        and supports stage, unstage, their all-file operations, discard with
        confirmation, commit, commit message generation, fetch, pull and
        push. Terminal uses the pane's own session key and starts in its
        working directory. The emulator verified file navigation and preview,
        Git diff, stage/unstage, tracked discard, commit, upstream setup,
        remote selection, fetch/pull, and Terminal open/close against a real
        Mac over its encrypted relay. The Git verification used temporary
        local checkouts and bare remotes. The installed Mac backend could not
        discard untracked files. The Go and Node handlers in this checkout
        now cover that operation with exact-path regression tests.
      The dock's Changes tab reads the whole pane transcript
        (`/api/herdr/chat` pages) overlaid with the live tool calls and groups
        every Write/Edit/MultiEdit/apply_patch into per-file diffs with
        numbered operations, reusing the workspace Changes detail.
        The Outputs tab (`core/herdr/AgentDockOutputs.ets`, port of iOS
        `HerdrOutputs` + Android `AgentSentFiles.kt`) lists the files the chat
        wrote or sent (`alma send file|photo|widget …` parsed out of Bash
        calls) by day with +/− counts, a subagent picker for `Agent`/`Task`
        tools, sent-file previews through `/api/herdr/sent` and an empty
        state. AppShell now passes `showOutputs` from
        `hiddenFeatures`/`Feature.Outputs` to `AgentsView` and the dock. File
        quoting and real-host commit-message generation still need
        verification.
  - [x] Pane terminal colours: `TerminalScreen.paint()` resolves each run's
        SGR style through the chosen `TerminalScheme` (default ink/paper,
        explicit background opaque, unset transparent, adjacent runs merged)
        and `TerminalPaneView` draws the painted runs as `Span`s, repainting
        when the scheme, theme or text size changes; 9 local cases in
        `TerminalScreenTest.ets`.
  - [ ] Remaining: tabs/workspace management
        (new/close/rename), later/archive/groups/mutes, search,
        the rail, recaps, PRs/landed and attachments (the subagent-task list
        stays as the no-herdr fallback)
- [x] Boards (`docs/board.md`): `core/boards/BoardModels.ets` and
      `core/networking/BoardsClient.ets` provide defensive models, card status
      and needs-you derivation, board-context folding, move/parallel patches
      and REST calls; `features/boards/BoardsView.ets` is linked from the
      Agents header and provides board/lane/card management and auto-run
      controls; `entry/src/test/boards/BoardsTest.ets` covers parsing, status,
      needs-you, context folding and pure patches
- [x] Boards on the emulator (2026-12-27): Agents → Boards lists the host's
      boards (`GET /api/boards`), a board page shows the four lanes
      (`To do` / `Doing` / `Review` / `Done` with counts), the Auto-run switch
      and `parallel` stepper, the Add-card field and Delete board; a card
      created on the host appeared in its lane with its title, status
      ("Error" for a card the host could not start, with the host's reason).
      Screenshot `docs/snapshots/07-boards.png`. Not done: a card's chat is not
      opened from the board, and the board page does not poll
      `board_changed` (re-open to refresh).
- [x] Settings → Connection: the active host and its state (Connected /
      Connecting… / Offline / Not connected), as the other clients word it
- [x] Providers list in Settings (`GET /api/providers`): name, type, model
      count, whether a key is stored, on/off
- [x] Provider enable/disable toggle in Settings (`PUT /api/providers/:id`
      `enabled`)
- [x] Skills list in Settings (`GET /api/skills`) with an enable/disable toggle
      (`PUT /api/skills/:id`)
- [x] Provider add form, API key sheet, and model selection sheet: tapping a
      provider opens actions (Set API key / Models), the Models sheet toggles
      each model (`GET`/`PUT /api/providers/:id/models`)
- [x] Voice — dictation and read-aloud (HarmonyOS Core Speech Kit,
      `platform/Speech.ets` + `core/speech/SpeechText.ets`): the composer's
      🎤 opens `speechRecognizer` (offline zh-CN PCM) and streams partials
      into the draft (the final result stays; tapping ⏹ cancels); a message's
      long-press menu has Read aloud / Stop reading. Read-aloud uses the
      paired host's `POST /api/tts/generate` audio by default and plays each
      `SpeechText` chunk through `media.AVPlayer`. Failed or timed-out host
      audio switches the rest of that reply to Core Speech Kit's local voice;
      requests use a 12-second piece timeout when a local engine is available,
      60 seconds when it is not, prefetch up to two later chunks, and pause
      host requests for two minutes after a failure. Settings → Voice can
      prefer the phone voice. Automatic reading is scoped to a composer send:
      Harmony records the assistant ids already present, waits up to 15
      minutes for a new assistant reply, then reads its new visible replies
      after a 400 ms settle delay. Reset broadcasts, unrelated completed turns,
      optimistic rows, no-output replies, hidden repeats, and compaction
      summaries do not trigger reading. Dictation and voice recording stop an
      active read. `SpeechText` ports Android/iOS `SpeechText.spoken` /
      `sentences` / `chunks` / `language` (markdown stripped, sentence split
      that keeps "3.14", Han/Latin chunk limits, punctuation-only pieces
      riding the prior sentence) with 10 local cases
      (`entry/src/test/speech/SpeechTextTest.ets`). Speech and MediaKit calls
      are guarded; a device without the local speech service can still use
      host TTS, and local fallback reports unavailable if neither voice path
      works. A Harmony device check remains for host WAV playback and local
      Core Speech Kit availability.
- [~] Voice messages (iOS `Chat/VoiceNoteRecorder.swift`, `HoldToTalk.swift`,
      `ComposerView.swift` and `Networking/AlmaAPI.swift:592`; Android
      `chat/VoiceRecorder.kt`, `HoldToTalk.kt`, `ComposerView.kt` and
      `networking/AlmaApi.kt:570`): Harmony captures 16 kHz mono audio to a
      local WAV, streams recognition text, uploads raw audio to
      `POST /api/voice-notes`,
      carries duration and waveform metadata through the chat socket and
      recoverable outbox, fetches clips over the paired transport, and plays
      them with tap/drag waveform seeking (`VoiceNoteRecorder`,
      `VoiceNotePlayback` and `VoiceNoteCapsule` in `features/chat/ChatView.ets`,
      with the voice-note payload and upload result in
      `core/networking/AlmaApi.ets`). While
      holding the microphone, Cancel discards the recording, Edit puts the
      recognized words in the composer, and Polish calls
      `POST /api/dictation/polish` before putting the result in the composer.
      Polish falls back to the recognized words when the host call fails or
      takes 20 seconds, and the user can choose the original words while it is
      working (`core/networking/AlmaApi.ets`, `features/chat/ChatView.ets`). A
      host returning 404 for voice upload receives the recognized text alone.
      Device checks remain for drag-target coordinates, keyboard focus, and
      Harmony Core Speech/Audio service availability. This pass reran
      `assembleHap --mode module -p product=default` with the installed DevEco
      SDK. The compiler reported no errors in the changed chat, API, socket,
      outbox, or shell files. The full build remains blocked by untouched
      workspace files: `WorkspaceScreenView.ets` imports missing `SafeText`,
      passes unsupported `immersive` arguments to `IconButton`, and has number /
      string and `void` `.then` / `.trim` diagnostics; `WorkspaceScreenDock.ets`
      calls the unsupported `TextAttribute.accessibilityHidden`. Tests were not
      run.
- [x] `ChatMessageDto.sendKey()` — the row identity across the
      optimistic → server swap (postmortem/364) — and the chat `ForEach` now
      keys rows by it instead of the raw id (`ChatView.ets`).
- [x] Local notifications while Alma is alive (`platform/Notifications.ets`,
      `AppShell.watchNotifications`): a reply that finishes while its chat is
      not on screen, and a turn error, publish a tied-to-the-chat notification
      (`notificationManager.publish`, `NOTIFICATION_CONTENT_BASIC_TEXT`,
      clamped title/body, one collapse id per kind + thread, reset broadcasts
      are not a finished turn per postmortem/012). 5 local cases cover the
      copy rules and ids (`test/platform/NotificationsTest.ets`). **Remote
      push is not ported while the server refuses other platforms**:
      `POST /api/mobile/push-devices` accepts only `platform: 'ios' |
      'android'` (`electron/mobile-push.ts:335`), and remote push is delivered
      over APNs/FCM; a HarmonyOS Push Kit token has no server-side platform to
      register under. The phone can still read replies it is looking at and
      the local notifications above; remote push needs a server change that
      this client does not make.
- [x] Handoff questions (`core/networking/HandoffQuestions.ets`, port of
      `HandoffQuestions.swift` / `HandoffQuestions.kt`): `UserQuestion`,
      `PendingQuestion.from(json)`, `QuestionAnswer` with its wire shape
      (`{selected, custom?}`), option toggling and custom-answer clearing
- [x] Handoff tool approvals (`core/networking/HandoffApprovals.ets`, port of
      `HandoffApprovals.swift` / `HandoffApprovals.kt`): `PendingApproval.from(json)`
      with `command`, `description`, `danger`, `message` and the `asked` fallback
- [x] REST wiring in `AlmaApi.ets`: `pendingQuestions()`,
      `respondQuestion()` (`POST /api/handoff/user-questions`
      `{requestId, response:{action, answers?}}`), `pendingApprovals()`,
      `respondApproval()` (`POST /api/handoff/tool-approvals`
      `{requestId, response:{action}}`), `setAutoApproveToolRequests()` and
      `autoApproveToolRequests()` (`GET`/`PUT /api/settings` `security`)
- [x] `core/networking/HandoffSocket.ets` (`HandoffSocket` +
      `HandoffFrame.parse`): dials `/ws/handoff/user-questions` or
      `/ws/handoff/tool-approvals` over `HostTransport.openWebSocket()`, publishes
      `Connected` / `Show(request)` / `Resolved(requestId)`, redials 1s -> 2s ->
      4s -> 8s; pure frame parsing extracted for the host previewer
- [x] Chat handoff cards (`features/chat/ChatView.ets`): pending question card
      (options, single/multi select, custom answer, secret password field,
      Submit / Skip through `accept`/`decline`) and approval card (`Deny`,
      `Allow in Chat`, `Allow` -> `deny`/`allow_always`/`allow_once`, the danger
      colour hint, and "Run every tool without asking from now on"); matched to
      the open thread by `threadId`, or shown when the request has none
- [x] Handoff sockets wired in `AppShell.ets` / `Dependencies.ets`: every
      `Connected` (re)connect triggers a fresh `GET` of both pending lists,
      `Show` upserts and `Resolved` removes by `requestId`, with optimistic
      rollback on a failed answer; handoff sockets are closed on disconnect
- [x] Settings › Security: "Auto-approve all tool requests" switch backed by
      `GET`/`PUT /api/settings {security:{autoApproveToolRequests}}
      (`features/settings/SettingsView.ets`, `AppShell.setAutoApproveToolRequests`)
- [x] 13 local handoff cases (`entry/src/test/handoff/HandoffTest.ets`):
      `PendingQuestion`/`PendingApproval` parsing (options, multiSelect,
      allowCustomAnswer, isSecret, command/description/danger/message),
      `QuestionAnswer` wire shape, `HandoffFrame` filtering of `resolved` and
      malformed frames, and `HandoffSocket` events over a fake transport
- [~] Appearance and settings surfaces — the settings surfaces and the phone's
      own appearance landed; voice and push are covered above / below:
      - [x] Settings root is a categorized list (`SettingsPage` in-view nav,
            matching Android's `SettingsView.kt`): Your Device / Your Devices,
            Connection (host, encryption, paired, computer update, connection
            log, Forget This Device), Features to Show, Providers, Coding
            Agents, Tool Model, Skills, Recently Deleted, Appearance, Terminal,
            About, Voice
      - [x] Theme = System / Light / Dark (`design/Appearance.ets`,
            `Appearance.isDark`), saved locally (`SettingsStore`) and honoured
            by every view's `dark()` over the system colour mode; the host's
            own `general.theme` is read from `GET /api/settings` and written
            with `PUT /api/settings` (`setGeneralTheme`)
      - [x] Text Size = Small / Standard / Large / Extra Large (`Appearance.scaled`,
            the same 15/17 .. 21/17 ratios Android uses), saved locally and
            applied to the list screens (`fs()` in `AppShell`/`ChatView`/
            `AgentsView`) and every Settings page (`SettingsStyle.text`)
      - [x] Edge-to-edge window (`platform/WindowChrome.ets`,
            `entryability/EntryAbility.ets`, `pages/Index.ets`): the app draws
            under the status and navigation bars with transparent bar colours
            and an icon colour from the saved appearance, and the system avoid
            area lands in `AppStorage` as `topAvoidArea` / `bottomAvoidArea` so
            the shell pads its content. Behaviour reference: Android's
            `enableEdgeToEdge` with a transparent `SystemBarStyle`
            (`AlmaActivity.kt:106`) and iOS's root `ignoresSafeArea`
            (`RootView.swift:79`); the window sequence follows the Livo
            project's proven `setWindowLayoutFullScreen` + transparent bars +
            avoid-area sync (`Livo-Harmony/entry/…/EntryAbility.ets`).
            Device checks still cover split-screen and a rotation changing the
            insets while a page is open
      - [x] Terminal Font (`design/TerminalPrefs.ets` `TerminalFont`: JetBrains
            Mono / Hack / Cascadia Code), Color scheme (`TerminalSchemeStore`
            with Alma light/dark + the 74 generated base46 themes, "Same as
            Computer" following the computer's theme names, contrast-checked
            selection highlight), and Text Size (8..24 pt stepper, `clamped` /
            `pinched` / `stepped` / `fit`), persisted under the same preference
            keys both clients use (`SettingsStore`)
      - [x] Connection log: ring buffer (600 entries) of timestamped lines
            (`core/logging/ConnectionLog.ets`) fed by `Logger` plus the relay,
            direct and thread-socket lanes; the page lists them with
            copy/clear and a Last 10 Minutes / Last Hour / Everything range,
            persisted in preferences
      - [x] Features to Show (`FeaturesPage`, `general.hiddenFeatures`),
            Tool Model / Live translation model (`BackgroundModelPage`),
            Skills (`SkillsPage`, including `skillExtraction.enabled`/`autoSave`),
            Coding Agents (`CodingAgentsPage`: `GET /api/herdr/agents/versions`,
            `POST /api/herdr/agents/update`, polling while busy), Recently
            Deleted (`RecentlyDeletedPage`: `GET /api/trash/threads`, restore,
            delete forever with the 30-day days-left label)
      - [x] Providers detail page (`ProviderDetailPage`): enabled, API key,
            base URL, model list with toggles, Fetch Models, Add Model by hand,
            Test Connection, Delete Provider (`PUT /api/providers/:id`,
            `POST /api/providers/:id/test`, `POST /api/providers/:id/models/fetch`)
      - [x] API surface for the remaining composer/prompts routes: `/api/prompts`,
            `/api/plugins/commands`, `/api/refs/kinds`, `POST /api/prompt/optimize`,
            `/api/update/status|check|download|install`
      - [x] Voice section in Settings (`Read Alma's replies aloud`, `Read with
            the phone's voice`, `Dictation`) backed by `SpeechPrefs`; dictation
            uses Core Speech Kit's `speechRecognizer`, and read-aloud uses the
            mobile clients' host-TTS request with local Core Speech Kit fallback
            (see the Voice bullet above). The older "placeholder row / no
            engine" note no longer applies.
      - [—] Push notifications / notification prefs: remote push is blocked on
            the server (it registers only ios/android, see the Local
            notifications bullet); local notifications work and have no
            preferences screen of their own yet.
      - [—] App icon picker and Visual effects / Chat water toggles: iOS-only
            app surfaces (alternate icons via Apple's mechanism, Metal shaders);
            HarmonyOS has neither equivalent surface nor shader path here, and
            the plan does not invent one.

### Workspace (plan §08) — partial

- [~] The chat header's `Files` entry opens `WorkspaceView.ets`. Its Files
      panel uses the project file tree and relative file routes through the
      active `HostTransport`, as in iOS and Android. It supports folder
      drill-down, refreshing, a persisted hidden-files preference, copying
      plain text, and image previews. The workspace menu's Git Changes
      entry uses workspace status and diff. The earlier Git diff view was verified on the emulator
      (`docs/snapshots/08-workspace-diff.png`). The new Files panel still
      needs verification against a paired host over direct and relay paths.
- [x] The chat's Changes tab reads its file operation history through
      `/api/threads/:id/file-writes`. It groups writes and edits by path and
      shows each operation in order with line counts and numbered diffs.
      The emulator verified that the open diff refreshes on turn completion,
      that Open file goes to the project preview and Back returns to the
      same history, and that paths outside the project have no Open file
      action. On the real Mac over the encrypted relay, a temporary chat
      rendered an initial write, an edit, and a rewrite using the edited
      content as its baseline.
- [x] Workspace model tests cover file trees, preview routes, Git models,
      per-thread write grouping, path boundaries, and line-level diffs.
- [~] Terminal tab (`features/workspace/WorkspaceTerminalView.ets`,
      `core/workspace/TerminalClient.ets`, `TerminalEmulator.ets`,
      `TerminalKeys.ets`), the same port iOS and Android put in
      `WorkspaceSheet` -> `TerminalTabView`. It lists a chat's PTYs
      (`GET /api/terminal/sessions?threadId=`), opens (`POST
      /api/terminal/create`) and closes (`DELETE /api/terminal/:id`) them, and
      mirrors each over `/ws/terminal/<id>`: the scrollback replay then
      `terminal_output`, the server's grid from `terminal_resize` (the phone
      reports the grid it fits, tmux-style shared sizing), and
      `terminal_exit` / `terminal_killed` / `error` as the "Session ended"
      note. `terminal_created` / `terminal_closed` arrive from the shell's
      thread socket as a notice prop (`AppShell.watchNotifications`), as iOS
      routes them through `WorkspaceModel.handleTerminalEvent`. Typing is line
      input: the whole line and its Return go as one `input`, a key bar sends
      Esc / ` / tab / Ctrl-C / arrows (application-cursor aware), and ⌃ arms
      the next character as its xterm control byte. Keystrokes leave in order,
      batched per frame rather than one message per key (Discord: ylorn).
      The tab hides when Features to Show turns Terminal off.
      HarmonyOS has no terminal emulator library, so `TerminalEmulator` is
      the stand-in for SwiftTerm / Termux: cursor motion, erase, insert/delete,
      SGR colours (shared `TerminalStyle` table, painted through the resolved
      `TerminalScheme` in `TerminalRenderRun.fg`/`bg`), scroll region, alternate
      screen and pending wrap. Queries it would answer itself (DSR/DA/colour)
      are never answered, so no second reply reaches the shell.
- [x] 21 cases in `test/workspace/TerminalEmulatorTest.ets` cover the
      emulator, the key table, the socket frames and the session listing.
- [x] On the emulator over the encrypted relay, the real Mac created a PTY,
      replayed its saved output when the workspace was reopened, ran commands
      sent from the line field, and removed the session when closed.
- [ ] Terminal remaining: no bundled Nerd Fonts (`resources/rawfile` is empty), so the grid uses the
      system `monospace` and the Terminal Font setting only feeds Settings;
      pinch-to-size, selection/copy, mouse-wheel reports and the
      per-session swipe-as-wheel are not ported. The line field's ⌃-armed
      character is sent on insert and cleared on the next pass (an input-method
      flush, not the one-shot replace iOS uses), which wants a device check.
- [~] Browser tab streams the workspace browser's JPEG fallback over
      `/ws/iab/<threadId>` and forwards taps, wheel gestures, typing, history
      controls and tab actions. Files can start a static HTML preview and
      open it in the computer's browser. The emulator verified images, remote
      taps, scroll, text, HTML preview, pinch zoom, panning, and the coordinate
      mapping after zoom against an isolated direct host. Recent pages can
      be opened or removed from the address suggestions and survive an app
      restart. On the real encrypted relay, the Mac opened the test page and
      returned its title and tabs. The locked Mac sent no JPEGs over either
      the relay or a local WebSocket. The emulator displayed a timeout and
      offered a retry. Browser WebRTC is ported through its own bundled ArkWeb
      page (`WorkspaceBrowserRTC.ets`, `workspace_browser_rtc.html`): it
      answers the Mac's offer, exchanges ICE, displays the H.264 track and
      sends the same input JSON over the ordered data channel. Page input
      falls back to `/ws/iab` when that channel cannot take a message; failed
      peers retry up to three times and the Mac resumes JPEG frames when RTC
      stops. This follows iOS `Artifacts/BrowserRTC.swift` and
      `BrowserLiveModel.swift`, Android `artifacts/BrowserRTC.kt` and
      `BrowserLiveModel.kt`, and the `/ws/iab` signaling in `electron/iab-live.ts`.
      Browser video and input verification on a real unlocked host remains a
      device item.
- [~] Workspace Screen opens a full-size viewer and returns to the previous
      tab. It receives binary or JSON JPEG frames, acknowledges decoded
      frames, and reconnects when the socket closes or the picture freezes.
      It supports display selection, pointer gestures, scrolling, keyboard
      input and host lock status. Password entry is available on encrypted
      pairings. It now also ports window selection and close, previous-window
      focus, fit-to-phone display with the clients' 2000-point edge cap,
      Larger text / Balanced / More space sizing, five picture-quality presets,
      Mac menu-bar and Dock toggles, privacy-screen control, Linux workspace
      switching and computer lock (`WorkspaceScreenView.ets`, aligned with
      iOS/Android `ScreenLiveModel` and `electron/screen-live.ts`). The emulator
      verified binary frames, acknowledgments, tap coordinates, scrolling,
      text and keys, display switching, lock-state recovery, reconnection and
      socket release against an isolated direct host. The real Mac's encrypted
      relay reported 37 JPEG frame acknowledgments and no capture failures.
      The emulator displayed that Mac's locked status, and the host session
      closed when the phone left. Harmony now also ports the full keyboard
      modifier and shortcut bar, trackpad/mouse mode with local pointer drawing
      and scroll mirroring, first-use gesture help, remote dictation, and touch
      plus physical-controller game controls, following iOS `ScreenFullView`,
      `ScreenPointer`, `ScreenGamePad` and Android `ScreenFullView`,
      `ScreenMouse`, `ScreenGamePad`. The focused view routes controller
      buttons through ArkUI key events and left-stick / D-pad axes through
      `onFocusAxisEvent`, matching both clients' controller maps. Window cards
      now decode and show the
      server's thumbnails and application icons; lightweight window refreshes
      retain those images. The app strip deduplicates by bundle id (or app name),
      sends `focus_window` only for a supported whole-desktop session, and checks
      the refreshed focused window before reporting success. The two-half
      floating window orb is ported in `WorkspaceScreenView.ets`: it follows
      drag position, fades after a pause, and returns to the previous app from
      its lower half. `WorkspaceScreenDock.ets` also ports the laptop dock's
      drag magnification, icon spacing, selection, and selected-app name capsule
      above the dock while dragging, following iOS `ScreenDockApps` and Android
      `DeckApps`. The window picker and app focus path still need device
      verification. Choosing a window keeps its display id on the socket so a
      closed window falls back to that monitor, following Android
      `ScreenLiveModel.choose(window:)` and `screen-live.ts`'s `windowGone`.
      Fit-to-phone keeps the keyboard bar over the picture and retains the
      keyboard-down canvas while the software keyboard is up, matching the
      iOS/Android `ScreenPhoneFit` behavior. Freeze recovery remounts the ArkWeb
      video view through `rtcSurfaceEpoch`, matching the clients' `surfaceEpoch`
      rebuild after PM-370. ArkUI's visible-area callback gates ArkWeb frame
      counting and clears the freeze watch while the RTC layer is offscreen,
      matching the mobile clients' no-surface behavior. ArkWeb still does not
      expose a native video-surface callback confirming the compositor actually
      presented each frame; this surface-health edge needs device verification.
      Screen WebRTC now uses the bundled ArkWeb page for video, audio,
      signaling and input data channels, with the JPEG/WebSocket path as its
      fallback (`WorkspaceScreenRTC.ets`, `workspace_screen_rtc.html`). The
      offer/ICE/answer flow, retry watchdogs, input acknowledgements and freeze
      recovery are ported from both phone clients. Device verification of the
      RTC path remains outstanding; Browser Tab still uses its JPEG/WebSocket
      path as noted above.
- [x] The workspace watcher refreshes the file tree and open previews.
      The emulator verified a live text update, an added file appearing,
      and System Back from a file to its directory and then to the root.
- [ ] Remaining: rendered document previews and file export actions.

### System entries (plan §13) — partial

- [x] `alma://thread/<id>` (Android `AlmaActivity` / iOS `AlmaApp` intent) and
      `alma://compose?text=…` registered in `module.json5` (`viewData` with
      `alma`/`thread`/`compose`), parsed in `platform/DeepLink.ets`
      (`threadLinkId`, `composeLinkText`), held until the host is online and
      consumed once by `AppShell` (`applyPendingLinks`): a thread link opens
      that conversation (`openThreadById`), a compose link opens a new chat
      with its text prefilled in the composer (`initialDraft`, never sent by
      itself). Verified on the emulator: a thread link landed straight in the
      chat, a compose link opened "New chat" with "hi there" in the field.
      4 local cases (`test/pairing/DeepLinkParseTest.ets`, alongside the
      pairing deep link's 4 cases)
- [ ] Not ported: share-extension targets, app shortcuts / widgets, and
      notification actions (the local notifications carry no reply buttons)

### Relay tunnel — what is proven on a real device

- [x] HKDF routing token (`core/relay/RelayCrypto.ets`) is byte-correct: a
      `relay.alma.now` pairing on a HarmonyOS phone shows
      "The host is reachable", which only happens when the relay routes the
      presence probe to the right desktop
- [x] Reachability probe (`core/relay/HostProbe.ets`): `GET /api/health` for a
      plaintext link, `GET …/c/<token>/__alma_presence__` + the
      `x-alma-tunnel-offline` header for a relay link, 8s timeout, unknown-vs-
      offline decided per link kind as both clients do
- [x] ECDH P-256 derives a 32-byte shared secret **on the device**
      (`platform/CryptoProbe.ets`, `[crypto] …` in hilog) — the tunnel's one
      hard requirement. The host unit-test previewer has no crypto modules, so
      this had to be measured on a phone
- [x] AES-256-GCM **on device**: `AES256|GCM|NoPadding` + `GcmParamsSpec` seals
      4 bytes to 20 ciphertext bytes plus a 16-byte tag
- [x] Public key export **on device**: `getEncoded()` gives 91-byte X.509 DER
      whose last 65 bytes are the uncompressed point (`0x04 || X || Y`) — the
      exact `epk` the handshake sends. Verified end to end: the phone's `epk`
      (b64url) imports on the desktop with `importKey('raw', epk)` and derives a
      32-byte ECDH secret
- [x] **Handshake crypto agrees with the desktop, byte for byte**: the phone's
      ECDH shared secret and transcript hash, computed from its own ephemeral
      key against a desktop point whose private key was known, matched what
      Node's WebCrypto derived independently (`SHARED SECRET MATCH: true`,
      `transcript match: true`). This validates the transcript layout, the SPKI
      prefix used to import a peer point, and the HKDF labels
- [x] `ECCKeyUtil.convertPoint` rejected the point (401); not needed — the DER
      tail is the wire form
- [x] The handshake probe that produced those values logged a real shared
      secret and confirm tag to `hilog`; it has been removed. A diagnostic must
      never print key material — compare hashes or lengths instead
- [x] The tunnel code: `E2ESession` (`hi`/`ok` handshake, confirm tags, key
      derivation), `AeadStream` (AES-256-GCM, 1024-frame replay window),
      `InnerFrame` (JSON + binary codec), `RelayClient` (HTTP-over-tunnel and
      the tunneled WebSocket bridge)
- [x] **End-to-end on the HarmonyOS emulator (2026-12-27)**: a real
      `relay.alma.now` `alma://connect?u=…&k=…&e2e=1` deep link → confirm
      dialog → pairing saved → E2E handshake over the relay → 4 threads
      loaded → `/ws/threads` socket opened → a chat's messages rendered
      (tool-call marker, context gauge) → a typed `ping` sent through
      `generate_response` → the row persisted on the desktop with its
      `optimisticId` and the reply streamed back into the chat. This is the
      previously outstanding device run (AES-GCM round trip, handshake against
      the real desktop, a send/stream). Run on the `Pura 90` emulator
      (`127.0.0.1:5555`), because no physical device is attached.

- [x] Device revocation follows iOS: `x-alma-device` on every REST request
      (`features/pairing/DeviceIdentity.ets` + `core/networking/AlmaApi.ets`),
      the id kept in the platform keystore under the same
      `deviceId.<sha256("target|code")[:24]>` alias; a
      `403 {"error":"device_revoked"}` forgets the pairing and the id so
      scanning the code again pairs as a new phone. 8 local cases cover the
      pure SHA-256 key derivation and the 403 test. (Tunneled `/ws/*` bridges
      travel the `wopen` frame, which carries only a path — the same limit
      iOS/Android have; the first REST call after a socket closes sees the
      refusal.)
- [x] Re-pairing supersedes a stale row (Android's repair rule,
      `RepairReplacesPairingTest.kt`): `Pairing.supersedes` +
      `PairingStore.superseded` find an older row for the same relay and
      computer name with a different code; `RelayClient.probeReplaced` dials
      one handshake and only `retireSuperseded` drops the old row when the Mac
      proves the old code was replaced — `PairingReplaced.proof` /
      `isPairingReplaced` verify HMAC-SHA256(old code, "alma-pairing-replaced"
      + nonce), so the relay cannot talk the phone out of a pairing.
      `E2ESession` fails with the same "This computer's pairing code was
      changed. Pair again." text on a verified `pairing-replaced` error, as
      iOS/Android do. `learnHostIdentity` records the host name and id learned
      from `/api/health` on the row. 6 new local cases (SHA-256/HMAC
      against RFC 4231 and the desktop's proof vector, the proof check, the
      supersede rules).

**Divergence that changes behaviour, decided:**

- Device revocation: iOS sends `x-alma-device` on every REST and socket request
  and, on a `403 {"error":"device_revoked"}"`, forgets the pairing
  (`PairingLink.swift:251-271`, `AppModel.swift:453-458`). **Android defines the
  header constant but never sends it.** A HarmonyOS client should follow iOS:
  without it, a host that revokes a phone leaves that phone retrying forever.
- Re-pairing supersedes a stale row: Android retires the old pairing after the
  host proves the code was replaced (`PairingLink.kt:97-100`,
  `AppModel.kt:1354-1385`, test `RepairReplacesPairingTest.kt`); iOS has no
  equivalent. **Porting Android's behaviour**: done in `Pairing.supersedes` /
  `RetireSuperseded` / `PairingReplaced`.

## 2. Thread ledger — the contract every client must satisfy

Reference: `shared/lib/threadStateLedger.ts` (482 lines) and
`shared/lib/threadStateLedger.test.ts` (16 describes, 46 cases). Go, Swift and
Kotlin ports exist; each is held to the same table.

The one invariant everything else follows:

> A snapshot may only remove a message it can prove is outdated — the id is
> tombstoned, or the snapshot came from a server fetch **requested after** that
> message's last live write. Everything else is merge-only, and cache patches
> never touch the message list at all.

- [x] Row identity is the **send**, not the message id: `metadata.optimisticId ?? id`
      (`ChatMessage.sendKey()`, `ChatModels.ets`); the ledger never keys rows by id
- [x] The four ledgers: `liveWrites`, `tombstones`, `pathDropped`,
      `pendingReplacements` (5-minute TTL), bounded at 1000 entries
- [x] Merge precedence: same id → optimisticId claim → depth+role (role must
      match) → same slotId truncate-and-drop → append
- [x] `reconcileSnapshot` recency fence, keeping live slot ids
- [x] Entry fence, `isGenuineEntryFetch`, and the three-way
      `decideSnapshotApplication` before touching the list
- [x] One-shot new-chat handshake per navigation
- [x] Vanish guard (10-minute window) and in-place restore, not append
- [x] Tombstone durability across cache, reconcile and guard
- [x] Fetch sequence numbers so a slow fetch cannot overwrite a newer one
      (`beginFetch`/`applyFetch`), plus `withHeldPrefix` and the path ordering
      helpers (`orderedByPath`, `withLiveIds`, `orderedKeepingExtras`,
      `placedByPath`)
- [x] 26 local cases in `entry/src/test/ledger/ThreadLedgerTest.ets`, all green;
      a deliberately broken recency fence makes exactly one case fail
- [x] Pure-JS `Utf8` and base64url (`core/markdown/Utf8.ets`,
      `RelayCrypto.base64UrlEncode/Decode`) so the tunnel's frame codec and
      token helpers are testable on the host previewer (which ships no
      `util`/`cryptoFramework` modules); 8 local cases for Utf8
- [x] 8 local cases for `InnerFrame` (`entry/src/test/relay/InnerFrameTest.ets`):
      JSON and binary round-trips, bytes as base64url in JSON, UTF-8 text
      payloads, header carry-through, truncated/malformed rejection

Porting order: the ArkTS ledger plus its tests is a **self-contained first
deliverable** — pure logic, no UI, no network — and is the cheapest way to start
satisfying the table above.

## 3. Snapshots

Baseline screenshots taken on the `Pura 90` HarmonyOS emulator (`1320x2856`,
density 560, system language 中文) on 2026-12-27 against a real desktop
(`WuChenjun的MacBook Air`, 4 threads), stored under `harmony-native/docs/snapshots/`:

- [x] `01-pairing.png` — the pairing screen: 88px icon with radius 22, 34 bold
      title, subtitle, 50-high prominent "扫描二维码", plain "粘贴配对链接",
      bottom hint. Matches the geometry and the zh-Hans strings recorded in
      §1.3. The 30px close button is absent on first launch, as on iOS.
- [x] `02-threads.png` — the thread list after the `harmony/d` merge (header
      redrawn 2026-12-27: navigation on one row — Archived / Personal / Agents /
      Settings — and the list's own + New / Refresh on a second, so nothing
      clips on a phone width):
      `Recents` / `Projects` / `GTD` titles, chats grouped by day (`Today` /
      `Yesterday` with the time at the row's end), the favourite star per row,
      the host name and connection state, and `Archived` / `Agents` /
      `Settings` / `+ New` / `Refresh` in the top bar. (The first cut's
      clipped star is gone; the layout tree puts the star at
      `[1166,890][1292,1016]`, inside the 1320px screen.)
- [x] `03-chat.png` — one conversation: title, model button
      (`magpie:jiji/gpt-6.3-astra`), "You" / "Alma" rows, the tool-call marker
      ("Used run_script · output-available"), multi-paragraph reply text,
      `67K · 7%` context gauge, `↻` and `Send` in the composer. The typed
      `ping` was sent through the tunnel and the reply streamed back.
- [x] `04-settings.png` — the Settings root after the `harmony/c` merge:
      `Your Device` (Forget This Device), `Connection` (host, Encryption,
      Paired, Alma on the Computer, Check for Updates), `Features to Show`,
      `Providers` (N models), `Coding Agents`, `Tool model`, `Skills`,
      `Recently Deleted`, `Appearance` (System / Light / Dark), with the
      pushed pages behind the rows (terminal font/scheme, connection log,
      prompts, etc.). The flat skills list of the first cut is gone.
- [x] `05-agents.png` — the herdr Agents home after the `harmony/e` merge:
      `Spaces` / `Needs You First` controls, `Settled` section with the live
      pane (`Tab 1` · `shell · docs`), from `/api/herdr/workspaces` +
      `/ws/herdr?delta=1`.
- [x] `06-agent-chat.png` — one herdr pane's chat (`Tab 1` header, `Chat` /
      `Idle` state, "No conversation yet / Send a message to start.", the
      composer "Message the agent…" + Send).

HarmonyOS-only differences to record next to each screenshot:

- Status bar: the system status bar is 137px tall at the top of a 2856px
  screen; the app's content starts under it. The emulator shows the time and
  battery in the status bar, not in the app.
- Safe areas: the screen has rounded corners and a bottom gesture bar; the app
  uses `expandSafeArea` only on the paste sheet's keyboard edge. No
  `window.setWindowLayoutFullScreen` / immersive mode is set.
- Back gesture: system back (no in-app bar); the chat header and Settings
  header carry their own `‹` button.
- Camera permission dialog: Scan Kit (`@kit.ScanKit`) brings the system
  scanning UI; Alma declares no `CAMERA` permission of its own, so the system
  camera permission prompt belongs to the scanner, not to Alma.
- System language: the pairing screen follows `i18n.System.getSystemLanguage()`
  (`zh*` → Chinese), while the rest of the first cut still uses English copy.

## 4. Delivery order (from the plan)

Pairing → read the thread list → send → streaming reply → reconnect. Then, in
parallel, thread actions, message rendering, agents and settings. Personal home
and Bots & Rooms are tracked below as plan §06. Then platform capability and
weak-network testing. One reviewable behaviour per change, with the source
entry point, automated cases, and on-device evidence.

## Personal page and Bots — plan §06 (2026-12-27)

- [x] `AppShell` thread-list header has a Personal entry beside Agents and
      Settings; Personal opens as its own page and returns to the list.
- [x] The companion card reads `/api/personal` and `/api/bots?all=1`, opens
      Alma's existing DM thread or creates/opens it through `/api/bots/alma/dm`,
      and registers a newly created companion thread with `/api/personal/main`.
- [x] Personal home shows Today rows from `/api/personal/today`, routine rows
      from `/api/cron/jobs` with pause/resume, recent memory rows from
      `/api/memories`, bots and rooms. Bot and room rows open existing host
      threads in `ChatView`; no second chat implementation was added.
- [x] Bots & Rooms directory reads `/api/bots?all=1`, `/api/bots/templates`,
      and `/api/rooms`; adding a template calls `/api/bots/from-template` and
      opens the resulting bot chat. `BotsClient` also exposes bot detail, new
      DM, and safe `/api/bots/pictures/:id` path resolution.
- [x] Wire parsing uses `Record<string, Object>` and defensive `Wire` helpers.
      `PersonalModelsTest.ets` covers 15 bot, template, room, overview, Today,
      routine, memory and avatar cases; registered in `List.test.ets`.
- [x] Personal Routines follows `RoutinesView` on iOS and Android. New opens
      the Alma companion chat, and a scheduled routine opens a sheet with its
      prompt, model, reasoning effort, recent runs, Run now and Delete.
      The emulator verified the sheet against an isolated host, including
      changing effort, running now, pause/resume and confirmed deletion.
- [x] Bot profile editing and avatar pictures follow iOS `BotDetailView` /
      `BotAvatarPickerView` and Android `BotDetailPage`: the Bots directory row
      opens a bot page with shape/expression (12 × 8), custom emoji, photo
      upload (`POST /api/bots/pictures`) and the 12-tint palette; `Save Profile` sends `PUT /api/bots/:id` with the host's
      `Clear*` nulls and `Delete Bot` sends `DELETE /api/bots/:id`.
      `BotAvatarView` resolves the `f:<shape>:<expr>:<id>` token to
      `/api/bots/pictures/:id` and fetches its bytes through the paired
      transport (like `AlmaApi.imageData`), falling back to the letter; the
      home, Bots directory and bot page all draw it. Unit cases in
      `PersonalParityTest.ets` pin the token parsing, picture path and routes;
      the bot page and picture rendering are not device-verified yet.
- [x] About You (`MemoryView.ets`) ports iOS/Android `MemoryView`: total and
      nightly-sleep line (`GET /api/memories/sleep/status`), recent panels,
      kept lines, `All N` list with local filter or semantic search
      (`POST /api/memories/search`) when truncated, edit (`PUT
      /api/memories/:id`) and forget (`DELETE /api/memories/:id`, refetched
      with correction on failure).
- [x] Running Tasks and approvals port iOS `PersonalRunsSheet` /
      `PersonalActivityView` and Android `PersonalRunsView`: `GET
      /api/personal/runs?limit=50` lists approvals (Approve / Decline via
      `POST /api/personal/approvals/:id`), today's spend and running count,
      in-progress and recent runs and followed herdr chats merged newest
      first, a run's detail via `GET /api/personal/runs/:id` (404 = missing)
      with its summary/error/cost and Open chat, and the Rules page (`PUT
      /api/personal/settings` permissions, toggles and notification status).
      Today rows carry their `files` and open them through
      `/api/files-abs-binary` when tapped.
- [x] Bot details follow the iOS and Android Routines section. Each bot loads
      its own jobs, with daily, interval, cron and one-time schedules.
      The editor can target the bot's 1:1 chat or a bound channel, override the
      model and reasoning effort, and run or delete a saved job. Routine rows
      support pause/resume. A 404 hides this section on older hosts. Five
      Hypium cases cover schedule validation, create/update payloads, and
      legacy host handling. The emulator opened the editor against a paired
      host and switched between all four schedule modes.
- [x] Bot details expose “Text you first” where supported. Alma uses the
      personal rule, custom bots patch their own profile, and the routines
      list refreshes after the host updates its check-ins. Removing the
      check-in clears the switch. The emulator verified the custom bot and
      Alma paths against an isolated fixture with delayed scheduler updates.
- [x] Running Tasks → Rules edits the daily model budget. The emulator
      verified that zero saves as a numeric limit and clearing the input saves
      as unlimited through the existing settings endpoint.
- [x] Alma and Bot details open Past Chats in a sheet, using the host's
      personal or bot conversation history. Selecting an old conversation
      opens the ordinary chat route without changing the active bot DM or
      Alma's main thread. Three local cases cover route selection, the older
      host fallback, filtering, titles and the 20-item limit. The emulator
      opened both an Alma and a custom bot history item from an isolated host.
- [x] Create a room from Bots & Rooms or from an enabled bot's detail page.
      The latter preselects that bot. The form uses the selection order for
      the suggested room name, submits enabled member IDs, and opens the
      returned room conversation through the shared chat route. The emulator
      verified the preselection, a second member, and the resulting chat
      against an isolated host. Two local cases cover routing and selection.
- [x] Today date ranges load Today, Yesterday and Earlier from the phone's
      local-day boundaries, and a Today result with a message ID opens that
      message after loading earlier active-path pages. Background sessions have
      a separate list route. Rooms expose member and goal management, bot chat
      bindings, and Bot detail exposes the `SOUL.md` / `USER.md` editor
      (`PersonalHomeView.ets`, `BotDetailView.ets`, `BackgroundSessionsView` in
      `ThreadListView.ets`, `core/networking/BotsClient.ets`).
- [x] On the emulator (2026-12-27): `Personal` in the thread-list header opens
      the personal home against the real host — the Alma companion card, the
      Today / Routines / Bots tabs, Today ("Nothing yet today"), Bots (Alma,
      Planner, Developer, Designer with avatars) and Rooms ("No rooms yet");
      screenshot `docs/snapshots/09-personal.png`.
- [x] On a phone (2026-12-27, `63Q0225B14003448`): the personal home and the
      Bots & Rooms page render against the real host, and the device walk
      found three defects the host previewer could not show, all fixed:
      - the page title sat on the same row as the Today / Routines / Bots
        buttons, so `Bots & Rooms` clipped to `Bots & ...`; the switch is now
        its own row under the title.
      - the avatar letter used the theme's ink, so the Alma companion's own
        `#1f1f23` avatar drew near-black on near-black and stood empty. The
        letter now takes whichever of near-black or near-white contrasts more
        with the tint (`AvatarStyle.luminance`, iOS `BotAvatar.swift:309`'s
        rule), and a deeply tinted avatar gets a rim in dark mode.
      - the composer put the text field and four controls on one row, which
        squeezed the field into a narrow column whose placeholder stacked
        onto three lines. The field now spans its own row with the actions
        below it.
      Verified on the device: the thread list (Bots strip, Recents / Projects /
      GTD, local-day grouping), an empty chat, a real Markdown conversation
      (headings, lists, bold, the `50K · 5%` context gauge), and the long-press
      menu showing `Reply` first on an assistant message (no `Edit`, which
      only a sent user message gets) with the quote strip rendering
      `Replying to Alma` and the original's excerpt above the composer.
      `AvatarStyle.luminance` has a host case pinning the real values.

## 10. Lead and Legion

References: `docs/lead.md`, `docs/legion.md`; Android
`networking/LeadApi.kt`, `networking/LegionApi.kt`, `lead/LeadModels.kt`, and
`legion/LegionModels.kt`; iOS `Lead/LeadModel.swift` and
`Legion/LegionHomeView.swift`.

- [x] Lead list and detail wire models defensively parse goals, states, child
      threads, open questions, and answer options (`core/lead/LeadModels.ets`).
- [x] Lead REST reads and start/stop/answer actions use the documented routes
      (`core/networking/LeadClient.ets`).
- [x] The Agents header opens Lead; leads open their child thread in the shell's
      existing chat view, and pending questions can be answered there
      (`features/agents/AgentsView.ets`, `features/lead/LeadView.ets`,
      `app/AppShell.ets`).
- [x] Legion squads parse members, callsigns, ranks, active operation states,
      and open asks; answer and pause use the Android API routes
      (`core/legion/LegionModels.ets`, `core/networking/LegionClient.ets`).
- [x] The Agents header opens Legion, shows the host's squads and member roster,
      and states plainly when no squads exist (`features/legion/LegionView.ets`).
- [x] Lead goal editing, thread archive/unarchive (with the archived fold),
      thread sorting (Running First / Newest / Oldest / Recently Active), and
      thread cards showing agent · computer · state · age (`POST
      /api/lead/goal`, `POST /api/lead/archive`; `features/lead/LeadView.ets`,
      `core/lead/LeadModels.ets`).
- [x] Hand off… sheet: `GET /api/lead/targets` (agent list, per-computer agent
      probing with `?computer=`, reconciled agent, folder/Advanced, note) then
      `POST /api/lead/handoff`; opens the local Alma target thread or reports
      where the conversation went (`features/lead/LeadHandoffSheet.ets`,
      `core/networking/LeadClient.ets`).
- [x] Lead links parse `ledBy`, `handoffFrom`, `handoffTo`, `pr` and
      `updatedAt` from `GET /api/lead/links`; `LeadDetail`, `LeadTargets`,
      `LeadHandoffTarget`/`Result` and the 404/409 error messages port the
      Android models (`core/lead/LeadModels.ets`, `core/networking/LeadClient.ets`).
- [x] Legion operation view: `GET /api/legion/op` (by `ref` or `op`),
      `GET /api/legion/active`, `POST /api/legion/confirm` (Go/Confirm on the
      briefing), `POST /api/legion/answer` (answer and `dismiss: true` close),
      and `POST /api/legion/pause`; the Legion home lists active operations,
      each operation shows phase/round/cost/budget, the plan's rounds and
      tasks, the board regions, open asks, and members with progress
      (`core/legion/LegionModels.ets`, `core/networking/LegionClient.ets`,
      `features/legion/LegionView.ets`).
- [x] Legion deploy: a squad without an operation opens a task sheet and
      calls `POST /api/legion/deploy` (the new operation and commander ref
      then load from `/api/legion/active`); squads show last task and
      in-operation state (`features/legion/LegionView.ets`).
- [x] 34 local model/derivation/routing cases cover both contracts
      (`entry/src/test/lead/LeadTest.ets`,
      `entry/src/test/legion/LegionTest.ets`, registered in
      `entry/src/test/List.test.ets`).
- [x] Chat-header Lead strip and `Led by` / `Continued from/in` banners read
      `GET /api/lead/links`; target navigation opens local Alma threads, herdr
      panes, or switches to another paired computer through `AppShell.openLeadTarget`.
- [—] Lead `POST /api/lead/spawn` and `/api/lead/send` are wrappers in iOS
      `Networking/LeadAPI.swift` and Android `networking/LeadApi.kt`; neither
      phone UI calls them. Harmony adds no spawn/follow-up surface or wrapper.
- [x] Legion's hex operation map, Go/Confirm, pause/resume, ask answers,
      squad/operation browsing and deployment are implemented in
      `features/legion/LegionView.ets`, matching `ios-native/Alma/Legion/LegionViews.swift`
      and Android `legion/LegionViews.kt`.
- [—] Legion scaffold/roster editing, `POST /api/legion/debrief`, and a
      standalone operation-history screen have no matching iOS or Android phone
      UI. Harmony keeps the operations and controls exposed by the phone apps.
- [x] On the emulator (2026-12-27): the Agents header shows `Boards`, `Lead`
      and `Legion` (wrapped onto a second line with `Spaces` / `Needs You
      First` so nothing clips); the Lead and Legion screens open from there.
      The full paired-computer interaction review remains.
