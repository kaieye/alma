# Alma for HarmonyOS

The HarmonyOS (ArkTS / ArkUI, Stage model) client of Alma. It talks to the same
Alma host as the desktop app, the iOS app and the Android app: same HTTP and
WebSocket API on port 23001, same relay tunnel, same thread ledger rules.

Planning document: [`../docs/harmony-native-plan.md`](../docs/harmony-native-plan.md).

## Where code goes

`harmony-native/` is a self-contained DevEco Studio project. It reads `shared/`
as a behavioural reference and never writes to it, and it does not reuse the
Android project's build, signing or resource directories.

```
harmony-native/
├── AppScope/                     app-level manifest and app icon
├── entry/                        the single HAP module (first batch of code)
│   └── src/main/ets/
│       ├── app/                  lifecycle, current host, navigation, dependency wiring
│       ├── features/             one directory per user task
│       │   ├── pairing/          linking a phone to an Alma host
│       │   ├── threads/          thread list
│       │   ├── chat/             one conversation
│       │   ├── agents/           agent screens
│       │   └── settings/
│       ├── core/                 network, relay, ledger, sync
│       │   ├── networking/       REST + WebSocket client
│       │   ├── relay/            end-to-end tunnel
│       │   └── ledger/           thread state ledger
│       ├── platform/             system capabilities (window, storage, haptics, notifications)
│       ├── design/               visual rules and cross-screen controls only
│       ├── entryability/         the UIAbility
│       └── pages/                the routed pages
├── hvigor/                       build tool config
└── build-profile.json5           products, signing, module list
```

Rules that keep this from leaking into the rest of the repository:

- A page never holds a long-lived connection and never mutates the historical
  snapshot itself; it asks `app/Dependencies.ets` for the service it needs.
- `design/` holds only visual rules and reused controls. A value only one
  screen needs stays in that screen.
- Generated artefacts (`*generated*`) are produced by a script under
  `harmony-native/scripts/` from a source under `shared/`, never edited by hand.

## Build

Requires DevEco Studio (verified with 6.1.1, API 24) or its command-line tools.

```bash
cd harmony-native
hvigorw assembleHap --mode module -p product=default
```

The toolchain needs both a JDK and the SDK path; DevEco ships both:

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export JAVA_HOME=/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home
export PATH="$JAVA_HOME/bin:/Applications/DevEco-Studio.app/Contents/tools/node/bin:$PATH"
/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw \
  assembleHap --mode module -p product=default
```

An unsigned build succeeds and writes `entry/build/default/outputs/default/entry-default-unsigned.hap`.

## Signing

DevEco Studio's *Project Structure → Signing Configs* writes a `signingConfigs`
block into `build-profile.json5` containing **absolute paths and the passwords
inline**, e.g.:

```json5
"signingConfigs": [{ "material": { "storePassword": "…", "keyPassword": "…",
  "storeFile": "/Users/…/.p12", "profile": "/Users/…/.p7b" } }]
```

That block is machine-local and secret, but `build-profile.json5` itself must be
committed (it declares products, modules and SDK versions). This project resolves
the conflict with a stash script:

```bash
node harmony-native/scripts/signing-config.mjs strip    # clean, committable
node harmony-native/scripts/signing-config.mjs restore  # signing back, installable
node harmony-native/scripts/signing-config.mjs fix      # add the missing product reference
node harmony-native/scripts/signing-config.mjs guard    # exit 1 if secrets present
```

**DevEco's "auto generate signature" writes `signingConfigs` but does not add
the product's `"signingConfig": "default"` reference.** Without it hvigor packs
an unsigned HAP and the device rejects it with
`error: no signature file, code:9568320`, even though the material is present.
Run `fix` after configuring signing (it only adds the reference; it moves no
secrets), or set it once and let dev builds read it from here.

`strip` moves the whole original file to `build-profile.local.json5` (git-ignored)
and leaves `"signingConfigs": []` with no `"signingConfig"` on the product; `restore`
puts it back. A `.pre-commit` hook runs `guard`, so a commit carrying
`storePassword` is refused rather than merely discouraged. `*.p12`, `*.cer`,
`*.p7b` and `*.csr` are git-ignored too.

**Install needs both halves.** With `"signingConfigs": []` the build still
succeeds, hvigor just warns `No signingConfig found for product default`, and the
HAP is unsigned — a device rejects it with `error: no signature file, code:9568320`.
DevEco re-writes the block every time signing is configured, so run `strip`
before committing and `restore` before installing.

**Two failures that look like signing but are not.** A signed HAP that is
refused on a phone is rarely the certificate's fault; check these first:

- `hdc list targets` prints a stale emulator entry (`127.0.0.1:5555`) beside
the phone, and every later `hdc` call made against it answers
`need connect-key? please confirm a device by help info`. `scripts/device-run.mjs`
now probes each listed target and prefers a phone over the emulator; pass
`--target <id>` to pin one.
- `aa start` fails with `10106102` and
`The device screen is locked during the application launch`. A locked screen
refuses the launch no matter how the HAP is signed. `device-run.mjs` raises the
screen timeout and wakes the device first, then retries once if it went back
to sleep.

To install and launch on the device in one step (build, signed-HAP check,
install, wake, start, then the log lines):

```bash
node harmony-native/scripts/device-run.mjs
node harmony-native/scripts/device-run.mjs --logs          # reprint the last lines
node harmony-native/scripts/device-run.mjs --target 63Q02… # pin the device
```

Verify a signed HAP without trusting the build log:

```bash
"/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" \
  -jar /Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar \
  verify-app -inFile entry/build/default/outputs/default/entry-default-signed.hap \
  -outCertChain /tmp/out.cer -outProfile /tmp/out.p7b
# verify: Verify success / verify-app success
```

Toolchain constraints worth knowing, because hvigor fails the build when they
disagree:

- `modelVersion` in `oh-package.json5` and `hvigor/hvigor-config.json5` must be
  the same string, and must be within hvigor's supported range
  (`5.0.0` … `6.1.1` for DevEco 6.1.1).
- `targetSdkVersion` must equal the installed SDK's compile version
  (`"6.1.1(24)"` here); `compatibleSdkVersion` may go down to `"4.0.0(10)"`.
- The generated test harness imports `../../../src/test/List.test`, so local
  unit tests live in `entry/src/test/`, not `entry/src/test/ets/`.
- Hypium registers suites by *calling* `describe` at module load, so
  `List.test.ets` calls each suite's function directly; wrapping a suite in an
  `it` body registers nothing and silently reports one unexecuted case.

## Test

Local unit tests run on the host, without a phone:

```bash
hvigorw test --mode module -p module=entry@default -p product=default
```

The verdict is in the harness log, not in the hvigor exit code:

```bash
grep OHOS_REPORT_RESULT entry/.test/default/intermediates/test/coverage_data/coverage.log
# stream=Tests run: 19, Failure: 4, Error: 0, Pass: 15, Ignore: 0
```

A green `BUILD SUCCESSFUL` alone does not mean the cases ran: a suite wrapped in
`it` builds fine and reports one skipped case with every coverage counter at 0.
Check the `Tests run` line.

**The host previewer is not a phone.** It does not ship `libutil.dylib` or
`libcryptoframework.dylib`, so `util.Base64Helper`, `util.TextEncoder` and
`cryptoFramework` construct fine and then return empty values. The four
`RelayCrypto` cases therefore fail on the previewer and pass on a device only:

- `PairingLink` (15 cases): pure string logic, green on the previewer.
- `RelayCrypto` (4 cases): needs the native crypto modules, device only.

Do not read a red `RelayCrypto` as a code defect without checking that first.

## Tunnel readiness (measured on a device)

The host unit-test previewer ships no crypto modules, so these were measured on
a HarmonyOS phone with `platform/CryptoProbe.ets` (one `[crypto] …` line each in
`hdc hilog`):

- **ECDH P-256 → 32-byte shared secret: available.** `createKeyAgreement('ECC256')`
  + `generateSecret(priKey, pubKey)` works, which is the one hard requirement
  the E2E handshake has.
- **AES-256-GCM: available** via `AES256|GCM|NoPadding` + `GcmParamsSpec`
  (iv + aad + authTag — `IvParamsSpec` is rejected with `17630001`).
- **The handshake point**: `getEncoded()` gives 91-byte X.509 DER whose last 65
  bytes are the uncompressed point (`0x04 || X || Y`). That is exactly the `epk`
  the protocol sends; the phone's value was imported on the desktop with
  `importKey('raw', epk)` and derived a 32-byte secret. No `ECCKeyUtil`
  round-trip is needed (`convertPoint` rejected the point with `401`).
- `getEncodedDer('X509')` is not the API: it returns `401`.
- **Handshake derivation agrees with the desktop**: given a desktop point whose
  private key is known, the phone's ECDH shared secret and transcript hash
  matched what Node's WebCrypto derived independently. That pins the transcript
  layout (`PROTOCOL || epk_i || epk_r || n_i || n_r`), the SPKI prefix used to
  import a peer point, and the HKDF labels.

Never log key material while probing: an early version of `CryptoProbe` printed
a real shared secret and confirm tag to hilog. It was removed; compare hashes
or lengths instead.

Curve/algorithm names accepted by this build: `ECC256`, `ECC_256`, `NIST P-256`,
`P-256`, `secp256r1`, `prime256v1` (the probe logs the accepted list).

## What works, and what does not

The pipeline from pairing to a sent message is built and was measured end to
end on the HarmonyOS emulator (`Pura 90`, `127.0.0.1:5555`) against a real
desktop (`WuChenjun的MacBook Air`, 4 threads) on 2026-12-27:

- pairing: the screen, Scan Kit QR, the paste route, the link parser (tested),
  the row in preferences (`pairings.v2` / `pairings.active`, read back with
  `getSync` so a restart keeps it), the connect code in `@ohos.security.asset`,
  the device identity (`x-alma-device` in the keystore), deep links including
  the confirm dialog while the app is already open, and the re-pair rule (an
  old row is retired only after the Mac proves the old code was replaced)
- the encrypted relay tunnel: routing token, ECDH handshake (`hi`/`ok` with
  confirm tags), AES-256-GCM frames with a replay window, JSON and binary inner
  frames, and the multiplexing client (HTTP requests + WebSocket bridges)
- the API client (threads, search, workspaces, models, providers, skills,
  agents, handoff questions/approvals, image upload, settings, trash …) and
  the `/ws/threads` and `/ws/handoff/*` sockets
- the thread ledger, ported in full; the chat view merges every event through
  it so an optimistic bubble is claimed by `optimisticId`, and rows are keyed
  by the send (`sendKey`)
- the persistent text outbox recovers unconfirmed sends after a restart and
  retries with the same identity after verifying the host's history
- the chat: markdown (code, lists, tables, inline marks, math, footnotes,
  `<details>`), a browser for HTTP(S) links, a floating return-to-bottom
  button, per-host and per-thread drafts, tool-call cards with input/output, image attachments fetched
  behind the tunnel (`AlmaApi.imageData`), message actions (copy, reactions,
  branch, delete, read aloud), dictation, question and tool-approval cards,
  Stop a turn (`stop_generation`), Regenerate, reasoning-effort picker, a
  workspace panel (project file tree, text and image previews, Git Changes),
  and `[Board context]` folding
- the thread list: Recents / Projects / GTD layouts, chats by local day,
  Bots and Rooms, project grouping, archive, search, fold, favorites, actions
  (rename / archive / delete / set GTD status / Move up / Move down),
  Recently Deleted, and the host switcher
- herdr: the Agents home (Needs You / Pinned / Working / Settled, By
  Workspace), live pane chat and terminal (plain-text screen, send text/keys),
  the agent Dock's Files, Git and Terminal, and Boards (kanban with lanes,
  cards, auto-run)
- Personal (companion, Today, routine history, reasoning effort and run-now
  controls, Bots & Rooms with bot profile/avatar editing and picture
  rendering, About You memory list/search/edit/forget with sleep status,
  Running Tasks with approvals, rules and run detail), Lead and Legion
- Settings: the categorized root and its sub-pages (Providers, Skills,
  Coding Agents, Features, background models, Terminal font/scheme, Appearance
  theme + text size, Connection log, Recently Deleted, Prompts), the
  connection status, devices, Use and Open at Launch preferences, and auto-approve
- voice (dictation + read aloud) and local notifications
- the workspace panel's Files / Changes / Browser / Terminal / Screen tabs.
  Files watches the tree and updates open previews. Changes shows this chat's
  writes and edits in order, with a line diff for each. Browser streams live JPEGs
  and accepts HTML previews from Files. Terminal mirrors a chat's PTYs over
  `/ws/terminal/<id>` with a VT emulator, line input and a key bar. Screen
  shows the paired computer and forwards touch and keyboard input over
  `/ws/screen`
- 478 local cases green on the host previewer (`hvigorw test`), plus the
  `RelayCrypto` cases that need a device

What is still open is listed in [`PARITY.md`](PARITY.md) (`[~]` / `[ ]`):
remote push (the server registers only ios/android, so a HarmonyOS token
cannot be registered), device verification of the new herdr streams,
WebRTC for Screen and Browser, advanced remote desktop controls, Browser
capture verification on an unlocked Mac, Terminal font and gestures, and the
deeper per-feature surfaces (bot routine schedule editing, Lead strip/spawn,
Legion scaffold/roster editing, a drag gesture for the manual order). The base tunnel handshake and
ordinary chat send/stream were previously checked on the emulator.
