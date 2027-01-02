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

The add-a-device subtitle follows iOS's "Switch between your devices from the
title of your chats." (`PairingView.swift:27`), since Harmony exposes that
switcher in chat titles and keeps the device list in Settings too. The scan
button uses the 64dp rendered height of Android's `ProminentButton`
(`PairingView.kt:56-68`), whose 50dp content frame includes the bordered style's
vertical padding.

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
      Pinned/Recent/Manual sort backed by `settings.ui.projectThreadSort` and `ui.projectThreadOrder`),
      GTD (`Favorites`, statuses from `metadata.gtdStatus` with live `in_progress` via
      `ThreadGrouping.effectiveGtdStatus`, labels from `/api/thread-labels`); layout switch
      (Recents/Projects/GTD) and sort sheet at the top; per-phone picks persisted under
      `threads.layout`, `threads.sort.projects`, `threads.sort.gtd`, `threads.collapsedProjects`
      (`features/threads/ListPrefs.ets`)
- [x] Row content parity: title, `Working…` when generating, the ChatDays tail, favourite star, archived
      filter (header toggle), row long-press sheet adds Set Status (GTD statuses via `metadata.gtdStatus`)
      The latest phone settings also allow hiding the GTD tab; Harmony filters
      it through `ThreadsLayouts.shown` and falls back to Recents when the
      current tab is hidden.
- [x] Mobile home and launch parity (`app/AppShell.ets`, `features/threads/ThreadListView.ets`,
      `core/threads/ThreadHome.ets`, `ThreadHomeBots.ets`): layout titles, Bots and Rooms strip,
      recents grouped by local date, GTD Archived, Use and Open at Launch preferences, list scroll
      retention, and wide-screen selection. List places follow Android's
      `ListPlaces`: switching Recents / Projects / GTD returns to where that
      layout was left, never above its titles, and a list that sits above them
      stays put (`core/threads/ListPlaces.ets`, `ThreadListView` keeps the first
      visible index). Day grouping, launch choices and list places have host
      test coverage. System back, wide-screen layout and avatar sizing still
      need device verification.
      A herdr startup opens the Agents home and restores the last saved pane
      (`ListPrefs.setLastHerdrPane` / `lastHerdrPaneFor` consumed by
      `AppShell.updateHome`). **Device verification remains** (system back,
      wide-screen layout, avatar sizing); the launch path itself is complete.
- [x] `ThreadGrouping.ets` extended: `ChatListSort` (`core/threads/ChatSort.ets`), `dragOrdered` favorites bit,
      `pinned`, Lead `nested`/`foldLeads`, GTD `effectiveGtdStatus`/`gtdSections`; 20 new local cases
      (`entry/src/test/threads/ThreadGroupingTest.ets`, `ChatDaysTest.ets`, `ChatSortTest.ets`)
- [x] Recently Deleted page (`features/threads/RecentlyDeletedView.ets`): `GET /api/trash/threads`, days-left
      per row, tap asks Restore / Delete Now (second confirm), reachable from the list's foot row
- [x] Order — two separate orders, as both phones keep them:
      the manual order **inside** a project (`ui.projectThreadOrder`) is
      parsed and applied (`ThreadGrouping.dragOrdered`, `ProjectThreadOrder`,
      `api.setProjectThreadOrder`), and the thread action sheet's **Move up /
      Move down** (`AppShell.moveThread`) swaps a chat with its neighbour and
      saves the whole order to the host. The order **of projects** is this
      phone's own once arranged (`core/threads/ProjectOrder.ets`,
      `threads.projectOrder.<pairingId>` in `ListPrefs`): the Projects sort
      sheet opens `features/threads/ProjectOrderView.ets` (drag to arrange,
      "Restore Computer Order" drops the phone's list, the footer says which
      order is in force), and `AppShell` applies the phone's ids over the
      computer's sidebar order on connect. References: iOS
      `Threads/ProjectOrderView.swift`, `AppModel.swift` (`phoneProjectOrder`,
      `orderedProjects`); Android `threads/ProjectOrderView.kt`, `AppModel.kt`.
      6 host cases in `entry/src/test/threads/ProjectOrderTest.ets`.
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
- [x] Chat following, links, and drafts (`features/chat/ChatView.ets`,
      `ChatBrowser.ets`, `ComposerDrafts.ets`): scrolling up pauses following
      and reveals the floating return-to-bottom button. HTTP(S) Markdown links
      open a browser with native floating close and more buttons. The
      floating surfaces fall back to a solid background when blur or motion
      is disabled. Multiline drafts persist by pairing and thread, and a quick
      up / down swipe on an empty field recalls what this chat sent, oldest
      last, without replacing words being written (`core/chat/ComposerHistory.ets`,
      wired in `ChatView.openHistory` / `historyStep` / the send path; the
      stored shape and `composer.history.byChat` key match both phones).
      Holding Send and sliding up opens the quick-phrase arc
      (`core/chat/QuickPhrases.ets`, `QuickPhraseArc`): the six starting
      phrases both phones ship, the stored list (`composer.quickPhrases`) and
      "send right away" (`composer.quickPhrases.sends`); releasing on a row
      fills the field, or sends at once when that switch is on. Geometry
      (dead zone, 44-unit rows, 2× gearing, 34-unit bow) and phrase storage
      are the two phones' values; 11 host cases in
      `test/chat/ComposerHistoryTest.ets` / `QuickPhrasesTest.ets`. The hold
      gesture itself still wants a device check. ArkTS
      Settings › Quick Phrases edits the list in place, adds a phrase up to
      the 8-phrase limit, toggles Send Right Away and restores the defaults
      (`SettingsView.quickPhrasesPage`, route `quick.phrases`; references iOS
      `SettingsView.swift` `QuickPhrasesEditor` and Android
      `settings/SettingsView.kt` `QuickPhrasesEditor`).
      compilation passed. Device checks still cover scroll and keyboard
      interaction, material appearance and the full browser button hit area.
- [x] Reply, quote and edit (`core/chat/MessageReply.ets`,
      `features/chat/ChatView.ets`, `core/networking/ThreadSocket.ets`):
      a right-to-left swipe on a stored, settled message replies
      (`core/chat/SwipeReply.ets`, `SwipeReplyRow`): the bubble follows with
      the same rubber band (1:1 to 52, damped to 68), a reply badge fades in
      on the trailing side, one haptic ticks at the trigger (re-arming only
      after retreat below 44), and the right edge, vertical drags and
      left-to-right back swipes are left alone — values from
      `ios-native/Alma/Chat/SwipeReply.swift` and Android `chat/SwipeReply.kt`.
      A long-press Reply puts a quote strip above the composer and the send
      carries `userMessageMetadata.replyTo`; a quoted passage rides beside it
      as `metadata.cite`. The sent bubble draws the original's first two lines
      with an accent bar and jumps back to it. `Select Text to Quote` opens a
      native text-selection sheet and carries the selected passage as
      `metadata.cite` beside the reply pointer. Editing a sent message takes its
      text into the field and resends as `replaceMessageId` with no optimistic
      id, so the host's `message_added` replaces the row through the ledger's
      slot; the edit keeps the reply the original carried, and a failed edit
      puts its words back in the field still as an edit. 18 host cases in
      `MessageReplyTest` cover the excerpt cap, an optimistic id being
      refused, an edit owning the field, the wire shape, and UTF-16 quote
      selection ranges; 12 cases in `entry/src/test/chat/SwipeReplyTest.ets`
      pin the swipe geometry, eligibility and arm/disarm/release state. Behaviour
      reference: `shared/lib/messageReply.ts`, `ThreadModel.swift:1335`,
      `ThreadModel.kt:1290`. Device checks still cover the selection sheet,
      quote strip, two-line bubble quote, and tap-to-jump while the list has
      scrolled.
- [x] Side Chat (`features/chat/SideChatPage.ets`, `core/chat/SideChat.ets`,
      `core/networking/AlmaApi.ets`, `core/networking/ThreadSocket.ets`) is
      mounted above its parent by `AppShell`; chat and Agent entry points open
      it, first send creates a thread lazily, copied branch messages are
      filtered from Bring Back, the command permission switch persists through
      the host, and the earlier-side-chat picker reopens or deletes a side
      thread. Ask in Side Chat accepts slash commands, message replies and
      selected passages. Bring Back returns a snippet reference to a chat
      composer or the transcript text to an Agent composer. System Back closes
      the overlay before the parent route. This ports iOS
      `Chat/SideChat.swift` / `SideChatPage.swift` / `ThreadModel.swift` and
      Android `chat/SideChat.kt` / `SideChatPage.kt` / `ThreadModel.kt`.
      A Herdr workspace backed by a remote `machine` keeps its side chat on
      the current Alma and carries the remote session reference with its
      context, matching the phones' `sideAsk` machine check; paired Alma
      hosts use their own side-chat service. Real two-computer verification
      remains pending (see postmortem/746).
- [x] Message parts: reasoning text and a tool-call marker render above the
      answer (`ChatMessageDto.reasoning` / `hasTool` / `toolName`)
- [x] GFM tables: `core/markdown/TableParser.ets` (8 local cases) detects a
      header + delimiter + body rows, parses cells and alignment; the splitter
      emits a Table block (2 cases) and the chat view draws a grid
- [~] Mermaid (`features/chat/ChatMermaidView.ets` and local
      `resources/rawfile/chat_mermaid.html` / `chat_mermaid.min.js`): a
      completed `mermaid` fence renders with the byte-for-byte same bundled
      Mermaid script and strict security mode as iOS
      `Markdown/MermaidBlockView.swift` and Android `markdown/MermaidBlock.kt`.
      The user can switch between diagram and source, copy the source with one
      light haptic and the phone clients' top-to-bottom confirmation sweep
      with 4dp rounded bands (reduced to a simple fade when effects are off),
      and open a full-screen pinch-zoomable view. The header's code, diagram,
      copy and copied-state icons use the Android `SymIcons` paths ported as
      tintable Harmony SVGs; copied state uses the phones' green tint and
      1.5-second lifetime. A still-streaming final fence stays code, measured
      heights are cached, and a render error falls back to source. Source view
      is plain monospace because Harmony has no shared code highlighter: iOS
      auto-detects the unknown `mermaid` label and Android routes it through its
      generic C-like fallback. `assembleHap` compiled successfully on
      2026-12-30 as an unsigned build. On 2026-01-02 the signed HAP also built
      and installed on the API 24 emulator; the emulator was reset to the
      pairing screen, so a real paired-chat Mermaid render remains to be
      verified after pairing. Host tests now cover cache keys, invalid and
      sub-pixel size reports, and the 1.5-second copied state in
      `test/chat/MermaidStateTest.ets`.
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
      numbered list under a rule. `[—]` Math is shown as its TeX source under
      a "math" label: this HarmonyOS SDK has no JLaTeXMath / SwiftMath
      equivalent, the repository ships only KaTeX *fonts* (no offline
      JavaScript), and rendering through a remote service would add a network
      dependency neither phone has. This is the same fallback both clients use
      when their renderer cannot parse the math, not an unfinished port.
- [x] Tool call details (`AlmaApi.ets` `ToolCallPart` + `formatToolPayload`,
      5 local cases in `test/markdown/MessagePartsTest.ets`): `ChatMessageDto`
      parses every `dynamic-tool` / `tool-<name>` part into `tools` with
      `toolName`, `state`, `inputText` (input/rawInput, JSON pretty-printed),
      `outputText` (output/result) and `errorText`; `ChatView` draws one
      tap-to-expand card per tool call (name · state, then Input / Output /
      Error panels in monospace), and message events parse through the same
      `ChatMessageDto.from` so live streamed tool parts reach the cards
- [~] MCP tool-result text (`core/chat/McpResult.ets`, called by
      `formatToolPayload`): reads MCP text, media labels, resource links and
      structured fields, with recursively sorted JSON matching iOS, Android
      and desktop. `McpResultTest.ets` pins the 12 shared fixture cases and
      passes with 615/615 Hypium cases. Current-HAP chat-card rendering still
      needs a paired chat; this API 24 emulator has no paired host.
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
- [x] Full-screen chat image viewing (`features/chat/ChatImageViewer.ets`):
      keeps the original bytes for export and annotation, decodes the selected
      page, and preserves the phone clients' zoom, pan, save and share path.
      Animated GIF and WebP use the original bytes cached as a sandbox file and
      loaded by local file URI (API 24 supports these local formats; `image/*`
      data URIs need API 26). Animation is limited to 4 Mi pixels per frame,
      matching Android. APNG remains static like Android; iOS animates APNG.
      References: `ios-native/Alma/Chat/ImageViewer.swift` and
      `android-native/.../chat/ImageViewer.kt`.
- [x] Chat and Workspace `Annotate & Edit`
      (`core/chat/ImageAnnotation.ets`, `features/chat/ChatImageAnnotateView.ets`,
      `ChatImageViewer.ets`): brush, rectangle, ellipse and arrow tools; the
      mobile palette, numbered regions, per-region labels, undo/redo, overall
      note, pinch zoom and pan; flatten at source resolution capped at 2200 px,
      retaining transparency as PNG or encoding JPEG at 0.88. It sends the
      same numbered edit instruction and `alma-image-edit` reminder as iOS and
      Android through the regular chat upload/send path. A Workspace edit hands
      off to its still-mounted chat, closes Workspace after send, and keeps the
      editor available when upload/send fails. References:
      `ios-native/Alma/Chat/ImageAnnotateView.swift` /
      `ImageViewer.swift` and `android-native/.../chat/ImageAnnotateView.kt` /
      `ImageViewer.kt`.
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
- [x] Agent panes (herdr Agents home + one pane's chat) — ported from
      `ios-native/Alma/Agents/` and `android-native/.../agents/`; the
      remaining `[—]` row is a phone-UI absence on both clients, and live
      streams still want device validation:
  - [x] `core/herdr/HerdrModels.ets`: the herdr wire models the two screens read
        (`HerdrInfo`, `HerdrWorkspace` with `folder`/`title`/`shortFolder`,
        `HerdrTab`, `HerdrPane`, `HerdrSnapshot` + `fold`, `AgentStatus` ranks
        and labels, `AgentChatItem`, `HerdrChatPage` / `HerdrChatAnswer`,
        `HerdrChatTurns`, `PromptReceipt`, `HerdrRpcError`), parsed
        defensively with `Record<string, Object>` helpers (`Wire`). Optional
        `agent` presence and normalized optional pane `label` presence survive
        host-scoped Fleet copies, so an explicit empty agent string is not
        mistaken for a missing field in activity, pane ordering or status.
  - [x] `core/herdr/HerdrModel.ets`: snapshot decode, `HerdrSnapshotDelta.apply`
        (the `/ws/herdr?delta=1` delta shape, ports Android's
        `HerdrSnapshotDelta.kt`), `HerdrFeed` (snapshot → snapshot_delta →
        herdr online/offline, `seq` checked so a gap redials for a whole
        snapshot), home ordering `AgentAttention.homeOrder` (Needs You → Pinned
        → Working → Settled; questions before agents that quit before finished
        ones; a busy shell is not "working"), including Swarm nesting: worker
        attention is grouped under the coordinator, worker activity makes that
        coordinator Working, Later un-nests either side, and Done keeps child
        rows under the coordinator; `byWorkspace` grouping,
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
        New Terminal ports the latest phone baseline's `pane.split` flow:
        Split Right and Split Down open a plain shell beside the current pane
        with `target_pane_id`, `direction`, `focus:false` and the pane's folder;
        plain terminals close alone through `/api/herdr/delete` with
        `session_record:false`. The title menus in AgentChatView and the Agents
        home offer the same actions, and old hosts get the phone clients'
        update message. `AgentTerminalsTest.ets` covers the request shapes and
        legacy-host cases. The signed HAP installed and launched on the API 24
        emulator on 2026-01-03; a live paired split/close walkthrough remains a
        host-device item.
      The latest phone baseline's arbitrary-depth agent tree is now ported:
      `core/herdr/AgentKidTree.ets` places every descendant exactly once,
      caps indentation at three phone steps, summarizes finished agents per
      level, keeps the open/needed descendants in sight, and provides folding
      at every level. `AgentsView` renders the tree in the ordinary sections,
      By Workspace, Pinned and Needs You surfaces. Four host cases cover a
      five-deep chain, level folds, finished summaries and missing/cyclic/self
      parents. The API 24 emulator accepted and launched the signed HAP on
      2026-01-03; a live paired-tree walkthrough still needs a host session.
  - [x] Agent chat view (`features/agents/AgentChatView.ets`): one pane's
        messages via `/api/herdr/chat?pane=…&limit=…`, older pages via
        `before=`, a composer sending
        `agent.prompt` (paste fallback `pane.send_text` + Enter when herdr says
        the agent is still starting) and a Stop button (`pane.send_keys` Esc,
        repeated while the pane still reads `working`)
  - [x] Live pane feeds (`core/herdr/PaneFeeds.ets`, `HerdrClient.ets`):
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
  - [~] Terminal screen (`core/herdr/TerminalScreen.ets`,
        `features/agents/TerminalPaneView.ets`, `core/herdr/TerminalReflow.ets`,
        `PaneFeeds` and `HerdrClient.screenRead` / `sendText` / `sendKeys`):
        screen pushes request `patch=1`; incremental frames apply only when
        their `base` matches the current `seq`, stale frames are ignored, and
        malformed or gapped patches fall back to a fresh read. Push cursor
        data comes from top-level `cursor` or `read.cursor`; polling reads
        `read.cursor`. Recent output expands through 500, 2,000, 8,000 and
        20,000 lines; older history is reflowed at the current width while
        preserving scroll position, and returning to the bottom resumes the
        live screen. The original cell is marked before reflow so the cursor
        follows its glyph; Hangul Jamo L/V/T clusters stay together and the
        marker scan skips CSI, OSC, DCS, APC, PM and SOS payloads. Input sends
        the differing grapheme suffix with backspaces, preserves surrounding
        spaces, sends a backspace key when cleared, and maps IME Enter, Esc,
        Ctrl-C, Enter, Tab / Shift-Tab, arrows and supported hardware Ctrl
        combinations through the existing pane API. The screen is a monospace
        scroll view opened from the agent chat header. Source-proven limits:
        there is no Harmony input composition/preedit field to match the
        phones' marked-text gate, grapheme and width rules can differ between
        runtimes, Android's anchored history algorithm is not shared by iOS,
        and Harmony retains its current CR/tab/backspace grid behavior. ArkUI
        `onAxisEvent` starts at API 17: API 15/16 keep native Scroll enabled
        for local history, so mouse-wheel and touchpad scrolling cannot be
        forwarded to the remote terminal as SGR wheel input there. API 17+
        routes wheel input only while the terminal program owns scrolling;
        touchpad axis direction follows Harmony's natural-scrolling setting.
        Text selection uses the visible source in history → paused → live order,
        as iOS `shownText` and Android `feed.shown` do. The changes have not
        been built or device-verified.
  - [x] Agent Dock (`Apps` in an agent chat) has Files, Git, and Terminal.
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
        state. `showOutputs` is wired end to end: `AppShell` passes
        `Feature.shows(hiddenFeatures, Feature.Outputs.id)` into
        `AgentsView.showOutputs`, which passes it to `AgentChatView` and
        `AgentDockView`, and the agent chat's `Apps` menu offers Outputs under
        the same flag. File quoting is ported (see the Agent pane's
        `AgentFileQuote` row). Real-host commit-message generation still
        needs a device check.
  - [x] Pane terminal colours: `TerminalScreen.paint()` resolves each run's
        SGR style through the chosen `TerminalScheme` (default ink/paper,
        explicit background opaque, unset transparent, adjacent runs merged)
        and `TerminalPaneView` draws the painted runs as `Span`s, repainting
        when the scheme, theme or text size changes; 9 local cases in
        `TerminalScreenTest.ets`.
  - [x] Tabs and workspace management: New Tab (a workspace picker when
        several exist), Close Tab (with the same keep-a-shell rule and the
        confirmation both clients use), Rename Tab, Rename Workspace and Close
        Workspace (`AgentsView.chooseNewTabWorkspace` / `createTab` /
        `confirmCloseTab` / `beginRenameTab` / `beginRenameWorkspace` /
        `closeWorkspace`, `HerdrClient.createTab` / `renameTab` /
        `renameWorkspace` / `closeWorkspace` / `closeTab`; behaviour reference
        `ios-native/Alma/Agents/HerdrNewTab.swift`,
        `android-native/.../agents/AgentsModel.kt`)
  - [x] Later, Done, archive and mutes: the tab menu sets Later (one hour /
        this evening / tomorrow) with the phone's fallback for hosts without
        the route, marks Done, archives an agent chat, and mutes or unmutes a
        tab and a workspace; Later and Done fold as their own sections
        (`AgentsView.setLater` / `setDone` / `archiveTab` / `muteTab` /
        `muteWorkspace`, `HerdrClient.setLater` / `setDone` /
        `setTabMuted` / `setWorkspaceMuted`, `LocalHerdrLater`; reference
        `AgentLater.kt`, `AgentArchive.kt`, `HerdrLaterTest.kt`)
  - [x] Chat search: `AgentFind` + `AgentFindBar` find a query in the loaded
        transcript, step through hits with previous/next, reveal the row, and
        page older turns when a hit is not loaded yet; 8 host cases in
        `entry/src/test/herdr/AgentFindTest.ets`, reference
        `ios-native/Alma/Agents/AgentFind.swift` and
        `android-native/.../agents/AgentFind.kt`
  - [x] Archive search: `AgentArchiveView` lists archived chats, filters by
        name locally and asks `POST /api/herdr/archive/search` for what was
        said, with the "only names were searched" notes the clients show
        (`HerdrClient.archivedChats` / `searchArchive` / `reopenArchived` /
        `forgetArchived`)
  - [x] Landed mark: `GET /api/herdr/landed` polled every 20s; a row says
        uncommitted changes / commits ahead / merged into the base
        (`HerdrClient.refreshLanded`, `AgentsView.landedForTab` /
        `landedMark`; reference `AgentPR.swift`'s `LandedMark`)
  - [x] Pull requests: `GET /api/herdr/prs` polled once a minute (and again
        when a chat opens or a merge finishes); a row shows `#N` tinted by
        state and checks, and its menu offers Open Pull Request, Fix CI (a
        prompt to the pane's agent, `HerdrClient.fixCIPrompt`) and Merge
        Pull Request with a confirmation naming the title and
        `branch → base` (`HerdrModels.HerdrPR`, `HerdrClient.prForTab` /
        `mergePR`, `AgentsView.prBadge` / `beginMerge` / `confirmMerge`;
        behaviour reference `ios-native/Alma/Agents/AgentPR.swift` and
        `android-native/.../agents/AgentPR.kt`)
  - [x] Recaps: `GET`/`POST /api/herdr/recap` read the session's recaps and
        ask for one when an idle chat opens, throttled to one ask per pane a
        minute and one in flight; each recap draws under the item it follows
        without entering the transcript (its id is `recap:<id>`), and a
        session change drops recaps of the old one
        (`HerdrModels.HerdrRecap` / `HerdrRecapAnswer` / `HerdrRecaps` /
        `HerdrRecapThrottle`, `HerdrClient.recaps` / `makeRecap`,
        `AgentChatView.loadRecaps` / `takeRecaps` / `publishChat`;
        reference `ios-native/Alma/Agents/AgentRecap.swift` and
        `android-native/.../agents/AgentRecap.kt`). 14 host cases in
        `entry/src/test/herdr/HerdrPrRecapTest.ets`.
  - [x] Agent composer attachments: the composer's paperclip offers a photo
        or a file (`ImagePicker` / `ChatFilePicker`), each uploads through
        `POST /api/herdr/upload` (`HerdrClient.uploadBytes` / `uploadFile`) and
        is shown as a removable chip while it uploads or fails. Sending
        prefixes the host paths (quoted when they contain a space) before the
        typed words, exactly as iOS `AgentPaneView` and Android
        `AgentPaneView.kt` do. A named file is sent as
        `application/octet-stream`; a 415 from an older host becomes "Update
        Alma on your computer to send files.", and a file over 8 MiB is
        appended in parts (a host that saves each part separately stops with
        "Update Alma on your computer to send videos."). 6 host cases in
        `entry/src/test/herdr/HerdrUploadTest.ets`.
  - [x] File quote / reference / mention (`core/herdr/AgentFileQuote.ets`):
        the Dock's file preview offers "Add to Chat"; a whole-file mention
        appends `@path` to the draft, a reference becomes a `path:line` tile
        beside the composer's files, and a passage quote rides over the message
        as `> passage` plus `— path:start-end` (`AgentFileQuote.place` /
        `tileName` / `quoteText` / `mentioning` / `linesOf`). Ported from iOS
        `Agents/AgentQuote.swift` (`AgentFileQuote`, `FileQuoteSheet.swift`) and
        Android `agents/AgentQuote.kt` / `AgentFileQuoteSheet.kt`. 5 host cases
        in `entry/src/test/herdr/AgentFileQuoteTest.ets`.
  - [—] Not ported, because neither phone draws it: the rail (a desktop-width
        sidebar layout with the page's own chrome; the phone home keeps its
        inline Spaces switcher) and tab groups (`GET`/`PUT /api/herdr/groups`;
        iOS `AgentsModel.swift:2071/2132` and Android `AgentsModel.kt:1900/1948`
        keep the model but no phone screen renders it). The desktop's own
        `desktop-native/internal/herdr/groups.go` owns that surface.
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
      Screenshot `docs/snapshots/07-boards.png`. A card with a live chat opens
      it from the card sheet (`BoardsView.openChat` → `AgentsView.setOpenPane`,
      gated by `BoardCard.hasLiveChat` — the pane exists and is not `gone`),
      matching iOS `BoardsView.swift` "Open Chat" and Android
      `Agents/BoardsView.kt`. The board page refreshes every 15 s
      (`refreshVisible`) and immediately when the shell's `board_changed`
      revision changes (`BoardsView.revision`), so it no longer needs a
      re-open.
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
- [~] Voice — dictation, read-aloud, and voice notes: Settings → Voice Input
      offers Alma, System, Paraformer, SenseVoice, FireRedASR and Doubao, as on
      both phones. System opens Core Speech Kit `speechRecognizer`. Alma shows
      system words live and re-reads the capture with SenseVoice when its model
      is installed and the phone has at least 5 GiB of physical memory, matching
      iOS `ScreenDictation.swift:330-335` and Android `AlmaDictation.kt:64-75`.
      Harmony reads `hidebug.getSystemMemInfo().totalMem` in KB and caches this
      device-level gate; explicit local engine choices are not gated by it.
      When SenseVoice is missing, Alma starts its download in the background;
      if the system recognizer is unavailable, Alma uses an installed
      SenseVoice model or reports that it is downloading. Paraformer,
      SenseVoice and FireRedASR run through the bundled sherpa-onnx 2.0.4 OHPM
      package, with punctuation models for Paraformer and FireRedASR. Each
      dictation owns one recognizer worker, terminated on finish, cancel or
      error. `EntryAbility.onMemoryLevel` forwards low/critical pressure to
      `LocalASRMemory.releaseIdle`; this is empty because Harmony has no idle
      recognizer cache, while active worker models are released with their
      sessions. Doubao mirrors both phone clients' v3 WebSocket headers,
      setup/audio/last frames, JSON/gzip replies, 16 kHz mono PCM capture and
      6400-byte packets. Its API Key or App ID / Access Token stays in Asset
      Store, and Test Connection sends the same setup request without opening
      the microphone. Chat dictation and remote Screen dictation use the
      selected engine and wait for settled text on stop/send; cancellation
      closes the session immediately. Device-level microphone, model download /
      inference and Doubao WebSocket checks remain pending. A message's long-press
      menu has Read aloud / Stop reading, and `SpeechPrefs.readReplies` reads
      the last Alma reply when a turn completes. Completed Agents assistant
      rows also have Read aloud / Stop reading, backed by the same `SpeechReader`
      and host/phone voice choice as chat. `SpeechText` ports Android/iOS
      `SpeechText.spoken` / `sentences` / `chunks` / `language` (markdown
      stripped, sentence split that keeps "3.14", Han/Latin chunk limits,
      punctuation-only pieces riding the prior sentence) with 10 local cases
      (`entry/src/test/speech/SpeechTextTest.ets`). The engine calls are guarded:
      a device without the speech service says so instead of throwing. Voice
      input supports the mobile Composer's 250 ms hold start, 500 ms minimum,
      slide cancel, and Edit / Polish / Send release paths. Release aiming
      uses measured Cancel / Edit / Polish frames, iOS's 44-point minimum
      target plus 8-point slop, nearest-target tie-breaking, and the measured
      recorder surface as the bounds for the ellipse exception to slide
      cancel. Harmony checks the 500 ms minimum before Edit / Polish, matching
      iOS; Android checks those button aims first. Harmony and Android start
      that duration at capture activation, while iOS counts from touch-down.
      Polish calls
      `POST /api/dictation/polish` with the mobile 20-second fallback. A
      personal chat with no typed text or other attachment sends the recording
      with its transcript, while other holds send the transcript as text. This
      follows iOS's personal-chat recording gate; Android permits a voice
      message in any chat when the text and attachment field is empty.
      notes capture 16 kHz mono PCM while the recognizer consumes the same
      frames. `libvoice_note_encoder.so` encodes AAC-LC/M4A at 32 kbps when
      Harmony exposes the encoder path; when it is unavailable, the recorder
      writes a WAV fallback and sends it as `audio/wav` (iOS records 24 kHz
      mono AAC/M4A at 32 kbps; Android records 16 kHz mono AAC-LC/M4A at 32
      kbps). The Harmony built-in recognizer
      prefers `i18n.System`'s system locale (normalizing `_` to `-`) and falls
      back to the caller's chat language if locale lookup fails or is empty;
      iOS tries preferred languages and the current locale before `en-US`,
      while Android `AlmaPipe` uses `Locale.getDefault()`. Voice notes show a
      live waveform and elapsed time,
      allow preview/cancel,
      upload through the paired `AlmaApi`, retry dropped-tunnel uploads after
      500 ms and 2 s with the same optimistic id and local recording held by
      the durable outbox, and render playable capsules with waveform seek. A
      first send is written under its draft scope before
      the lazy thread is created, then moved to the thread scope with the same
      optimistic id and local WAV path.
      `VoiceNoteTest` covers
      metadata/waveform/outbox encoding. The visible Settings → Voice toggles
      (`Read Alma's replies aloud`, `Read with the phone's voice`) match the
      phone clients. There is no separate Dictation toggle on iOS, Android or
      Harmony has no separate dictation gate, matching the phone clients.
      Voice Input stores the
      `dictation.engine` choice locally and includes the Doubao credential
      fields and connection test. Only the desktop's own
      TTS voice (`POST /api/tts/generate`) remains a desktop service rather
      than a phone voice engine.
- [x] `ChatMessageDto.sendKey()` — the row identity across the
      optimistic → server swap (postmortem/364) — and the chat `ForEach` now
      keys rows by it instead of the raw id (`ChatView.ets`).
- [x] Foreground local chat notifications (`platform/Notifications.ets`,
      `AppShell.watchNotifications`): a reply that finishes while its chat is
      not on screen publishes a tied-to-the-chat notification
      (`notificationManager.publish`, `NOTIFICATION_CONTENT_BASIC_TEXT`,
      clamped title/body, one collapse id per kind + thread). The
      `generation_error` event does not create a second notification, matching
      Android's `PushNotifications.noteGenerating`; reset broadcasts are not a
      finished turn per postmortem/012. 5 local cases cover copy rules and ids
      (`test/platform/NotificationsTest.ets`).
- [~] Remote push: `platform/HarmonyPush.ets` refreshes and watches the Push
      Kit token, `AppShell.ets` registers it with each connected paired host
      using the same device identity and notification preferences as iOS and
      Android, and notification taps route to their chat or Herdr pane. When
      forgetting the active host, the shell sends `DELETE
      /api/mobile/push-devices/<token>` to that host before local removal;
      forgetting a non-active host does not send a DELETE, matching iOS and
      Android. Huawei Push Kit `receiveMessage('DEFAULT')` is registered at
      ability start; the API is available from 5.0.2/API 14, so API 24 can
      express it. With relay `foregroundShow: false`, the callback's
      `PushPayload.data.notification.clickAction.data` is parsed by the shell.
      The expected tap data adds only small `urgent` and `digest` strings
      (no screen snapshot); that host payload support is local work outside
      this Harmony-only branch. The foreground path
      handles a digest first as a non-urgent summary, then agent pushes, reply
      completion/unread state, Legion pushes and ordinary visible-thread
      suppression, matching Android `PushNotifications.postRemote`. It
      republishes an allowed alert with the relay's title/body and remote
      quiet flag, applies the phone's `all` / `needs` / `off` and sound choices
      without applying local batching a second time. The urgency bit follows
      Android's on-device gate (a Legion ask; the server's delivery gate also
      counts briefs), and an agent is suppressed only when its same host-scoped
      pane is visible. Completed agent pushes while Harmony is foregrounded
      are quiet in the shade, matching both phones. Legion questions and
      digests remain visible above the matching conversation; ordinary Legion
      pushes and other chat pushes are suppressed on that visible page. Reply
      state is updated for the active host and stored in the peer host's New
      Replies scope. Foreground re-emission does not require a currently
      selected host; when a reply resolves to a peer, its unread state stays in
      that host's scope. Replacement digest summaries may alert again under
      their own collapse id, matching Android's digest notification tag. The
      local notification's primary Want carries the same
      host, pane, mesh, Legion, lead and computer route fields into
      `DeepLink.acceptRemotePush`; its tap only routes. A completed agent has a
      separate Reply action.
      For a blocked agent, Harmony click data carries the `herdr.blocked`
      category and full `screen` snapshot when the serialized data fits within
      900 bytes. The foreground re-emission can then show Allow/Deny only when
      `AgentNotificationPrompt.canAnswer(screen)` succeeds; the action handler
      re-reads the live pane and compares its current prompt with that exact
      snapshot before sending keys (postmortem/653). If the snapshot exceeds
      the budget, it is omitted and the foreground notice has no Allow/Deny
      actions. The background Push Kit system notification still has only its
      primary route-opening tap; Huawei relay payloads do not define remote
      Allow/Deny buttons. `AgentNotificationPrompt.ets` now follows the
      mobile notification path for sequential numbered choices, wrapped
      numbered and bare labels, cursor-marked bare lists, paired bare-list
      details, Grok hotkey choices, AgY approval and OMP approval including
      `Remember`; OMP switch sheets are recognized and excluded from answer
      actions. It compares parsed question/options; `sameAsk` compares extracted
      AgY/OMP commands when both are available, otherwise it uses the same
      `aboveChoices` context suffix check as the phones, so a cursor move or
      unrelated screen change does not invalidate an answer. The remaining
      model difference is that iOS and Android's structured
      `PendingPrompt.Context` carries title, detail, notes and command from the
      terminal/transcript; Harmony's notification-only prompt stores parsed
      question/options and a command when available, without that full context.
      Allow/Deny label
      matching and staged key handling follow the phones: `Yes` on row one or
      exact `Approve` / `Approve Once`; `No`-prefixed or `Deny` for the deny
      action. AgY's Deny maps to several staged keys without a cursor, so both
      phones withhold notification actions for that panel; Harmony does the
      same. The Harmony client sends Harmony tokens to the host registration
      API, but the host API and relay Push Kit V3 sender are local work
      outside `harmony-native/` and are not part of this branch. Device
      delivery still needs that host and relay work, the deployed relay's
      AppGallery Connect service-account secrets, and a signed-device
      end-to-end check; those credentials were not read and no device
      verification was run. Tap data carries the same pane, mesh, Legion
      operation and question identifiers as the mobile clients. An agent tap
      resolves a listed mesh copy when available; a Legion tap opens the active
      operation and its asks in the Legion view. A tap never runs Allow, Deny
      or Reply; Reply is a separate action only on a completed agent alert.
      Local socket notifications remain available while Alma is connected.
- [~] Agents status notification (`core/herdr/AgentActivityState.ets`,
      `platform/Notifications.ets`, `app/AppShell.ets`) derives the same first
      blocked/working pane, counts, three-row summary, ongoing/non-removable
      active card, pane tap, and 15-minute done card as iOS
      `AgentsActivity.swift` and Android `app/AgentsOngoing.kt`. Each listed
      row keeps its blocked/working status. The first snapshot after each
      connection resets the card baseline and clears a stale card when idle;
      returning to the foreground forces a fresh full snapshot. Herdr offline
      cancels the card immediately, and a closed socket cancels it after a
      five-second reconnect grace period. Harmony now connects the foreground
      status card to Live View Kit's `startLiveView` / `updateLiveView` /
      `stopLiveView` lifecycle APIs and text content fields. This path uses the
      `PROGRESS` scenario and is runtime-gated to API 26+, where Huawei lists
      its progress sub-scenarios; API 24 devices keep the ordinary ongoing
      notification. Live View Kit also requires the app-level switch and AGC
      authorization for the scenario. The checked-in project configuration and
      local signing profile do not establish that authorization, and no signed
      device check has verified it. A disabled Live View or a rejected start
      (including error 1003500005, missing scenario authorization) falls back
      to the ordinary ongoing notification. The optional
      `ExtensionType.EXTENSION_TYPE_PROGRESS` progress ring also starts at API
      26 and is not used here; the card content remains status, counts and
      text. The separate Notification Kit `NotificationSystemLiveViewContent`
      also starts at API 11, but third-party apps cannot create that
      notification directly; they can publish a same-ID update only after the
      system proxy creates it. Huawei documents
      Push Kit Live View creation and updates for a restricted set of Live View
      scenarios. Alma's foreground local Live View has no remote Push Kit Live
      View integration, so it does not receive ActivityKit-style remote
      live-card updates. (Sources:
      `build-profile.json5`; `platform/HarmonyPush.ets` and `app/AppShell.ets`;
      Huawei [Live View Kit API](https://developer.huawei.com/consumer/en/doc/harmonyos-references/liveview-liveviewmanager),
      [Notification Kit content API](https://developer.huawei.com/consumer/en/doc/harmonyos-references/js-apis-inner-notification-notificationcontent),
      and [Live View Kit guide](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/liveview-introduction).)
      Unlike Android's `dataSync` foreground service (capped at one hour),
      Harmony does not keep the Herdr socket alive in background; `EntryAbility`
      records backgrounding and `module.json5` does not request
      `ohos.permission.KEEP_BACKGROUND_RUNNING`. Huawei's
      `backgroundTaskManager.startBackgroundRunning` continuous tasks are
      checked against their declared use: `DATA_TRANSFER` needs real transfer
      progress and is canceled if it goes more than 10 minutes without a
      progress update, `MULTI_DEVICE_CONNECTION`
      is for active Harmony distributed-service connections/casting, and
      `TASK_KEEPING` on general devices needs system ACL authorization. Keeping
      Alma's WebSocket to a paired Mac open is not one of those task types, so
      claiming one just to keep the socket alive would not be a valid port.
      The card can therefore go stale while the app is suspended and is
      refreshed on resume. Background continuation remains unported; device
      validation remains outstanding.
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
- [x] Appearance and settings surfaces — the settings surfaces and the phone's
      own appearance are ported; the two `[—]` rows below are platform or
      server limits, not missing phone behaviour. Device checks still cover
      split-screen, rotation and material appearance:
      - [x] Settings root is a categorized list (`SettingsPage` in-view nav,
            matching Android's `SettingsView.kt` and iOS's `SettingsView.swift`):
            Your Device / Your Devices, Connection, Connection route / Local
            Wi-Fi notice, Notifications, Personal Bots & Rooms, Use / Open at
            Launch / Games hint, Features to Show, Providers, Coding Agents,
            Tool Model, Quota Left, Usage, Shared Web Pages, Chat Order,
            Lead/chat folding, Appearance (Theme, Text Size, Visual
            effects, Chat water, Theme on Computer), Language, Live
            Translation, Terminal (Font, Color scheme, Text Size, Line input),
            Advanced (Quick Phrases, Skills, Natural scrolling, Fit to phone
            screen, Display size), Voice, and About. The root title
            bar is 58vp high with explicit vertical centering (top 18 / bottom
            15), matching the Android inline nav bar. The App Icon picker is
            still blocked by the API 24 toolchain; no local-only selector is
            exposed because it cannot switch the launcher icon.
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
      - [x] New phone-owned feature switches: `voiceInput` hides the chat
            composer microphones, empty-field hold-to-talk, and launcher voice
            shortcut; `gtd` removes the GTD layout tab and moves a saved GTD
            selection back to Recents. Host cases are in
            `test/settings/AppSettingsTest.ets` and
            `test/threads/ChatSortTest.ets`. The signed HAP built, installed,
            and launched on the API 24 emulator on 2026-01-02.
      - [—] Smart layout is not ported. The latest phone feature switch also
            controls a Smart classification tab, but Harmony has no smart
            category API/model or UI flow; leaving the tab out avoids a
            placeholder and the feature cannot be honestly toggled until the
            client gets that backend contract.
      - [x] `Quota Left` is part of the Lists feature group and its Settings
            entry follows `general.hiddenFeatures.quota`, matching
            `ios-native/Alma/Settings/Features.swift` and
            `android-native/.../settings/Features.kt`.
      - [x] Games hint and Lead preferences: Harmony persists the local
            `agentGames.hintOff` choice. `core/herdr/AgentGames.ets` and
            `features/agents/AgentChatView.ets` port the four game keys,
            titles, symbols, hint text, shared `agentGames.hintSnoozedUntil`
            key, one-day snooze, 20-second delay, and the source clients'
            stale-turn / clock-skew bounds. The working-bar prompt and four
            game surfaces are wired through `AgentGamesPanel.ets`,
            `AgentGameWebView.ets` and `AgentFirewoodWebView.ets`, matching iOS
            `BubbleWrap.swift` / `AgentPaneView.swift` and Android
            `AgentGames.kt` / `AgentPaneView.kt`. Harmony also reads/writes the
            same host keys for `ui.foldLeadThreads`,
            `ui.showLeadChildrenInUnread`, as iOS `SettingsView.swift` and
            Android `SettingsView.kt`. Lead child folding applies to visible
            Harmony thread rows with per-Lead chevrons.
            `core/threads/NewReplies.ets` ports Android
            `threads/NewReplies.kt`: per-host persistence, generating snapshot
            baselines, socket-gap reset, read-at reconciliation, `thread_read`,
            opening / marking a chat read, and unread row marks; the same
            setting suppresses and prunes Lead children.
      - [~] Chat activity folding (`core/chat/ActivityFolding.ets`,
            `core/chat/ToolGroupSummaries.ets`, `ChatView`): ports iOS
            `ActivityFolding.swift` / `ActivitySegment.swift` / `TurnFold.swift`
            and Android `ToolExpand.kt` / `ActivitySegment.kt` / `TurnFold.kt`.
            Indexed reasoning, tools, text, completion results, and files retain
            wire order; older DTOs without indexed activity items use the same
            synthetic ordering for display and settled-group summary requests.
            Activity runs keep the source clients' phase grouping. The
            `compactedPartsBefore` boundary is read from the DTO and splits
            the indexed activity at the same point as iOS / Android
            `CompactionInline.cut`; a zero or missing cut opens the reply.
            Fold thinking and `auto` / `always` / `never` defaults,
            approval-forced open state, and per-turn fold / expand. The shared
            live treatment is limited to the last activity group in a
            streaming assistant row; earlier groups stay held open but show
            their settled labels. Bot-authored replies read
            `metadata.botAuthor`; activity thinking stays folded while live,
            and turn-fold segments receive `live=false`, matching iOS
            `MessageRow.swift` / `TurnFold.swift` and Android `MessageRow.kt`.
            Live phase labels use `ActivitySummaryText.shimmerText()` on API
            20+, matching iOS `ActivitySegment.swift` and Android
            `ActivitySegment.kt`. The Herdr subagent transcript applies iOS's
            `readOnly` default (`always` becomes `auto`) while preserving an
            explicit per-group choice; Android's Herdr sheet keeps its normal
            tool-expansion default. The shared
            Herdr step groups and their individual thought text use the same
            280 ms snappy spring as iOS `Motion.snappy` and Android
            `Motion.spring(0.28, 1.0)`, with a rotating disclosure chevron;
            Visual Effects and Reduce Motion make the transition immediate.
            For ordinary-chat defaults, Harmony
            follows iOS `opensRun` for thought-only runs, while Android's
            `FoldDefaults.opens` uses the live-thought rule before checking
            `always` / `never`. Harmony's thought-phase folding rule follows
            Android (`always`, non-thought-only segments); iOS folds thoughts
            more broadly when Fold thinking is enabled. The shared
            `ToolGroupSummaryStore` uses the same canonical keys, localized
            cache, settled-group batch requests, pending polling, and Herdr /
            thread summary events; Alma chat and the Herdr pane show resolved
            summaries with the source clients' fallback labels. The ordinary-chat
            DTO carries `metadata.personal` key presence, including an
            explicit JSON `null`, as the assistant `isPostedWhole` marker and
            excludes it from live activity and final-block motion, matching
            iOS `MessageRow.swift` / `CompactionInline.swift` and Android
            `MessageRow.kt` / `CompactionInline.kt`. This port's runtime
            validation remains pending. Six host cases in
            `test/chat/ActivityFoldingTest.ets` cover phase ordering and wire
            order, all three fold defaults, Fold thinking, approval-forced
            open state, explicit per-segment choices, and fold-all visibility.
            subagent list and transcript detail are ported in
            `core/chat/ChatSubagents.ets` and `features/chat/ChatSubagentSheet.ets`:
            `Task` / `Agent` cards open their detail, the header lists calls
            newest first, background task status polls while the list is open,
            and detail reads the live snapshot before falling back to the
            stored `parentToolCallId` transcript. Prompt, result, error, and
            interrupted/stopped resume behavior follow iOS
            `Chat/SubagentViews.swift` and Android `chat/SubagentViews.kt`.
            Herdr's Output dock remains separate and fetches subagent items for
            change attribution only; it does not use the ordinary-chat sheet.
            Transcript file parts use the ordinary chat's media behavior:
            image parts load over `AlmaApi.imageData` through `RemoteImage` and
            open in `ChatImageViewer`; MP4/M4V/MOV clips use the full-screen
            native video view, and other linked files are copied to app cache
            and handed to the system file viewer. Inline Markdown links and
            bare HTTP(S) URLs open in `ChatBrowser` when WebView is available,
            or the system browser otherwise. These paths follow iOS
            `MessageRow.swift` / `ChatFileParts.swift` and Android
            `MessageRow.kt` / `ChatFileParts.kt`; transcript image browsing is
            scoped to the selected subagent reply. Device and Harmony SDK build
            verification remain pending.
      - [x] Providers detail page (`ProviderDetailPage`): enabled, API key,
            base URL, model list with toggles, Fetch Models, Add Model by hand,
            Test Connection, Delete Provider (`PUT /api/providers/:id`,
            `POST /api/providers/:id/test`, `POST /api/providers/:id/models/fetch`)
      - [x] API surface for the remaining composer/prompts routes: `/api/prompts`,
            `/api/plugins/commands`, `/api/refs/kinds`, `POST /api/prompt/optimize`,
            `/api/update/status|check|download|install`
      - [x] Voice section in Settings (`Read Alma's replies aloud`, `Read with
            the phone's voice`) backed by `SpeechPrefs`; there is no separate
            Dictation toggle on either phone or Harmony. The Voice Input page
            selects System or Doubao, and the selected recognizer serves chat
            dictation, Screen dictation and the PCM already captured for voice
            notes (see the
            Voice bullet above). Not ported: the desktop's own TTS voice.
            Voice notes are ported:
            `core/chat/VoiceNote.ets` + `platform/VoiceNoteRecorder.ets` /
            `VoiceNoteMedia.ets` record, preview, upload and render a capsule
            in the composer (`ChatView` `pendingVoice` / `VoiceCapsule`). The
            upload retries tunnel drops up to three attempts with 500 ms / 2 s
            waits, matching iOS `Chat/ThreadModel.swift` and Android
            `chat/ThreadModel.kt`. `SendOutbox.ets` and `ChatOutboxStore.ets`
            persist the optimistic send id and local recording before the
            composer clears, then retain the uploaded URL under that same id;
            a restored send keeps the file until the host acknowledges it.
            All host/thread scopes share one indexed file, so draft-to-thread
            rekeying commits as one atomic file replacement like the phones'
            single preference-map rename. Existing per-scope files are read
            and migrated on first open.
            `VoiceNoteMedia.ets` copies the uploaded recording into the URL
            cache before that acknowledgment cleanup, matching the phones'
            playback seed behavior.
      - [x] Notifications settings: `NotifyPrefs.ets` stores the phone's
            All / Only when needed / Off level, sound, and 0 / 5 / 15 / 60
            minute cadence. `SettingsView.ets` exposes them when notification
            permission is enabled, and `Notifications.ets` applies the same
            local chat gate as Android's `NotifyGate`; the foreground Herdr
            notification uses it too. Quiet requests set the API 23+
            `notificationFlags.soundEnabled = TYPE_CLOSE`, matching iOS's
            omitted APNs sound and Android's `.setSilent(true)` sound
            suppression. Lead child mute / needs-you preferences
            still sync to the host. Remote Push Kit delivery is covered by the
            partial item above; the Agents status card remains foreground-only
            (see above).
      - [~] App icon picker: iOS `Settings/AppIconSettings.swift` uses
            `UIApplication` alternate icons; Android
            `settings/AppIconSettings.kt` switches launcher aliases through
            `app/AppIconManager.kt`. Harmony's
            `bundleManager.setAlternateIcon` / `getAlternateIcons` and the
            `app.json5` `alternateIcons` declaration all start at API 26.0.0
            and require the Stage model (this project is Stage). Huawei's
            DevEco 26.0.0 release supports API 26.0.0; this checkout is pinned
            to DevEco 6.1.1 / API 24 (`targetSdkVersion` 6.1.1(24),
            `modelVersion` 6.1.1). `AppScope/app.json5` declares only
            `$media:app_icon`, and Harmony has no alternate launcher artwork
            staged yet. The Default, Colorful and Dark display art exists in
            iOS `Assets.xcassets` and Android `drawable-nodpi`; stage those
            existing assets after the project moves to an API 26 SDK and the
            build confirms the manifest/API surface. The local-only Harmony
            selector was removed because it changed its stored label without
            changing the launcher icon. No Harmony picker or runtime-switch
            implementation is present at this SDK pin.
      - [~] Visual effects / Chat water (`SettingsStore.ets`, `SettingsView.ets`,
            `core/chat/TouchRipple.ets`, `features/chat/SendRipple.ets`,
            `features/chat/TouchRippleOverlay.ets`, `ChatView.ets`,
            `AgentChatView.ets`):
            keys and defaults match iOS/Android (`chat.water` on by default,
            `chat.waterEffect` off). Visual effects gates the existing glass,
            transitions, scroll motion, and the translucent composer fill and
            blur in both chat views (`ChatView.composerFill` /
            `composerBlur`; `AgentChatView.composerFill` / `composerBlur`).
            Harmony also reads the system Reduce Motion setting through
            `AccessibilityKit` and observes changes; it disables the press
            scale on shared icon / prominent buttons and gates glass and chat
            ripple effects. The active subagent face loop also starts and
            stops as the shared effects gate changes
            (`features/agents/AgentSubagentSheet.ets`), and uses the phone
            clients' `phase * 4.3` expression offset. The face's lift, stretch,
            and tilt pose follows Android `SubagentFace`; the additional
            perspective turn follows iOS `SubagentFace`'s keyframe values and
            durations. The face's Y turn is nested inside its Z tilt to retain
            iOS modifier order; ArkUI takes camera distance while iOS takes a
            relative vanishing point, so the projection uses a size-based
            conversion rather than a documented 1:1 value. The blocked
            status dot in the Agents home also pulses a gated 1.6 s ring
            (`features/agents/AgentsView.ets`), matching iOS `AgentStatusDot`;
            Harmony animates `pulseScale` / `pulseOpacity` with ArkUI's 1.6 s
            `animateTo` property animation; iOS uses a Core Animation layer
            and Android animates its graphics layer. Device performance, power
            cost, and low-wake behaviour of the Harmony animation remain
            unverified. Agents home working rows use the shared
            `AgentWorkingIndicator` (`features/agents/AgentChatView.ets`,
            wired by `AgentsView.tabRow`): the same 1.6 s Gaussian light band
            follows a seven-diagonal loop across the 3×3 dots, and holds on
            the middle diagonal when visual effects are off or Reduce Motion
            is enabled (`ios-native/Alma/Agents/AgentsHomeView.swift`;
            `android-native/.../agents/AgentsHomeView.kt`).

            Chat activity folding is partly animated. A single segment and a
            thought toggle use a 220 ms critically damped spring in Harmony,
            matching Android `Motion.spring(0.22, 1.0)`; iOS uses a 220 ms
            snappy transition (`ActivitySegment.swift`, `ActivitySegment.kt`).
            Fold-all is intentionally immediate on both phones; Harmony's
            instant fold-all matches that behavior. Harmony gates these
            animations on Visual Effects and Reduce Motion.

            Harmony's streamed prose pacing follows Android's 30 fps
            `TextPace` cadence (45 characters/s minimum, 0.6–2.4 s catch-up),
            and fades each newly shown character over the Android
            `ComingUp.kt` 240 ms ease-out tail. Its clock continues after the
            last prefix step until that tail settles. Both are gated by system
            Reduce Motion / animation scale, not the separate Visual effects
            setting, matching Android `PacedText.kt`; the Visual effects
            setting still gates the decorative glass, activity motion and
            chat water. Fresh live snapshots and newly arrived replies that
            were awaited when sent also start from zero, matching Android's
            `TextPace.watch` path for replies delivered whole. Inline prose,
            list items, opened details bodies, footnotes and streamed fenced
            code carry the fade through source offsets. Math blocks use their
            separate rendered image / fallback text path in Android and do
            not attach `ComingUp`; Android's custom drawn table cells also
            bypass it, while its fallback inline text cells can use it. The
            first words of a non-personal reply also get the one medium
            landing haptic from Android `TextPace.LANDED`. The iOS
            fallback `RevealMarkdown` path has
            a distinct profile (240 characters/s minimum, 0.38 s catch-up, a
            24-character tail and 0.3 s settling; iOS 26+
            also has the separate `ProseFlow` path), so it should not be
            treated as the same Android behavior. In personal chat, both phone
            clients animate each new assistant bubble from scale 0.94 plus
            opacity; Android's non-personal streamed parts also fade in over
            240 ms and rise by up to 6 dp. Harmony's `ChatEntryMotion` now
            applies those entry transitions to assistant timeline entries,
            keyed by `sendKey` plus entry identity so a recycled row does not
            replay them. User messages themselves have no source entry
            animation to port (postmortem/364).

            Running activity tool rows on iOS / Android show a 6 px breathing
            dot, gated by visual effects and Reduce Motion. Harmony now draws
            that dot in `ActivityBreathingDot`; it currently repaints its
            local Canvas on a 33 ms timer rather than using the source clients'
            native animation layer. The status dot is present, but this clock
            implementation remains a difference to review against the
            animation postmortems.
            Chat Water includes the opt-in setting, Visual effects / system
            Reduce Motion gating, and the 1.4 s light-mode send flare and pale
            veil (`features/chat/SendRipple.ets`), painted on a 33 ms Canvas
            timer. Both `ChatView` and `AgentChatView` measure the composer's
            global top-centre and pass it to the overlay; `ChatView` starts the
            flare when it accepts the optimistic row, and `AgentChatView` starts
            it immediately before `client.prompt`.
            `TouchRippleSession` observes list touch events without consuming
            scrolling, including historical move samples. `TouchRipples`
            advances a 6 dp height field at 120 Hz; `TouchRippleOverlay`
            rasterizes its directional surface shade into Canvas `ImageData`
            and publishes frames at up to 60 Hz under the finger and 30 Hz as
            the surface settles. Both chat views wire this session to their
            message list.
            The send-text displacement and touch refraction of live row text
            still require sampling already-rendered child pixels at custom
            offsets: iOS uses `layerEffect` with Metal and Android uses
            `RuntimeShader` (API 33).
            Harmony API 24 provides Canvas `drawing.ShaderEffect` and
            `ImageFilter` (the latter can wrap a `ShaderEffect` since API 20),
            plus component `pixelStretchEffect`. These are drawing / image
            shader effects and a fixed four-edge stretch, not a programmable
            shader over a live ArkUI component subtree. API 24 also has
            `ComponentSnapshot` and `Shape.mesh`, so a captured frame could be
            warped as a PixelMap. That is not a faithful live-layer
            replacement: a snapshot is from the last rendered frame, synchronous
            capture blocks the main thread, and the mesh operates on that
            PixelMap. `@kit.UIDesignKit`'s API 20 `hdsEffect.shaderEffect`
            accepts the built-in `DualEdgeFlowLightParam` or
            `UVFlowLightColorParam`, not arbitrary fragment code or a
            child-layer sampler. There is no faithful alternate for send-text
            displacement or TouchRipple's live-row refraction; this blocker does
            not cover the CPU wave model or rasterizable surface shade. The send
            shader uses the shared 14-amplitude, 34-frequency, 5.5-decay wave
            travelling at 1800 points/second; the finger wake uses a 6-point
            grid stepped at 120 Hz (speed 130, damping 1.4, radius 12, push
            0.0045). Sources:
            iOS `Design/Effects.swift` / `Design/SendRipple.swift` /
            `Design/TouchRipple.swift`; Android `design/Effects.kt` /
            `design/SendRipple.kt` / `design/TouchRipple.kt`; Huawei API refs for
            `ShaderEffect`, `ImageFilter`, `pixelStretchEffect`, `hdsEffect`,
            `ComponentSnapshot`, Canvas `ImageData` and PixelMap mesh.
      - [x] Settings › Quota Left, Usage and Shared Web Pages
            (`features/settings/ExtendedSettingsPages.ets`; `SettingsView`
            routes `quota` / `usage` / `shared.pages`, and
            `SettingsHandlers.requestApi` is bound to
            `AlmaApi.requestResponse`). Quota reads `GET /api/quotas` and
            refreshes with `POST /api/quotas/refresh` (pending poll, old-host
            400/404 fallback); Usage reads `GET /api/usage/stats?period=`;
            Shared Web Pages reads `GET /api/cards/shares[?refresh=1]` and
            `GET /api/cards/config`, saves with `PUT /api/cards/config`, and
            stops a share with `DELETE /api/cards/share?sourceKey=&slug=`.
            References: iOS `Settings/QuotaPage.swift`,
            `Settings/UsagePage.swift`, `Settings/SharedPagesSettings.swift`,
            `Chat/WidgetView.swift`; Android `settings/QuotaPage.kt`,
            `settings/UsagePage.kt`, `settings/SharedWebPagesSettings.kt`,
            `chat/WidgetView.kt`. 9 host cases in
            `entry/src/test/settings/ExtendedSettingsTest.ets`.

### Workspace (plan §08) — partial

- [x] The chat header's `Files` entry opens `WorkspaceView.ets`. Its Files
      panel uses the project file tree and relative file routes through the
      active `HostTransport`, as in iOS and Android. It supports folder
      drill-down, refreshing, a persisted hidden-files preference, copying
      plain text, and image previews. Long-pressing a file opens the current
      folder's selection mode; folders cannot be selected, and Copy, Save and
      Share keep the files in visible row order. Copy places file URI records
      for cached byte-for-byte copies on the system pasteboard, following iOS
      `FileExport.copy`; Save uses the document picker and Share uses Share
      Kit. The per-file menu has the same actions. The workspace menu's Git Changes
      entry uses workspace status and diff. The earlier Git diff view was verified on the emulator
      (`docs/snapshots/08-workspace-diff.png`). **Device verification remains**
      for the new Files panel over direct and relay paths.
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
- [x] Terminal tab (`features/workspace/WorkspaceTerminalView.ets`,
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
- [x] Terminal fonts and touch controls: the three regular Nerd Font faces
      (JetBrains Mono / Hack / Caskaydia Code) are bundled under
      `resources/rawfile` and registered by the terminal view, so the Terminal
      Font setting feeds the grid; pinch changes the text size and persists it,
      the grid text is selectable/copyable, and mouse-wheel reports plus the
      per-session swipe-as-wheel path are implemented (`TerminalPrefs.ets`,
      `WorkspaceTerminalView.ets`). The line field's ⌃-armed character is sent
      on insert and cleared on the next pass (an input-method flush, not the
      one-shot replace iOS uses). Font rendering, selection/copy, wheel and
      pinch interaction still need a real-device check.
- [x] Browser tab streams the workspace browser's JPEG fallback over
      `/ws/iab/<threadId>` and forwards taps, wheel gestures, typing, history
      controls and tab actions. Files can start a static HTML preview and
      open it in the computer's browser. The emulator verified images, remote
      taps, scroll, text, HTML preview, pinch zoom, panning, and the coordinate
      mapping after zoom against an isolated direct host. Recent pages can
      be opened or removed from the address suggestions and survive an app
      restart. The browser records bound HTTP(S) page events unless the active
      tab is an agent tab, without waiting for loading to finish or tab-list
      metadata to arrive, matching both `BrowserLiveModel.noteVisit` paths.
      Address suggestions strip any `://` scheme, `www.` and one trailing
      slash, matching iOS and Android `BrowserHistory.bare`. Switching tabs
      replaces the address field even during editing;
      creating a tab also moves focus to that field after the host reports it
      as active, following iOS and Android `BrowserLiveView`.
      On the real encrypted relay, the Mac opened the test page and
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
      `DeckApps`. The app row inside `WorkspaceScreenLaptopDeck.ets` also
      supports drag magnification, slide selection and the selected-app name
      capsule, following the same phone clients. The laptop deck's regular
      trackpad also has its right scroll strip, two-finger scroll/pinch and
      momentum; zoom mode maps
      two-finger vertical travel through the phone clients' `ScreenDeckZoom`
      scale rule. The window picker and app focus path still need device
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
      path as noted above. On 2027-01-02 23:16 CST the signed current HAP
      (`db0f0441b9ec390306964a4114abdf34b4135a9ca36f7b5522952d4a3d0eb4b8`)
      installed and `EntryAbility` started on API 24 emulator `127.0.0.1:5555`,
      but the app opened on the initial pairing screen with no paired host.
      The Mac helper reported `loginwindow`; its screenshot capture failed.
      Host `/api/health` returned 200 and `hdc fport ls` was empty. No Browser
      or Screen session was available for live acceptance, and no remote input
      was sent.
- [x] The workspace watcher refreshes the file tree and open previews.
      The emulator verified a live text update, an added file appearing,
      and System Back from a file to its directory and then to the root.
- [x] File previews and export actions: PDF and rendered Markdown use the
      local web-backed viewer; HTML pages and SVGs load through the private
      workspace origin, so relative page assets work and SVGs fit the screen.
      The source/rendered switch, HTML desktop/mobile layout preference,
      third-party document opening, animated GIF/WebP, and native image/media
      previews follow `FilePreviewView.swift` / `WorkspacePageView.swift` and
      Android's `FilePreviewView.kt` / `HtmlPreview.kt`. Save/sharing go through
      the system file picker or Share Kit (`WorkspaceFileTransfer.ets`,
      `features/workspace/WorkspaceFilePreview.ets`), including multi-file
      selection from the Files panel. Files also copies selected files to the
      system pasteboard as URI records, following iOS `FileExport.copy`. The
      iOS/Android sources are
      `ios-native/Alma/Artifacts/FilePreviewView.swift` and
      `FileExport.swift`, plus Android's matching `artifacts/FilePreviewView.kt`
      and workspace export code. The emulator checks cover the preview path;
      real-device verification remains for page assets, external file opening,
      Save/Share picker flows, pasting a copied URI record into another app,
      and new-tab address focus.

      The Changes model now runs the pure grouping worker directly, avoiding a
      host-previewer TaskPool return mismatch, and the Myers backtracker uses
      the previous frontier row so shared lines retain their correct marks and
      line numbers. The host suite passes the Windows-path grouping and diff
      cases in `test/workspace/WorkspaceModelsTest.ets`; on 2026-01-02 the
      signed HAP installed and launched on the API 24 emulator, where the
      encryption self-check passed and the first frame rendered. The emulator
      is now at the pairing screen, so paired-host file-change UI validation
      remains a device item.

### System entries (plan §13)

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
- [x] Share Kit target: `ohos.want.action.sendData` accepts text, hyperlinks,
      images and files; `platform/ShareInbox.ets` copies temporary URIs before a
      host connection, caps the payload at 10 files / 20 MiB per file, and
      drops an unplaced share after the Android 10-minute window.
      `features/threads/ShareTargetPicker.ets` is the searchable Send to sheet
      (New chat, Alma, then recent non-background/non-archived chats); the
      composer appends text after its own draft and attaches the files. This
      ports iOS `AlmaShare/ShareViewController.swift` + `Shared/ShareInbox.swift`
      and Android `chat/ShareTarget.kt` + `chat/ShareIntent`.
- [x] App shortcuts and Quick Chat Home Screen card: four destinations
      (New chat, Alma/Personal, Voice chat, Agents) are declared in
      `shortcuts_config.json` and the `QuickChatCard` service card. Actions use
      a 30-second validity window, matching Android `PendingShortcut`; the card
      routes through `alma://widget/<action>` and `widgetShortcutAction()`
      covers all four Android `AlmaWidgetRoute` routes, including
      case/query/trailing-slash parsing. The host suite has 6 Shortcuts cases
      covering routing, rejection and both expiry windows.
- [x] Actionable local notifications: thread quick reply, herdr reply / allow /
      deny actions and their handlers are wired in `platform/Notifications.ets`
      and `AppShell` (`parseNotification`, `takeNotificationReply`,
      `takeHerdrNotificationAction`). Remote Push Kit notification taps route
      to chats and Herdr panes. A Legion question tap returns to its Lead chat;
      that chat's `LegionChatBar` re-fetches and opens only the still-active
      operation within the mobile clients' 60-second window, and highlights
      the pushed ask. This follows iOS `PushNotifications.swift` /
      `LegionViews.swift` and Android `PushNotifications.kt` /
      `LegionViews.kt`. Other Legion alerts also return to the Lead context.
      Cross-computer member panes open on their paired host. Push Kit token
      delivery still needs the AppGallery Connect relay credentials and a
      device validation run above.
      As on iOS and Android, the tap only opens the ask; answering or closing
      it still takes an explicit action in the sheet.
      Device permission and local notification posting also remain device
      validation items.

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
- [x] `04-settings.png` — the Settings root. The root now follows iOS/Android
      structure: Your Device, Connection, Connection route / Local Wi-Fi
      notice, Notifications, Personal Bots & Rooms, Use / Open at Launch /
      Games hint, Features/Providers/Coding Agents/Tool Model/Quota/Usage/
      Shared Web Pages, Chat Order, Lead/chat folding, Appearance, Language,
      Live Translation, Terminal, Advanced (Quick Phrases, Skills, Natural
      scrolling, Fit to phone screen, Display size), Voice, and About.
      `Recently Deleted` is entry-point parity through the phone's
      thread-list footer as on both reference clients (the Settings page itself
      is no longer a HarmonyOS-only row). The root title uses the inline
      navigation-bar geometry and explicit vertical centering.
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
      The latest phone baseline's `bots.title` position field is ported:
      `PersonalBot.from` reads it, `BotDetailView` edits it beside Name, and
      `BotProfileDraft` trims it or sends explicit JSON null on clear. The
      host-compatible mutation is covered by `PersonalParityTest.ets`; the
      signed HAP built successfully and the host suite passed 623/623. The
      latest bot-applicant hiring screen and its automatic position routines
      remain a separate unported flow because Harmony does not yet expose the
      recruitment route/model; the profile field does not claim that flow.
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
- [x] Follow-up port work (2026-12-28): Today / Yesterday / Earlier date
      ranges were added to the Harmony personal home. Background Sessions now
      has its own searchable route, and collaborative-room chats expose member
      add/remove, pause/resume and the goal board (goal editing, task ownership,
      task completion and start/done actions). `assembleHap` compiles these
      surfaces; a device walkthrough against a host with rooms and goals is
      still outstanding.
- [x] Message-level result routing: `PersonalTodayRow.openTarget` resolves the
      message anchor first, then the herdr pane, then the thread
      (`core/personal/PersonalModels.ets`); `PersonalHomeView` passes the
      message id plus the fallbacks to `AppShell.openThreadId`, and `ChatView`
      scrolls to that message after the snapshot reconciles
      (`revealTargetMessage`), falling back to the herdr pane or main thread
      when it is absent. References: iOS `Personal/TodayView.swift`,
      Android `personal/TodayView.kt` / `PersonalToday.kt`.
- [x] Bot bindings and SOUL/USER editing: `features/personal/BotMembershipSection.ets`
      lists and unbinds channels, binds a known chat or one by ID
      (`bindBotChannel` / `unbindBotChannel`), and joins or leaves group chats
      and Team channels (`joinBotGroup` / `leaveBotGroup`) with the owner shown
      from `groupTargets`. `BotPromptFilesSection.ets` edits SOUL.md and the
      optional USER.md (`updateBotSoul` / `updateBotUser`). References: iOS
      `Personal/BotsViews.swift` (Bot Detail, SOUL Editor & Group Memberships),
      Android `personal/BotLifeViews.kt` / `BotsModel.kt`.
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
- [x] Lead child work: `LeadClient.spawn()` / `send()` cover
      `/api/lead/spawn` and `/api/lead/send`, with route-body cases in
      `entry/src/test/lead/LeadTest.ets`. `LeadView` has a new-thread sheet,
      per-child follow-up composer, reusable `LeadStrip` / `LeadBanners`, and
      `onOpenRef(LeadOpen)`. ChatView hosts the strip and banners above the
      composer and in the message area (killing polling when the thread or
      pairing changes), and the Agents home opens Lead and Legion with the same
      shell callback. `AppShell.openLeadTarget` resolves the reference's
      computer: it switches pairings, waits for the host to come online, then
      opens an Alma thread or a herdr pane (iOS `LeadViews.swift` and
      `ChatView.swift`, Android `LeadViews.kt` and `ChatView.kt`). A device
      walkthrough of the paired-computer path still needs an emulator run.
- [x] Legion mobile surfaces: the home, deploy sheet, operation detail,
      hex board, rounds/tasks, members, asks, pause/resume and confirm are
      ported (`features/legion/LegionView.ets`, `core/legion/LegionModels.ets`).
      The in-chat bar and battle sheet are in `features/legion/LegionChatBar.ets`
      (ports iOS `LegionBar` / `LegionSheet` and Android `LegionStrip` /
      `LegionSheet`), and the standalone Legion view now hands a member,
      commander or herdr-pane reference to the shell's `onOpenRef`, so it can
      open pairings other than the current one. Not ported because neither
      iOS nor Android has a phone UI for them: scaffold/roster editing,
      `POST /api/legion/debrief`, standalone operation history and separate
      round controls; these are backend-only or desktop features, not missing
      phone behaviour. Device validation of the paired-computer path remains.
- [x] On the emulator (2026-12-27): the Agents header shows `Boards`, `Lead`
      and `Legion` (wrapped onto a second line with `Spaces` / `Needs You
      First` so nothing clips); the Lead and Legion screens open from there.
      The full paired-computer interaction review remains.
