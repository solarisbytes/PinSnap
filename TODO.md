# TODO

Open requirements, deferred enhancements, and pending real-device verification consolidated from the Snipaste gap roadmap and completed design docs. Implemented milestones (M1–M3 core features) were removed; full historical design context remains in Git history.

## 1. Release & Distribution

- [ ] **Developer ID signing and notarization** — keep local development ad hoc signed by default and CI independent of a paid Apple Developer account. When enabled in release workflows (sign, notarize, staple), update all three verification chains in lockstep:
  - `Scripts/package-release.sh` (currently hardcodes acceptance of ad hoc signing)
  - `Scripts/install-latest.sh` (currently accepts ad hoc signed packages)
  - `PinSnap/Update/UpdateBundleVerifier.swift` (add signature identity continuity: Team ID / designated requirement, not just signature validity)
  - Define a smooth transition strategy from ad hoc builds to Developer ID builds (Gatekeeper, TCC Screen Recording entries, in-app updates) and update boundary tests.

## 2. Capture & Selection

- [ ] **Control-level / visual region snapping (deferred decision)** — empirical spike confirmed App Sandbox blocks cross-process `AXUIElement` (`kAXErrorCannotComplete` even when `AXIsProcessTrusted()` is true). Keep App Sandbox unchanged. Decide whether to implement screenshot-pixel-based local visual contour/region detection on top of window-level snapping (with an optional `Tab` toggle between window and visual snapping), or abandon control-level detection entirely.
  - If implemented: pure-logic coordinate mapping with Retina/multi-display tests; degrade cleanly to window-level or free selection when disabled/unauthorized, with no permission prompt loops.

## 3. Pin Management

- [ ] **Pin groups (R5 phase 2)** — organize pins into named sets and show, hide, or toggle visibility per group. (Verified not implemented in `PinManager`.)
- [ ] **Verify** pin state invariants already covered by unit tests remain intact when group toggles interact with click-through and global hide/show.

## 4. Scrolling Capture (Deferred Enhancements)

- [ ] **Bidirectional (upward) stitching** — currently scrolling up only shows a status hint; support prepending rows above the initial anchor slice.
- [ ] **Horizontal scrolling capture** — horizontal axis stitching under the same Screen-Recording-only, App Sandbox constraints.
- [ ] **Optional idle auto-finish** — disabled by default; configurable long idle timeout (e.g. 5 s) that transitions into resumable `finished` state.
- [ ] **Memory-pressure fallback design** — evaluate uniform reduced capture scale from frame 1 (no mid-stream scale changes) or disk-backed row streaming as a separately designed feature (specify temp-file cleanup on cancel/failure/quit, disk-full handling, and non-`CGImage` export integration).
- [ ] **Automatic page-boundary recognition / content-aware trimming** — optional post-processing convenience.

## 5. Code Card & CLI (Optional)

- [ ] **Silent render-and-copy quick action** — render code from the clipboard with the last saved style and copy the resulting image directly without opening the editor window (`pinsnap://code-card` window opening is already implemented).
- [ ] **Richer CLI / IPC semantics (only if needed)** — current `pinsnap://` channel is intentionally one-way with no synchronous result payload. If exit codes, result callbacks, or parameterized capture inputs are ever required, design a restricted same-user channel (e.g. App Group container) with a dedicated sandbox security audit.

## 6. Manual Real-Device Verification Backlog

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

## Implementation Guardrails

- Separate pure computation logic from AppKit/system services; add deterministic unit tests (no real permission dialogs, no user clipboard pollution, no fixed `sleep` waits).
- Keep least privilege for entitlements, sandbox, clipboard, file access, and IPC; review boundary changes with the `security-and-hardening` project skill.
- Keep App Sandbox and Screen-Recording-only capture boundaries unchanged unless a separate product decision explicitly abandons them.
