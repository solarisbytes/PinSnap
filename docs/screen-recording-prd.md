# PinSnap Screen Recording Requirements and Architecture Design Document

> Note: Milestone 1 (M1 — silent MP4 screen recording with H.264/AVAssetWriter, HUD, dedicated recording region selector with its own confirmation toolbar, menu items, customizable unassigned-by-default `recordScreen` shortcut with carbonID 12, bookmark/save-panel destinations, budgets, and orphan partial cleanup) is implemented in the working tree, with deterministic unit tests. Milestones M2 (system audio, pause/resume, settings section, post-save actions) and M3 (microphone, `pinsnap://record` URL command, completion preview) are **not implemented**. A standalone, capped MP4-to-GIF export (menu-bar source picker/last recording, 10 fps, bounded dimensions, explicit ≤15 s range, infinite loop, cancellation, and atomic commit) is implemented separately without changing the MP4 capture pipeline. All manual real-device verification items in §8 (TCC prompts and revocation, real MP4 playback/duration/static-tail accuracy, HUD/border self-capture exclusion, multi-display/fullscreen Space behavior, cross-volume bookmark/Powerbox saves, quit mid-recording, budget auto-finish on hardware) remain **UNVERIFIED** pending physical device testing. PinSnap enables the macOS App Sandbox ([`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)) and follows Swift 6 strict concurrency, macOS 14.0+ native AppKit, and zero runtime third-party dependency constraints ([`AGENTS.md`](../AGENTS.md)).
>
> **Document Lifecycle**: following repository documentation conventions, once milestones ship, unfinished enhancements and manual verification items are consolidated into [`TODO.md`](../TODO.md) and this transitional PRD is retired from the tree (remaining in Git history).

---

## 1. Feature Overview

Add lightweight, region-first video recording to PinSnap alongside still capture, scrolling capture, OCR, and screen pinning. Users select an on-screen region (or a display), optionally include cursor/system audio, record to an MP4 (H.264) file with minimal main-thread overhead, and save or copy the result without leaving the menu bar workflow.

### Relationship to Existing Capture Capabilities

- **Selection geometry reuse**: reuse `CoordinateConverter`, `SelectionGeometry`, and `WindowSnappingService` in a dedicated recording selection overlay rather than coupling recording to the screenshot capture session and annotation toolbar.
- **Streaming reuse**: `SCStreamScrollFrameSource` in [`ScrollFrameSource.swift`](../PinSnap/Capture/ScrollFrameSource.swift) already proves long-lived `SCStream` configuration (`32BGRA`, `sourceRect`, `queueDepth`), scoped pixel-buffer delivery, and interruption mapping (`systemStoppedStream` code `-3821`, permission revocation, display changes). Recording builds on those patterns, **not** on scroll stitching or polling fallback (polling is unacceptable for video).
- **Own-window exclusion**: follow the `excludingWindowNumbers` filter approach in [`ScreenCaptureService.swift`](../PinSnap/Capture/ScreenCaptureService.swift) and the coordinator extra-exclusion provider pattern in [`AppDelegate+Capture.swift`](../PinSnap/App/AppDelegate+Capture.swift) so recording borders and the floating HUD never appear in the video.
- **Save pipeline**: reuse the user-selected read/write sandbox entitlement, directory security-scoped bookmark persistence, and filename template conventions from [`SavePreferencesStore.swift`](../PinSnap/Settings/SavePreferencesStore.swift), but write video directly to disk via `AVAssetWriter` instead of routing through `ImageSaveService`.

---

## 2. Baseline Decisions and Scope Boundaries

| Decision | Baseline Conclusion | Notes |
| :--- | :--- | :--- |
| **Product positioning** | Lightweight, region-first MP4 recorder | Not a full video editor or screen studio replacement. No timeline editing, camera PiP, or click-highlight/auto-zoom in MVP. |
| **Capture and encoding pipeline** | **`SCStream` + `AVAssetWriter` (H.264 MP4)** | Do **not** use `SCRecordingOutput` in the shared baseline path because PinSnap supports macOS 14.0 and `SCRecordingOutput` is macOS 15+. |
| **Primary frame rate and quality** | 30 fps default (60 fps option); configurable resolution cap | Default 30 fps keeps Retina CPU/power cost modest; 60 fps is a per-user setting. Cap long edge (e.g., native / 2560 / 1920) instead of blindly encoding full 2x Retina pixel grids. |
| **Audio scope strategy** | Phase 1 silent video; Phase 2 system audio; Phase 3 microphone | Start with a single audio track at a time (off / system audio / microphone) to avoid real-time mixing complexity. System-audio + mic mixing is deferred. |
| **System audio** | `SCStreamConfiguration.capturesAudio = true` | Available since macOS 13.0 and covered by Screen Recording TCC permission; requires `.audio` sample handling and audio input on `AVAssetWriter`. |
| **Microphone** | Deferred to Phase 3; separate least-privilege review | Requires `com.apple.security.device.audio-input` in [`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements) and `NSMicrophoneUsageDescription` in [`Info.plist`](../PinSnap/Info.plist). Not added in Phase 1. |
| **GIF export** | Capped post-export from MP4 via AVAssetReader + ImageIO | Kept outside live capture; width ≤960 px, total pixels ≤960×540, 10 fps, infinite loop, and explicit ≤15 s range per export. Original MP4 is preserved, track display transforms are applied via AVVideoComposition, and commits use atomic writes to the selected URL; APNG/WebP/HEIF animations are not enabled. |
| **Pause / resume** | Deferred to Phase 2 (Phase 1 has start / stop / cancel) | Keeps timestamp state machine simple in Phase 1; Phase 2 introduces explicit cumulative offset tracking. |
| **Polling fallback** | **Forbidden for video recording** | Unlike scrolling capture, recording never falls back to `PollingScrollFrameSource` or timer-based `SCScreenshotManager` loops. Stream start failure surfaces a clear error. |
| **URL scheme** | `pinsnap://record` opens selection UI only (optional) | Never silently start recording in the background from an external URL; preserve user consent. External URLs cannot pass arbitrary write paths. |

### Non-Goals for MVP

- Real-time audio mixing (system + microphone), camera overlays, live drawing/annotations burned into video.
- Non-MP4 containers (MOV can be considered later if trivial via the same writer path), hardware-specific ProRes encoding guarantees, HDR/Dolby Vision mastering.
- Background/unattended recording triggered by scripts, URL schemes, or hotkeys without visible on-screen recording UI.

---

## 3. Functional Requirements

### 3.1 Entry Points

| Entry | Requirement | Implementation Details |
| :--- | :--- | :--- |
| **Dedicated recording region selector** | Primary region-selection UI, separate from screenshot capture | Menu/hotkey entry opens a live dimmed overlay on every display with no screenshot annotation toolbar, magnifier, or history. Drag on one display to create a selection, move or resize it with handles, then confirm from the recording-only toolbar (Record/Cancel); releasing the mouse never auto-starts. Esc or right-click cancels; when window snapping is enabled, clicking a window selects it for adjustment. The screenshot toolbar has no Record button. |
| **Menu bar menu** | Always-accessible entry and active-recording status | Add "Record Screen" to [`StatusBarController.swift`](../PinSnap/App/StatusBarController.swift), plus a visible "Stop Recording" / recording-in-progress menu state while active. Menu opening while recording must not steal capture content (menu is excluded or outside `sourceRect` where applicable, and own windows are filtered). |
| **Global shortcut** | Customizable `HotKeyAction` for entering record-selection mode | Add `recordScreen` (`carbonID: 12`) to `HotKeyAction` in [`ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift). Default shortcut: **none (unassigned)** by default to avoid conflicts (see Open Decisions §9); must pass `HotKeyShortcut.isValid` and uniqueness checks when assigned. |
| **URL command (optional)** | `pinsnap://record` opens the recording selection flow | Extend `URLCommandRouter` allowlist in [`URLCommandRouter.swift`](../PinSnap/Services/URLCommandRouter.swift) with zero path parameters. Reject any attempt to pass output paths. |

### 3.2 Selection, Scope, and Pre-Start Options

- Support **region recording** on a single display first; cross-display selection is out of scope. Each drag is clamped to the display where it began. After releasing, the selection stays editable (move/resize handles and pixel size label) until the user explicitly clicks Record in the dedicated recording toolbar.
- **Dimension normalization**: after mapping AppKit local selection to display pixels via `CoordinateConverter.pixelCropRect`, round output width/height **down to even integers >= 2** and recompute `SCStreamConfiguration.sourceRect` from the pixel-aligned rectangle so aspect ratio does not stretch (mirroring `ScreenCaptureService.captureRegion`).
- Allow toggling before start (via compact popover/options or preferences):
  - Show cursor (`showsCursor`) — default **on** for recording (distinct from still capture, where it is `false`).
  - Frame rate: 30 fps (default) or 60 fps.
  - Output resolution cap: Native pixels / Long edge 2560 / Long edge 1920 (must still yield even dimensions).
  - Audio source: Off (Phase 1) → System Audio (Phase 2) → Microphone (Phase 3).

### 3.3 Recording Session and State Machine

Pure state machine (`RecordingSessionState`) with an explicit generation/token per session so stale stream callbacks or delayed `finishWriting` completions cannot mutate a newer session:

```text
idle -> preparing -> recording -> stopping -> finished
                     |    |                       
                     |    +----> cancelling -> idle
                     +--------------> interrupted(reason)
```

- **States**: `idle`, `preparing` (filter/stream/writer setup; cancelable), `recording`, `paused` (Phase 2, `recording <-> paused`), `stopping`, `cancelling`, `finished(URL)`, `interrupted(RecordingInterruptionReason)`.
- **Idempotency**: repeated Stop or Cancel actions are safe no-ops once leaving `recording`/`paused`. Pressing global shortcut or menu item during active recording must not spawn a second concurrent session (either focus/bring forward the HUD or trigger Stop — choose one deterministic behavior; baseline: surface "Stop Recording" action rather than silently starting).
- **Pre-start readiness**: begin writer session only on the first `.complete` video frame with a valid presentation timestamp (PTS). Show elapsed timer `00:00` starting from first encoded frame, not from UI click, so startup latency is not counted as blank video.
- **In-recording HUD**:
  - Red/accent border around the recorded region (`sharingType = .none` on all PinSnap HUD/border windows).
  - Draggable floating control bar (`NSPanel`, non-activating, `.accessory`-friendly, `sharingType = .none`), placed outside the recorded region when screen space permits:
    - Elapsed time (`mm:ss`, or `hh:mm:ss` past one hour), warning color near budget limits.
    - Pause/Resume button (Phase 2).
    - Stop button (primary).
    - Cancel/Discard button (with confirmation only if > a small threshold such as 5 s to prevent accidental taps, or immediate discard — keep single-click discard predictable and state it in UI).
  - Menu bar icon/badge or menu title reflects active recording so recording is never covert.

### 3.4 Interruptions and Error Handling

Map `SCStream` failures and `SCStreamDelegate.stream(_:didStopWithError:)` into `RecordingInterruptionReason` (following the model in `ScrollCaptureCoordinator+Source.swift`):

- **Menu bar "Stop Sharing" (`systemStoppedStream`, raw value `-3821`)**: treat as user/system termination — **gracefully finalize and save** the frames recorded so far (if at least one frame was written), and inform the user the system stopped the stream. Distinguish this from fatal corruption.
- **Screen Recording permission revoked (`userDeclined` or capture permission error)**: stop capturing, attempt to finalize already-written frames if the writer is healthy, and route guidance through existing `PermissionPromptCoordinator` / `PermissionService` without stacking dialogs.
- **Display disconnected or geometry/configuration change**: finalize what was captured and mark session finished with a warning (do not stretch or write into mismatched dimensions).
- **Writer/disk failure (disk full, writer error)**: stop stream immediately, cancel `AVAssetWriter` if it cannot finish, clean up `.partial` file, and show a non-blocking error alert with actionable message. Never log raw frame contents or full personal directory names unnecessarily.

### 3.5 Output, Saving, and Copying

- **Temporary staging**: write to a unique file inside the app container temporary/caches directory, e.g. `~/Library/Containers/<bundle-id>/Library/Caches/Recordings/<UUID>.partial.mp4`. Never write directly into user folders with partial extensions.
- **Final move**: on `finishWriting` success, atomically move to the target URL:
  - Default target directory from `SavePreferencesStore` default-directory bookmark (with balanced `startAccessingSecurityScopedResource` / `stopAccessingSecurityScopedResource`) and `SaveFileNameTemplate` naming (extension `.mp4`), with collision-safe suffix `-1`, `-2`, etc.
  - If no default directory is configured, present an `NSSavePanel` (MP4 file type) for the user to pick the destination.
- **Post-recording actions**: after save, offer a compact completion HUD / notification-style panel or reuse existing save completion preferences:
  - Reveal in Finder.
  - Copy video file to clipboard as a file URL (respecting pasteboard safety; do not overwrite clipboard without explicit user action unless user enabled auto-copy preference, default off for video).
  - Keep silent by default (no forced sound or modal dialog on completion).

---

## 4. Technical Design and Pitfall Controls

### 4.1 Stream Configuration

| Parameter | Setting | Rationale |
| :--- | :--- | :--- |
| `sourceRect` | Display-local top-left rect derived from pixel-aligned crop rect | Precise region capture without post-crop CPU work |
| `width` / `height` | Even pixel dimensions after applying resolution cap (`scalesToFit = true`) | H.264 macroblock alignment; avoids writer/encoder rejects on odd sizes |
| `pixelFormat` | `kCVPixelFormatType_32BGRA` | Matches existing `SCStream` pipeline and hardware H.264 encoder path |
| `minimumFrameInterval` | `1 / fps` (`CMTime(value: 1, timescale: 30)` etc.) | Request target frame rate; still handle variable actual delivery |
| `queueDepth` | Bounded small queue (e.g. 5–8) | Prevent unbounded buffering when encoder/writer briefly stalls |
| `showsCursor` | User option (default `true`) | Composited by ScreenCaptureKit, independent of PinSnap overlays |
| `capturesAudio` | `false` in Phase 1; user option in Phase 2 | Avoids needing microphone permission for silent/system-audio paths |
| `excludedWindows` | Border windows, HUD panel, and other PinSnap transient windows | Combined with `sharingType = .none` on those windows |

### 4.2 Sample Buffer Filtering and Duration Accuracy

1. **Frame status filtering**: inspect `CMSampleBuffer` attachments for `SCStreamFrameInfo.status`. Only append video frames with status `.complete` to the video input. Ignore `.started`, `.blank`, `.idle` frames for content encoding (or handle `.idle` only via duration extension, never as new visual content).
2. **Monotonic PTS**: track the last appended PTS per media type. Drop non-monotonic or invalid PTS samples and count drops. Never call `startSession` twice on the same writer.
3. **Tail duration correction**: because `.idle` frames are skipped, the last appended frame's duration may be tiny when the screen is static right before Stop. On stopping, end the session at the last observed sample timestamp (`finishSession` / end time on the writer input or explicit `endSession` handling) so a static final 3 seconds still play for 3 seconds rather than ending abruptly at the last frame's start time. Implement timeline math in pure `RecordingTimeline` and unit test it.
4. **Pause/resume timeline (Phase 2)**: maintain `cumulativePausedDuration` and subtract it from incoming sample timestamps (or track an offset so encoded PTS stays continuous with no gap and no duplicated pause interval). Audio samples must undergo the same offset mapping to avoid A/V drift.

### 4.3 Writer Backpressure and Performance

- `AVAssetWriter` and `AVAssetWriterInput` are driven on a **dedicated serial dispatch queue** (not the main actor, and not synchronously blocking the `SCStream` sample delivery queue).
- Before appending, check `input.isReadyForMoreMediaData`. If false, drop the sample, increment `droppedFrameCount`, and continue; never block the stream callback. Surface a warning state if dropped frames exceed a threshold (e.g., > 30 dropped frames in a sliding window) so the user knows system load is high.
- `finishWriting` is asynchronous with a completion timeout guard and cancellation safety; UI must stay responsive (`@MainActor` updates hop via `Task { @MainActor ... }` guarded by session generation token).
- Video settings: `AVVideoCodecType.h264` (or hardware HEVC as a later opt-in setting, not baseline), `AVVideoWidthKey`/`AVVideoHeightKey` matching the even output dimensions, expected frame rate via `AVVideoExpectedSourceFrameRateKey` and quality/compression properties tuned for screen text legibility (avoid low bitrate smearing on text).

### 4.4 Own-Window Exclusion Consistency

- Set `sharingType = .none` on `borderWindow` and `RecordingHUDController` windows/panels at creation.
- Pass their `windowNumber`s (plus menu-bar overlay / magnifier window numbers when visible) into `SCContentFilter(display:excludingWindows:)` via `excludingWindows` exclusion set; refresh the filter if HUD windows are recreated or reordered.
- Unlike `SCScreenshotManager`, `SCStream` does not recreate filters per frame — verify via `updateContentFilter(_:)` if a new excluded window is added after stream start.

### 4.5 Disk Space and Resource Budgets

- **Preflight check**: before starting `SCStream`, check `URLResourceValues.volumeAvailableCapacityForImportantUsage` (or `volumeAvailableCapacity`) on the temporary volume. Require a conservative minimum free space (e.g. `>= 500 MB`); fail early with a clear alert if insufficient.
- **Budget auto-finish**: enforce default soft limits (e.g., 10 minutes duration and 2 GB estimated/output file size, configurable in preferences later). Approaching a limit (80%) turns the HUD timer orange; hitting the limit performs a **normal graceful stop and save**, never an abrupt cancel.
- **Orphan cleanup**: on coordinator init (app launch), scan the app's `Recordings` cache directory and delete stale `.partial.mp4` files left by a crash or force-quit. Files already moved to user destinations are never touched.

---

## 5. Architecture and Module Plan

Add a dedicated directory `PinSnap/Recording/`. After adding or removing Swift files, run `./Scripts/generate-project.sh` to regenerate the project (do not hand-edit `.pbxproj`).

```text
PinSnap/Recording/
├── RecordingSessionState.swift        # Pure state machine, RecordingInterruptionReason, generation token checks
├── RecordingConfiguration.swift       # Pure value type: fps, even-dimension fit, resolution cap, cursor/audio options, budget limits
├── RecordingTimeline.swift            # Pure PTS monotonicity, first/last sample session times, tail correction, pause offsets (Phase 2)
├── VideoAssetWriter.swift             # Serial-queue AVAssetWriter wrapper: video/audio inputs, backpressure drop counting, finish/cancel
├── ScreenRecordingSource.swift        # SCStream wrapper: SCStreamOutput/SCStreamDelegate, .complete filtering, error mapping
├── RecordingCoordinator.swift         # @MainActor orchestration: selection handoff, own-window exclusion, source+writer wiring, temp file -> final move, budgets
├── RecordingRegionSelectionController.swift # Owns live selection overlays, builds RecordScreenRequest, restores focus, blocks conflicting screenshot capture
├── RecordingRegionSelectionOverlay.swift  # Live selection view: draw/move/resize handles, snap hover, Esc/right-click cancel
├── RecordingSelectionUI.swift             # Recording-only toolbar (Record/Cancel), request builder, screen descriptor, resize cursors
├── RecordingHUDController.swift       # Region border window + draggable non-activating floating control bar (sharingType = .none)
└── RecordingPreferencesStore.swift    # UserDefaults persistence: fps, cursor toggle, audio source, resolution cap, default save directory reuse
```

### Existing Code Integration Points

1. **Recording region selector**: `RecordingRegionSelectionController` is owned by [`AppDelegate+Recording.swift`](../PinSnap/App/AppDelegate+Recording.swift). It presents one transparent `OverlayWindow` per display with `sharingType = .none`, builds `RecordScreenRequest` from `displayID`, display bounds, pixel size, global/local selection, and all selector window numbers, then closes every overlay before handing off to `RecordingCoordinator` (explicit window-number exclusion prevents capture of the teardown flash). Screenshot capture (`CaptureManager`, `CaptureSession`, `SelectionView`, `ToolbarView`) contains no recording entry or annotation-toolbar coupling; active recording selection blocks new screenshot captures, and active screenshot selection blocks opening recording selection.
2. **Shortcuts**: [`ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) adds `HotKeyAction.recordScreen` with `carbonID` 12 and `defaultShortcut` per Open Decisions (baseline: unassigned/nil, customizable). [`HotKeyManager.swift`](../PinSnap/App/HotKeyManager.swift) continues to register/unregister via existing mechanisms; verify shortcut-recording mode in Settings and recording-mode shortcuts do not conflict conceptually or in UI strings.
3. **Menu bar**: [`StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) adds "Record Screen" and a context-sensitive "Stop Recording" item plus localized shortcut display.
4. **App wiring and lifecycle**: [`AppDelegate+Capture.swift`](../PinSnap/App/AppDelegate+Capture.swift) / a new `AppDelegate+Recording.swift` owns `RecordingCoordinator`, supplies `extraExcludedWindowNumbersProvider`, and hooks application termination (`applicationWillTerminate`) to synchronously initiate best-effort graceful stop/finalization with a short bounded wait (never leave a corrupt container or hang quit indefinitely).
5. **Permissions and prompts**: reuse `PermissionService` and `PermissionPromptCoordinator` ([`PermissionPromptCoordinator.swift`](../PinSnap/Services/PermissionPromptCoordinator.swift)) for Screen Recording preflight, prompt suppression, and Settings deep link. Do not introduce a parallel permission state store.
6. **Localization**: add matching keys to [`en.lproj/Localizable.strings`](../PinSnap/Resources/en.lproj/Localizable.strings) and [`zh-Hans.lproj/Localizable.strings`](../PinSnap/Resources/zh-Hans.lproj/Localizable.strings) (`record.*`, menu titles, selector hints, error/interruption messages). Existing `LocalizationTests` must pass.

---

## 6. Permissions, Privacy, Sandbox, and Non-Functional Requirements

- **App Sandbox unchanged**: keep `com.apple.security.app-sandbox` and `com.apple.security.files.user-selected.read-write`. Default saves use existing app-scope directory bookmarks. Temporary files stay inside the app container.
- **Least privilege entitlements**:
  - Phase 1 & Phase 2 add **zero** new entitlements (system audio via `SCStream` needs no microphone entitlement).
  - Phase 3 microphone adds **only** `com.apple.security.device.audio-input` and `NSMicrophoneUsageDescription` (string explaining mic is used only while recording with microphone enabled), requested lazily via `AVCaptureDevice.requestAccess(for: .audio)` **only** after the user selects microphone audio and starts recording — never at launch or for silent/system-audio modes.
  - Any entitlement/privacy change must run the project's [`security-and-hardening`](../.agents/skills/security-and-hardening/SKILL.md) review and update README privacy notes in sync.
- **Visible recording indicator**: recording is never silent/covert — persistent HUD timer + border + menu bar "Stop Recording" state are mandatory and cannot be disabled by preferences. (`sharingType = .none` prevents self-capture but does not hide the HUD from the local user.)
- **Logging (`OSLog.Logger`)**: log session state transitions, output pixel dimensions, fps setting, drop counts, duration, file size, and OSStatus/error codes. **Never** log screen image contents, audio buffers, full filenames containing sensitive user text (log filenames with `%{private}`), or clipboard contents.
- **Performance targets**:
  - Main-thread work per delivered frame: effectively zero (callbacks hand off to serial writer queue without `MainActor` hops for sample data).
  - Sustained 1080p @ 30 fps recording on Apple Silicon: low single-digit CPU overhead attributable to PinSnap beyond system WindowServer/encoder baseline; memory footprint stable (bounded queue, no frame accumulation).
  - Idle HUD update: 1 Hz timer tick, negligible CPU.

---

## 7. Phased Implementation Roadmap

### Milestone 0 (M0 — Requirement Sign-off)

- Resolve Open Product Decisions in §9 (or accept baseline defaults explicitly).
- Confirm PRD scope. No code or entitlement changes.

### Milestone 1 (M1 — Silent MP4 MVP End-to-End Loop)

- Pure logic: `RecordingConfiguration` (even dimensions, sourceRect derivation, resolution caps, budgets), `RecordingSessionState` (idle/preparing/recording/stopping/cancelling/finished/interrupted + generation tokens), `RecordingTimeline` (first/last sample session window, PTS monotonicity, tail duration).
- `ScreenRecordingSource` (`SCStream` video only, `.complete` filtering, interruption mapping) + `VideoAssetWriter` (single H.264 video input, backpressure drop counting, async finish/cancel).
- `RecordingCoordinator` + temp `.partial.mp4` staging + atomic move to default bookmark directory or save panel + launch-time orphan `.partial` cleanup.
- Entry points: menu bar "Record Screen" / "Stop Recording" status and customizable global shortcut `recordScreen` (default per decision) opening the dedicated recording region selector; select/adjust the region, then click Record in the recording-only toolbar (no screenshot toolbar step); pre-start cursor toggle via preferences default.
- `RecordingHUDController` with red border, elapsed timer, Stop and Cancel buttons (`sharingType = .none` + filter exclusion).
- Permission handling via existing `PermissionService` / `PermissionPromptCoordinator`; budget auto-finish (duration/size) and disk preflight.
- English + Simplified Chinese strings, deterministic unit tests, `./Scripts/fix.sh` and `./Scripts/verify.sh` passing.

### Milestone 2 (M2 — System Audio, Pause/Resume, and Preferences Polish)

- `capturesAudio` option + `.audio` `CMSampleBuffer` handling + AAC audio input on `VideoAssetWriter` with synchronized PTS offset mapping; audio mute toggle during recording if scoped cleanly (optional).
- Pause/Resume in state machine, timeline offset math, and HUD button; tests proving A/V sync across multiple pause intervals.
- Settings UI section (or Capture tab subsection) in `Settings` for recording FPS (30/60), default resolution cap, cursor default, audio default (Off/System), default save directory reuse, and budget limits.
- Post-save actions: Reveal in Finder and explicit Copy File to clipboard.

### Milestone 3 (M3 — Microphone, Advanced Export, and Optional Extras)

- Microphone audio source (or mic + system mix as a separately audited sub-feature): new entitlement + `NSMicrophoneUsageDescription`, `AVCaptureSession` audio capture, lazy TCC request, denial fallback UX, and `security-and-hardening` review.
- Optional `pinsnap://record` URL command (opens selection only) and completion preview HUD (thumbnail/first frame + duration + size + Reveal/Copy/Delete, modeled after scroll capture preview patterns).
- GIF post-export is implemented independently as a capped MP4 → GIF pipeline (`AVAssetReader` + `ImageIO` `CGImageDestination`) rather than as part of M3 microphone/preview work.

---

## 8. Testing and Acceptance Strategy

### Automated Unit Tests (Headless, Deterministic)

Follow [`AGENTS.md`](../AGENTS.md): no real permission dialogs, no user clipboard pollution, no physical multi-display assumptions, no fixed `sleep` waits.

- **Geometry and configuration** (`RecordingConfiguration`):
  - Odd AppKit/pixel selection sizes round down to even `>= 2`; `sourceRect` maps back without stretching across 1x, 1.5x, and 2x backing scales and negative-origin displays.
  - Resolution cap math preserves aspect ratio and even dimensions; degenerate 1px selections are rejected before writer creation.
  - Dedicated recording selector drag, move/resize, window-click selection, and toolbar confirmation build the expected global/local request geometry and ignore tiny drags; selector controller closes all overlays only on confirm/cancel.
- **State machine** (`RecordingSessionState`):
  - Legal and illegal transitions; double Stop, double Cancel, Stop during `preparing`, Cancel during `stopping` are idempotent/safe.
  - Stale callbacks carrying an old generation token are ignored after cancel/new session start.
  - `systemStoppedStream` (-3821) maps to graceful finish-with-save when frames exist, and clean cancel/no-output when zero frames were written.
- **Timeline** (`RecordingTimeline`):
  - Reject out-of-order/duplicate/invalid PTS without crashing; first `.complete` frame establishes session start; non-`.complete` statuses never start the session.
  - Tail duration uses last observed sample end time so static trailing seconds are preserved.
  - (Phase 2) Pause/resume cumulative offsets keep video and audio timelines continuous and equal duration.
- **Budgets and file lifecycle**:
  - 80% budget warning threshold and hard-limit auto-finish triggers fire once.
  - Insufficient disk preflight aborts before starting `SCStream`.
  - Cancel/failure paths invoke partial-file deletion; launch cleanup removes orphaned `.partial.mp4` fixtures in an injected temporary directory while leaving non-partial/user files untouched.
  - Default directory bookmark collision naming (`-1`, `-2`) never overwrites an existing user file.
- **Integration and hygiene**:
  - `HotKeyAction` `carbonID` uniqueness (`12` for `recordScreen`), shortcut validation, and default-shortcut expectations updated in shortcut tests.
  - `URLCommandRouter` tests (if Phase 3 URL command added): `pinsnap://record` allowed with zero params; path or write-directory params rejected.
  - Localization parity tests pass for new `record.*` keys.

### Manual Real-Device Verification (Must Be Reported, Not Claimed from Unit Tests)

- **Displays and scaling**: Retina + non-Retina mixed DPI, negative-origin / non-aligned external monitor layouts, recording on a secondary display while menu bar is on the main display, fullscreen Space behavior.
- **Self-capture check**: confirm the recording border, floating HUD (including while dragged), menu bar open state, and Settings windows never appear in the exported MP4 (including during the first second after start).
- **System interruptions**: menu bar "Stop Sharing", revoking and re-granting Screen Recording permission mid-recording, disconnecting the recorded display, changing display resolution/rotation mid-recording, putting display to sleep, and quitting PinSnap mid-recording (file remains playable and no `.partial` leaks).
- **Output fidelity**: H.264 text legibility at 1x/2x and capped resolutions, static-screen final segment duration accuracy, `showsCursor` on/off behavior, audio presence/absence and lip/system sync (Phase 2/3), and microphone TCC prompt appearing only on first mic-enabled start (Phase 3).
- **Sandbox and budget behavior**: saving to Desktop/Documents/external drive via bookmark or save panel, disk-full simulation, duration/size budget auto-finish producing a valid playable MP4, and no permission prompt stacking on repeated hotkey presses.
- **GIF post-export (manual real-device)**: export both the last recording and an MP4 chosen via Open panel from macOS 14 (including a signed App Sandbox build) to Desktop/external drive; verify infinite-loop playback and speed in Safari/Chrome/Messages/Preview, explicit >15 s interval validation, cancellation mid-export with no leftover `.partial.gif` or overwritten prior target, and that the source MP4 remains unchanged.

---

## 9. Open Product Decisions (Defaults Applied Unless Overridden)

| # | Question | Baseline Default in This PRD | Alternatives |
| :--- | :--- | :--- | :--- |
| 1 | Audio scope for first delivery | M1 silent MP4 first; system audio in M2; microphone deferred to M3 | Require microphone already in first public release (pulls M3 entitlement + `AVCaptureSession` work forward and expands permission surface) |
| 2 | GIF export | Implemented as a separate capped MP4 → GIF post-export, excluded from live capture and M2/M3 audio/mic scope | GIF only in V1 (width ≤960 px, 10 fps, explicit range ≤15 s); APNG/other animated formats deferred |
| 3 | Default global shortcut for screen recording | Unassigned by default (`defaultShortcut = nil`), user-assignable in Settings; avoids collisions with F1/F3 capture/pin and system shortcuts | Preassign a combo such as `Option+Shift+R` (must pass `isValid` and conflict tests) |
| 4 | Behavior of shortcut/menu trigger while already recording | Surface/bring forward recording HUD (or trigger the explicit "Stop Recording" menu item); never silently start a parallel recording or toggle-stop from a double-tap without clear UX | Use hotkey as Start/Stop toggle (requires debounce and clear state feedback) |
