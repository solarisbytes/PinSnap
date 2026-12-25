---
name: security-and-hardening
description: Security review and hardening for native macOS Swift/AppKit apps — sandbox and entitlements, TCC permissions, screen capture and clipboard privacy, untrusted image/text decoding, file/bookmark boundaries, safe process/URL handling, Keychain, dependencies, CI, and local data lifecycle. Use when implementing or auditing permissions, screenshots/OCR, clipboard, files, external input, IPC/processes, network, secrets, or release hardening. Skip pure formatting or trivial internal geometry changes with no external input or privileged effect.
---

# Security and Hardening (Native macOS / Swift)

The goal is not to list OWASP web checklist items, but to protect local user data, permissions, files, and privacy while keeping the tool lightweight and usable. Treat every cross-boundary input as untrusted data and every system permission as authorization requiring explicit justification.

## Working Modes and Boundaries

Choose a mode based on user instructions:

1. **Secure development (default when writing related features)**: apply the rules below during design and implementation, and write tests for rejection paths; do not block unrelated ordinary feature work in the name of "security".
2. **Security review (user requests a security audit/review)**: read-only by default, do not change code. Output the threat model, reachability evidence, severity, minimal fix, and verification plan; fix only after user confirmation.
3. **Fix mode**: first give a concise problem statement and fix boundary, then make minimal changes, add counterexample tests, and run repository verification scripts.

Security reviews report **concrete reachable risks**, not "report Critical for anything potentially dangerous". Every finding must provide a real entry point, preconditions, data-flow evidence, and impact.

## 1. Build a Minimal Threat Model First

Before starting related features or reviews, quickly list:

- **Assets to protect**: screen images (often containing passwords/chats/code/keys), clipboard content, OCR text, color/text cards, user-selected save paths, possible future API tokens, app configuration.
- **Potential attackers or risk sources**:
  - Another low-privilege local process (can write malicious/oversized content to the clipboard, create same-name or symlink files);
  - Carefully crafted images, color/text strings, filenames, or external URLs;
  - Another person who can see the screen or accidentally clicks a click-through pin;
  - Malicious or compromised third-party dependencies, CI actions, or build scripts (if introduced in the future).
- **Entry points and trust boundaries**: user triggers such as F1/F3, NSPasteboard, ScreenCaptureKit/CGImage decoding, Vision OCR, NSSavePanel/NSOpenPanel URLs, security-scoped bookmarks, custom URL schemes/Apple Events/Process (if added later), network URLSession (if added later).
- **Explicitly out of threat model**: for example, a local root user can read process memory—ordinary sandboxed apps cannot defend against root; but this is not a reason to abandon protection against same-privilege processes, logs, disk files, and screen peeking.

## 2. Three Rule Tiers

### Always Do

- **Least privilege**: declare only actually used App Sandbox entitlements and TCC permissions; let user actions trigger permission requests first, never request a string of permissions at launch.
- **Bound external input**: clipboard text, image pixel counts, filenames/paths, annotation counts, OCR results, and favorites/history data all need explicit size, count, or timeout bounds.
- **Access data by user intent**: capture screenshots only when explicitly triggered by the user; read the clipboard only on F3 or explicit user "pin/copy", never with continuous background polling.
- **Local privacy by default**: screenshots, OCR, clipboard images and text stay in memory and are processed locally by default—never uploaded, never written to analytics logs, never embedded in crash descriptions.
- **Safe file writes**: obtain user-authorized URLs via `NSSavePanel`/`NSOpenPanel`; for cross-launch access use security-scoped bookmarks with paired `startAccessing...` / `stopAccessing...` (`defer`).
- **Recover safely from failures**: on authorization cancel, save cancel, decode failure, or permission denial, never exit into an abnormal state, overwrite the user's old clipboard, or corrupt existing files or healthy pins.
- **Clean up windows and resources**: capture cancellation uniformly cleans up borderless full-screen windows, monitors, and `Task`s; never leave transparent overlays intercepting mouse events.
- **No secrets in the repository**: keys, tokens, private keys, provisioning certificates, and passwords never enter source, test fixtures, or Git history; `.gitignore` ignores local secret files; `.env.example` contains only fake placeholders.

### Ask First (Requires User Confirmation Before Changing)

- Adding network communication, telemetry, crash upload, cloud OCR, or automatic update downloads.
- Adding login-item auto-start, launchd daemons, privileged helpers, AppleScript/Apple Events control of other apps, custom global event monitoring, or Accessibility permission.
- Disabling App Sandbox, disabling library validation, adding JIT, opening temporary exceptions, or changing signing/entitlements to "bypass" system limits.
- Persisting screenshots, OCR, clipboard content, or file paths to disk, or adding a capture history store (changes privacy and lifecycle boundaries).
- Introducing third-party runtime libraries, Swift macros, binary XCFrameworks, or SPM packages with build plugins.
- Reading/writing iCloud Drive, other app containers, or shared locations outside common user directories, or persistent file authorization outside security scope.

### Never Do (Never as a Routine Solution)

- Never output full screenshots, OCR text, clipboard bodies, tokens, or sensitive URL parameters in logs, UI error dialogs, or diagnostic files.
- Never disable App Sandbox, disable TLS certificate validation, allow arbitrary network ATS exceptions, or use `disable-library-validation` for convenience.
- Never concatenate strings and call `/bin/sh -c` / `zsh -c` to execute filenames, clipboard content, or window titles.
- Never synthesize Cmd+V or fake mouse/keyboard events to operate other apps on the user's behalf to bypass permission or clipboard confirmation.
- Never load malicious/untrusted HTML, SVG, rich text, or URLs directly as executable content; never automatically open links, files, or apps from the clipboard.
- Never treat `print`, broad `NSLog`, or unsanitized `String(describing: error)` as safe error display; underlying errors may contain full paths.
- Never overwrite the user's existing clipboard or target file with empty content/images when file save, permission, or OCR fails.

## 3. macOS Permissions, Sandbox, and Entitlements

### Permissions Are Not the Same Thing

- **App Sandbox**: restricts file, network, IPC, and other resources the process can access, enforced by signed entitlements.
- **TCC (Privacy & Security)**: for example "Screen & System Audio Recording", recorded by the system for a specific app identity; sandbox entitlements cannot replace it.
- **Accessibility**: this project's Carbon global hotkeys and own-window events should not need it; if genuinely needed, explain separately and obtain consent.

### Check Rules

- Keep `PinSnap/PinSnap.entitlements` minimal. Sandboxed file access prefers Powerbox (`NSSavePanel` / `NSOpenPanel`); do not replace proper bookmarks with expanded temporary exceptions.
- Check actual entitlements in the built product, not only the source file. Debug and test hosts may get `get-task-allow` or temporary debug/test permissions injected by Xcode; analyze by build type and additionally check non-debug Release products:

```bash
APP='.build/DerivedData/Build/Products/Debug/PinSnap.app'
plutil -p "$APP/Contents/Info.plist"
codesign -d --xml --entitlements - "$APP"
codesign --verify --strict "$APP"
```

- Local ad hoc signing does not require a developer account; if permission state changes due to recompilation, explain TCC behavior and guide re-toggling/removing old authorization rather than arbitrarily changing Bundle ID or disabling the sandbox for "stable permissions".
- Watch environment variables and dynamic library injection configuration: do not set `DYLD_INSERT_LIBRARIES` etc. in launchd/app wrapper scripts; if production release configuration adds them in the future, review Hardened Runtime exceptions then.
- Check pin privacy on lock screen, sleep, or user session switch: topmost windows containing screenshot content must not remain exposed on the lock screen or screensaver. Design hide/pause strategy using `NSWorkspace` session/screen state notifications and test state restoration.

## 4. Untrusted Images, Text, and Clipboard

### Images and Decoding

- When supporting pasted images, file URL images, or future image imports, check **metadata pixel width/height and type** before deciding to decode; small file bytes do not mean a small decoded bitmap (decompression bomb).
- Define and document resource budgets, such as max total pixels, max width/height, max decoded byte budget (exact values depend on product requirements); on exceeding limits, error out and release intermediates rather than decoding at full size first and checking later.
- Prefer ImageIO `CGImageSource` to inspect properties and decode at target size; avoid decoding huge untrusted files directly on the main thread with `NSImage(contentsOf:)`.
- Do not treat non-nil `NSImage` as successful safe decoding of all pixels; drawing/export can still fail, and export functions must return errors and catch exception boundaries (Swift errors rather than relying on NSException for normal flow).
- Do not trust formats by extension; extensions are hints only, and final type is confirmed by ImageIO decodable types and actual decode results.
- Do not introduce a large native C/C++ decoding library for one format; if truly needed, audit updates, memory-safety history, and fuzzing conditions.

### Text and Rich Text

- Display clipboard plain text by default with ordinary `NSTextField` / text controls, preserving plain-text semantics; do not render text cards with a WebView capable of executing HTML/JS.
- Use `NSAttributedString` HTML importers cautiously: they may parse attachments, remote resources, or complex styles. Plain text by default; when rich text is genuinely needed, self-render with allowlisted styles or explicitly reject external resources.
- Auto-detecting links, colors, or paths for display must not trigger actions; clicking to open URLs/files must restrict schemes (such as `https`) and require explicit user click/confirmation.
- Bound text card length, line count, and layout cost; if raw text allows copying full content, distinguish that clearly from truncated UI display and indicate "showing partial content" in the UI.

### Clipboard Etiquette

- Write to `NSPasteboard` only on explicit user actions such as "copy result / copy color value".
- Declare only necessary types when writing; do not clear all pasteboard types without reason or leave app-private markers interfering with other programs.
- **Do not clear the user's clipboard on app quit**—that may destroy important data the user just copied.
- Test with injected pasteboard abstractions (such as an in-memory fake) in unit tests; never read/write real `NSPasteboard.general`.

## 5. Files, Paths, Bookmarks, and Temporary Files

- Use security-scoped URLs returned by `NSOpenPanel`/`NSSavePanel` only within the authorized scope; call `startAccessingSecurityScopedResource()` before access and `defer { url.stopAccessingSecurityScopedResource() }` after, without treating the returned Bool as meaning you can skip checking pairing semantics.
- Persist bookmarks with creation options suitable for the current sandbox (use security-scoped bookmarks per docs when cross-launch persistent access is needed); handle `isStale` on restore: if refresh fails, discard and ask the user to choose again rather than forcing an invalid path.
- Do not trust filename and path strings: even after normalization, use them within the authorized directory semantics; when handling symlinks consider `resolvingSymlinksInPath()` and the real target path, but do not attempt string-prefix TOCTOU defense in shared public directories.
- Do not write screenshots to predictable fixed filenames in `/tmp`; when temporary files are needed, place them in the sandbox container private directory or a `FileManager`-safely-created temporary directory, restrict POSIX permissions to current user only (0600/0700), and delete with `defer`.
- Atomic writes (`.atomic` or safe replacement) reduce partial files, but still handle out-of-space, permission revocation, target replacement, and encoding failures. Save failure must not delete the user's original same-name file first.
- File deletion targets only temporary files explicitly created and tracked in this operation; never recursively delete directories based on unvalidated input.

## 6. Processes, URLs, Networks, and Automation (If Added Later)

### Process / Command Execution

- If Apple native APIs can be called directly (ImageIO, Vision, NSWorkspace, ScreenCaptureKit), do not spawn external commands.
- When fixed tools must be executed:
  - Set a fixed absolute `Process.executableURL`, not relying on mutable `PATH` lookup for same-name malicious binaries;
  - Pass arguments individually via `arguments: [String]`, never concatenate shell strings;
  - Limit argument length, enumerate switches, and set timeouts; on timeout terminate in a controlled way and clean up child pipes to prevent full-pipe-buffer deadlocks;
  - Set size limits and continuously drain stdout/stderr, without blocking synchronously on the main thread.

### URLs and Networks

- The current product is offline by default. Before adding networking, define purpose, domains, data fields, and user toggle, and document them.
- Keep ATS default protections; do not add `NSAllowsArbitraryLoads`. External requests use `https`; custom certificate challenges must not unconditionally accept `serverTrust`.
- Sensitive requests use a separate `URLSessionConfiguration.ephemeral` (disable URLCache/cookie storage as needed), set timeouts and response byte limits, and restrict redirect count and target scheme/host to prevent redirecting data to unexpected domains or local intranet services.
- Treat downloaded files as untrusted data: write to a restricted temporary location first, validate size and type, and never auto-execute or auto-open.

### Apple Events / Automation

- If AppleScript/Apple Events are used to control other apps in the future, explicitly require the `com.apple.security.automation.apple-events` entitlement and corresponding Hardened Runtime entitlement (only in the relevant distribution build), restrict targets minimally by bundle ID, and never execute unvalidated script strings.

## 7. Memory Safety, Keychain, and Secret Management

### Swift and Pointer Boundaries

- Prefer `Data`, arrays, and CoreGraphics value-semantic interfaces; when `UnsafePointer`/`UnsafeMutableRawBufferPointer` must be used, confine scope inside closures such as `withUnsafeBytes` and never return temporary buffer pointers or store them across async boundaries.
- Note that `Data` and image pixel allocations are not automatically "securely erased": releasing references and reducing unnecessary copies is enough; do not claim Swift-managed memory can be absolutely zeroized.
- Use safe multiplication/overflow checks when converting file sizes to `Int` or computing width×height×bytes, preventing integer overflow leading to out-of-bounds allocation.

### Keychain (When Storing Tokens/Keys Later)

- Store credentials in Keychain (`Security` framework), not `UserDefaults`, plaintext plist, JSON outside Keychain, or hardcoded source.
- Use explicit service/account and minimal access group; do not set overly broad accessibility for test convenience (unreadable after lock is usually more suitable for long-term background credentials).
- Logs and error messages must not print secret data or full Keychain return dictionaries beyond `OSStatus`.

### Discovering Committed Secrets

1. Treat as already leaked; first tell the user to **revoke/rotate** at the provider—deleting the file alone is insufficient.
2. Clean the current working tree and Git history (if authorized by the user) and check whether CI logs/artifacts exposed it.
3. Add prevention configuration or tests, without using real secret formats in test samples (use obviously fake `TEST_ONLY_...`).

## 8. Dependencies, SPM, Macros, and Supply Chain

- Prefer system frameworks for runtime dependencies; before adding an SPM package check maintenance activity, license, transitive dependencies, and whether it includes binary targets, macros, or build plugins. Package plugins/macros execute code on the build machine and are a high-trust boundary.
- The app project's `Package.resolved` should be committed (if SPM is introduced); do not ignore lock files. Upgrade dependencies as separate changes and read release notes for permission/script changes.
- Pin third-party GitHub Actions in CI to full commit SHAs rather than mutable branches/tags, and enable Dependabot to update pinned values.
- Although the developer-tool Brewfile is only for local/CI, it can execute install scripts; pin trustworthy sources in CI and docs and do not run scripts from personal forks without review.
- Optional security dependency checks include OSV-Scanner and GitHub Dependabot security alerts; do not claim "dependency vulnerability scanning done" just because a tool is not currently installed. Even with alerts, judge affected versions and code-path reachability.

## 9. CI and Build Script Security

- Keep workflow `permissions` minimal (default `contents: read`); write permission for release jobs must be a separate explicit flow.
- Default to `pull_request`; treat `pull_request_target` cautiously: never checkout and execute untrusted PR code in a `pull_request_target` job that can access secrets.
- Do not interpolate untrusted PR titles, branch names, or commit messages directly into shell `run:`; pass via environment variables when needed and still treat as untrusted strings, avoiding expression concatenation causing shell injection.
- Do not upload build directories containing user config, or secrets/real screenshot fixtures in DerivedData beyond possible environment path info in CI.
- Local/CI ad hoc signing with `CODE_SIGN_IDENTITY=-` does not leak keys; if Developer ID certificates are added later, certificate passwords and private keys go only in GitHub Secrets, and the temporary keychain is cleaned up after the job.

## 10. Security Test Matrix

All unit tests use fake/in-memory boundaries, prioritizing these counterexamples:

- Empty clipboard, multiple representation priority, oversized text, image metadata dimensions over limit/corrupt encoding;
- Permission returns unauthorized/denied/still not effective after request; capture service throws or returns slowly then is cancelled;
- Save panel cancel, unwritable directory, disk write failure, stale/inaccessible bookmark, paths containing spaces/newlines/Unicode;
- Output encoding failure or redaction export failure leaves old clipboard and old files unchanged;
- OCR empty result/failure does not overwrite the original clipboard;
- Hide strategy for sensitive pins on lock/session switch (unit-testable at state-logic layer);
- Entitlements/plist configuration checks: source entitlements declare only expected permissions; binary checks distinguish Debug/test-host injected items from Release items, confirming no unexpected `NSAllowsArbitraryLoads`, production `get-task-allow`, or unexplained sandbox exceptions.

Command-line verification (do not inspect only source plist):

```bash
./Scripts/verify.sh
APP='.build/DerivedData/Build/Products/Debug/PinSnap.app'
codesign -d --xml --entitlements - "$APP"
plutil -p "$APP/Contents/Info.plist"
```

If external SPM dependencies are introduced, additionally run the corresponding dependency graph and vulnerability scan commands (first confirm the commands actually exist in the current toolchain):

```bash
swift package show-dependencies
```

## 11. Security Review Report Format

Output security reviews concisely in the following structure:

1. **Conclusion and Trust Boundary Summary**: review scope, assets, attackers/input sources, overall conclusion.
2. **Findings (Critical -> Low)**: each includes
   - Severity and category (`Privacy`, `Sandbox/TCC`, `File/Path`, `Untrusted Decode`, `Process/URL`, `Secrets`, `Supply Chain/CI`, `Memory Safety`);
   - Reachability evidence: `path:line`, input and call chain, preconditions;
   - Worst-case and most likely actual impact;
   - Minimal fix (prefer removing dangerous capability over patch-style filtering) and counterexample test.
3. **Confirmed Security Controls**: list controls actually verified from code, entitlements, tests, or configuration.
4. **Items Requiring Real-Device/System Confirmation**: TCC dialogs and persistence, lock-screen behavior, sandbox container access, signed entitlements, etc., marked `UNVERIFIED` rather than assumed safe.

Severity reference:

- **Critical**: secrets/private keys leaked to repository or public artifacts, malicious input leading to remote code execution, unauthorized continuous upload or large-scale screenshot exfiltration.
- **High**: sensitive screenshot/clipboard data unexpectedly leaked or written to disk, sandbox/file permissions substantially bypassed, reachable shell command injection, save failure corrupting the user's original file.
- **Medium**: obvious memory/CPU exhaustion triggerable by local input, sensitive pins exposed on lock screen, wrong permission-failure recovery, third-party dependencies missing key validation with triggering conditions.
- **Low**: insufficient defense in depth, logs exposing non-sensitive internal paths, configuration lacking redundant checks with existing upstream mitigation.

Do not pad reports with web-specific items (such as CSRF, httpOnly cookies, SQL parameterization); check them only if the project actually adopts the corresponding stack in the future.
