---
name: delete-comment
description: Audit and remove low-value code comments in PinSnap — extract non-doc comments across Swift sources, classify before editing, encode local invariants in code or tests, and verify with repo scripts. Use when asked to audit or delete comments (audit / clean up / delete comments).
---

# Delete Comments (PinSnap)

A repeatable process for keeping comments high-signal in `PinSnap/**` and `PinSnapTests/**`.
Before editing, you must classify every target comment; never delete one before its invariant is captured in code, tests, or an ADR.

## 1. Define Scope and Extract Comments

First determine the target scope (specific files, module directory, or the current diff), then extract comments within that scope:

- The repository does not yet have a dedicated comment-count script or `.comment-baseline.json`; use read-only searches to extract non-doc comments:
  - `rg -n '(^|[^:])//|/\*' PinSnap PinSnapTests` (narrow by target path)
  - Be careful to filter out `//` inside Swift string literals (such as URLs), Swift doc comments (`///`, `/** ... */`), and tool directives (`// swiftlint:`, `// swiftformat:`).
  - `// MARK:` is not automatically exempt: when used as a section divider, evaluate it as **Tautology** and keep it only when a large file genuinely needs navigation help.
  - If the repository later introduces a comment-check script, treat that script as the single source of truth for counting and exemptions.
- When the target scope is large (full-repo scan, or more than 30 comment lines in one file), work in batches by subsystem (`Annotation/`, `Capture/`, `Pin/`, `Services/`, `Settings/`, `Update/`, `Utilities/`, `PinSnapTests/`) or by the top N most-commented files; do not audit the whole repository at once.

**Done criterion**: before starting any edit, every comment block in the target scope is registered in the classification table (`file:line | Category | Action`).

## 2. Classify Each Comment

You must judge based on the surrounding implementation and callers—never conclude from the comment text alone:

- **Tautology** — restates what the code already expresses (such as section banners, descriptions repeating method/type semantics, or test step titles).
- **Stale** — references deleted code, obsolete behavior, or a workaround that is no longer needed.
- **Covered** — duplicates evidence already present in code, tests, or repository docs.
- **Local Invariant** — a non-obvious constraint scoped to one function, type, or view (such as AppKit timing, point vs. pixel coordinate alignment, cancellation races, Retina scale bounds, or clipboard/window boundaries).
- **Architectural Decision** — cross-module invariants, lifecycle ordering, macOS / ScreenCaptureKit / Carbon platform quirks, App Sandbox / TCC permission and privacy boundaries, or persistence/update contracts.
- **Excuse** — comments that justify expedient workarounds such as `TODO`, `FIXME`, `HACK`, `for now`, or `temporary`.

## 3. Take Action by Category

- **Tautology / Stale / Covered**: delete the comment directly.
- **Local Invariant** (in priority order):
  1. Express the constraint with code structure or a regression test (such as `assert`, `assertionFailure`, `precondition`, named constants/helpers, or counterexample tests), then delete the comment. Follow `AGENTS.md`: avoid introducing `force unwrap`, `force try`, or `fatalError` on recoverable paths.
  2. Only when the comment describes a genuine public API contract for a type, method, or module, promote it to a Swift doc comment (`///` or `/** ... */`). Never rewrite implementation-detail comments as doc comments just to evade checks.
  3. If deleting a brief local invariant would create a silent regression risk and neither code structure nor tests can express it clearly, keep it in place; do not create fragmented micro-ADRs just to remove a comment.
- **Architectural Decision**: capture the rationale with concise public-interface doc comments or clear naming/structure; if cross-module notes must be kept long-term, confirm the recording location with the user first rather than deleting the key rationale directly.
- **Excuse**: verify whether the hack is obsolete (delete it) or can be cleanly fixed along the way. For genuine remaining tech debt, list it for the user and confirm before creating a GitHub Issue (`gh issue create`); delete the comment only after it is fixed or tracked.

## 4. Comment Baseline (Optional)

- The repository has not yet introduced `.comment-baseline.json` or a comment ratchet script; skip this step during cleanup and do not add a baseline file or CI gate unless the user explicitly asks.
- If a comment baseline script is configured in the future, run its update command that only lowers the limit after deleting comments; never use arguments that relax the limit during cleanup, and commit the updated baseline file together with the comment-deletion changes.

## 5. Verification

Run the check commands defined in `AGENTS.md` according to the change scope:

- `./Scripts/lint.sh` (SwiftFormat read-only check + SwiftLint strict)
- When Markdown or ADRs change: `./Scripts/check-repo.sh` (trailing newline, trailing whitespace, relative links)
- When `PinSnap/` or `PinSnapTests/` changed (including assertions, constants, renames, or tests used to replace comments): run `./Scripts/verify.sh` (`check-repo + lint + analyze + test`)
- If renames or formatting produce formatting differences, run `./Scripts/format.sh` first and rerun verification.

Keep production runtime behavior unchanged—limit changes strictly to comment deletion, ADR updates, and semantically neutral test, assertion, or naming adjustments. Do not refactor production logic along the way unless necessary.
