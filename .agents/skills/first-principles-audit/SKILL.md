---
name: first-principles-audit
description: Adversarial, falsification-first system audit for macOS/Swift features, commits, PRs, or roadmap phases — verifies requirement traceability, invariants, lifecycle cleanup, concurrency safety, privacy/permission boundaries, Retina/multi-display assumptions, and counterexample tests. Use when asked for first-principles audit / deep audit / system invariant audit / pre-release system audit / first-principles, design, invariant, or failure-mode audit, especially after ordinary diff code review. Skip for pure docs, copy tweaks, formatting, or obvious single-line fixes.
---

# First-Principles System Audit (PinSnap)

This is not a second line-by-line diff code review. The sole goal is to answer:

> **Under the original requirements, engineering constraints, and real macOS runtime environment, does this change still hold across all critical paths and failure paths?**

Take a **falsification-first** stance: comments, names, and passing happy-path tests are only claims to verify. Trust only traceable data flow, state transitions, resource ownership, and failure branches.

## Execution Modes and Boundaries

- **Context isolation**: when auditing content just implemented in this session, if the environment supports subagents, dispatch a **read-only, fresh-context** subagent providing only the diff/file scope, requirement sources, and invariant references—without the implementer's explanations or conclusions. A fresh session can execute inline directly. If isolation is unavailable, continue inline and mark the report as **same-context degraded self-audit**.
- **Read-only by default**: do not modify workspace files during the audit phase; output the report and wait for confirmation before fixing. Even when the user explicitly asks to "audit and fix", provide a concise audit conclusion first, then change code. Read-only commands (`git show`, `git diff`, config and test inspection) are allowed to verify evidence.
- **Out of scope**: pure doc formatting, copy/i18n tweaks, pure formatting, mechanical renames, or obvious single-line fixes.

## Audit Process

### 1. Define Scope, Requirement Sources, and Slices

Before reading implementation details, record:

1. **Audit target**: commit/PR/branch (such as `git show --stat <ref>`), working tree diff, affected files, and cross-layer call chains (AppKit windows/events, Session/Manager, ScreenCaptureKit, RenderEngine, Pasteboard/files, Swift concurrency boundaries, CI/build settings).
2. **Requirement sources (strict priority; never reverse-engineer requirements from implementation)**:
   1. The user's current explicit instructions and Issue/PR acceptance criteria;
   2. [`references/pinsnap-invariants.md`](references/pinsnap-invariants.md);
   3. Public code interface contracts and engineering configuration (`project.yml`, `Scripts/`).
   `AGENTS.md` is an agent execution process constraint, not a product requirement source. When implementation conflicts with a higher-priority source, record it as a finding; if requirements contradict each other, list it as a contract gap rather than unilaterally choosing a side for the user.
3. **Real runtime matrix (trimmed to the change)**: macOS 14 minimum and current CI/local newer version; App Sandbox enabled vs local ad hoc signed test environment; granted/unauthorized/denied-then-retried/needs-restart Screen Recording permission; 1x and 2x displays, negative-origin secondary screens, different screen scales; multiple Spaces/fullscreen apps; keyboard/mouse and trackpad; CJK IME; display disconnect or display parameter changes. Mark inapplicable items N/A rather than forcing them in.
4. **Slice rules**: for broad audits (crossing 3+ subsystems or an entire phase), slice by "capture session / pin lifecycle / rendering and export / system permissions and external boundaries / engineering and tests"; optionally parallelize read-only subagents, then always perform a cross-slice check of shared contracts.
5. **Project invariants**: when auditing PinSnap, also load [`references/pinsnap-invariants.md`](references/pinsnap-invariants.md) and cross-check it with `project.yml`, `Scripts/`, and existing public contracts. If the reference file conflicts with the user's current explicit instructions, follow the requirement-source priority rules and note the drift in the report.

### 2. Rebuild a Minimal System Model

Before reading code line by line, build a concise model along four axes (keeping only parts relevant to the target):

- **Data and image flow**: screen frame/clipboard/text -> permission and validation -> selection/crop (point vs pixel) -> annotation/color/orientation processing -> CGImage/text -> clipboard, PinWindow, or disk file.
- **State machine and lifecycle**: idle/capturing/textEditing/exporting, cancelling during async capture, repeated F1/F3, pin creation/close/rotate/click-through, app quit, window or display disconnect, cleanup paths after failures.
- **Process and trust boundaries**: macOS TCC Screen Recording permission, App Sandbox and file authorization, global Carbon events and app keyboard events, user clipboard, filesystem/bookmarks, ScreenCaptureKit and other app windows, logs and error prompts.
- **Resource and platform assumptions**: image pixels and memory footprint, annotation/undo stack size, OCR task concurrency and cancellation, scale/opacity bounds, main-thread load, display ID and `NSScreen` mapping, window scale and Space membership.

### 3. Falsify and Trace Requirements Through Six Lenses

#### 3.1 State Machine, Rollback, and Concurrency

- Partial failures in multi-step operations: when permission is denied, capture fails, export fails, file write fails, or window creation fails, are overlays, temporary windows, tasks, observers, or half-updated state left behind?
- Do all exit paths converge on idempotent unified cleanup; after cancellation, can late async results still create windows or overwrite new session state?
- Check duplicate triggers, re-entry, and close/callback interleaving; are `Task` lifecycle, cancellation checks, `@MainActor` isolation, Sendable boundary crossings, and `[weak self]` semantics correct?
- Is pin ownership managed by both `PinManager` and windows/closures without retain cycles; after close, click-through restore, or quit, are there still invisible objects responding to events?

#### 3.2 Requirement Semantics and Explicit Failures

- Do ignored return values, swallowed `Error`s, or silent fallbacks to full-screen/empty-selection/default-size violate user expectations or mask permission/export failures?
- Extreme inputs: tiny or out-of-bounds selections, copying an empty selection, empty clipboard/coexisting image and text/invalid color codes, very long text, images with different alpha/color spaces, 0% or excessive zoom values, OCR with no results.
- Failures must not corrupt healthy prior state (such as existing clipboard content, existing pins, or the last successful save path) and must provide actionable feedback rather than only console logs.

#### 3.3 Trust Boundaries, Security, and Privacy

- Permission minimization: does it introduce Accessibility/CGEventTap for ordinary hotkeys or window events, or request unrelated sandbox exceptions; are TCC permission denial and System Settings navigation failures handled honestly?
- Clipboard and screenshot lifecycle: do unit tests or background logic accidentally read/write the real clipboard; are full-screen images released after cancel/quit; do OCR text, screenshots, window titles, or file paths enter logs?
- File boundaries: `NSSavePanel` overwrite confirmation, sandbox authorization and security-scoped bookmark resolution failures, symlinks/missing directories/unwritable paths, atomicity or not deleting old files on failure, PNG encoding failure handling.
- Network and external input: does core functionality accidentally depend on networking, remote fonts/resources, or unvalidated external URL/color string lengths; does offline OCR truly run locally?

#### 3.4 Coordinate, Image, and Persistence Contracts

- Are AppKit global points (bottom-left origin), Quartz (top-left origin), screen-local points, and `CGImage` pixels mixed; do formulas still hold under non-zero/negative `screen.frame.origin`?
- Is `scaleX/scaleY` derived from actual image dimensions with pixel alignment and boundary clamping; are image pixel dimensions mistakenly assigned directly to window point sizes; does dragging across 1x/2x screens change visual size?
- Pin in-place positioning, cursor-anchored zooming, 90° rotation center and width/height swap, and visual orientation after four rotations; does repeated resampling degrade quality?
- Are annotations bound to original screenshot content coordinates rather than the floating selection; are preview and export crop, line width, font size, mosaic radius, and color consistent; is blur extent cropped back?
- Are HEX/RGB values accurate after sRGB conversion; do clipboard NSImage pixel vs point representations cause paste scaling; do security-scoped bookmarks and persisted settings tolerate versioning/corruption?

#### 3.5 Resource Bounds and Runtime Performance

- Do full-screen source images, cropped images, blur intermediates, OCR bitmaps, and undo snapshots remain resident simultaneously for long periods; after closing a pin or ending a session, are they still retained by closures, caches, or window delegates?
- Can oversized clipboard images/long text, many annotation paths, high-zoom magnifiers, or continuous wheel zooming cause main-thread stalls, O(n²) redraws, or uncontrolled memory growth?
- Do global hotkey callbacks and async permission/capture/OCR return quickly and execute UI on the correct actor; do repeated operations have throttling or explicit idempotent semantics?
- Are window `level`, `collectionBehavior`, `ignoresMouseEvents`, and key/main window state still reasonable after Space switching, fullscreen apps, display disconnect/reconnect, and `didChangeScreenParameters`?

#### 3.6 UI Boundary States and Counterexample Tests

- Empty selection, selection touching screen edges, insufficient toolbar space above/below, uncommitted text, CJK IME composition, inability to click itself after click-through, opacity too low to find, tiered Esc exit.
- Does keyboard focus actually land on the expected window; repeated capture shortcut triggers, F3 semantics inside vs outside a session, right-click cancel vs context menu conflicts.
- Do tests truly inject failures: permission denial, ScreenCaptureKit throwing, old requests completing after cancellation, PNG write failures, stale bookmarks, empty OCR, mixed clipboard types, 1x/negative-origin coordinates—rather than only asserting happy paths or testing the mock itself?

**Requirement traceability matrix (required)**: map each relevant acceptance criterion or contract item to `Requirement | Implementation | Happy Path | Failure/Edge Path | Test | Status`, where status is only `PASS`, `PARTIAL`, `GAP`, or `UNVERIFIED`. Requirements lacking failure-path verification must not be marked `PASS` (items that can only be statically confirmed or require real-device permission verification must be marked `UNVERIFIED` with evidence boundaries explained). When over 15 rows, summarize counts per category and expand all non-`PASS` rows in full.

### 4. Self-Falsify Each Finding (Noise-Reduction Gate)

Before issuing a finding, try to refute it:

- Read full callers, callees, and upstream guards; do not look only at the diff hunk.
- Provide a concrete reachable trigger chain: `real entry + input/system state -> file:line -> violated contract -> actual result`.
- Check whether existing upper-layer handling, test configuration, or macOS guarantees already cover the case.
- If reachability cannot be statically confirmed or depends on real-device behavior, put it in **Audit Blind Spots** as `UNVERIFIED` rather than exaggerating to High/Critical.

## Severity and Exit Gate

- **Critical**: privacy/permission boundary breach, sensitive content leak, irreversible data loss, system permanently locked by a transparent overlay, or deterministic main-flow crash. **Blocks completion and release.**
- **High**: violates core requirements or architecture invariants, obvious capture/selection/pin misalignment, lingering blocking overlay after cancel, corrupted state, or key failures silently swallowed. **Must fix and re-review specifically.**
- **Medium**: degradation under specific boundaries/displays/IME/error ordering, obvious resource or performance risk, or missing key counterexample tests. **Fix, or record the accepted tradeoff explicitly with the user.**
- **Low**: minor contract inconsistency, local maintainability, or observability gap. **Optional follow-up.**

## Report Structure

Output strictly in the following structure (skip pure formatting nitpicks):

1. **Verdict & Risk Summary** — overall conclusion, audit mode (`Fresh-context` / `Inline` / `Same-context degraded`), audit scope, and highest risk.
2. **Requirement Traceability Matrix** — columns: `Requirement | Implementation | Happy Path | Failure/Edge Path | Test | Status`; include status counts for large matrices.
3. **Findings** (ordered Critical -> Low) — each includes:
   - **Severity & Category** (`Invariant Violation` | `Requirement Gap` | `Privacy/Security` | `Concurrency/Lifecycle` | `Coordinate/Rendering` | `Resource` | `Test Gap` | `Contract Drift`)
   - **Evidence**: `path/to/file:line` and call chain
   - **Failure Scenario**: concrete input/state and actual system behavior
   - **Impact**: user, privacy, data, or availability consequences
   - **Fix Direction**: minimal correct fix + required counterexample test
4. **Verified Invariants** — invariants and failure paths confirmed to hold, with file/test evidence; state facts only, no vague praise.
5. **Audit Blind Spots & Static Assumptions** — verification boundaries such as unrun permission flows, physical multi-display, fullscreen Spaces, signed sandbox, or real-device feel.
6. **Recommended Fix Order & Verification Commands** — use scripts that actually exist in the repository.

Even with zero findings, sections 1, 2, 4, and 5 must be included in full; never output only "LGTM".

## Working With Ordinary Code Review and Re-Review

- **Diff Code Review** handles local logic, readability, and ordinary bugs; **First-Principles Audit** handles the system model, requirement fidelity, lifecycle/failure paths, permission/privacy boundaries, image coordinate contracts, resource bounds, and counterexample tests. Both run before major phase delivery.
- After fixes land, perform a **targeted re-review** only on modified files, previously non-`PASS` matrix rows, and newly added failure paths. Automatic "fix—re-review" loops at most 2–3 rounds; escalate unresolved issues to the user for a decision.
