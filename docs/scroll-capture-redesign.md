# Scroll Capture Redesign (First Principles)

Status: implemented (P0 and P1 core alignment/clean-plate; calibrated budget increase to 64M/32768 included; remaining P2 items deferred as specified). Real-device spike calibration and §11 manual verification items are not yet verified.

## 1. Scope and Goals

Redesign PinSnap's vertical scrolling capture around three user-visible goals: **performance** (low CPU/power while capturing, no main-thread stalls, no per-frame full-image copies), **interaction** (capture any legal scroll speed including single-step wheel/Page Down and inertial flicks without manual recovery steps, one-click export or explicit finish), and **memory** (peak footprint close to the final image, no transient full-image copies, safe immutable export ownership). The redesign must preserve the existing product contract: Screen Recording permission only, App Sandbox enabled, no Accessibility/`CGEventTap`, unified export pipeline (copy / copy-as-file / pin / save / auto-save / `ExportStyle`), and deterministic unit-testable core logic.

## 2. Requirement Sources and Constraints

Priority order for decisions in this document:

1. Current user request: compare with mainstream approaches and produce a simple, first-principles design that is extreme in performance, interaction, and memory.
2. Project invariants in [pinsnap-invariants.md](../.agents/skills/first-principles-audit/references/pinsnap-invariants.md): single capture session, idempotent cleanup on all exits, no Accessibility permission or global event taps, sandbox boundaries, no screenshot/clipboard logging, Swift 6 strict concurrency with warnings-as-errors, tests must inject real failures rather than mock themselves.
3. Existing public contracts and engineering configuration: [project.yml](../project.yml), [Scripts/verify.sh](../Scripts/verify.sh), current scroll capture source and tests listed below.

Non-goals for this iteration: horizontal scrolling capture, OCR/text reconstruction, browser-engine full-page capture (not available to a sandboxed macOS utility), automatic synthetic scrolling.

## 3. Pre-Redesign Implementation Baseline (historical baseline replaced by P0/P1)

| Area | Current behavior | Source |
| :--- | :--- | :--- |
| Sampling | Single-frame `SCScreenshotManager.captureImage` polling every 65 ms (~15 fps), adaptive backoff to 120/200 ms when unchanged; `SCContentFilter` cached with 1.5 s TTL | [ScreenCaptureService.swift](../PinSnap/Capture/ScreenCaptureService.swift), [ScrollCaptureCoordinator+Export.swift](../PinSnap/Capture/ScrollCaptureCoordinator+Export.swift) |
| Signature | Right strip cropped, full-height draw into a <=96-column RGBA context, then grayscale rows and row energies | [ScrollFrameSignature.swift](../PinSnap/Capture/ScrollFrameSignature.swift) |
| Alignment | Brute-force search over every shift in `minShift...scrollHeight-minOverlap`, informative-row sampling, top-10 candidates verified; fixed header/footer heuristics; tiny-shift buffering; upward-match detection | [ScrollStitcher.swift](../PinSnap/Capture/ScrollAligner.swift), [ScrollStitcher+Matching.swift](../PinSnap/Capture/ScrollAligner+Search.swift) |
| Scrollbar | Right-edge strip detection with 2-frame confirmation, retroactive masking of base/body slices, neighbor-median inpainting | [ScrollScrollbarMasker.swift](../PinSnap/Capture/ScrollScrollbarMasker.swift), [ScrollStitcher+Scrollbar.swift](../PinSnap/Capture/ScrollCanvas+Scrollbar.swift) |
| Composition | `baseSlice` + `bodySlices` (coalesced above 24 slices) + latest `footerSlice`; full re-render on export; thumbnail redraws all slices | [ScrollStitcher.swift](../PinSnap/Capture/ScrollAligner.swift) |
| Limits | `maxHeightPixels = 16384`, `maxTotalPixels = 32_000_000` (~128 MB RGBA); width-aware effective height `min(16384, 32M / width)` | [ScrollFrameSignature.swift](../PinSnap/Capture/ScrollFrameSignature.swift) |
| Recovery | 3 consecutive no-overlap frames pause sampling with manual Resume + baseline rebase; limit reached pauses permanently; display change pauses with resume disabled | [ScrollCaptureCoordinator.swift](../PinSnap/Capture/ScrollCaptureCoordinator.swift), [ScrollCaptureCoordinator+FileCopy.swift](../PinSnap/Capture/ScrollCaptureCoordinator+FileCopy.swift) |
| Session entry | Selection session closes its overlay first, then starts scroll capture with `initialCroppedImage` cropped from the session's initial static full-screen capture | [CaptureManager+Recapture.swift](../PinSnap/Capture/CaptureManager+Recapture.swift), [CaptureSession.swift](../PinSnap/Capture/CaptureSession.swift) |
| UI | Pass-through border window plus floating preview panel with copy/pin/save/cancel/resume | [ScrollCaptureUI.swift](../PinSnap/Capture/ScrollCaptureUI.swift) |

Observed structural weaknesses (audited):

- 15 fps polling can violate the sampling invariant during inertial scrolling; every recovery heuristic is a patch for that violation.
- Fixed sidebars wider than the trimmed 10% column budget or mid-screen fixed overlays poison whole-row matching.
- Per-frame `CGImage` churn (~15 MB at 1600x2400), full-slice redraws during scrollbar masking, slice coalescing, and export/style composition create 2x-3x transient memory peaks.
- Those 2x-3x peaks force a conservative 32M pixel cap (~128 MB image -> ~384 MB peak), which makes wide Retina selections short (~5333 px tall at 6000 px wide).
- `renderThumbnail` rescales the full tall image on every update, making long captures unreadable slivers while redrawing all slices.
- `ScrollCaptureCoordinator` currently lacks a permission-revocation Recheck wiring (errors only show a transient toast and `Resume`) and retains `initialCroppedImage` in `activeRequest` for the whole session.

## 4. First-Principles Model

Scrolling capture reconstructs a vertical content stream from a sequence of viewport images. Three invariants are sufficient and necessary:

1. **Sampling invariant**: content displacement between consecutive *processed* frames must be smaller than the overlap region. Backpressure skips or stream interruptions are explicit gap/interruption events, never silently ignored frames.
2. **Content-only alignment, explicit composition**: alignment derives from moving content pixels via cell-level consensus; however, *alignment exclusion* (ignoring any non-moving region while solving `shift`) and *pixel composition* (how headers, footers, persistent sidebars, mid-screen overlays, and narrow scrollbars appear in output pixels) are distinct decisions and must never be conflated.
3. **Single clean immutable source per exported row**: every output row is copied directly into a contiguous canvas without full-frame intermediate copies; transient narrow overlays (scrollbar thumbs) prefer clean-plate backfill from uncovered overlap frames with narrow-band fallback; any exported `CGImage` is immutable and memory-safe regardless of subsequent `Continue` or session teardown.

Everything in the target design follows from these three invariants.

## 5. Mainstream Comparison

Architectural comparison only; proprietary implementations are not source-verified and must not be treated as acceptance evidence.

| Dimension | Current PinSnap | Mainstream pixel-stitching tools | System/browser-level full-page capture |
| :--- | :--- | :--- | :--- |
| Capture | Single-frame `SCScreenshotManager` polling | Continuous capture stream or high-rate polling; some add synthetic auto-scroll | Engine/compositor provides full content directly (e.g., browser capture-beyond-viewport, OS scroll-capture APIs) |
| Alignment | Whole-frame shift brute force + fixed-bar heuristics | Downsampled template/feature matching, often with user-defined content region | Not applicable |
| Composition | In-memory slices with hard pixel cap | Usually more generous or streamed to disk; higher memory peaks | Not applicable |
| Interaction | Manual start, manual recovery, export action ends session | Auto-start/auto-finish or explicit Done; optional auto-scroll | One-shot full-page command |

The system/browser path is not reachable from a sandboxed macOS utility, so the relevant comparison is the pixel-stitching family. The gap to close is the capture, memory-ownership, and recovery model, not the matching math alone.

## 6. Target Architecture

Three single-responsibility core layers executed inside a single serial capture-processing pipeline behind the existing `@MainActor` session/UI shell:

```
ScrollFrameSource (SCStream / polling fallback)
  -- synchronous scoped PixelFrameView (no full-frame copy, no CVPixelBuffer escape) -->
  ScrollCapturePipeline (serial queue / isolated state):
      Signature -> ScrollAligner (pure struct) -> ScrollCanvas (sealed/COW mmap buffer)
  -- AsyncStream<ScrollSessionUpdate> (metrics, status, gap flag, independent small thumbnail) -->
  ScrollCaptureCoordinator (@MainActor) -> ScrollPreviewPanel / Unified Export (RenderEngine)
```

### 6.1 Frame Source and Capture Pipeline Contract

Replace polling with one long-lived `SCStream` per session behind a `ScrollFrameSource` protocol.

- **Zero-escape Swift 6 transport (no raw-frame `AsyncStream`)**: `CVPixelBuffer`/`CMSampleBuffer` are not `Sendable` and must never cross an actor or `AsyncStream` boundary (doing so either forces a ~15 MB/frame full-frame copy before `shift` is known or starves WindowServer's `IOSurface` pool). Instead, `ScrollFrameSource` invokes a synchronous scoped handler on the dedicated serial capture-processing queue: lock `CVPixelBuffer` -> pass a non-escaping `PixelFrameView` (base pointer, width, height, `bytesPerRow`, pixel format, color space, timestamp) into `ScrollCapturePipeline` -> compute signature, run `ScrollAligner`, copy only the needed rows/cells into `ScrollCanvas` -> unlock `CVPixelBuffer` immediately. Only lightweight `Sendable` `ScrollSessionUpdate` values (dimensions, state, gap flag, throttled standalone thumbnail) cross via a bounded `AsyncStream` to `@MainActor`. No `@unchecked Sendable` is needed on pixel buffers.
- **Configuration**: `SCContentFilter(display:excludingWindows:)` with `sourceRect` matching the pixel-aligned selection, `width`/`height` equal to the pixel-aligned crop size, `captureResolution = .best`, `scalesToFit = true`, `showsCursor = false`, `capturesAudio = false`, `pixelFormat = kCVPixelFormatType_32BGRA`, `minimumFrameInterval` = `1/30 s` (30 vs 60 fps calibrated in the spike), and an explicitly documented `queueDepth` (e.g., 3–4).
- **No idle `minimumFrameInterval` backoff**: `SCStream` is WindowServer damage-driven and emits `.idle` (no pixel buffer) when the selection is static rather than pumping 30 fps full frames. Raising `minimumFrameInterval` to `1/2 s` after idle saves negligible power on static content while forcing an async `updateConfiguration` round-trip at the start of every post-pause inertial flick, which directly causes a 500 ms sampling gap. Keep `minimumFrameInterval` fixed during active capture and skip static/non-scrolling frames cheaply in `ScrollCapturePipeline`.
- **Sample status and stream delegate handling**:
  - Inspect `SCStreamFrameInfo.status` on every sample buffer. Process only `.complete` buffers with a non-nil `CVImageBuffer`. Explicitly ignore `.idle` and `.started` (never treat them as `invalidFrame` or `gap`). Map `.suspended` / `.stopped` explicitly.
  - Implement `SCStreamDelegate.stream(_:didStopWithError:)` to surface macOS menu-bar "Stop Sharing" (`SCStreamError.systemStoppedStream`), permission revocation (`SCStreamError.userDeclined`), and display disconnect into `interrupted`.
- **Single source of truth for pixels and placeholder release**: the initial canvas frame is the **first `.complete` stream frame**, not the stale static crop from session start. The static `initialCroppedImage` may seed the preview panel only during `starting`, and **must be released immediately** once the first stream frame commits so it does not remain resident in `activeRequest` for the session.
- **Pixel format and color space contract**:
  - Standardize `ScrollCanvas` storage on **32-bit BGRA** (matching `kCVPixelFormatType_32BGRA`, little-endian memory order `[B, G, R, A]`) with explicit `CGBitmapInfo` (`byteOrder32Little | premultipliedFirst` or `noneSkipFirst`, confirmed in spike). `ScrollFrameSignature` luma weights (`R*77 + G*150 + B*29`) and `ScrollScrollbarMasker` channel access must explicitly target BGRA offsets (or an explicit pixel-format descriptor) so RGBA/BGRA bytes are never swapped.
  - Derive the canvas `CGColorSpace` from the first stream frame's `CVImageBuffer` attachment (`kCVImageBufferCGColorSpaceKey`, falling back to display RGB / sRGB if absent) rather than forcing a named `colorSpaceName` that may discard custom calibrated display ICC profiles. Validate width, height, pixel format, and color space compatibility on every subsequent frame; a mismatch is an explicit error, not a silent `invalidFrame` loop.
- **Honest gap detection**: ScreenCaptureKit does not expose an internal `queueDepth` dropped-frame counter, and variable timestamp deltas on a damage-driven stream represent normal user pauses rather than drops. Source-layer `gap` signals are emitted strictly when observable backpressure skips a frame (or stream interruption occurs); content displacements exceeding viewport overlap are detected by `ScrollAligner`.
- **Dynamic window exclusions without races**:
  - Exclude `borderWindow`, `previewPanel`, toast window, and delayed-capture overlay via `excludingWindows` (never exclude the whole application, preserving capturable user pins).
  - Use `SCStream.updateContentFilter(_:)` in place when exclusions change instead of tearing down the stream.
  - **Startup race guard**: just like `ScreenCaptureService.swift`, verify `excludedWindows.count == expectedExcludedWindowNumbers.count` when building the initial filter; if newly ordered-front `borderWindow` or `previewPanel` is not yet visible in `SCShareableContent`, schedule a short retry and call `updateContentFilter(_:)` before/as capture runs so self-UI is never permanently missed.
  - **Push notification hook**: replace pull-only `extraExcludedWindowNumbersProvider` polling with an explicit change callback (`excludedWindowsDidChange()`) triggered whenever toast or delayed-capture windows show or hide, driving debounced `updateContentFilter(_:)`.
- **Lifecycle (sync detach + async stop)**: one idempotent `stop()` path synchronously detaches `SCStreamOutput` (`removeStreamOutput`), increments/invalidates the session generation token, finishes the UI event `AsyncStream`, and then performs async `stopCapture()`. Calling `stop()` from cancel, finish, error, display change, app quit, `Continue`, or session replacement guarantees no late callback can interleave with a new or resumed stream.
- **Fallback boundary**: keep the existing polling `ScreenCapturing` implementation behind `ScrollFrameSource` for unit tests and for stream-setup errors **unrelated** to permission revocation (`userDeclined`) or missing display (`displayNotFound`). Permission denial and missing display must transition directly to `interrupted` without falling back to polling; any active fallback is logged explicitly via `OSLog.Logger`.

### 6.2 Alignment

`ScrollAligner` is a pure, deterministic struct operating on cell/row signatures (no AppKit, no screen services).

- **Static-cell pre-filtering and 2D coarse-to-fine search**:
  - Divide signature space into row blocks x column blocks (e.g., 16 px blocks).
  - To avoid the coarse-search chicken-and-egg problem where a >10% fixed sidebar or large mid-screen overlay poisons 1D whole-row profiles, **pre-classify cells that are unchanged (`diff <= threshold`) and textured at `shift = 0`**, down-weighting/excluding them from coarse search — or run coarse shift search directly as **2D cell-grid consensus voting** across the full scrollable interior, then refine top candidates at full 1 px row resolution.
  - The search range covers the entire viewport interior (`minShiftPixels ... scrollHeight - minOverlap`), so any legal in-viewport displacement matches without artificial speed caps.
- **Spatial-first confidence gate (preserving single-step and inertial scrolling)**:
  - Commit on a **single frame** when spatial coherence is high: a high fraction of moving textured cells agree on the same downward `shift`, with total moving area and mean row energy above thresholds. Spatial consensus alone rejects blinking cursors, corner animations, and small carousels without breaking single-notch mouse-wheel clicks, `Page Down` / `Space` jumps, or decelerating inertial sequences (`180 -> 110 -> 45 -> 12 px`).
  - Reserve temporal confirmation (using a 1-frame tentative buffer that advances the comparison baseline and commits/resolves on the next matching frame or on `Done`) strictly for **low-coverage / ambiguous shifts** (e.g., mostly blank pages or tiny moving regions). Never require equal shift magnitude across consecutive frames.
  - Retain `minShiftPixels` tiny-shift buffering for slow trackpad micro-scrolls.
- **Explicit separation of alignment exclusion vs pixel composition**:
  - **Full-width fixed headers/footers**: excluded from vertical growth; header rows come from the first committed frame, footer rows come from the latest committed frame (preserving footer-refresh behavior).
  - **Persistent fixed sidebars (spanning viewport height)**: excluded from alignment scoring only; they are **never** treated as transient overlays or fed into scrollbar inpainting (they remain untouched in copied rows so real UI is never smeared).
  - **Narrow transient overlays (scrollbar thumbs, width `<= maxScrollbarWidth`)**: excluded from alignment and handed to `ScrollCanvas` clean-plate tracking (Section 6.3).
  - **Mid-screen floating overlays**: excluded from alignment; `ScrollCanvas` may backfill covered cells from the **overlap region** of later frames once the underlying content scrolls past the overlay, but **must not** run wide-area median inpainting if a cell scrolls off before being uncovered (keep original pixels instead of smearing).
- **Safe automatic gap recovery**:
  - When a source backpressure `gap` arrives or no confident match against the committed reference exists for a bounded number of frames, enter `gapRecovery` instead of looping forever against a stale reference.
  - Keep a sliding last-frame candidate buffer independent of the stale committed reference. Rebase **only when two consecutive candidate frames mutually confirm a high-confidence downward scroll** (preventing Spotlight, notification banners, or `Cmd+Tab` popups from latching foreign windows into the canvas).
  - On confirmed re-entry: append the newly confirmed post-gap viewport rows to `ScrollCanvas` (so the rebased viewport itself is not silently dropped on top of the gap), advance the reference, record a `gap` event/seam metadata for the session, and show a persistent warning in the panel. No manual Resume click is required for ordinary gaps.
  - Display-parameter changes, permission revocation, `systemStoppedStream`, and fatal stream errors remain `interrupted` and require explicit user action.

### 6.3 Composition, Memory Ownership, and Export

`ScrollCanvas` owns a **single contiguous pixel buffer** reserved up front for the session's pixel budget via anonymous private `mmap` (`MAP_PRIVATE | MAP_ANON`, no `PROT_EXEC`, App Sandbox-compatible). Physical pages commit lazily on write and the buffer never reallocates.

- **Ownership, immutability, and zero-copy safety (Seal-on-Export + COW)**:
  - Wrap the mapping in a reference-counted `MmapBuffer` holding the page-aligned `mappingBase`, `reservedByteLength`, `usedByteLength`, and `isSealed` flag.
  - Creating an unstyled zero-copy `CGImage` via `CGDataProvider` marks `buffer.isSealed = true` and passes a retained `MmapBuffer` handle into `CGDataProvider`'s release callback. The release callback always calls `munmap(mappingBase, reservedByteLength)` — never passing an `anchorRow`-offset pointer to `munmap`.
  - `finishSession()` drops `ScrollCanvas`'s reference without forcibly unmapping while any exported `CGImage` (Pin window, background `ExportPostProcessor` auto-save, or `ImageFileCopyService` PNG encoder) is still alive — preventing use-after-unmap crashes.
  - **Immutability under `Continue` and Pin**: if `ScrollCanvas` needs to write after `buffer.isSealed == true` (e.g., user clicks `Continue` after `finished`), it allocates a fresh writable `MmapBuffer` and copies committed rows so previously exported `CGImage` instances are never mutated. For long-lived `Pin` exports where unused reserved tail space is large (e.g., `<50%` of reservation used), either `munmap` the unused page-aligned tail before sealing or copy committed rows into a tight buffer so pins do not retain large virtual reservations indefinitely.
- **Row provenance and direct row copy**: maintain committed height, an optional `anchorRow` offset for future upward growth, and compact per-row/block metadata. Newly revealed rows copy directly from `PixelFrameView` into `ScrollCanvas`. There is no `baseSlice`/`bodySlices` list and no `coalesceBodySlices`.
- **Clean-plate and in-canvas narrow-band scrollbar handling**:
  - Retain scrollbar band detection and 2-frame confirmation (`ScrollScrollbarMasker`), adapted to operate directly on the narrow band columns inside `ScrollCanvas` (small column copy/patch, never a full-slice redraw).
  - When committed rows in the scrollbar band (or a bounded narrow transient overlay) are covered by a detected thumb, track them in a bounded pending window and backfill clean pixels from the **overlap region** of later frames where those rows are uncovered.
  - On `finished` / `export` (or when pending rows scroll out of reach at end-of-scroll / under "always show scroll bars"), resolve remaining pending scrollbar rows with the deterministic band-only neighbor-median fallback inside `ScrollCanvas` (strictly capped to `<= maxScrollbarWidth` so wide sidebars or mid-screen overlays are never smeared).
- **Preview isolation**: render the preview thumbnail at a fixed content-pixels-per-thumbnail-pixel width-fit scale anchored at the bottom, **always drawing/downsampling the visible bottom window into a small standalone `CGImage`** (e.g., ~440x420 px). Never pass a zero-copy sub-`CGImage` referencing the mutable `mmap` buffer to `NSImageView`, and never allocate a full-image context for preview.
- **Unified export**: unstyled export builds the `CGImage` directly over the sealed contiguous canvas; styled export (`ExportStyle` shadow/corner radius/border) renders into one destination buffer via `RenderEngine.applyExportStyle` in a single pass. Copy, Copy-as-File, Pin, Save, and Auto-Save continue to share the unified export pipeline.

### 6.4 Memory Budget and Overflow Policy

- Keep a hard pixel-budget bound (current default: `64_000_000` pixels = ~256 MB BGRA) with a `maxHeightPixels` cap of `32768`; width-aware effective height is `min(32768, 64M / width)`. The height cap must stay high enough that narrow selections are bounded by the pixel budget rather than the height cap (the crossover width is `64M / 32768 = 1953 px`; at 2000 px wide the budget yields 32000 px tall). Anonymous `mmap` commits physical pages lazily on write, so actual memory tracks committed rows, not the reservation. Budget was raised from 32M after the SCStream + `mmap` pipeline eliminated the pre-redesign 2x-3x transient peaks; note that styled export still allocates one full-size destination buffer (shadow/corner radius/border) and PNG/clipboard encoding adds further transient allocations, so peak memory during export can exceed the canvas size.
- **Pre-limit warning**: when committed height reaches **80%** of `effectiveMaxHeight`, update the preview panel status with a non-blocking width-aware budget warning (e.g., remaining height/percentage) before capture stops.
- **At budget**: stop the stream deterministically and transition to `finished`, keeping the canvas sealed and fully exportable. Do not silently downscale mid-capture.
- Optional degraded continuation (reduced capture scale from frame 1, or streaming rows to a sandboxed temp file) is deferred to P2 as a separate design (must specify uniform scale from frame 1, temp-file cleanup on cancel/failure/quit, disk-full handling, and non-`CGImage` export integration).

### 6.5 State Machine and Failure Paths

```
idle -> starting    (stream starting, export/Done disabled, static crop placeholder only)
     -> ready       (first .complete stream frame committed, placeholder released,
                     export enabled, prompt "scroll to capture")
     -> capturing   (confirmed downward scroll, rows committing)
     -> finished    (stream stopped, canvas kept & exportable: Copy / Pin / Save / Continue)
     -> interrupted (display changed, permission revoked, systemStoppedStream, stream error)
```

- `ready` vs `capturing`: once the first stream frame commits, the canvas already contains a valid 1-viewport image and one-click export (`Copy / Pin / Save`) works immediately even if the user never scrolls (preserving existing contract).
- `finished`: stops the stream synchronously (detaching output) and releases stream resources while keeping the canvas and preview. Clicking `Continue` restarts the stream, waits for the first `.complete` frame, rebases the reference safely (allocating a new COW `MmapBuffer` if the canvas was sealed by a prior export), and resumes capture.
- **Direct export vs `Done`**:
  - Clicking `Copy / Pin / Save` while in `ready` or `capturing` remains a **one-click action** (stops stream, exports immediately, and closes the session on success).
  - Clicking `Done` explicitly stops the stream and enters `finished` without closing the panel so the user can inspect the result before exporting or continuing.
  - If `Save` is cancelled or `Copy`/`Copy-as-File` fails, land in `finished` (stream stopped, `Continue` available, export buttons re-enabled) rather than abruptly restarting live capture.
- `interrupted`: keeps any valid committed canvas exportable, disables export only if no frame was committed yet, displays the concrete reason, and branches by cause:
  - Display parameter change / disconnect: resume disabled (geometry invalidated); export or cancel only.
  - Permission revoked (`userDeclined`): wire a new `onPermissionRevoked` callback from `ScrollCaptureCoordinator` to `AppDelegate.handlePermissionDenied()` (adding a dedicated permission Recheck/Settings action to the panel, since `ScrollCaptureCoordinator` does not currently have one).
  - `systemStoppedStream` / transient stream error: offer `Continue` (restarts stream + rebases) or export/cancel.
- Cancel and terminal export converge on one idempotent `finishSession(notify:)` path: synchronously stop stream, cancel tasks, drop canvas reference (allowing live exported `CGImage`s to own their sealed `MmapBuffer`), close/release border and preview windows, clear callbacks, and notify `onDidEnd` exactly once.

### 6.6 Interaction

- Session entry stays explicit (toolbar scroll-capture action on a valid selection; overlay closes first).
- Panel shows "starting" (export disabled) until the first `.complete` stream frame arrives, then transitions to `ready` ("scroll to capture", export enabled).
- Capturing commits on spatially confirmed scroll (including single-step mouse wheel and `Page Down`), not on blinking cursors or corner animations.
- Users can either one-click `Copy / Pin / Save` directly or click `Done` to stop capturing first and stay in `finished`. Optional idle auto-finish is off by default; if enabled in P2 it requires a long idle timeout (e.g., 5 s) and always lands in resumable `finished`.
- Reaching 80% of the pixel budget shows a pre-limit warning; a detected content gap shows a persistent non-blocking warning.
- Scrolling up remains a status hint for now; bidirectional prepend is deferred to P2.

## 7. Audit Findings Resolved by This Revision

| Audit finding | Resolution in this design |
| :--- | :--- |
| Idle stream stop / `1/2 s` idle backoff breaks sampling invariant on scroll start | Stream stays at fixed active `minimumFrameInterval`; rely on WindowServer `.idle` frames and cheap pipeline skip instead of throttling |
| `SCStreamFrameInfo.status` and `SCStreamDelegate.didStopWithError` missing | Filter `.complete` + non-nil buffer explicitly; handle `systemStoppedStream`, `userDeclined`, and disconnect via `SCStreamDelegate` |
| `SCStream` -> `AsyncStream` raw frames contradict "copy only needed row bands" | Synchronous scoped `PixelFrameView` in serial capture-processing pipeline; `AsyncStream` carries only lightweight `Sendable` UI updates |
| `queueDepth` drops unobservable & timestamp delta != drop | Distinguish observable backpressure skips (source) from displacement > overlap (aligner) |
| Dynamic window exclusion startup race & pull-only toast omission | Verify `excludedWindows.count` with retry + in-place `SCStream.updateContentFilter(_:)` + push `excludedWindowsDidChange()` hook |
| Zero-copy `CGImage` over mutable `mmap` risks use-after-unmap & `Continue` data race | Ref-counted `MmapBuffer` with Seal-on-Export + COW on `Continue`, `mappingBase` release tracking, standalone copied preview thumbnail, explicit BGRA format contract |
| 2-frame temporal confidence gate breaks single-step wheel/`Page Down` & inertial deceleration | Spatial-first single-frame commit for high-coherence shifts; temporal tentative buffer only for ambiguous/low-coverage shifts |
| 1D coarse search poisoned by wide sidebars; alignment exclusion conflated with composition | Pre-filter `shift == 0` static textured cells / 2D cell consensus; explicitly separate fixed bars, persistent sidebars (no inpainting), mid-screen overlays (overlap backfill only), and narrow scrollbars |
| Automatic gap rebase risks foreign-window splicing and extra viewport loss | Require 2 mutually consistent downward candidate frames before rebase; append confirmed post-gap content and mark gap warning |
| Missing `ready` state, `Done` vs one-click export ambiguity, missing Recheck wiring, async `stopCapture()` race | Added `ready` state, preserved one-click export, landed Save-cancel in `finished`, wired `onPermissionRevoked` Recheck, specified sync `removeStreamOutput` + token invalidation |
| Missing existing tests (`ScrollExportUnificationTests`, `SystemBoundaryTests`), P0/P1 scrollbar dependency, 32M budget contradiction | Added omitted tests to §8, moved in-canvas narrow-band patching to P0, aligned 32M budget notes and 80% warning spec |
| `initialCroppedImage` retained whole session; `captureResolution`/ICC profile unspecified | Release placeholder on first stream frame; specify `captureResolution = .best` and `CVImageBuffer` color-space attachment |

## 8. Test Migration and Counterexample Plan

Existing tests remain the behavior contract until replaced by equivalent or stronger tests:

| Existing test area | Disposition |
| :--- | :--- |
| [ScrollStitcherTests.swift](../PinSnapTests/ScrollStitcherTests.swift) pixel-exact vertical stitch, unchanged dedupe, limit, width mismatch, thumbnail/reset | Preserve pixel-exact stitch, unchanged dedupe, limit, width/format rejection, reset; rewrite against `ScrollAligner` + `ScrollCanvas` |
| [ScrollStitcherEdgeTests.swift](../PinSnapTests/ScrollStitcherEdgeTests.swift) short sticky bars, micro-scrolls, P3 preservation, scrollbar + 24-slice merge, local footer changes | Preserve as cell-activity, micro-scroll, color-space, in-canvas band-patch, footer-refresh tests; "24-slice merge" becomes "contiguous canvas without slice merge" |
| [ScrollScrollbarMaskerTests.swift](../PinSnapTests/ScrollScrollbarMaskerTests.swift) band detection and masking | Keep; adapt to BGRA/format contract and add in-canvas band-only patch and clean-plate fallback cases |
| [ScrollBaselineRecoveryTests.swift](../PinSnapTests/ScrollBaselineRecoveryTests.swift) no-overlap recovery, cache retry | Rewrite as gap-event + 2-frame mutually consistent auto-rebase tests; keep filter cache retry test |
| [ScrollCaptureCoordinatorTests.swift](../PinSnapTests/ScrollCaptureCoordinatorTests.swift) dynamic exclusion, interruption, limit, export, pin style, rebase | Keep export/pin/exclusion/interruption; replace limit-pause and manual-rebase tests with deterministic `finished`, `ready` state, and automatic gap recovery |
| [ScrollExportUnificationTests.swift](../PinSnapTests/ScrollExportUnificationTests.swift) multi-format save, mid-flight copy-as-file disable/cancel, pin auto-save | Keep all 4 contracts; update test fixture to deliver the initial stream frame before `performExport` |
| [SystemBoundaryTests.swift](../PinSnapTests/SystemBoundaryTests.swift) (`cancelledSaveAfterNoOverlapDoesNotAutoRebase`) | Migrate to verify cancelling Save in `finished` / `gap` warning state stays in `finished` and does not silently restart/rebase capture |
| [ScrollCaptureTestSupport.swift](../PinSnapTests/ScrollCaptureTestSupport.swift) shared helpers | Extend with mock `ScrollFrameSource` (synchronous `PixelFrameView` delivery, gap/status/error injection) |

New counterexample tests required before implementation is considered complete:

- **Frame source & exclusions**: `.idle`/`.started` buffers are ignored without errors; `SCStreamDelegate` `systemStoppedStream` and `userDeclined` transition to `interrupted` without polling fallback; `userDeclined` triggers `onPermissionRevoked`; startup missing `previewPanel` retries and calls `updateContentFilter`; mid-stream toast appearance triggers `updateContentFilter`; backpressure skip emits `gap`; late callbacks after sync `stop()` or rapid `Continue` are ignored; format/color-space mismatch is explicit.
- **Memory & immutability**: zero-copy exported `CGImage` remains readable and PNG-encodable after `ScrollCanvas` and session are released; clicking `Continue` and appending/patching rows after export does not mutate any pixel of a previously exported `CGImage`; `anchorRow > 0` unmaps cleanly at `mappingBase`; preview thumbnail is an independent bitmap unaffected by subsequent canvas writes; `initialCroppedImage` placeholder is released once the first stream frame commits.
- **Alignment & gap recovery**: single-step `Page Down` / 1-notch mouse wheel followed by `Done` commits all rows; decelerating inertial scroll (`180 -> 110 -> 45 -> 12 px`) commits without drops; fixed sidebar wider than 10% does not poison coarse search AND is never smeared by inpainting; mid-screen floating overlay does not poison alignment and is not wide-area inpainted if uncovered fails; corner animation/video rejected by spatial gate; popup/Spotlight occlusion for >N frames does not auto-rebase onto foreign window; confirmed post-gap 2-frame scroll appends post-gap content and raises persistent gap warning.
- **Composition & scrollbar**: end-of-scroll with thumb over last rows; semi-transparent scrollbar fade; "always show scroll bars" preference; clean-plate pending rows backfilled from overlap frames; narrow-band fallback when no clean frame exists; BGRA luma signature and exported RGB/P3 colors match pixel-exact reference.
- **State machine & interaction**: export/Done disabled in `starting`, enabled in `ready` before any scroll; one-click Copy/Pin/Save works directly from `ready`/`capturing`; Save cancel lands in `finished` with `Continue` available; 80% budget warning triggers before hard stop; budget stop enters `finished` with valid export; double finish/cancel is idempotent; selection overlay is closed before stream start.

## 9. Milestones and Verification

**Spike (pre-P0, real-device calibration)**
0. Minimal `SCStream` prototype validating on macOS 14+: static `.idle` CPU/power at 30 vs 60 fps, `updateContentFilter(_:)` latency/glitch behavior, `SCStreamDelegate` error codes (`systemStoppedStream`, `userDeclined`, disconnect), `kCVPixelFormatType_32BGRA` alpha/color-space attachments (sRGB, Display P3, custom ICC, XDR), and fractional `sourceRect` rounding at 1x/2x/1.5x and negative-origin screens.

**P0 (capture + canvas foundation)**
1. `ScrollFrameSource` (scoped `PixelFrameView` callback, `SCStream` + polling fallback, `SCStreamFrameInfo.status`, `SCStreamDelegate`, `updateContentFilter` startup guard & push hook, sync detach + async stop).
2. BGRA-native row signature sampled directly from `PixelFrameView`; contiguous `MmapBuffer` `ScrollCanvas` with Seal-on-Export + COW, in-canvas narrow-band scrollbar patching, standalone bottom-anchored fixed-scale preview thumbnail, zero-copy unstyled `CGImage` export, single-pass `RenderEngine` style.
3. Wire full state machine (`starting / ready / capturing / finished / interrupted`), one-click export + `Done` + `Continue`, 80% budget warning, deterministic budget stop, `onPermissionRevoked` Recheck wiring, placeholder release, idempotent cleanup.
4. Keep existing matching logic behind the new pipeline interfaces in P0 so P0 ships with all migrated tests green before changing alignment algorithms.

**P1 (alignment + clean-plate)**
5. 2D cell-grid / static-cell pre-filtered coarse-to-fine search, spatial-first confidence gate (with tentative buffer only for ambiguous shifts); remove legacy fixed-bar heuristics and 10% trimmed-column workaround.
6. Safe automatic gap recovery (2-frame mutual confirmation, post-gap content append, persistent gap warning); remove manual no-overlap Resume.
7. Overlap-region clean-plate backfill for pending scrollbar/narrow transient overlay rows with narrow-band median fallback.

**P2 (optional)**
8. Upward prepend with `anchorRow` semantics, optional long idle auto-finish in resumable `finished`, disk-backed streaming or reduced-scale fallback as a separate design. (Calibrated budget increase already applied: `maxTotalPixels = 64_000_000`, `maxHeightPixels = 32768`.)

Verification commands after each milestone:

```bash
./Scripts/generate-project.sh
./Scripts/format.sh
./Scripts/lint.sh
./Scripts/analyze.sh
./Scripts/test.sh
./Scripts/verify.sh
```

## 10. Acceptance Metrics and Measurement

Add `PerformanceSignpost` intervals for capture delivery, signature, alignment, commit, preview, and export. Targets are calibrated after the Spike and measured with Instruments; they are not claims before measurement:

- Capture CPU target: low single-digit percent during active 30 fps capture on a Retina selection; near-zero CPU during `.idle` static periods.
- Per-frame processing target: under 2 ms on the main test machine (signature + alignment + row copy inside the lock scope).
- Peak memory target: final image pixels + small overhead (zero per-frame full-image copies; placeholder released on first frame; no transient whole-image copies for unstyled export).
- Interaction targets: zero content loss for legal in-viewport scroll speeds including single-step `Page Down`/wheel and inertial flicks; no manual recovery step for ordinary gaps; finish-to-export under 100 ms for typical heights.
- Width-aware budget warning shown at 80% of `effectiveMaxHeight` before hitting the limit.

## 11. Real-Device Verification Required (UNVERIFIED Until Tested)

The following cannot be proven by unit tests or static review and must be listed as manual verification items in delivery notes:

- `SCStream` frame delivery rate, `.idle` behavior, `queueDepth`, `updateContentFilter(_:)` latency, and CPU/GPU/battery cost on macOS 14 and newer.
- Pixel and alpha/color consistency between `SCScreenshotManager` and `SCStream` for sRGB, Display P3, custom ICC profiles, and XDR/HDR content, plus `sourceRect` fractional rounding at 1x/2x/1.5x and negative-origin displays.
- Stream startup latency and behavior when the selection is on a secondary display or fullscreen Space.
- Menu-bar "Stop Sharing" (`systemStoppedStream`), display parameter change, display disconnect, and Screen Recording permission revocation/re-grant while a stream is active.
- Scrollbar preference variations (always show / auto-hide / fade timing), single-notch mouse wheel, `Page Down`, and real trackpad inertial scrolling.
- Sandboxed signed build with Screen Recording permission denied, granted, and re-granted after upgrade.

## 12. Deferred Items

- Horizontal scrolling capture.
- Bidirectional (upward) stitching.
- Streaming rows to disk or mid-capture downscaling (requires a dedicated lifecycle and export-source design).
- Synthetic auto-scroll (would require Accessibility or event synthesis, conflicting with current permission boundaries).
- Automatic recognition of page boundaries or content-aware trimming.
