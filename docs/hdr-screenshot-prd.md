# PinSnap HDR Screenshot Requirements and Architecture Plan

> Note: this document records the requirements, audited technical decisions, and gated implementation plan for HDR screenshot support. **Status (H1 implementation baseline): H1 Option B code is implemented** (opt-in `hdrCaptureEnabled` default off, `preferHDRHEIC` default on, dual-frame capture with tone-mapped SDR companion, `HDRExportDecision`, deferred SavePanel HEIC resolution, 16F crop with re-attached headroom, Gain Map HEIC export, multi-type clipboard and temporary HEIC lifecycle, and canonical SDR pins). **Physical macOS 15 H0 spike steps (§7) and all real-device manual verification items listed in §8 remain UNVERIFIED.** Automated tests here use synthetic fixtures and isolated pasteboards/defaults on the test host only; they do not establish physical macOS 15 SCK behavior, XDR visual fidelity, cross-viewer gain-map negotiation, or real clipboard behavior. This transitional PRD is intentionally retained (not retired) pending H0 and real-device verification. PinSnap runs under the macOS App Sandbox ([`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)), supports **macOS 14.0+**, uses Swift 6 strict concurrency and warnings-as-errors, and has zero runtime third-party dependencies ([`AGENTS.md`](../AGENTS.md)).
>
> **Origin and Audit Status**: this document consolidates the initial HDR proposal and two rounds of first-principles requirement review. The second review cross-checked current `CaptureManager` / `ImageSaveService` / `PinWindow` call paths and ran permission-free synthetic pixel/codec and pure `SCStreamConfiguration` preset probes. Where earlier drafts assumed single-`CGImage` panel export, `RenderEngine.renderRotated` for interactive pin rotation, 16-bit PNG HDR preservation, or headroom retention across a 16F redraw, the corrected contracts below **override** them.
>
> **Document Lifecycle**: once milestones ship, move unfinished scope and manual verification items into [`TODO.md`](../TODO.md) and retire this transitional PRD (following repository convention). HDR video recording is a separate topic tracked in [`screen-recording-prd.md`](screen-recording-prd.md); its baseline remains SDR H.264.

---

## 1. Goal and Core Constraints

Enable users on supported Macs to capture HDR screen content with true extended dynamic range (EDR) preserved into final saved HEIC files and HDR clipboard/file-copy outputs, without regressing PinSnap's stable SDR editing, coordinate, privacy, and sandbox contracts. Whether pins display EDR in P1 is an explicit H0 decision (§4.2); pin re-export in P1 is always SDR.

### Hard Platform Gates

- **macOS 15.0+ required for capture**: `SCStreamConfiguration.captureDynamicRange` and `SCCaptureDynamicRangeHDRLocalDisplay` / `SCCaptureDynamicRangeHDRCanonicalDisplay` are macOS 15.0+ (SDK `SCStream.h`).
- **Apple Silicon only**: SDK comments state HDR capture only works on Apple Silicon; setting it on Intel has no effect.
- **macOS 14.0 and Intel stay on the existing SDR path** with identical behavior and zero new prompts or entitlements. Screen Recording permission continues to be managed by `PermissionService` and `PermissionPromptCoordinator`.
- **Capture mechanism stays `SCScreenshotManager`**, and overlays appear only after an SDR background image is ready (invariant: never capture PinSnap's own dimming overlay or toolbar, and never block the main thread deriving that SDR image).

### Verified API Availability Baseline

The availability matrix below has been checked against SDK headers and `swiftc -typecheck -warnings-as-errors -strict-concurrency=complete` probes targeting `arm64-apple-macos14.0` and `arm64-apple-macos15.0` (Xcode SDK 27.3). Runtime behavior on physical macOS 15 remains an H0 requirement, not something compile probes prove.

| API | Minimum macOS | Usage in Plan |
| :--- | :--- | :--- |
| `SCStreamConfiguration.captureDynamicRange` (`.hdrLocalDisplay` / `.hdrCanonicalDisplay`) | 15.0 | HDR capture request (`SCCaptureDynamicRangeHDR*` in C names; Swift `.hdrLocalDisplay`, `.hdrCanonicalDisplay`) |
| `SCStreamConfiguration(preset:)` with `Preset.captureHDRScreenshotLocalDisplay` / `...CanonicalDisplay` | 15.0 | Starting configuration for HDR screenshot settings |
| `CGImage.contentHeadroom` (`CGImageGetContentHeadroom`) and `CGImageCreateCopyWithContentHeadroom` (`CGImageCreateCopyWithContentHeadroom(_:_:)` in Swift) | 15.0 | Read or explicitly attach content headroom metadata (required again after 16F redraw) |
| `CIToneMapHeadroom` via `CIFilter(name: "CIToneMapHeadroom")` | 15.0 | HDR-to-SDR tone mapping. Baseline uses `CIFilter(name:)` and KVC keys **`inputSourceHeadroom`** / **`inputTargetHeadroom`** (`NSNumber`). Do not pass `"sourceHeadroom"` as a KVC key (raises `NSUnknownKeyException`). Do not call `CIFilter.toneMapHeadroomFilter()` in Swift — that Objective-C factory selector is not exposed under that Swift member name on the checked SDK. |
| `kCGImageDestinationEncodeRequest` with `kCGImageDestinationEncodeToISOGainmap` / `kCGImageDestinationEncodeToISOHDR` | 15.0 | HEIC HDR encoding request keys (`kCGImageDestinationEncodeRequest` itself is macOS 15+) |
| `kCGImageAuxiliaryDataTypeISOGainMap` vs `kCGImageAuxiliaryDataTypeHDRGainMap` | 15.0 / 11.0 | ISO gain-map vs legacy Apple gain-map auxiliary data types; H0 inspects both |
| `kCGImageDestinationEncodeGenerateGainMapWithBaseImage` | 16.0 (per macro) | **Do not use in P1 baseline**; gain-map generation path must be validated on 15 |
| `NSImageView.preferredImageDynamicRange` (`NSImage.DynamicRange`) | 14.0 | Candidate image-view EDR display; mutating is `@MainActor`-isolated |
| `CALayer.wantsExtendedDynamicRangeContent` | 10.15+ (header `API_DEPRECATED` since macOS 14.0, message "Use preferredDynamicRange instead") | Layer EDR opt-in on macOS 15–25; verified to compile warning-free under deployment target 14.0 `-warnings-as-errors` on the checked SDK despite the header deprecation attribute. Header notes ITU-R 2100 (`CGColorSpaceUsesITUR_2100TF`) contents are tone-mapped by this property. |
| `CALayer.preferredDynamicRange` and `CALayer.DynamicRange` | **26.0** | **Excluded from P1 baseline**; optional future macOS 26+ branch only after CI SDK is verified |
| `CGImage.calculatedContentHeadroom` (`CGImageCalculateContentHeadroom`) | **26.0** | Excluded from macOS 15 path |
| `CISystemToneMap` (`CIFilter.systemToneMap()`) | **26.0** | **Forbidden on the macOS 15 baseline path** |
| `SCScreenshotConfiguration` and `captureScreenshot` returning `.bothSDRAndHDR` | **26.0** | **Excluded from P1 baseline**; macOS 15–25 derives SDR from the single HDR capture |

### Build SDK Boundary

- `if #available(macOS 26.0, *)` gates **runtime** execution only; it does not allow compiling macOS 26 symbols when building with an older macOS SDK.
- `project.yml` `xcodeVersion: "16.0"` is project-format compatibility, not a toolchain lock. CI (`ci.yml`, `[self-hosted, macOS, ARM64]`) prints `xcodebuild -version` without pinning `DEVELOPER_DIR`.
- **P1 rule**: do **not** reference macOS 26-only symbols at all. Keep all P1 code compilable with an SDK whose newest APIs are macOS 15 (or 16) once the CI runner's actual Xcode/SDK version is confirmed.

---

## 2. Confirmed Product and Architecture Decisions

### User Preferences (Explicit Defaults)

- **`hdrCaptureEnabled`** (stored in capture preferences): default **`false`** (HDR capture is opt-in). Visible/enabled in Capture Settings only when OS >= 15.0 and Apple Silicon; on unsupported systems show it disabled or hidden with an explanation. Runtime eligibility is re-evaluated on every capture, so a persisted `true` value can never bypass OS/hardware checks after an OS downgrade.
- **`preferHDRHEIC`** (stored in `SavePreferencesStore`): default **`true`**. It only takes effect when `hdrCaptureEnabled` is on, runtime/hardware eligibility passes, and the captured frame is HDR-eligible. UI explains: when on, HDR-eligible captures propose/save **HEIC HDR** by default; when off, the user's `defaultFormat` rules apply (and PNG/JPEG/WebP produce SDR). This resolves the conflict between opt-in HDR and the existing default `defaultFormat = .png`.

| Decision | Conclusion | Rationale |
| :--- | :--- | :--- |
| **Dual-track capability** | Gate by OS >= 15.0 AND Apple Silicon AND `hdrCaptureEnabled` | Pure, testable predicate. Unsupported systems keep byte-identical SDR capture configuration and no new prompts. |
| **Capture settings from preset + explicit overrides** | Start from `SCStreamConfiguration(preset:)` (`captureHDRScreenshotLocalDisplay` vs `CanonicalDisplay` chosen by H0), then explicitly re-apply geometry and cursor flags | Pure preset probe (on local 27.x runtime; re-verify on macOS 15 in H0) confirmed both screenshot presets default to `1920×1080`, `showsCursor = true`, `scalesToFit = false`, `pixelFormat = 'RGhA'` (`0x52476841`), and `colorSpaceName = kCGColorSpaceExtendedDisplayP3`. Explicitly re-set `showsCursor = false`, `captureResolution = .best`, `sourceRect`, `width`, `height`, `scalesToFit = true`. Preset's color space is **extended Display P3**, so tests must not assume extended sRGB from SCK. |
| **Config string safety** | Do not blindly bridge or `String(describing:)` `configuration.colorSpaceName` / `colorMatrix` | In the SDK headers these are non-optional `CFString` properties that can hold `NULL` on a default config (touching them via Swift `String(describing:)` crashed in probing). Read color-space facts from the returned `CGImage.colorSpace` instead. |
| **Single capture, derived SDR** | Capture one HDR `CGImage` per HDR-eligible display and derive its SDR companion off the main thread (via `CIToneMapHeadroom` to 8-bit sRGB) | Avoids double-capture scene races and works on macOS 15.0 without macOS 26 APIs. The derived SDR image must be ready before showing the overlay so SDR preview is never computed lazily on the main thread during drawing. |
| **Dual-image capture result** | `CapturedFrame` holds verified `hdrImage: CGImage?`, validated `sourceHeadroom: Float`, and independent `sdrImage: CGImage` | SDR is used for overlays, magnifier/color picking, OCR/barcode, Pin canonical content, and SDR fallback exports; HDR is used only when `HDRExportDecision` permits passthrough. |
| **Session-long HDR retention** | Retain full-screen `hdrImage` for the lifetime of the capture session when HDR mode is active | §8 requires removing all annotations and restoring default style to re-enable HDR passthrough *within the same session*, so the full HDR frame cannot be released when entering a temporary SDR branch. Budget peak memory in H0/H1 (§7, §9). |
| **Selection UI stays SDR in P1** | `SelectionView` / `SecondaryScreenOverlayView` backgrounds and `MultiScreenLayout` preview tiles use `sdrImage` | Avoids clamping surprises in `NSImage.draw(in:)`, cross-display EDR mismatch, and unstable editing preview; final export resolves where HDR matters. |
| **Unified representation decision** | Pure `HDRExportDecision` decides HDR HEIC vs SDR from verified frame state, crop/edit state, and **concrete target format at encode time** | Prevents silent HDR loss or wrong-format encoding. For SavePanel the target format is only final after the accessory pop-up selection is known, so file saving uses deferred rendering (§5.1). |
| **P1 HDR passthrough scope** | Only when: verified `hdrAvailable` (`contentHeadroom`/transfer characteristics and validated source headroom pass §3.1), no annotations, default `exportStyle`, not content-zoomed, not replaying a baked history base, and selection does not cross multiple `MultiScreenLayout` tiles | Deterministic MVP boundary. A selection wholly inside one tile of a multi-screen session *is* eligible via single-tile routing (§3.2); cross-tile selections and content zoom resolve to SDR with a reason. |
| **Locked P1 format policy** | HDR passthrough format is **HEIC ISO Gain Map only**. PNG (including 8-bit/16-bit), JPEG, and WebP exports always encode the tone-mapped SDR companion in P1. There is **no 16-bit PNG HDR toggle in P1**. | Probing confirmed plain PNG encoding of a 16F extended image emits a 16-bit integer PNG with decoded `contentHeadroom == 1.0` — bit depth 16 alone is not EDR. Keeping P1 PNG fixed to SDR removes a misleading setting. 16-bit/HDR PNG research can be revisited in H2. |
| **Long screenshots remain SDR** | Explicit non-goal for HDR long capture; long screenshot uses existing SDR pipeline and does not run `HDRExportDecision` | `ScrollFrameSource` (`32BGRA`) and `ScrollCanvas` (sRGB 8-bit mmap) remain untouched. |
| **Color picker and magnifier** | Sample from the SDR companion and convert to sRGB `#RRGGBB`; never pass through `HDRExportDecision` | Matches existing color-picking invariant; never converts EDR floats > 1 directly into 8-bit hex. |
| **OCR and barcode** | Always receive SDR images (both session and pin entry points); `ocr` and `barcode` destinations in `resolveRepresentation` hard-return SDR | Keeps Vision input format and recognition behavior stable. Note `renderTransformed` returns its input unchanged for identity orientation, so pin OCR/barcode must never receive a raw HDR `item.content` image (see §4.2 canonical-SDR pin model). |

---

## 3. Data Flow and Pure Decision Model

### 3.1 Capture Payload (`CapturedFrame`)

For single-screen capture (and per-tile images in multi-screen capture), retain:

- `hdrImage: CGImage?` (non-nil only when HDR capture succeeded, its format/color space matches verified HDR characteristics, and `sourceHeadroom` is validated; inspected at runtime rather than assumed).
- `sdrImage: CGImage` (derived via `CIToneMapHeadroom` to target headroom `1.0` into independent 8-bit sRGB, or a fresh native SDR capture fallback per §3.1 rule 3).
- `sourceHeadroom: Float` (validated source headroom actually passed to tone mapping and re-attached after HDR crop).
- `sourceColorSpaceSummary` (safe non-sensitive metadata for diagnostics: `CGColorSpaceUsesITUR_2100TF`, `CGColorSpaceUsesExtendedRange`, color-space name string if non-nil, `bitsPerComponent`, headroom value).

**Headroom handling rule (macOS 15)**:

1. Read `hdrCandidate.contentHeadroom`. If `> 1.0`, use it as `sourceHeadroom` for both `CIToneMapHeadroom` and HDR passthrough.
2. If `0` (unknown; SDK docs state unknown-headroom images are excluded from tone mapping), H0 must establish whether the exact SCK output format/color space has a deterministic, validated `sourceHeadroom` rule. Do **not** attach an unverified pixel-max estimate and call it truth: metadata re-tagging redefines pixel brightness relative to white and can distort SDR brightness or tone mapping. A synthetic/probe value must be verified against the native SDR reference within H0's quantitative tolerance.
3. **Deterministic fallback when headroom cannot be validated** (or HDR capture fails): mark the frame `hdrImage = nil` / `hdrAvailable = false` and obtain SDR via the existing SDR `SCScreenshotManager` capture path for that display/tile (a second capture is acceptable only on this failure path, and its result is used solely for SDR preview/export). Never show a blank overlay, never guess a tone-map headroom, and never report `.hdrPassthrough` for that frame.

### 3.2 Unified Output Representation Decision

Pure logic, unit-testable, no AppKit or ScreenCaptureKit side effects. Separate **initial format selection** from **per-format representation resolution** so SavePanel format changes and silent saves share the exact same rules:

```text
initialSaveFormat(
  defaultFormat: ImageExportFormat,     // prefs.defaultFormat
  preferHDRHEIC: Bool,                  // prefs.preferHDRHEIC (default true)
  hdrPassthroughEligible: Bool          // verified HDR + crop/edit gates below (before format gate)
) -> ImageExportFormat

resolveRepresentation(
  mode: captureMode,                    // sdrOnly / hdrRequested
  hdrAvailable: Bool,                   // verified CapturedFrame.hdrImage != nil, NOT merely "HDR was requested"
  hasAnnotations: Bool,
  isExportStyleDefault: Bool,           // ExportStyle.isDefault
  isContentZoomed: Bool,                // selectionView.isContentZoomed
  isReplayBakedBase: Bool,              // selectionView.replayState != nil
  selectionCrossesStitchedTiles: Bool,  // multiScreenLayout != nil AND selection is not contained in a single tile
  destination: Destination,             // savePanel, quickSave, autoSave, inlineCopy, fileCopy, pin, ocr, barcode
  targetFormat: ImageExportFormat?      // concrete file format (required for savePanel/quickSave/autoSave; nil otherwise)
) -> ExportRepresentation               // .hdrPassthrough(format: .heic) or .sdrRendered(format: ..., reason: DowngradeReason)
```

`DowngradeReason` cases (unit-test exact reason): `hdrDisabledOrUnavailable`, `annotationsPresent`, `nonDefaultExportStyle`, `contentZoomed`, `replayBakedBase`, `crossTileSelection`, `formatDoesNotSupportHDR` (PNG/JPEG/WebP), `pinCanonicalSDR`, `sdrOnlyDestination`. UI surfaces a brief non-blocking hint when a user who enabled HDR gets SDR, deduplicated per state transition (show on transition into a downgraded reason, not on every redraw or every keystroke).

Rules:

1. `ocr` and `barcode` always return `.sdrRendered(format: .png, reason: .sdrOnlyDestination)` for image routing (their callers use `sdrCroppedImage()` and never encode this format to disk). `colorPick` and long screenshot do not call `resolveRepresentation`.
2. Crop/edit gates before format gates: `hasAnnotations`, non-default `exportStyle`, `isContentZoomed`, `isReplayBakedBase`, or `selectionCrossesStitchedTiles` always force SDR with their specific reason, even when `targetFormat == .heic`.
   - **Single-tile inside multi-screen**: `selectionCrossesStitchedTiles` is computed by geometry, **not** by `multiScreenLayout.tiles.count > 1`. Compute the selection's global rect and check that a single tile's global frame contains it (within pixel-alignment tolerance, and pixel crop lies inside that tile's pixel bounds). If contained, HDR passthrough crops **that tile's `hdrImage`** using tile-local pixel coordinates (`global -> tile-local point` using the tile origin, then `scaleX/scaleY` from that tile's image pixel size and frame size, integer pixel alignment and clamping as in `CoordinateConverter` / `RenderEngine.resolvedCropRect`). This bypasses `MultiScreenStitcher.render`, which current `CaptureSession.croppedImage()` otherwise always calls whenever `multiScreenLayout != nil`.
   - **Content zoom**: in P1 `isContentZoomed` always downgrades to SDR (reason `.contentZoomed`) because `renderContentRegion` resamples `effectiveContentSourceRect` into `selectionRect`'s target pixel size; a direct HDR pixel crop would export the wrong region/scale.
3. Initial file format (`initialSaveFormat`) used for `quickSave`, `autoSave`, and initial SavePanel state:
   - If `preferHDRHEIC == true` AND `hdrPassthroughEligible == true` -> `.heic`.
   - Otherwise -> `defaultFormat` (if unsupported, existing fallback `.png`). With default `defaultFormat = .png` and default `preferHDRHEIC = true`, a user who only enables HDR capture gets `.heic` on saves by default; turning `preferHDRHEIC` off explicitly restores PNG-first behavior (SDR for PNG).
4. Concrete `targetFormat` compatibility in `resolveRepresentation` (called **after** the format is known, including after any SavePanel accessory change):
   - Only `targetFormat == .heic` can return `.hdrPassthrough(format: .heic)` when all rules 1–2 pass.
   - `targetFormat` of `.png`, `.jpeg`, or `.webp` always returns `.sdrRendered(format: targetFormat, reason: .formatDoesNotSupportHDR)` (unless an earlier crop/edit reason takes precedence). SDR encoding input is always `sdrImage` (tone-mapped), never raw HDR clamped by `ImageExportEncoder.prepareImage`.
   - For SavePanel the initial format comes from `initialSaveFormat`, but the final decision always uses the format resolved from `SaveFormatAccessoryController.selectedFormat` / `PendingSaveRequest.resolvedFormat` after the panel closes.
5. `inlineCopy`:
   - When passthrough-eligible: encode HEIC HDR `Data` and SDR PNG `Data` from the two corresponding images and write **one `NSPasteboardItem`** carrying `UTType.heic` and `UTType.png` (§5.2).
   - Otherwise: existing SDR `writeImage` path.
   - Documented receiver behavior: external apps choose among the declared types (H0 measures which). PinSnap's own `readFirstValidImage` currently prefers `.png`, so PinSnap's own pin-from-clipboard after a multi-type copy intentionally reads the **SDR PNG** in P1.
6. `fileCopy` ("Copy as File"):
   - When passthrough-eligible: write a temporary **HEIC** (`.heic` extension, HEIC Gain Map bytes) file, then put its file URL on the pasteboard using the existing `changeCount`/generation protection.
   - When downgraded: existing temporary PNG path.
   - PinSnap reading its own temporary HEIC file back (pin from clipboard): `readOwnTempPNGFileData` is allowed to remain PNG-only; `.heic` falls through to bounded `decodeExternalImageFile` (which already supports HEIC and enforces pixel/byte caps), yielding the SDR base in P1. Verify this path in tests.
7. `pin` returns **canonical pin content in SDR in P1** (`reason: .pinCanonicalSDR` when HDR was otherwise eligible):
   - Under **Option B**, `PinWindow` simply receives the SDR crop and behaves exactly as today; HDR is promised only for save/copy.
   - Under **Option A**, canonical `PinItem.content` / pin export base is still the SDR crop; the pin additionally holds a separate presentation-only HDR attachment cropped from the same verified HDR source (§4.2). All existing pin post-export, OCR/barcode, and initial annotation bake paths therefore continue to operate on SDR by construction.

### 3.3 Cropping Without Retaining Full-Screen Buffers and With Headroom Preserved

- Preserve the existing memory invariant of `RenderEngine.renderCrop`: an exported/pinned crop **must own an independent pixel buffer** so the full-screen capture backing store (`CGDataProvider`) can be released after the session ends.
- For HDR passthrough crop, redraw the source region into a **16-bit float context** (`bitsPerComponent: 16`, `CGBitmapInfo.floatComponents` with `.byteOrder16Little` and premultiplied alpha matching channel layout, or `CIContext` `workingFormat: .RGBAh`) sized to the exact target pixel rectangle. Use the source HDR image's **extended RGB color space** (for SCK presets verified `kCGColorSpaceExtendedDisplayP3`; fall back only if model != `.rgb`). Probes confirmed this preserves pixel values `> 1.0`.
- **Re-attach headroom after redraw (mandatory)**: a synthetic probe confirmed that drawing a `CGImage` tagged with `contentHeadroom == 2.5` into a 16F extended color-space `CGContext` produces `context.makeImage()` with **`contentHeadroom == 0.0`**. Therefore `HDRFrameProcessor` must immediately apply `CGImageCreateCopyWithContentHeadroom(sourceHeadroom, croppedImage)` (macOS 15+) and verify the result is non-nil with `contentHeadroom == sourceHeadroom` (within float tolerance) and expected pixel values/dimensions. Do the same after any future 16F transform.
- Never skip the independent-buffer step by returning a bare `image.cropping(to:)` slice that retains the whole-screen allocation. Also check cancellation after background HDR crop/tone-map and before presenting overlays or committing outputs.

---

## 4. Rendering, Pinning, Rotation, and Re-Annotation Boundaries

### 4.1 Crop, Annotation, and Effects in P1 vs P2

- **P1**: only unannotated, default-`ExportStyle`, non-content-zoomed, single-tile crops passthrough in HDR. Any annotation (including text, shape, mosaic, blur), non-default `ExportStyle`, content zoom, or cross-tile selection runs the **existing 8-bit SDR path on `sdrImage`**, with a deduplicated non-blocking UI notice carrying the matching reason. This avoids silently clamping the background inside an 8-bit context.
- **P2 (optional follow-up, not committed in P1)**:
  - Float16 context or layered compositing so SDR vector/text annotations can composite over the HDR base in an extended working space without clamping EDR pixels.
  - CoreImage mosaic/blur (`AnnotationRenderer+Effects`) must emit `.RGBAh` instead of hardcoded `.RGBA8` when rendering on an HDR working pipeline, and crop blur extent back to the original bounds.
  - HDR content-zoom rendering, HDR cross-screen stitching, `replayState` HDR base storage, 16-bit/HDR PNG encoding if Apple ever provides a verified EDR-referred PNG path, and HDR pin re-export/re-annotation. Until then, those branches resolve to SDR.

### 4.2 Pin Display, Orientation, and Re-Annotation in P1

- **P1 pin display strategy is gated on the H0 Spike** (§7 step 5). Two outcomes:
  - **Option B (default fallback; pin displays and exports SDR in P1)**: `PinWindow` receives the SDR crop. Rotation, flips, corner radius, shadow, opacity, re-annotation, and pin copy/save/OCR all keep existing behavior and invariants. HDR is promised only for saved HEIC and HDR clipboard/file copy.
  - **Option A (pin displays EDR in P1; selected only if H0 passes all Option A checks)**:
    - **Canonical SDR content model**: `PinItem.content` stores the SDR crop (canonical base size/point size and existing export/OCR/annotation source). `PinWindow` / pin item holds a **presentation-only** `hdrImage` attachment (independent 16F buffer with re-attached `contentHeadroom`, used only when `contentHeadroom > 1` and non-ITU-R-2100 extended range). Because existing `PinManager.exportableImage` (`RenderEngine.renderTransformed`), pin copy/save/quickSave, pin OCR/barcode, and `PinAnnotationSession` initial bake read `item.content`, they automatically operate on SDR in P1 — never clamping an HDR image through `renderTransformed`'s 8-bit context. Pin menu copy/save of an HDR-preview pin is documented and surfaced in UI as SDR in P1.
    - **Dedicated presentation path, no double draw**: implement a dedicated layer-backed presentation view (or cleanly switch `ImagePinView` into a layer-contents mode that bypasses `draw(_:)` bitmap drawing). Do not set `layer.contents` on a view that also draws `cgImage` in `draw(_:)`. Set `wantsExtendedDynamicRangeContent = true` on the content layer only while displaying eligible HDR.
    - **Visual effects and geometry**: apply `cornerRadius` via the presentation layer's `cornerRadius` and a content-only sublayer with `masksToBounds = true` so rounded clipping never disables the native `NSWindow` shadow (`PinWindow.applyVisualEffects` / window shadow remains outside that masking layer). Opacity continues to use `PinWindow.alphaValue` (10%–100%). Initial pin window frame remains equal to the selection's global point frame (`selectionGlobalRect`), never pixel dimensions.
    - **Non-destructive orientation (no 16F `renderRotated`)**: interactive pin rotation and H/V flips do **not** call `RenderEngine.renderRotated` today — that function has no production callers. Rotation only updates `PinItem.orientation` (`PinManager+Delegate.pinWindow(_:didRotateBy:)`), and `PinWindow.orientation` forwards it to `ImagePinView.orientation`. For Option A, map `orientation` (all 4 quarter turns and H/V mirror combinations) onto a **non-destructive `layer.transform` / presentation-container transform** (with center anchoring, width/height swap via existing `PinGeometry.rotatedFrame`, and correct `geometryFlipped`/flip signs verified visually) so rotating or flipping never redraws pixels through an 8-bit context and four 90° turns restore exact original pixels and EDR. `RenderEngine.renderRotated` is **not** modified in P1.
- **Re-annotation on an Option A HDR-preview pin must be explicit and cancel-safe**:
  - Before entering re-annotation, present a confirmation/warning explaining: *"This pin shows HDR, but annotating it in this version flattens it to SDR. Canceling keeps the HDR pin unchanged."*
  - Because re-annotation bakes from canonical SDR `item.content`, entering and **canceling** `PinAnnotationSession` leaves both canonical content and the presentation-only `hdrImage` attachment untouched. Only **confirm** (`PinManager+Management` confirm callback) replaces content with the baked SDR image and clears the `hdrImage` attachment (and disables the EDR layer path). Test both confirm and cancel paths.
  - Under Option B, pins are already SDR so no extra HDR warning is shown.

---

## 5. File Export, Pasteboard, and Sandbox Contracts

### 5.1 Deferred File Export and Format Policy

- **HDR encoding request (macOS 15+ gated)**: `ImageExportEncoder` gains an explicit HDR HEIC encode entry (or options parameter) that sets destination properties `[kCGImageDestinationEncodeRequest: kCGImageDestinationEncodeToISOGainmap]`. Verify `CGImageDestinationFinalize` success and (in tests/H0) that the produced file is HEIC with an ISO gain map and SDR base, not merely `.heic` extension bytes.
- **Fallback recipe if macOS 15 cannot auto-derive a gain map from one extended Display P3 `CGImage`**: implement the explicit base image + gain-map recipe validated in H0 (tone-mapped SDR base + computed gain map attached via `CGImageDestinationAddAuxiliaryDataInfo` after `CGImageDestinationAddImage`, with exact ISO metadata validated by Spike), **or** gate Gain Map HEIC encoding behind the minimum verified OS version and reduce H1 to supported OS only (do not silently ship plain SDR HEIC as HDR). `kCGImageDestinationEncodeToISOHDR` may be evaluated as a backup only if H0 shows superior cross-viewer behavior and does not return ITU-R 2100 pixels to paths that assume SDR headroom.
- **SDR formats never receive raw HDR images**: for PNG/JPEG/WebP, `ImageSaveService` always passes the tone-mapped `sdrImage`-based render into the existing `ImageExportEncoder.writeImage`. Existing `prepareImage` only flattens `.jpeg` (not `.webp`) and must remain an SDR guard, never the HDR-to-SDR tone mapper.
- **Format naming consistency**: `SaveFileNameTemplate` / `SavePreferences` `fileExtension`, `NSSavePanel.allowedContentTypes`, `SaveFormatAccessoryController` extension updates, temporary file extension, and `CGImageDestination` UTI must all use the same resolved `ImageExportFormat`.

#### Required `ImageSaveService` / SavePanel Architecture Change

Current `CaptureManager.handleSavePNG` pre-crops one `CGImage` and passes it to `saveImageWithPanelAsync`, while `SaveFormatAccessoryController` lets the user change format inside the panel and `ImageSaveService` encodes that pre-cropped image with `target.format`. That cannot satisfy HDR/SDR format consistency. H1 must change this flow:

1. Before hiding overlays for the save panel, capture an **immutable, `Sendable` export source snapshot** (crop geometry/pixel rect or content-source parameters needed for SDR rendering, `sdrImage` reference, and `hdrImage` reference when eligible; no reads of mutable `SelectionView` after the panel opens). Avoid eager HDR crops before format is known if cheap lazy closure over the immutable source images suffices.
2. Pass a deferred request/handler to `ImageSaveService` instead of a single pre-rendered `CGImage` (update `savePNGHandler` test seam accordingly). `ImageSaveService` runs `selectSaveTarget` and obtains `target.format` (`PendingSaveRequest.resolvedFormat`).
3. Only **after** `target.format` is known, call `HDRExportDecision.resolveRepresentation(..., targetFormat: target.format)` and render/crop the HDR HEIC source or tone-mapped SDR source for that exact format, then encode and atomically commit to `target.url`. Rendering and encoding execute off the main thread (or behind the existing detached writer seam) with cancellation checks before commit.
4. `quickSaveAsync` / `autoSaveIfEnabledAsync` similarly compute `initialSaveFormat` first so target URL extension and encoding format agree, then render for that format. `ExportPostProcessor.autoSaveIfNeeded` and `triggerAutoSaveIfNeeded` must accept the immutable source snapshot / decision context rather than blindly auto-saving whichever single `CGImage` happened to be placed on the clipboard or into a pin. Auto-save triggered alongside copy or fileCopy runs its own `initialSaveFormat` + `resolveRepresentation` decision (and respects its format's extension).
5. Preserve all existing panel behavior: temporary `.regular` activation policy and idempotent `.accessory` restoration, `restoreOverlay` on cancel/failure, session left active on cancel/failure, previous destination file untouched on failure/cancel, and only `.saved` finishing the session (`reason: .savePNG`).

### 5.2 Clipboard Safety and Fidelity

- **Encode before touching pasteboard**: encode both `HEIC Data` and `SDR PNG Data` completely before mutating the pasteboard. If either encoding fails, do not call `clearContents`, `declareTypes`, or `writeObjects`; leave prior items and `changeCount` unchanged and return a copy failure with user-visible feedback. P1 baseline has **no silent fallback to SDR on HEIC encode failure** (a silent SDR write would make HDR intent ambiguous); user can retry or copy with SDR behavior.
- **Single-item truthful UTIs and write semantics**: attach HEIC bytes via `item.setData(heicData, forType: .heic)` and SDR PNG via `item.setData(pngData, forType: .png)` on one `NSPasteboardItem`, then commit with `pasteboard.writeObjects([item])` (one replacement call rather than manual `clearContents` + per-type writes). H0 step 6 verifies whether type declaration order or `NSPasteboardItem` behavior controls receiver preference, and adjusts ordering accordingly. Never label HEIC bytes as PNG.
  - **Honest failure boundary**: encoding failure guarantees `changeCount` and items are untouched. If `writeObjects` itself returns `false` after replacing/clearing pasteboard contents, macOS does not provide transactional rollback of prior clipboard data without snapshotting it (which raises unnecessary pasteboard privacy reads). Therefore return failure, do not claim `changeCount` is unchanged in the write-failure test, and never leave HEIC bytes tagged as PNG. Unit tests cover both cases separately.
- Unit tests must use an injected pasteboard abstraction/fake (never touch `NSPasteboard.general`).

### 5.3 Sandboxing, Temporary File Lifecycle, and Atomic Writes

- App Sandbox and `com.apple.security.files.user-selected.read-write` are unchanged; no new entitlement or privacy usage description is needed for HDR screenshots.
- **Format-aware `TempScreenshotFileStore` and `ImageFileCopyService`**:
  - Generalize temporary file naming/writing to take `ImageExportFormat` (`.png` or `.heic` only) and write the matching `UTType` data atomically. Keep directory safety checks (non-symlink directory, `0700` permissions) and bounded background writer behavior.
  - Generalize removal into format-aware `removeTemporaryFile(at:)` (and use it in `writeTemporary...Async` cancellation cleanup and all four `ImageFileCopyService` cleanup branches: task cancelled, `shouldCommit() == false` / generation superseded, `writeImageFileURLIfUnchanged` `.superseded`, and `.failed`). Current `removeTemporaryPNG` refuses non-`.png` paths (`PasteboardService.swift:92-97`) and would leak cancelled HEIC files.
  - Removal guard must only delete regular non-symlink files directly inside the canonical temp directory whose filename matches PinSnap's generated prefix and whose extension is `.png` or `.heic`.
  - `pruneOldFiles` prunes owned `.png` and `.heic` files together so only the `maxRetainedFiles` (default 5) most recent owned files remain; `cleanupAll()` still removes the owned temp directory when the feature is disabled or on quit.
  - Update **existing** localization keys `settings.general.copyAsFile` and `settings.general.copyAsFileNote` in both `en.lproj` and `zh-Hans.lproj` so they no longer claim only PNG files are written/kept (e.g., state temporary PNG or HEIC files, up to 5 recent files). No CJK in English files.
- File saves continue using `ImageExportEncoder`'s temporary-file-to-destination atomic commit (`commitTemporaryFile` and fallback `Data.write(options: .atomic)`) with the temp URL extension matching the actual format (`format.fileExtension`), and `defer` cleanup of the temp file. Cancelled or failed HDR saves never close the capture session, corrupt previous files, or modify healthy pins.

---

## 6. Integration Points and Module Changes

- **Capture service**: [`ScreenCaptureService.swift`](../PinSnap/Capture/ScreenCaptureService.swift)
  - Extend `ScreenCapturing` with an HDR-capable method returning `CapturedFrame` plus a default SDR-only fallback implementation for test mocks, or add a config-builder seam used by production `ScreenCaptureFilterCache`. Keep existing `captureFullScreen`/`captureRegion` SDR contracts working for scroll capture and mocks.
  - Pure configuration value builder applies preset then explicit overrides (`showsCursor = false`, `captureResolution = .best`, `sourceRect`, `width`, `height`, `scalesToFit = true`). Never assume pixel bytes are 32BGRA for HDR frames.
  - Derive `sdrImage` off the main thread and verify cancellation (`Task.checkCancellation()`) after HDR capture, after SDR tone-map, and before returning frames for overlay presentation. If a tile's HDR capture or headroom validation fails per §3.1 rule 3, run the existing SDR capture for that tile and return `hdrImage = nil`.
- **HDR pure helpers**: add pure, testable types (under `PinSnap/Capture/` or a small HDR-focused file group; run `./Scripts/generate-project.sh` after adding files):
  - `HDRCaptureEligibility` (OS version injected via closure/value, architecture flag, user setting).
  - `HDRExportDecision` (`initialSaveFormat`, `resolveRepresentation`, `DowngradeReason`, and single-tile containment helper).
  - `HDRFrameProcessor` (`CIToneMapHeadroom` wrapper using `CIFilter(name: "CIToneMapHeadroom")` and keys `inputSourceHeadroom`/`inputTargetHeadroom`, independent 8-bit sRGB `sdrImage` creation, 16F independent-buffer crop with source extended color space and mandatory `CGImageCreateCopyWithContentHeadroom` re-tag). No `renderRotated` changes in P1.
- **Capture session and export routing**:
  - [`CaptureSession.swift`](../PinSnap/Capture/CaptureSession.swift): keep `image` and `multiScreenLayout` SDR for preview/geometry, and add storage for per-tile HDR frame data (single-screen SDR image ↔ its `CapturedFrame`, or displayID → frame map aligned with `MultiScreenLayout.tiles`). Add `sdrCroppedImage()` (explicit SDR path used by OCR/barcode/SDR preview) and an immutable HDR-aware export source snapshot builder that handles single-screen, single-tile-in-multi-screen, cross-tile (SDR stitch), `isContentZoomed`, and `replayState` explicitly.
  - [`CaptureManager+Export.swift`](../PinSnap/Capture/CaptureManager+Export.swift): update `handleSavePNG` (pass deferred export request to panel save instead of pre-rendered single `CGImage`), `handleQuickSave` (compute `initialSaveFormat` then render), `exportSelection` (`.copy` multi-type vs SDR write, `.pin` canonical SDR + optional Option A HDR attachment), and `handleOCR` (always `sdrCroppedImage()`). Update `handleBarcode` in [`CaptureManager+Recapture.swift`](../PinSnap/Capture/CaptureManager+Recapture.swift) to explicitly use `sdrCroppedImage()`.
  - [`CaptureManager+Recapture.swift`](../PinSnap/Capture/CaptureManager+Recapture.swift): update `resolveActionOutcome` (`fileCopy` captures source snapshot rather than fixed SDR `session.croppedImage()`), `copyImageAsFileAsync` (format-aware temporary writer and format-consistent success/auto-save), and `triggerAutoSaveIfNeeded` (pass source snapshot/decision context to `ExportPostProcessor`).
  - [`ExportPostProcessor.swift`](../PinSnap/Services/ExportPostProcessor.swift), [`ImageSaveService.swift`](../PinSnap/Services/ImageSaveService.swift), [`SaveFormatAccessoryController.swift`](../PinSnap/Services/SaveFormatAccessoryController.swift), and `ImageExportFormat` (`SavePreferencesStore.swift`): deferred format-aware save request, `initialSaveFormat` policy, post-panel `resolvedFormat` routing, and format-consistent extensions. Existing `ImageExportFormat` already includes `.heic`; keep `isSupported(.heic)` runtime checks.
  - Overlay preview (`SelectionView` background, `SecondaryScreenOverlayView`) and cross-screen background composition continue to receive SDR tiles only (`MultiScreenLayout` stays SDR).
- **Pin**: [`PinContentViews.swift`](../PinSnap/Pin/PinContentViews.swift), [`PinWindow.swift`](../PinSnap/Pin/PinWindow.swift), and [`PinManager+Management.swift`](../PinSnap/Pin/PinManager+Management.swift) for Option A presentation-only `hdrImage` attachment, dedicated layer-backed view, non-destructive `orientation` layer transform, and clearing the attachment on confirmed re-annotation. [`PinAnnotationSession.swift`](../PinSnap/Pin/PinAnnotationSession.swift) (or its entry caller in `PinManager`) presents the pre-entry SDR-flatten warning on an HDR-preview pin and preserves the attachment on cancel. `RenderEngine.renderRotated` is untouched in P1.
- **Export and pasteboard services**: [`ImageExportEncoder.swift`](../PinSnap/Services/ImageExportEncoder.swift) (HEIC HDR destination request properties), [`ImageSaveService.swift`](../PinSnap/Services/ImageSaveService.swift), [`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift) (multi-type item write, format-aware `TempScreenshotFileStore`, format-aware async temp writer and cleanup), [`ImageFileCopyService.swift`](../PinSnap/Services/ImageFileCopyService.swift) (format-aware writer and cleanup), and `SavePreferencesStore.swift` (`preferHDRHEIC` default `true` persisted safely; `CapturePreferencesStore.swift` for `hdrCaptureEnabled` default `false`).
- **Preferences and Settings UI**: add HDR capture toggle in the Capture settings tab (enabled only when OS >= 15.0 and Apple Silicon, with explanatory note when unavailable) and "Prefer HDR HEIC on save" in the Save settings tab (default ON, notes PNG/JPEG/WebP are SDR in P1 and notes what turning it off does). Persisted values never bypass runtime OS/architecture checks.
- **Localization and docs**: add new keys **and update `settings.general.copyAsFile` / `settings.general.copyAsFileNote`** in `PinSnap/Resources/en.lproj/Localizable.strings` and `zh-Hans.lproj` only (no CJK in English files). Update pin re-annotation warning strings in both files. If user-facing HDR capability is documented in READMEs, keep English README free of CJK per `Scripts/check-repo.sh`, and state pin re-export is SDR in P1 and `inlineCopy` external receiver behavior honestly.

---

## 7. Phase 0 (H0 Spike, Blocking) — Evidence Required Before H1 Coding

Run on a physical **Apple Silicon + XDR/EDR display** machine for **macOS 15** and **macOS 26** (or latest supported macOS release, recording exact OS build and Xcode version), with an ad hoc signed App Sandbox build or equivalent sandboxed harness. **macOS 15 physical-runtime results are mandatory for the macOS 15 HEIC/tone-map recipes** — results from macOS 27 alone do not satisfy this gate. Record results in an English report `docs/hdr-screenshot-spike.md` and pre-register numeric pass/fail thresholds before running comparisons.

1. **Returned `CGImage` characteristics and preset choice**:
   - For both presets (`captureHDRScreenshotLocalDisplay`, `captureHDRScreenshotCanonicalDisplay`) via `SCScreenshotManager.captureImage`, record `pixelFormat`, `colorSpace.name`, `CGColorSpaceUsesITUR_2100TF`, `CGColorSpaceUsesExtendedRange`, `bitsPerComponent`, `bitmapInfo` float flags, `bytesPerRow`/`bitsPerPixel` (`RGhA` expected per SDK header), `width/height` vs configured `sourceRect` and pixel dimensions, and `contentHeadroom`.
   - Confirm `showsCursor = false` and `width/height/sourceRect/scalesToFit/captureResolution` overrides applied after preset produce exact crop pixels (1x and 2x, fractional `sourceRect` rounding, negative-origin display coordinates) with no cursor and no 1920x1080 stretch.
   - Decide **LocalDisplay vs CanonicalDisplay** explicitly based on measured headroom, cross-display behavior, and gain-map results; document why.
2. **Tone-map recipe, accuracy, latency, and memory**:
   - Derive SDR via `CIFilter(name: "CIToneMapHeadroom")` with `inputImage`, `inputSourceHeadroom` (explicit validated `sourceHeadroom`), `inputTargetHeadroom = 1.0`, rendered via `CIContext` (workingFormat RGBAh) with `createCGImage(..., format: .RGBA8, colorSpace: sRGB)` into an independent 8-bit `CGImage` (`bitsPerComponent == 8`, non-float, `contentHeadroom` ~1.0, independent backing store).
   - Compare against native SDR `captureImage` of the **same static test scene** containing known SDR grayscale/color patches and separate HDR highlights (compare SDR patches, not specular HDR peaks). Pre-register and report mean/median and 95th-percentile ΔE2000 (or sRGB channel error); suggested starting gate: median ΔE2000 ≤ 3 and p95 ≤ 6 on SDR patches, adjusted only with written justification in the spike report.
   - Measure wall-clock pre-overlay latency added by HDR capture + SDR derivation on a full 5K/Retina frame and multi-screen tiles, plus peak memory footprint (`phys_footprint`) for concurrent full-screen `hdrImage` + `sdrImage` retention across 1 and N displays. Record a declared H1 latency budget (and confirm background derivation keeps main-thread hitch negligible) and peak memory bound.
   - Test and document the `contentHeadroom == 0` case (if SCK returns 0 on macOS 15): only accept an explicit source-headroom recipe if it meets the SDR comparison tolerance deterministically; otherwise §3.1 rule 3's native SDR fallback governs H1.
3. **Real SCK frame 16F crop and headroom retention**:
   - Perform the §3.3 16F crop on an actual SCK HDR frame in extended Display P3: verify values `> 1.0` survive in highlight regions, output `bitsPerComponent == 16` float, independent pixel buffer, source color space preserved, and output `contentHeadroom` is `0` before re-tagging and equals `sourceHeadroom` after `CGImageCreateCopyWithContentHeadroom`.
4. **HEIC Gain Map encoding recipe on macOS 15**:
   - Test `kCGImageDestinationEncodeRequest = kCGImageDestinationEncodeToISOGainmap` on macOS 15 using both the original SCK image and the headroom-retagged 16F cropped image (extended Display P3).
   - Inspect with `CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type)` for **both `kCGImageAuxiliaryDataTypeISOGainMap` and `kCGImageAuxiliaryDataTypeHDRGainMap`**, inspect `CGImageSourceCopyPropertiesAtIndex`, and decode the base image: verify the base is a valid SDR image with plausible headroom (~1.0) and correct dimensions, and (via `CGImageSourceCopyAuxiliaryDataInfoAtIndex` data decode or `CIImage` gain-map APIs) that gain-map data is non-empty and reconstructs brighter highlights.
   - Open the result in Preview on an HDR screen, Preview on an SDR-only external display, Safari, and a non-HDR-aware third-party viewer; record whether HDR and SDR fallback both look normal. Also record compression-quality effects if `kCGImageDestinationLossyCompressionQuality` is passed for HEIC.
   - If single-image auto-derivation fails on macOS 15, validate the explicit base + gain-map auxiliary-data recipe (`CGImageDestinationAddAuxiliaryDataInfo` called after `CGImageDestinationAddImage` with ISO gain-map data description/metadata) or document the minimum macOS version where verified. For completeness, 16-bit PNG behavior may be noted informationally only; P1 PNG remains locked to SDR (§2).
5. **Pin EDR display and interaction test (decides Option A vs Option B)**:
   - Test `layer.contents = hdrCGImage` + `wantsExtendedDynamicRangeContent = true` (and `NSImageView.preferredImageDynamicRange` as an alternative) using the actual SCK **extended Display P3** frame (not only extended sRGB), plus an ITU-R 2100 sample only to confirm exclusion behavior.
   - Use objective headroom/EDR layer comparison plus visual confirmation on XDR; verify moving the pin window from XDR to an SDR external display tone-maps cleanly.
   - **Option A passes only if all of these also work without double drawing**: rounded-corner clipping with native window shadow still visible, window opacity 10%–100%, non-destructive `layer.transform` mapping of all 4 quarter turns and horizontal/vertical flips matching `PinGeometry.rotatedFrame` window geometry (four turns restore identical unrotated pixels), close/reopen cleanup, and confirm/cancel behavior in a mock SDR re-annotation flow (cancel retains HDR layer, confirm removes it). If any item fails or requires complex custom layer compositing beyond scope, **choose Option B**.
6. **Clipboard type negotiation test**:
   - On a manual spike test user account/machine (not headless unit tests), write one `NSPasteboardItem` with `{UTType.heic: hdrHEICData, UTType.png: sdrPNGData}` via `writeObjects` (and compare `NSPasteboardItem` data ordering if receivers differ), record which representation Preview, Safari, Finder paste, and common chat/image apps retrieve, and verify HDR survives in at least one file/HEIC-aware path. Also verify Copy as File HEIC pasted into Finder and into another app.
7. **CI SDK verification**:
   - Run `xcodebuild -version` and `xcodebuild -version -sdk` on the self-hosted CI runner and record it in the spike notes; confirm which SDKs developers use and confirm P1 code avoids all macOS 26-only symbols.

**P1 Go/No-Go Gate**: H1 proceeds only after steps 1–4 have deterministic, reproducible recipes on physical macOS 15 (including verified `sourceHeadroom` and headroom-retagged 16F crop -> Gain Map HEIC chain), step 7 SDK compatibility is recorded, LocalDisplay vs CanonicalDisplay is chosen, and Pin Option A or Option B is explicitly locked in the spike report.

---

## 8. Testing and Acceptance

### Automated Unit / App-Host Tests (Headless, Deterministic; Never Touch Real Clipboard or Permissions)

- **Eligibility and preferences**:
  - Injected macOS 14 vs 15 version, Intel vs Apple Silicon, `hdrCaptureEnabled` off/on combinations; macOS 14 or Intel path issues SDR configuration equivalent to current config and never reads/writes HDR APIs.
  - Persisted `hdrCaptureEnabled = true` on a simulated downgraded OS still yields ineligible capture; `preferHDRHEIC` default is `true`, persists round-trip, and only applies when `hdrCaptureEnabled` and runtime eligibility hold.
- **Configuration assembly**:
  - Pure config builder merging preset + overrides always yields `showsCursor == false`, `captureResolution == .best`, correct `width`, `height`, `sourceRect`, `scalesToFit == true` (inject preset/default values or abstract config values so tests do not invoke `SCScreenshotManager` or require macOS 15 on an older test host).
- **Initial format and representation decision matrix**:
  - `initialSaveFormat`: default (`defaultFormat = .png`, `preferHDRHEIC = true`, eligible) -> `.heic`; `preferHDRHEIC = false` with `defaultFormat = .png` -> `.png`; `defaultFormat = .heic`, `preferHDRHEIC = false` -> `.heic`; ineligible HDR -> `defaultFormat` regardless of `preferHDRHEIC`.
  - HDR + empty annotations + default `exportStyle` + not content-zoomed + single tile + `targetFormat == .heic` -> `.hdrPassthrough(format: .heic)`.
  - Non-empty annotations, non-default `exportStyle` (`cardPreset`, custom border/corner/shadow), `isContentZoomed`, `replayBakedBase`, and cross-tile selection -> `.sdrRendered` with the **exact matching reason code** (reason precedence tested when multiple flags apply).
  - Two-tile `multiScreenLayout` with selection **fully inside one tile** and `targetFormat == .heic` -> HDR passthrough using that tile's local crop coordinates; selection crossing tile boundary -> `.sdrRendered(.crossTileSelection)`. Cover negative-origin tile frames and mixed 1x/2x tile scales.
  - `ocr` and `barcode` always SDR even when HDR exists. `pin` canonical content always SDR (`.pinCanonicalSDR` reason when HDR otherwise eligible).
  - `targetFormat` `.png`/`.jpeg`/`.webp` -> SDR with `.formatDoesNotSupportHDR` even for otherwise eligible HDR.
  - `hdrAvailable == false` (headroom 0 unvalidated / SDR fallback frame) with `mode == .hdrRequested` -> SDR with `.hdrDisabledOrUnavailable`, never `.hdrPassthrough`.
- **Pixel buffers, headroom, and tone-map helpers**:
  - 16F independent crop on synthetic **extended Display P3 and extended sRGB** float16 fixtures with tagged `contentHeadroom` preserves values `> 1.0`, `bitsPerComponent == 16`, float bitmap flag, expected pixel dimensions (e.g. 800×400 px for 400×200 pt at 2x, negative-origin crop alignment), color space, **and re-attached `contentHeadroom == sourceHeadroom`**. Verify the output image's backing allocation is independent of the source provider bounds.
  - Headless tests of pure pixel/crop logic must not depend on real display EDR. Filter-based tone-map unit tests run behind macOS 15 availability on supported test hosts with injected failure cases (nil filter / nil output / invalid source headroom) testing the deterministic fallback branch — a skipped test on macOS 14 must never be counted as evidence the tone-map recipe passed (H0 covers real verification).
- **Deferred SavePanel and file save behavior**:
  - Inject a `panelRunner`/writer seam where `SaveFormatAccessoryController` selection changes format before completion: assert the deferred render/encode path receives the **final** format (HEIC → JPEG, WebP, PNG renders from SDR source and encodes SDR; PNG → HEIC renders from HDR source and encodes HEIC HDR when eligible).
  - `quickSave`/`autoSave` target filename extension equals actual encoded UTI/format (verify with `CGImageSourceGetType`), including auto-save triggered alongside HDR inline copy when `preferHDRHEIC` and `defaultFormat` disagree.
  - Simulated encode/write failure or cancel keeps session active, restores overlays and activation policy (existing test patterns), leaves an existing destination file byte-identical, and cleans temporary files.
- **Pasteboard atomicity and truthfulness (fake/injected pasteboard only)**:
  - Inject HEIC encoder failure: prior `changeCount` and items are unchanged (zero pasteboard mutation calls).
  - Success path calls `writeObjects` once with a single item whose `.heic` blob decodes as HEIC with gain-map auxiliary data and whose `.png` blob decodes as SDR PNG.
  - Simulate `writeObjects` returning `false`: returns failure and never writes HEIC bytes under `.png`.
- **Temporary HEIC lifecycle and re-import**:
  - Cancel, supersede (both `generation` mismatch and pasteboard `changeCount` mismatch), and write-failure paths delete `.heic` temporary files; verify no `.heic` leftovers.
  - Removal guard refuses symlinks, paths outside the canonical temp directory, non-generated filenames, and other extensions.
  - Mixed `.png` + `.heic` pruning retains at most `maxRetainedFiles` newest owned files; `cleanupAll` removes the temp directory.
  - PinSnap pasting a copied temporary HEIC file URL back resolves through bounded external-image decode (not rejected by `readOwnTempPNGFileData` as a fatal sandbox failure) and yields an SDR image within byte/pixel caps.

### Manual Real-Device Verification (Must Be Reported Separately from Automated Results)

- XDR highlight visibility in saved HEIC opened in Preview on an XDR screen vs an SDR external monitor; SDR base image quality and cross-viewer fallback.
- **SavePanel format switching**: enable HDR (default `preferHDRHEIC = true`) → Save panel opens on `.heic` → switch accessory format to PNG, JPEG, WebP and save each → verify SDR output and matching extension; repeat with `preferHDRHEIC = false` (opens on default PNG) and switch to HEIC → verify HDR output. Cancel each path and verify overlays return and session stays active.
- Quick-save and auto-save with `defaultFormat = PNG` and `preferHDRHEIC` both on and off: filenames/extensions and actual file formats agree; auto-save triggered during HDR copy produces its own policy-selected format.
- Pin HDR display (**if Option A**): XDR initial display, drag across to SDR monitor, opacity 10%–100%, rounded corner clipping with native shadow intact, native rotation and H/V flips keeping window geometry aligned with pixels (four 90° turns restore orientation and EDR), click-through and menu-bar restore, close/reopen cleanup, pin menu copy/save producing SDR as documented, and pre-entry re-annotation warning where **Cancel retains HDR preview** and **Confirm replaces with SDR**. If Option B: pin displays SDR and all existing pin behaviors pass unchanged.
- Cross-screen selection on mixed Retina + non-Retina and HDR + SDR displays with negative-origin layouts: SDR overlay preview correct; selection fully within one HDR tile passes through HDR (crop aligns with selection pixels); selection spanning two tiles downgrades to SDR with notice.
- Adding text/mosaic/blur, enabling card `ExportStyle`, or content-zooming downgrades to SDR with a visible reasoned notice; removing all annotations and restoring default `ExportStyle` (and resetting content zoom) re-enables HDR passthrough within the same session without restarting capture, and the hint is not spammed on every redraw.
- Cancellation and re-entry: Screen Recording permission denied / revoked / re-granted; rapid repeated F1 (no stacked overlays, byte-consistent single session); cancellation requested while HDR capture or SDR tone-map derivation is still in flight (use H1's delayed capture/tone-map test seam in integration tests and rapid F1 / programmatic cancel or permission revocation on real device — **do not rely on pressing Esc before any overlay window exists**, since pre-overlay Esc goes to the frontmost app); after overlays appear, Esc cancels cleanly with no clipboard write; save panel cancel restores overlays and `.accessory` policy.
- Copy as File with HDR: clipboard receives `.heic` file URL; rapidly triggering another copy/cancelling leaves no stale `.heic` temp files; disable feature or quit cleans the temp directory; updated Settings copy accurately describes PNG or HEIC retention. Paste the copied HEIC file URL into Finder (HDR HEIC file) and back into PinSnap pin-from-clipboard (SDR image) and verify both.
- Long screenshot triggered from HDR mode remains valid SDR and completes without HDR-related UI errors.

---

## 9. Milestones and Resource Gate

- **H0 (Spike and Decision Sign-off)**: execute §7, publish `docs/hdr-screenshot-spike.md` (English), lock LocalDisplay vs CanonicalDisplay, `sourceHeadroom` recipe, Gain Map HEIC encoding recipe, Pin Option A vs Option B, and H1 memory/latency budgets. PNG policy is already locked to SDR in P1 (no decision needed). No product code changes.
- **H1 (HDR Passthrough MVP)**:
  - Scope: HDR eligibility + preferences (`hdrCaptureEnabled` default off, `preferHDRHEIC` default on); verified dual-image capture with background SDR derivation; unified `HDRExportDecision` (`initialSaveFormat` + `resolveRepresentation`) wired through immutable source snapshots to session copy/save/autoSave/fileCopy and pin creation; `sdrCroppedImage()` always used for OCR, barcode, color picking, and SDR fallback rendering; independent 16F crop **with re-attached `sourceHeadroom`**; HEIC Gain Map export; truthful multi-type pasteboard + format-aware temporary HEIC file-copy lifecycle; Pin Option A (presentation-only HDR attachment + layer orientation, canonical SDR content, pre-entry warning/cancel preservation) or Option B per H0. `RenderEngine.renderRotated` stays untouched.
  - **H1 memory bound (not deferred to H2)**: H1 holds full-screen 16F HDR + 8-bit SDR frames per captured display for the whole session (16F RGBA = 8 bytes/px vs 4 bytes/px for 8-bit RGBA, ~177 MB per 5K frame pair before intermediates). Keep full-screen HDR retention bounded to one active session, use independent cropped buffers for outputs/pins so session close releases full-screen frames, avoid duplicate eager 16F crops before the final save format is known, and verify H0 memory/latency budgets are met.
  - Required completion gates: unit tests above, `./Scripts/fix.sh` and `./Scripts/verify.sh` passing, and a separately reported list of real-device manual checks actually run (mark unrun items as unverified, never implied verified).
- **H2 (Optional HDR Expansion, not committed)**: floating-point `RenderEngine` annotation compositing over HDR, `.RGBAh` CoreImage blur/mosaic, float-space border/export styles, HDR content zoom, HDR cross-screen stitching and history HDR bases, HDR pin re-export and HDR-native re-annotation, and re-evaluation of HDR PNG or other HDR containers only if verified end-to-end. Each addition must re-verify peak memory (full-resolution 16F intermediates are twice the bytes of 8-bit RGBA, and compositing adds transient buffers) and all invariants in `.agents/skills/first-principles-audit/references/pinsnap-invariants.md`.
