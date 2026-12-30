# TODO

Open requirements, deferred enhancements, and pending real-device verification consolidated from the Snipaste gap roadmap and completed design docs. Implemented milestones (M1–M3 core features) were removed; full historical design context remains in Git history.

## 1. Release & Distribution

- [ ] **Developer ID signing and notarization** — keep local development ad hoc signed by default and CI independent of a paid Apple Developer account. When enabled in release workflows (sign, notarize, staple), update all three verification chains in lockstep:
  - `Scripts/package-release.sh` (currently hardcodes acceptance of ad hoc signing)
  - `Scripts/install-latest.sh` (currently accepts ad hoc signed packages)
  - `PinSnap/Update/UpdateBundleVerifier.swift` (add signature identity continuity: Team ID / designated requirement, not just signature validity)
  - Define a smooth transition strategy from ad hoc builds to Developer ID builds (Gatekeeper, TCC Screen Recording entries, in-app updates) and update boundary tests.

## 2. Capture & Selection

- [ ] **HDR screenshot enhancements (H2, optional)** — H1 code baseline is implemented (opt-in macOS 15+ Apple Silicon HDR capture, SDR selection preview, unified HDR passthrough vs SDR decision, deferred SavePanel format rendering, HEIC Gain Map save, HEIC+PNG multi-type copy and temporary HEIC Copy-as-File, and SDR pin Option B); see [`docs/hdr-screenshot-prd.md`](docs/hdr-screenshot-prd.md) for remaining H2 scope: floating-point annotation compositing over HDR, `.RGBAh` blur/mosaic, HDR content zoom, HDR cross-screen stitching and history bases, HDR pin display (Option A) / pin re-export / native HDR re-annotation, and re-evaluating HDR PNG only if verified. Physical macOS 15 H0 and real-device checks are still required (tracked in §7).
- [ ] **Control-level / visual region snapping (deferred decision)** — empirical spike confirmed App Sandbox blocks cross-process `AXUIElement` (`kAXErrorCannotComplete` even when `AXIsProcessTrusted()` is true). Keep App Sandbox unchanged. Decide whether to implement screenshot-pixel-based local visual contour/region detection on top of window-level snapping (with an optional `Tab` toggle between window and visual snapping), or abandon control-level detection entirely.
  - If implemented: pure-logic coordinate mapping with Retina/multi-display tests; degrade cleanly to window-level or free selection when disabled/unauthorized, with no permission prompt loops.

## 3. Screen Recording (Deferred Enhancements)

- [ ] **Screen recording enhancements (M2–M3)** — M1 silent MP4 code baseline is implemented (`SCStream` + `AVAssetWriter` H.264, default 30 fps, `showsCursor` option default on, visible border + non-activating HUD with Stop/Cancel, dedicated recording region selector and menu-bar entries, unassigned-by-default `recordScreen` shortcut with `carbonID` 12, budgets/disk preflight/orphan `.partial` cleanup). See [`docs/screen-recording-prd.md`](docs/screen-recording-prd.md) for remaining M2 scope (system audio `capturesAudio`, pause/resume timeline & HUD, recording preferences Settings section for fps/cap/audio/budgets, post-save Reveal/Copy File actions) and M3 scope (microphone with separate `audio-input` entitlement + privacy string and `security-and-hardening` review, optional `pinsnap://record` URL that only opens selection UI with no path parameters, and completion preview HUD). Capped standalone MP4 → GIF post-export is already implemented from the menu bar (GIF only, 10 fps, bounded dimensions, explicit ≤15 s range), independent of M2/M3. Physical M1 verification items are tracked in §7.

## 4. Pin Management

- [ ] **Pin groups (R5 phase 2)** — organize pins into named sets and show, hide, or toggle visibility per group. (Verified not implemented in `PinManager`.)
- [ ] **Verify** pin state invariants already covered by unit tests remain intact when group toggles interact with click-through and global hide/show.

## 5. Scrolling Capture (Deferred Enhancements)

- [ ] **Bidirectional (upward) stitching** — currently scrolling up only shows a status hint; support prepending rows above the initial anchor slice.
- [ ] **Horizontal scrolling capture** — horizontal axis stitching under the same Screen-Recording-only, App Sandbox constraints.
- [ ] **Optional idle auto-finish** — disabled by default; configurable long idle timeout (e.g. 5 s) that transitions into resumable `finished` state.
- [ ] **Memory-pressure fallback design** — evaluate uniform reduced capture scale from frame 1 (no mid-stream scale changes) or disk-backed row streaming as a separately designed feature (specify temp-file cleanup on cancel/failure/quit, disk-full handling, and non-`CGImage` export integration).
- [ ] **Automatic page-boundary recognition / content-aware trimming** — optional post-processing convenience.

## 6. Code Card, CLI & Local Integrations (Optional)

- [ ] **Silent render-and-copy quick action** — render code from the clipboard with the last saved style and copy the resulting image directly without opening the editor window (`pinsnap://code-card` window opening is already implemented).
- [ ] **Richer CLI / IPC semantics (only if needed)** — current `pinsnap://` channel is intentionally one-way with no synchronous result payload. If exit codes, result callbacks, or parameterized capture inputs are ever required, design a restricted same-user channel (e.g. App Group container) with a dedicated sandbox security audit.
- [ ] **Local MCP server extensions (M2, optional)** — M1 loopback Streamable HTTP MCP server is implemented (default off, `http://127.0.0.1:43789/mcp`, Keychain Bearer auth, `network.server` entitlement, 3 headless tools `list_displays`/`capture_screen`/`ocr_screen`, no tool clipboard/disk side effects); see [`docs/mcp-server-prd.md`](docs/mcp-server-prd.md) §9 for optional M2 scope: signed `stdio` proxy helper to loopback (never capturing itself so TCC stays with PinSnap), bounded base64 image input tools with pre-decode ImageIO metadata pixel checks, authorized-bookmark-only save tool, pin tools, bounded SSE progress streaming, or adopting the official MCP Swift SDK (requires explicit runtime third-party dependency approval). Physical M1 and external client checks are tracked in §7.

## 7. Manual Real-Device Verification Backlog

Items below cannot be proven by headless unit tests and still require physical-machine testing:

### Scrolling Capture
- [ ] `SCStream` delivery rate, `.idle` CPU/battery footprint, queue depth, `updateContentFilter(_:)` latency, and stream startup latency on macOS 14+ (including secondary displays and fullscreen Spaces). Targets: low single-digit CPU during active capture, near-zero CPU while idle, < 2 ms per-frame main-thread processing.
- [ ] Pixel and alpha/color consistency against `SCScreenshotManager` for sRGB, Display P3, custom ICC profiles, and XDR/HDR content; fractional `sourceRect` rounding at 1x / 2x / 1.5x and negative-origin display layouts.
- [ ] Interruption and lifecycle handling: menu bar "Stop Sharing" (`systemStoppedStream`), display parameter change, display disconnect, and Screen Recording permission revoke/re-grant while a stream is active.
- [ ] Scrollbar variations (always show / auto-hide / fade timing), single-notch wheel, `Page Down`, and real trackpad inertial scrolling with no content gaps or manual recovery.

### Code Card
- [ ] Global shortcut wake-up and clipboard auto-load from foreground apps (Xcode, VS Code, Safari, Terminal) in `.accessory` mode.
- [ ] Text/rich-text pin context menu "Beautify as Code Card…" loads plain text correctly and preserves the original pin.
- [ ] Editor `⌘C / ⌘V / ⌘X / ⌘Z / ⌘A` behavior with CJK IME composition and no global hotkey conflicts.
- [ ] Dragging source files onto the menu bar icon and code card window under App Sandbox.
- [ ] Retina and non-Retina multi-display preview/export sharpness at 2x/3x, and pin shadow appearance and re-annotation overlay after pinning.

### Multi-Display Selection
- [ ] Cross-screen single selection on physical multi-display hardware: mixed DPI (Retina + non-Retina), unaligned and negative-origin layouts, multi-display memory peaks, and releasing all overlays on cancel/finish.

### HDR Screenshot H1 (physical H0 + real-device checks; code implemented, verification UNVERIFIED)
- [ ] Execute `docs/hdr-screenshot-prd.md` §7 H0 checks on physical **Apple Silicon + XDR/EDR displays** under **macOS 15** and **macOS 26** (or latest supported macOS, recording exact build/Xcode): real SCK preset `RGhA` format/color space/headroom/cursor and 1x/2x crop geometry, `CIToneMapHeadroom` ΔE and pre-overlay latency/peak memory, 16F crop headroom re-tag, `EncodeToISOGainmap` from real SCK crops (inspect both `ISOGainMap` and legacy gain-map aux types and SDR base appearance), and self-hosted CI runner `xcodebuild -version -sdk` / SDK 15-or-16-only symbol compatibility confirmation.
- [ ] Physical macOS 14 (and Intel if available) SDR regression: `hdrCaptureEnabled` disabled/hidden with explanation, SDR configuration and export behavior unchanged, no new permission prompts. (Note many macOS-15-gated codec unit tests only execute on hosts >= macOS 15 — confirm CI host version before treating them as executed coverage.)
- [ ] XDR vs SDR external monitor preview of saved Gain Map HEIC, SDR base quality, Preview (XDR & SDR)/Safari/non-HDR viewer fallback, and external app negotiation of `{heic, png}` multi-type clipboard items; Copy as File Finder paste and PinSnap re-import.
- [ ] Manual HDR session flows: SavePanel accessory switches (HEIC↔JPEG/PNG/WebP) with visible format notices and cancel restoring overlays/`.accessory`; adding/removing annotations and restoring default style re-enables HDR without restart; content zoom and cross-tile selections downgrade with visible toast notice while selection inside one tile passes HDR; rapid F1/cancel/permission revocation produces no late overlays or clipboard writes; settings `hdrCaptureEnabled` survives style/unit changes.

### Screen Recording M1 (code implemented, manual verification UNVERIFIED)
- [ ] Dedicated recording region overlay on physical multi-display layouts: live dimmed overlays on all screens, drag to select then move/resize adjustment on the display where the drag began, recording-only toolbar Record/Cancel confirmation, Esc/right-click cancel and focus restoration, optional window-snap click selection, and clear blocking when a screenshot selection or recording is already active.
- [ ] Screen Recording TCC initial grant/denied/re-check flows, ad hoc re-sign TCC reset behavior, mid-recording revocation (frames saved + single permission guidance, no stacked prompts), re-grant and repeat hotkey behavior.
- [ ] Real `AVAssetWriter` MP4 playback and H.264 text legibility at 30 fps native and capped resolutions (and 60 fps config if tested); static-screen tail duration (`endSession` on observed `.idle` times) and minimum 1-frame clip; `showsCursor` on/off.
- [ ] Self-capture exclusion on real WindowServer: red border (also after dragging HUD), HUD shadow/controls, open menu bar menu, toast/settings windows, and first-second capture overlay teardown never appear in MP4.
- [ ] Physical display layouts and interruptions: Retina + non-Retina and negative-origin displays, fullscreen Spaces/HUD visibility, display disconnect, resolution/rotation change, display sleep, and quit mid-recording producing a playable file (with authorized bookmark) or clean staging deletion without `.partial.mp4` leftovers.
- [ ] Sandbox save flows: silent saves via security-scoped bookmarks to Desktop/Documents/external volumes across launches, unique collision suffixes never overwriting existing files, atomic replacement/cross-volume failure preserving original destination, real `NSSavePanel` overwrite confirmation and `.regular`→`.accessory` restoration, insufficient disk preflight and 10 min/2 GB budget auto-finish yielding playable MP4.

### Local MCP Server M1 (code implemented, external/hardware verification UNVERIFIED)
- [ ] Real external target client(s) (confirm list with user, e.g. Claude Desktop / Claude Code / Cursor / MCP Inspector) configured from Copy MCP Client Config: record exact config field names, `initialize` protocolVersion & headers, acceptance of `application/json` tool responses, `GET` 405 and `Connection: close` without retry storms, `Mcp-Session-Id` round-trip, and **model-level** transcription of a code shown only inside `capture_screen` output (server defaults to metadata-only `structuredContent` off for `capture_screen`). Also test real client tool execution with permission granted/denied, TCC revocation UX, and `changeCount`/focus/`.accessory` unchanged.
- [ ] Signed App Sandbox loopback proof with `lsof -nP -iTCP -sTCP:LISTEN` showing only `127.0.0.1:<port>` (not `*`/LAN IP), LAN-IP TCP connect refused, zero Local Network privacy prompts on macOS 14 and latest macOS, built Debug/Release `codesign -d --xml --entitlements -` least-privilege check (`network.server` present, Release `get-task-allow` absent), and end-to-end `./Scripts/package-release.sh` ad hoc Release packaging policy gate.
- [ ] Real Keychain `WhenUnlockedThisDeviceOnly` item across ad hoc rebuilds / `install.sh` local installs: verify 0 Keychain prompts during steady-state tool calls and at most 1 prompt at startup per ad hoc rebuild (0 for stable-signed Release), and startup failure closed when Keychain unavailable.
- [ ] Physical plain screen lock and fast-user-switch verification (`CGSSessionScreenIsLocked` / session notifications): during lock `list_displays` reports `sessionActive: false`, new capture/OCR calls are refused, in-flight requests do not deliver pixels/text, existing pins stay untouched, unlock recovers without app restart. Also manually check Settings MCP section (and scroll container) visually in both English and zh-Hans.

## Implementation Guardrails

- Separate pure computation logic from AppKit/system services; add deterministic unit tests (no real permission dialogs, no user clipboard pollution, no fixed `sleep` waits).
- Keep least privilege for entitlements, sandbox, clipboard, file access, and IPC; review boundary changes with the `security-and-hardening` project skill.
- Keep App Sandbox and Screen-Recording-only capture boundaries unchanged unless a separate product decision explicitly abandons them.
