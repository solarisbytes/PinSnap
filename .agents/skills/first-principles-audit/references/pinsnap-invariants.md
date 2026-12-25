# PinSnap Audit Invariants and High-Risk Regression Catalog

This file is used to quickly load PinSnap's core invariants during audits. On conflicts, follow the requirement-source priority in `SKILL.md` and note contract drift.

## 1. App, Session, and Resource Lifecycle

- The app is a menu bar agent: `LSUIElement = true`, `NSApp.setActivationPolicy(.accessory)`, normally no Dock icon; `NSStatusItem` is strongly held by long-lived objects such as AppDelegate. The only explicit exception: while the user explicitly opens an out-of-process `NSSavePanel`, temporarily elevate to `.regular` and call `NSApp.activate()` to avoid the macOS 14+ agent app first-click "Save" unresponsiveness, and idempotently restore `.accessory` on save/cancel/abnormal exit.
- At most one active CaptureSession exists at a time. Repeated triggers from consecutive F1, slow capture, or permission dialogs must not stack overlays or concurrently write shared session state.
- All exit reasons (copy, pin, cancel, OCR copy, failure exit) converge on a unified idempotent cleanup path: orderOut and release overlay/toolbar/magnifier windows, clean text editing and session UndoManager, cancel async tasks, and restore necessary keyboard focus.
- Cancelling or exiting a capture session must never close or modify the user's existing PinItems; a new capture session only cleans up its own resources.
- After closing a pin, ending a session, or quitting the app, no windows or full-screen images may remain strongly retained by closures, global monitors, `Timer`s, `Task`s, or managers.
- AppKit controls and window changes execute only on the main thread/main actor; after async capture or OCR completes, verify session identity and non-cancelled state.

## 2. Capture, Overlay, and Permission Boundaries

- Capture a static frame via `SCScreenshotManager` first, and only create/show the capture overlay after success, preventing the app's own dark overlay or toolbar from being captured into the background.
- Map the mouse's `NSScreen` to `SCDisplay` using display ID; do not assume array index order matches.
- Single-screen capture mode creates an overlay only on the screen under the mouse and clamps the selection; the approved R11 cross-screen selection may create coordinated overlays on each display for physical multi-display setups and allow cross-screen selections (if any slice fails, report explicitly and leave no overlays; during cancel/save panels, handle all overlay windows together). Pins themselves always allow cross-screen dragging.
- Overlay `canBecomeKey` and display activation behavior must ensure Esc, Enter, and arrow keys are reachable; invisible/transparent overlays must not remain and intercept underlying mouse events.
- Global hotkeys prefer Carbon `RegisterEventHotKey`; default F1/F3 are configurable and unregisterable; do not request Accessibility permission for this and do not introduce global `CGEventTap` keyboard interception.
- Permission checks/requests use the Screen Capture API. On denial, non-restarted effect, or capture errors, never show a blank overlay or silently enter a failed state; authorization guidance must include a "Recheck" path.
- The current capture UI does not enter the background source image; existing user pins remain in the background by default (unless a newly approved requirement changes this rule).

## 3. Coordinates, Retina, and Pin Geometry

- Clearly distinguish AppKit global points (bottom-left origin), Quartz (top-left origin), screen-local points, and `CGImage` pixels.
- AppKit -> Quartz vertical conversion: `quartzY = primaryMaxY - appKitMaxY`; in-screen top offset: `topOffsetY = screenFrame.maxY - appKitRect.maxY`.
- `scaleX = imagePixelWidth / screenFrame.width`, `scaleY = imagePixelHeight / screenFrame.height`; never hardcode 2.0; pixel crop aligns to integers and clamps to image bounds.
- Selection size UI displays pixels; arrow keys move 1 screenshot pixel, Shift + arrow keys move 10 screenshot pixels.
- The initial AppKit frame of a pin generated from a selection on screen S equals the selection's point frame directly; never assign pixel width/height to window point dimensions.
- Clipboard image default point size is derived from the current screen scale, initially no more than 80% of the screen's visible width/height while preserving aspect ratio; cross-screen dragging does not recompute visual point size.
- Mouse-anchored zooming keeps the image content point under the cursor as stationary as possible; zoom is limited to 10%–1000%. Rotation keeps the visual center, 90°/270° swaps window width/height, and rotation does not repeatedly resample from the previous output.

## 4. Pin Interaction and Click-Through Recovery

- Pin window layer starts with `.floating` as baseline and adjusts if needed; Space/fullscreen behavior uses explicit `collectionBehavior` and real testing; do not default to `.screenSaver` to mask issues.
- Dragging beyond the threshold does not trigger double-click close; four rotations restore visual orientation and image quality; text/color/image pin content types and copy behavior are consistent.
- Opacity is 10%–100%; besides Ctrl+scroll, provide an alternative entry (avoid system Accessibility gesture interception).
- After `ignoresMouseEvents = true`, the pin's own menu and shortcuts cannot be relied on; the menu bar "Disable All Click-Through" must always be reachable and idempotent, iterating `PinManager` to restore all pins.

## 5. Rendering, Annotation, Color, and OCR Consistency

- Copy, image pin, and PNG save share the same RenderEngine output pipeline; no exit may have different cropping or annotations.
- Annotation coordinates bind to original screenshot local points (bound to content, not the floating selection); moving/resizing the selection only changes export crop bounds; the undo stack belongs to the current CaptureSession.
- IME works normally during text editing: Esc prioritizes ending/cancelling editing rather than exiting the session, `Cmd+Z` prioritizes text-editing undo, and C does not trigger during text input or with modifiers.
- Blur/mosaic computes radius or block size correctly at pixel scale and crops blur results back to the original extent; redaction results must be baked into exported pixels, not a removable overlay.
- Color picking converts to sRGB then generates `#RRGGBB`; the magnifier window ignores mouse events, does not steal key window, and does not enter export.
- OCR uses local Vision `.accurate` in the background; language lists are validated against device support, and empty results or failures never overwrite the user's original clipboard with an empty string.

## 6. Files, Sandbox, Privacy, and Test Honesty

- App Sandbox is enabled; file saves obtain authorization through `NSSavePanel`. Remembering directories across launches for silent writes must correctly save/restore security-scoped bookmarks, falling back on failure rather than silently writing to the wrong location.
- When the user cancels save or writing fails, do not exit the capture session or close pins, and do not corrupt old files or the last successful path; only successful saves end capture export according to the rules.
- Do not log screenshots/OCR/clipboard text or upload them to the network; logs use `OSLog.Logger`, and the SwiftLint custom rule forbids `print`.
- Unit tests must not trigger real permission dialogs, pollute the user's clipboard, or depend on physical multi-display; permission, multi-display, Space, and signed sandbox differences are listed as real-device `UNVERIFIED` items rather than disguised as `PASS`.
- Passing tests must not rely only on mocks proving themselves: coordinates, cancellation races, permission failures, rendered pixels, and failure rollback need falsifiable assertions.

## 7. Engineering and CI Invariants

- `project.yml` is the single source of truth for the Xcode project; the generated `.xcodeproj` is not committed; run the generation script after adding/removing Swift files.
- Swift 6 strict concurrency and warnings-as-errors must not be bypassed with casual `@unchecked Sendable` / `nonisolated(unsafe)`.
- SwiftFormat manages formatting, SwiftLint strict manages quality; ShellCheck and actionlint protect scripts and workflows.
- `Scripts/verify.sh` runs `check-repo.sh` + lint + analyze + test; `check-repo.sh` scans files directly instead of relying on `git diff --check`, which is empty in a clean CI workspace.
- CI and Release workflows use the repository's self-hosted runner (`[self-hosted, macOS, ARM64]`); `ci.yml` keeps the fork-PR skip condition and additionally verifies Release builds; local builds and tests use ad hoc signing by default (no developer account needed); passing CI does not equal real-device verification of all TCC permission interactions.

## High-Risk Counterexample Checklist (Try to Construct First)

These are **high-risk patterns** derived from requirement review and engineering structure, not claims that these bugs have occurred historically:

| Risk Category | Counterexample to Construct First |
| --- | --- |
| Self-captured overlay | Make the capture service return slowly and verify the overlay appears only after the image returns |
| Retina double size | Capture 400×200 pt on a 2x screen and verify the image is 800×400 px but the pin window is 400×200 pt |
| Negative-origin vertical offset | Place a secondary screen above/left of the main screen and verify selection crop and in-place pin do not flip offset |
| Cancellation race | Start async capture then immediately press Esc, then let the old request succeed; assert no dialog and no focus steal |
| Repeated hotkey re-entry | Fire the global shortcut repeatedly while capture is unfinished; assert still only one session |
| Click-through deadlock | Enable `ignoresMouseEvents` on all pins and restore once from the menu bar; assert all become interactive |
| Annotation coordinate drift | Add annotations then move/resize the selection; verify exported annotations remain attached to the original screenshot content |
| Text/capture key conflict | Press Enter/Esc/letter C during CJK IME composition; verify no accidental commit or session exit |
| Blur edge leakage | Apply Gaussian blur at the selection edge; verify output extent is unchanged and sensitive pixels cannot be directly restored |
| Failure corrupting old state | Inject file write failure/empty OCR/invalid clipboard; assert old clipboard is not overwritten and healthy pins are not closed |
| Test illusion | Review whether permission/clipboard tests read/write the host's real environment or count "skipped" as success |
