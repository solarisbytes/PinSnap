# PinSnap Snipaste Gap Roadmap

This document maps the current functional gaps between PinSnap and Snipaste (macOS), organized into a requirements list that can be broken down and implemented incrementally.

> Note: this document only records requirements pending evaluation and scheduling; it does not mean the current version has implemented them. PinSnap enables the macOS App Sandbox ([`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)); before designing or implementing any specific feature, refer to the latest source, sandbox permission boundaries, and tests.

## 1. Background and Current State Summary

For the core "capture -> annotate -> pin" loop, PinSnap already broadly covers Snipaste's free-edition main flow and has differentiated strengths in the following areas:

- **Scrolling capture**: built-in vertical stitching and scrollbar masking ([`ScrollCaptureCoordinator.swift`](../PinSnap/Capture/ScrollCaptureCoordinator.swift)).
- **Built-in OCR and QR/barcode recognition**: toolbar, pin context menu, and standalone OCR global hotkey ([`OCRService.swift`](../PinSnap/Services/OCRService.swift), [`BarcodeService.swift`](../PinSnap/Services/BarcodeService.swift)).
- **Richer annotation and export styles**: magnifier annotation, rounded rectangles, dashed/dotted lines, double-headed arrows, text background/stroke, annotation re-selection/editing, opacity adjustment, and rounded-corner/shadow export styles ([`AnnotationModel.swift`](../PinSnap/Annotation/AnnotationModel.swift)).
- **Exact size and ratio control**: enter exact width/height, switch `px / pt` units, lock common aspect ratios `1:1` / `4:3` / `16:9` ([`Geometry+PinSnap.swift`](../PinSnap/Utilities/Geometry+PinSnap.swift)).
- **Native open-source architecture**: built on AppKit + ScreenCaptureKit with no commercial licensing restrictions.

The main gaps are concentrated in: **high-frequency interaction details, pin management and re-editing, clipboard/save workflows, system integration, and CLI/ecosystem capabilities**.

---

## 2. Priority Overview

| ID | Requirement | Priority | Permission / Sandbox / Security Impact | Suggested Phase |
| :--- | :--- | :---: | :--- | :---: |
| R1 | UI element-level auto detection | P0 (spike completed) | Testing confirmed App Sandbox blocks cross-process `AXUIElement` (`kAXErrorCannotComplete`), see [`r1-sandbox-ax-spike.md`](r1-sandbox-ax-spike.md) | Keep sandbox; later decide whether to do visual region detection |
| R2 | Capture history replay | P0 (implemented in M1) | Store only cropped image/annotations in memory with strict total memory budget and quit cleanup | M1 |
| R3 | Color picker multi-format switching and cursor nudging | P0 (implemented in M1) | No new permissions | M1 |
| R4a | Pin mirror flip (horizontal / vertical) | P0 (implemented in M1) | No new permissions | M1 |
| R4b | Pin re-annotation | P0 (implemented in M2) | No new permissions | M2 |
| R5 | Pin management enhancements (show/hide, close all, thumbnails, replace, etc.) | P0 (implemented in M2) | No new permissions | M2 |
| R6 | Annotation tools, Shift constraints, style memory, and selection key completion | P0 (implemented in M1) | No new permissions | M1 |
| R7 | Clipboard / drag-and-drop external images and rich-text pins | P1 (implemented in M2) | App Sandbox does not auto-allow clipboard external `file://` URLs; avoided Finder icon TIFF misread, supports external image drops, and zero-network allowlist HTML/RTF sanitization | M2 |
| R8 | Quick save, auto-save, and multi-format export | P1 (implemented in M2) | Requires explicit directory authorization via `NSOpenPanel` and persisted app-scope security-scoped bookmark | M2 |
| R9 | Preferences window refactor and launch at login | P1 (implemented in M2) | Uses system `SMAppService`; settings window refactor unlocks R10/R8/R5 as a prerequisite | M2 (prerequisite) |
| R10 | Global hotkey expansion | P1 (implemented in M2) | No new permissions (depends on R9 window container upgrade) | M2 |
| R16 | Delayed capture (countdown trigger) | P1 (implemented in M2) | No new permissions | M2 |
| R11 | Cross-screen single selection | P1 (implemented in M3) | Requires handling mixed DPI, coordinate conversion, and multi-screen memory peaks | M3 |
| R12 | CLI command-line control | P2 (implemented in M3) | Follow App Sandbox boundaries: trigger via strict allowlist `pinsnap://` URL scheme + `Scripts/pinsnap-cli.sh`, rejecting arbitrary write paths | M3 |
| R13 | Whiteboard pin | P2 (implemented in M3) | No new permissions (depends on R4b re-annotation engine) | M3 |
| R14 | Multi-language localization | P2 (implemented in M3: `zh-Hans`/`en` `.strings`, runtime switching, and migration of all user-visible copy completed) | No new permissions | M3 |
| R15 | Developer signing and notarization | P2 | Requires Apple Developer account and synchronized changes to packaging, one-line installer, and in-app update signature verification chains | As needed |

---

## 3. P0: High-Frequency Experience Completion

### R1. UI Element-Level Auto Detection (Requires Prerequisite Sandbox Feasibility Spike)
- **Current state and gap**: [`WindowSnappingService.swift`](../PinSnap/Services/WindowSnappingService.swift) only implements window-level snapping based on `CGWindowListCopyWindowInfo` and is disabled by default in the menu; it lacks detection of button, text field, sidebar, and other UI control bounds.
- **Sandbox and architecture constraints**: the app currently enables `com.apple.security.app-sandbox = true` ([`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)), and [`package-release.sh`](../Scripts/package-release.sh) enforces the sandbox as a hard release policy gate. Under macOS App Sandbox, cross-app `AXUIElement` traversal of other processes' UI trees is blocked by the sandbox by default; requesting system Accessibility permission alone is not enough to work inside the sandbox.
- **Prerequisite spike (M1, completed)**:
  - See the empirical report [`r1-sandbox-ax-spike.md`](r1-sandbox-ax-spike.md). On macOS 27.2.1, even with `AXIsProcessTrusted() == true`, after signing with `PinSnap.entitlements` sandbox, cross-process `AXUIElementCopyElementAtPosition`, `kAXFocusedApplicationAttribute`, and Finder `kAXWindowsAttribute` all return `kAXErrorCannotComplete (-25204)`; the non-sandbox control all returned `0` (`kAXErrorSuccess`).
  - Current decision: **keep `com.apple.security.app-sandbox = true` unchanged** and do not remove the sandbox unilaterally.
  - Follow-up architecture decision branches: (a) keep App Sandbox and switch to "window-level snapping + screenshot-image-based local contour/visual region detection" or abandon control-tree detection; (b) schedule Accessibility-based control-tree detection only after explicitly accepting sandbox removal and its release policy changes.
- **Requirement highlights (if the decision proceeds)**:
  - Support switching between window-level / element-level snapping in capture mode (such as the `Tab` key).
  - If Accessibility permission is involved, request it on demand only when the user explicitly enables it; when unauthorized, degrade gracefully to window-level snapping or free selection without blocking basic capture.
  - Keep coordinate conversion testable in the pure-logic layer and correctly handle multi-display and Retina scaling.
- **Acceptance criteria**:
  - The spike outputs a clear conclusion and tradeoff record, without unilaterally removing App Sandbox before a decision.
  - When not enabled or unauthorized, the capture flow works completely normally with no dialog loop.

### R2. Capture History Replay
- **Current state and gap**: [`CaptureManager.swift`](../PinSnap/Capture/CaptureManager.swift) only records `lastRegion` for refreshing the last selection and does not support replaying previous capture results during capture.
- **Storage model and finalized boundaries**:
  - **Store only the cropped image base + optional vector annotation list + selection position/size metadata**, not 5K/6K full-screen uncompressed bitmaps (a single full-screen bitmap can reach 50–80 MB and cannot coexist with 10–20 history entries).
  - Store in memory only, cleared on app quit; set both a **count limit (default 10–20 entries)** and a **total pixel byte budget (such as 64–128 MB)**, evicting old entries FIFO/LRU when exceeded.
  - Clarify replay behavior boundaries: in capture mode, switch back/forward through history with shortcuts (`,` / `.`), preview the captured content, and support continued annotation, copy, save, or pin. **Do not allow expanding the selection outside the cropped history image**; to recapture screen content, use a normal capture or "Recapture Last Region".
- **Acceptance criteria**:
  - When there is no history, key presses show a clear non-modal hint or have no side effects.
  - When the count or memory limit is reached, old entries are evicted automatically with no unbounded memory growth.
  - Unit tests cover entry push, byte-budget eviction, replay index boundaries, and clear lifecycle.

### R3. Color Picker Multi-Format Switching and Cursor Nudging
- **Current state and gap**: [`MagnifierView.swift`](../PinSnap/Capture/MagnifierView.swift) displays HEX and RGB, and [`ColorConversion.swift`](../PinSnap/Utilities/ColorConversion.swift) already provides `hexString` and `rgbString`; however, key dispatch in [`SelectionView+Events.swift`](../PinSnap/Capture/SelectionView+Events.swift) and color-pick execution in [`SelectionView+Drawing.swift`](../PinSnap/Capture/SelectionView+Drawing.swift) hardcode the `C` key to copy uppercase `#RRGGBB`, without format switching (including `HSL` / `HSV`) or keyboard per-pixel nudging.
- **Requirement highlights**:
  - Support switching color formats in the color-pick magnifier (`#RRGGBB`, `#rrggbb`, `RGB(r, g, b)`, `HSL`, `HSV`), using `Shift + C` to cycle and highlighting the current copy format in real time inside the magnifier.
  - Persist the user's last selected color format.
  - Support `W / A / S / D` (when there is no selection or not editing text/inline input) to nudge the sampling point by 1 physical pixel: use a **virtual sampling-point pixel offset (reset offset when the mouse actually moves)** to avoid `CGWarpMouseCursorPosition` rounding jitter or cursor drift under the sandbox and 2x Retina displays (1 physical pixel = `0.5pt`).
- **Acceptance criteria**:
  - `ColorConversion` provides pure conversion functions and boundary tests (pure black, pure white, grayscale, saturated colors, translucent compositing).
  - Copy results strictly match the currently selected format in the magnifier; `W/A/S/D` nudging stably steps single physical pixels on Retina displays with correct boundary clamping.

### R4a. Pin Mirror Flip (Horizontal / Vertical)
- **Current state and gap**: [`PinWindow.swift`](../PinSnap/Pin/PinWindow.swift) and [`PinContentViews.swift`](../PinSnap/Pin/PinContentViews.swift) support scaling, opacity, clockwise/counterclockwise 90° rotation, click-through, copy/save/OCR/barcode scan, but not horizontal or vertical flipping.
- **Requirement highlights**:
  - Image pin context menus and shortcuts support horizontal flip and vertical flip, correctly combined with `rotationQuarterTurns` rotation state (extend [`PinGeometry.swift`](../PinSnap/Pin/PinGeometry.swift) and [`RenderEngine.swift`](../PinSnap/Annotation/RenderEngine.swift)).
  - Copy, save PNG, OCR, and QR/barcode recognition export results strictly match the pin's current visual orientation.
- **Acceptance criteria**:
  - Any combination of rotation (0°/90°/180°/270°) and horizontal/vertical flip produces consistent pixel orientation in display and export, with pure geometry and rendering unit tests added.

### R4b. Pin Re-Annotation
- **Current state and gap**: existing pins cannot directly re-enter annotation mode to add arrows, mosaics, or text.
- **Requirement highlights**:
  - For image pins only: press `Space` when focused or use the context menu "Annotate" to enter re-annotation mode; support confirming/applying or cancelling/restoring without breaking non-editing drag and wheel zoom.
  - **Standalone floating toolbar**: extract the existing annotation toolbar embedded in the full-screen `OverlayWindow` into a standalone floating `NSPanel` that can attach outside `PinWindow`, ensuring very small pins (such as 80×40) can display the full toolbar.
  - **Coordinate system and overlay strategy**: before entering re-annotation, bake the base image according to the current rotation/flip visual orientation, then perform vector annotation and scale mapping in pin logical pixel coordinates to avoid distortion from stacking rotation + flip + scale + vector annotation transforms; clarify canvas bounds when `hasBakedShadow == true` (avoid double shadows or clipping annotations).
  - **Focus and shortcut boundaries**: after entering re-annotation, `Esc` only cancels/exits annotation mode without closing the pin; in text annotation editing mode, `Space` inputs a normal space and does not trigger exit.
- **Acceptance criteria**:
  - After confirming annotation, the pin image updates with no leftover temporary toolbar/focus state; after cancelling, image, scale, and window position exactly match the pre-operation state.
  - Annotations on a zoomed pin align pixel-for-pixel between preview and final export (add coordinate mapping tests).

### R5. Pin Management Enhancements
- **Current state and gap**: [`PinManager.swift`](../PinSnap/Pin/PinManager.swift) maintains a flat pin list; although `closeAll()` exists, [`StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) does not expose a "Close All Pins" menu entry, and batch show/hide, thumbnails, and content replacement are missing.
- **Requirement highlights**:
  - **Close all pins**: expose "Close All Pins" in the menu bar (enabled when pins exist).
  - **Hide / show all pins**: support a menu item and global hotkey to toggle all pins at once without losing each pin's position, scale, rotation, flip, opacity, and click-through state.
  - **Pin thumbnail mode**: use the context menu or shortcut to collapse a large pin into a small thumbnail, and repeat to restore original size and position.
  - **Pin shadow toggle**: support per-pin or global window shadow toggling (`hasBakedShadow == true` explicitly disables or clearly indicates, avoiding double shadows).
  - **Replace pin content (`⌘V`)**: on a focused pin, press `⌘V` to replace its content with valid current clipboard content (reusing `PasteboardService` safety validation). Note that [`PinWindow.swift`](../PinSnap/Pin/PinWindow.swift) is `.nonactivatingPanel` and `keyDown` currently ignores `.command` events, and the app is `LSUIElement` without a main Edit menu; explicitly handle `⌘V` in `performKeyEquivalent` and allow normal text paste while in text input mode.
  - **Close vs destroy / restore**: provide "Reopen Last Closed Pin" (bounded history depth, cleared on app quit), distinguishing temporary close from permanent destroy.
  - **Pin grouping** (can be R5's second sub-phase): support hiding, showing, or switching pin sets by group.
- **Acceptance criteria**:
  - After hiding then showing, all pin state (including click-through count and menu display) is identical.
  - When `⌘V` replacement fails (empty or oversized clipboard), keep the original pin content unchanged and show a brief hint.
  - No double shadows appear when `hasBakedShadow == true`.

### R6. Annotation Tools, Shift Constraints, Style Memory, and Selection Key Completion
- **Current state and gap**:
  - [`AnnotationModel.swift`](../PinSnap/Annotation/AnnotationModel.swift) lacks standalone lines, filled shapes, a dedicated highlighter/marker, and an eraser;
  - In [`SelectionView+Events.swift`](../PinSnap/Capture/SelectionView+Events.swift) and [`SelectionView+Drawing.swift`](../PinSnap/Capture/SelectionView+Drawing.swift), arrow keys only move the selection (1px / 10px), not keyboard selection resizing, and drawing shapes/arrows lacks `Shift` orthogonal/proportional constraints;
  - [`SelectionView.swift`](../PinSnap/Capture/SelectionView.swift) resets color, line width, font size, line style, export style, and `px / pt` unit on every new session.
- **Requirement highlights**:
  - **Line tool**: standalone line annotation independent of arrows, reusing solid/dashed/dotted styles and re-selection editing.
  - **Shape fill option**: rectangles, rounded rectangles, and ellipses support switching "stroke / fill" (combined with existing opacity adjustment for translucent fills).
  - **Highlighter / marker**: dedicated tool preset (thicker line width + translucent blending) to improve document highlighting efficiency.
  - **Eraser (finalized as object-level vector erase)**: clicking or dragging over existing vector annotations deletes them, directly reusing the existing `AnnotationHistory` undo/redo stack without introducing complex pixel mask layers.
  - **Drawing `Shift` assist constraints**: holding `Shift` while dragging rectangles/rounded rectangles/ellipses constrains to square/circle; holding `Shift` while drawing lines/arrows snaps to horizontal, vertical, and 45° directions.
  - **Cross-session persistence of default annotation styles and units**: remember the last used color, line width, font size, line style, arrow style, fill mode, export style, and `px / pt` unit, with one-click reset to defaults.
  - **Keyboard selection resize (avoiding system hotkey conflicts)**: keep arrow-key movement 1px / `Shift + arrow` 10px; **avoid `Ctrl + arrow`, which conflicts with macOS default Mission Control / Space switching**; use `Option + arrow` to expand the selection in that direction and `Option + Shift + arrow` to shrink from that edge, bounded by screen limits and minimum pixel size.
- **Acceptance criteria**:
  - New annotation tools and eraser fully support undo, redo, selection move/scale, and preview/export rendering consistency.
  - `Shift` orthogonal/proportional constraints and keyboard selection resizing have pure geometry unit tests, never go out of bounds or produce invalid negative width/height, and keep toolbar and size display in sync.

### Unified Capture-Mode Shortcut Plan (Avoiding M1 Key Conflicts)

| Key | Action | Status / Owner |
| :--- | :--- | :--- |
| `Esc` / `Enter` | Cancel or close current state / confirm copy | Existing |
| `C` / `Shift + C` | Copy current color value / cycle color format | Existing / R3 |
| `W` `A` `S` `D` | Nudge sampling point by 1 physical pixel when no selection and not editing | R3 |
| `U` | Toggle `px / pt` unit | Existing |
| `,` / `.` | Switch to previous / next capture history entry | R2 |
| `Tab` | Toggle window-level / element-level snapping (per R1 spike conclusion) | R1 |
| `Arrow keys` / `Shift + arrow keys` | Move selection 1px / 10px | Existing |
| `Option + arrow` / `Option + Shift + arrow` | Expand / shrink selection (avoiding system `Ctrl + arrow`) | R6 |
| `Delete` / `ForwardDelete` | Delete currently selected annotation | Existing |
| `⌘Z` / `⌘⇧Z` / `⌘S` / `⌘⇧E` | Undo / redo / save / exact size input | Existing |

---

## 4. P1: Efficiency and System Integration

### R7. Clipboard / Drag-and-Drop External Images and Rich-Text Pins
- **Current state and gap**: [`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift) currently reads in order `.png` -> `.tiff` -> app temp directory PNG file URL -> HEX color value -> plain text, without support for Finder external image files or HTML/rich-text cards.
- **Sandbox and parsing boundaries**:
  - **External image file permission boundary**: under App Sandbox, a `file://` URL written to the pasteboard by Finder `⌘C` does not automatically grant Powerbox file-read permission. First verify actual clipboard file promise / sandbox extension behavior; if the system does not allow arbitrary path reads, narrow to supporting **dragging image files onto the menu bar icon/pin** (`NSDraggingInfo` automatically grants read permission from the system) or **reading image files only from authorized directories and the app's temp directory**.
  - **Avoid Finder icon TIFF misread**: when copying an image file with Finder `⌘C`, the pasteboard often contains both a low-resolution file icon `.tiff` and a `file://` URL; current `readFirstValidImage()` prefers `.tiff`, causing the file icon to be pinned as an image by mistake. Route appropriately when both a file URL and icon TIFF are detected.
  - **Safe decoding limits**: external static images (PNG/JPG/JPEG/WebP/HEIC/TIFF/GIF first frame) must continue using pixel budgets, file size limits, symlink checks, and background decoding without blocking the main thread.
  - **HTML / rich-text pins**: evaluate limited safe rich-text rendering (no remote resource loading, no script execution, no arbitrary external network requests), keeping only basic typography and text color.
- **Acceptance criteria**:
  - Oversized files, corrupt files, and symlink bypasses are blocked with a brief hint without stalling the main thread.
  - Copying an image file in Finder does not mis-pin the file icon as an image; if HTML pins are supported, unit tests verify no network requests and no script execution risk.

### R8. Quick Save, Auto-Save, and Multi-Format Export
- **Current state and gap**: [`ImageSaveService.swift`](../PinSnap/Services/ImageSaveService.swift) only supports saving PNG via `NSSavePanel`; although `save.lastDirectoryBookmark` remembers the last save directory, that bookmark is generated for the parent directory after saving a single file via `NSSavePanel`. Under App Sandbox, `NSSavePanel` only authorizes the selected single file, not the parent directory, so it cannot be used for dialog-free silent writes of new files.
- **Requirement highlights**:
  - **Explicit directory authorization**: add a default save directory setting; the user must explicitly choose a directory via **`NSOpenPanel` (`canChooseDirectories = true`)** and reuse the `com.apple.security.files.bookmarks.app-scope` entitlement already declared in entitlements to persist a directory-level security-scoped bookmark.
  - **Silent quick save**: after the user configures and authorizes a default save directory, provide one-click dialog-free save (guide selection or fall back to `NSSavePanel` when unconfigured or authorization expired).
  - **Auto-save (optional, off by default)**: support rule-based saving on "copy/pin" and allow one-time skip.
  - **File naming template**: support common placeholders (such as `{yyyy}`, `{MM}`, `{dd}`, `{HH}`, `{mm}`, `{ss}`, `{counter}`), strictly sanitizing path separators, control characters, and `..` to prevent path traversal.
  - **Multi-format export**: support JPG (with quality adjustment), HEIC / WebP (depending on system ImageIO encoding support) in addition to PNG.
- **Acceptance criteria**:
  - Naming template parsing is a pure function covering invalid characters, path traversal blocking, duplicate-name counter increments, and empty-template fallback to default.
  - When the default save directory is invalid, deleted, or authorization is lost, show a clear prompt and allow re-authorization without silently losing images.

### R9. Preferences Window Refactor and Launch at Login
- **Current state and gap**: [`ShortcutSettingsWindowController.swift`](../PinSnap/Settings/ShortcutSettingsWindowController.swift) is currently a fixed non-scrollable `470×480` window holding only 5 shortcuts, ignored app Bundle IDs, and "copy as file object", already near its height limit; it also does not yet integrate `SMAppService` login items.
- **Requirement highlights**:
  - **R9a Settings window refactor (prerequisite)**: upgrade the settings window to a lightweight split/tab or scrollable native AppKit layout (such as General / Capture / Pin / Save / Shortcuts / Updates) to provide room for new settings from R5, R8, R10, and R16.
  - **R9b Launch at login**: use macOS 14+ native `SMAppService.mainApp` for the launch-at-login toggle and accurately reflect the real state in System Settings (including `.requiresApproval` guidance).
- **Acceptance criteria**:
  - No third-party login item dependency; window layout does not overflow or clip after shortcut count expansion.
  - Launch-at-login toggle state stays in sync with actual system registration; test environments can inject a mock service to verify each state branch.

### R10. Global Hotkey Expansion
- **Current state and gap**: [`ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) currently defines 5 global hotkeys: `capture`, `pin`, `captureLastRegionCopy`, `captureLastRegionPin`, `captureOCR`.
- **Requirement highlights**:
  - Land after **R9a settings window refactor** completes, adding optional hotkeys alongside corresponding features (**keep `defaultShortcut == nil`** to avoid occupying users' existing shortcuts, consistent with the current `rawKeyCode < 0` clear logic):
    - Hide / show all pins (with R5)
    - Disable all click-through
    - Reopen last closed pin (with R5)
    - Delayed capture (with R16)
    - Open whiteboard pin (with R13)
  - Continue reusing existing conflict detection, suspending global hotkeys during recording, and failure rollback mechanisms.
- **Acceptance criteria**:
  - New hotkeys remain compatible with older `UserDefaults` storage and upgrades do not lose existing configuration.
  - Conflict detection and rollback unit tests cover the new actions.

### R16. Delayed Capture (Countdown Trigger)
- **Current state and gap**: currently only immediate capture is supported, making it inconvenient to capture context menus, hover tooltips, or system popovers.
- **Requirement highlights**:
  - Support countdown capture triggered from the menu bar or an optional global hotkey (presets 3s / 5s, or customizable seconds in settings).
  - During countdown, show a lightweight non-modal overlay hint (ignores mouse events, does not steal focus, and the overlay window is excluded from capture), with `Esc` or menu item to cancel at any time.
  - Refuse stacked triggers when an active capture/scroll capture session exists, following existing single-session concurrency constraints.
- **Acceptance criteria**:
  - Countdown state machine and cancellation/re-entry protection have independent unit tests (not relying on fixed `sleep`).
  - Captured frames do not include the countdown hint overlay.

### R11. Cross-Screen Single Selection
- **Current state and gap**: [`CaptureSession.swift`](../PinSnap/Capture/CaptureSession.swift) creates a full-screen overlay based on the single display under the mouse and cannot span two displays in one drag.
- **Requirement highlights**:
  - Build coordinated capture overlays and a selection coordinate system for all displays, supporting cross-screen dragging and correctly stitching images from different screens.
  - Correctly handle mixed DPI (such as Retina internal + non-Retina external), unaligned layouts, and negative coordinate origins.
  - Evaluate memory peaks when capturing multiple displays simultaneously and cancellation release paths, and list explicit manual verification items for real multi-display hardware.
- **Acceptance criteria**:
  - Pure coordinate mapping and cross-screen crop/stitch functions have complete unit tests (including mixed scales and negative-offset layouts).
  - After cancel or completion, all display overlay windows are released at once.

---

## 5. P2: Ecosystem and Advanced Capabilities

### R12. CLI Command-Line Control
- **Current state and gap**: the app does not support triggering capture, pinning, or specified-region capture via command-line arguments or external scripts.
- **Sandbox IPC boundaries**:
  - Under App Sandbox, `DistributedNotificationCenter` drops cross-process `userInfo` and cannot return synchronous exit codes; Unix Domain Sockets under shared paths such as `/tmp` are also restricted by sandbox access.
  - Therefore clarify CLI positioning and design in layers first:
    - **Lightweight one-way trigger**: trigger capture, pin clipboard, show/hide pins, or open whiteboard via a custom URL scheme with strictly validated parameters (reject arbitrary external write path parameters to prevent path traversal and unauthorized writes).
    - **If synchronous exit codes / return values are needed**: evaluate a restricted same-user local communication channel based on an App Group shared container (involving new entitlements and security audit).
- **Acceptance criteria**:
  - Clarify parameter validation, unauthorized rejection, error codes, and timeout behavior; when there are no CLI requests, idle memory and launch speed are unaffected.

### R13. Whiteboard Pin
- **Current state and gap**: currently no ability to create a solid-color blank pin window and draw/annotate directly on it.
- **Requirement highlights**:
  - Support creating whiteboard pins with custom background color and default size, reusing **R4b** pin re-annotation and floating toolbar.
  - Usable as a temporary scratchpad or screen presentation writing board, supporting clear, copy, and save PNG.

### R14. Multi-Language Localization
- **Current state and gap**: in historical versions, menu, toolbar tooltip, dialog, and settings UI copy was hardcoded in Simplified Chinese.
- **Requirement highlights**:
  - Migrate to String Catalog (`.xcstrings`) or standard `.strings`, prioritizing Simplified Chinese (`zh-Hans`) and English (`en`).
  - Stay consistent with the bilingual positioning of [`README.md`](../README.md) / [`README.zh-CN.md`](../README.zh-CN.md).
- **M3 delivered scope**: `zh-Hans.lproj` / `en.lproj` standard `.strings` and in-app language preference switching are provided, covering all user-visible copy including menu bar, pin context menus, settings window, capture toolbar and hints, permission/error dialogs, save panel, scroll capture panel, update prompts and install errors, and clipboard/OCR/barcode status hints; source code no longer keeps inline Chinese fallbacks or hardcoded Chinese strings, enforced by unit tests for key completeness, placeholder consistency, and banning hardcoded Chinese.

### R15. Developer Signing and Notarization
- **Current state and gap**: current release artifacts are ad hoc signed and not notarized; manually downloaded zips are blocked by Gatekeeper, and Screen Recording permission is more likely to break after upgrades.
- **Requirement highlights**:
  - With an Apple Developer account, optionally enable Developer ID signing, notarization, and stapling in the release workflow while keeping local development ad hoc signed by default without requiring an account.
  - **Must synchronously update three existing strict verification chains**:
    1. [`Scripts/package-release.sh`](../Scripts/package-release.sh) currently hardcodes acceptance of only ad hoc signing;
    2. [`Scripts/install-latest.sh`](../Scripts/install-latest.sh) currently hardcodes acceptance of only ad hoc signed packages;
    3. [`PinSnap/Update/UpdateBundleVerifier.swift`](../PinSnap/Update/UpdateBundleVerifier.swift) currently only verifies signature validity, not signature identity continuity (Team ID / designated requirement).
  - Synchronously update corresponding release/install boundary tests, and clarify a smooth transition and verification strategy from ad hoc versions to Developer ID versions.
  - Note: daily development and CI do not depend on a paid account.

---

## 6. Suggested Roadmap

1. **M1 (polish daily high-frequency flow + key feasibility verification)**:
   - R3 color picker multi-format and virtual pixel nudging
   - R6 annotation tools, Shift constraints, style memory, and conflict-free keyboard selection resizing
   - R4a pin horizontal/vertical flip
   - R2 capture history replay (cropped-image in-memory stack)
   - R1 sandbox `AXUIElement` feasibility spike (output decision conclusion without blocking M1 delivery)
2. **M2 (strengthen pins, workflows, and system integration)**:
   - R9a preferences window refactor (prerequisite unlock)
   - R5 pin show/hide / close all / thumbnails / shadow / `⌘V` replace / restore last closed
   - R10 global hotkey expansion
   - R4b pin re-annotation (extract standalone floating toolbar)
   - R16 delayed capture
   - R8 explicit-directory-authorized quick save, auto-save, and multi-format export
   - R9b launch at login (`SMAppService`)
   - R7 clipboard/drag-and-drop external images and safe rich-text pins
   - R1 (decide implementation approach or adjust scope per M1 spike conclusion)
3. **M3 (advanced and ecosystem expansion)**:
   - R11 cross-screen single selection -> R13 whiteboard pin -> R14 multi-language localization -> R12 CLI control (respecting sandbox IPC boundaries) -> R15 developer signing, notarization, and verification chain upgrade (when conditions permit).

## 7. General Constraints During Implementation

- Follow existing repository engineering conventions: separate pure computation logic from AppKit/system services and add independent unit tests (no real permission dialogs, no user clipboard pollution, no fixed `sleep`).
- When adding or changing permissions, sandbox entitlements, clipboard reads, file writes, IPC, or release signature verification boundaries, follow least privilege and audit according to [`.agents/skills/security-and-hardening/SKILL.md`](../.agents/skills/security-and-hardening/SKILL.md).
- Any permission, window-level, multi-display, or interaction behavior that cannot be verified in headless tests must be listed under "manual real-device verification required" on delivery.
