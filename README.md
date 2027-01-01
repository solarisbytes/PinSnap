# PinSnap

[English](README.md) | [简体中文](README.zh-CN.md)

[![CI](https://github.com/solarisbytes/PinSnap/actions/workflows/ci.yml/badge.svg)](https://github.com/solarisbytes/PinSnap/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/solarisbytes/PinSnap)](https://github.com/solarisbytes/PinSnap/releases)
[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-black)](https://github.com/solarisbytes/PinSnap)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A lightweight, native macOS screenshot and pinning tool built with AppKit and ScreenCaptureKit. Capture, annotate, pin, record, recognize text, and turn code into clean, readable cards — fast, sandboxed, and privacy-friendly.

![PinSnap preview: capture overlay with annotation toolbar and a rendered code card](images/hero.jpg)

## Features

- **Capture**: Region and multi-display capture with a pixel magnifier and color picker, window snapping, delayed capture, exact-size input, aspect ratios, in-selection content zoom (1×–8×), repeat last region (copy or pin), scrolling capture stitching, and in-memory capture history.
- **Annotate**: Rectangle, rounded rectangle, ellipse, line, single/double arrow, pencil, highlighter, text with optional background/stroke, step counters, magnifier callouts, mosaic, Gaussian blur, and eraser — with line styles, fill modes, opacity, undo/redo, and an optional rounded-corner + shadow export style.
- **Pin**: Keep screenshots, clipboard images, plain/rich text, or color cards floating above your windows. Adjust opacity (10%–100%), zoom (10%–1000%), shadow, and corner radius; enable click-through or thumbnail mode; rotate or flip; copy, save, OCR, scan barcodes, or annotate directly on the pin. Whiteboard pins and "Open as Code Card" for text pins are built in.
- **Recognize**: On-device Apple Vision OCR, QR code and barcode scanning, plain/rich text copying, and color-value copying in HEX, RGB, HSL, or HSV.
- **Whiteboard & Code Card**: Open a custom-sized whiteboard pin with a light or dark background, or turn a code snippet into a readable card with syntax highlighting, 8 editor themes, gradient/solid/transparent backgrounds, optional window dots, dark/light window chrome, configurable font/size/padding/corner radius/width/line numbers, inline line annotations (highlight, blur, diff +/−, dim other lines), and 2×/3× Retina export.
- **HDR Capture (opt-in)**: On macOS 15+ Apple Silicon, enable HDR capture in Settings to preserve EDR into Gain Map HEIC saves or HEIC+PNG clipboard copies. Annotated, content-zoomed, cross-tile, and JPEG/PNG/WebP exports and pins stay SDR; macOS 14 and Intel stay on the existing SDR path.
- **Screen Recording**: Open a dedicated recording region overlay from the menu bar or customizable shortcut, drag to select, adjust with handles, then click Record in its own recording toolbar (no screenshot toolbar step); record a single display to silent H.264 MP4 (30 fps default) with a visible red border and non-activating Stop/Cancel HUD, duration/size budgets, and atomic saves via a bookmarked directory or Save panel.
- **GIF Export**: From the menu bar's **Recording & Export** submenu, convert the last saved recording or choose an MP4 locally, leaving the source MP4 intact. Output is bounded to ≤960 px width, ≤960×540 total pixels, 10 fps, infinite looping, and at most 15 seconds per export; longer sources require an explicit start/duration range. Cancellable conversion applies track display orientation, uses progress reporting, and commits atomically to the selected file.
- **Export**: Copy to clipboard or save as PNG, JPEG, HEIC, or WebP. Configure a default save folder via security-scoped bookmark, a filename template (`{yyyy}` `{MM}` `{dd}` `{HH}` `{mm}` `{ss}` `{counter}`), lossy quality, Quick Save (`⌥⌘S`), automatic save on copy/pin, and optional "Copy screenshots as files" temporary-file mode.
- **Native & Private**: Menu bar app (no Dock icon), App Sandbox enabled, local on-device recognition, launch at login, customizable global hotkeys, per-app hotkey ignore list, English / Simplified Chinese UI, and an opt-in loopback-only MCP server for local AI tools.

### Capture & Annotation

Select a region, inspect pixels with the color magnifier, blur or mosaic sensitive details, and add shapes, arrows, text, and step badges. The floating toolbar adapts its option row to the active tool, and the selection can be copied, pinned, saved, OCR'd, or extended into a scrolling capture.

![Capture and annotation preview](images/annotation-demo.png)

### Code Cards

Turn a snippet into a clean, readable card with syntax highlighting, 8 editor themes (Xcode Dark/Light, Dracula, One Dark, GitHub Dark/Light, Nord, Tokyo Night), gradient/solid/transparent backgrounds, optional window dots, dark/light window chrome, configurable font, padding, corner radius, width, line numbers, and inline line annotations (highlight, blur, diff +/−, dim other lines). Export at 2×/3× directly from PinSnap's `CodeCardRenderer`.

![Code card rendered by PinSnap](images/code-card.png)

## Local MCP Server (AI Tools)

PinSnap includes an **opt-in** local MCP (Model Context Protocol) server so compatible desktop AI clients can request live screenshots and on-device OCR over Streamable HTTP. It is **off by default** and binds strictly to IPv4 loopback (`http://127.0.0.1:43789/mcp` by default; port editable from `1024` to `65535`) — never LAN interfaces, never Bonjour-advertised, and never exposed through CORS.

1. Open **Settings → MCP** (or the menu bar's **MCP Server** submenu), review the privacy disclosure, enable **Local MCP Server**, and optionally adjust the port (changes apply immediately). Status shows `Listening · 127.0.0.1:<port>` in Settings (and `Running (:<port>)` in the menu bar) once bound.
2. Click **Copy Config** in Settings or **Copy Client Config** in the menu bar's **MCP Server** submenu (explicit user click only, available when MCP is enabled; the only clipboard write performed by MCP). It copies an `mcpServers` JSON snippet containing the endpoint URL and `Authorization: Bearer <token>` header. The 256-bit random bearer token lives in **macOS Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, service `io.github.solarisbytes.PinSnap.mcp`) and is never shown inline in Settings, stored in `UserDefaults`, or placed in URLs. Use **Rotate Token** to immediately invalidate the old token, all sessions, and in-flight requests. A config snippet for reference (placeholder only — use Copy Config for a working token):
   ```json
   {
     "mcpServers": {
       "pinsnap": {
         "type": "http",
         "url": "http://127.0.0.1:43789/mcp",
         "headers": {
           "Authorization": "Bearer TEST_ONLY_REPLACE_WITH_TOKEN_FROM_SETTINGS"
         }
       }
     }
   }
   ```
3. Point an HTTP-capable MCP client at the copied snippet. Three tools are provided: `list_displays` (display geometry, permission/session state, no pixel capture), `capture_screen` (full display or display-local top-left `rect` points as SDR PNG/JPEG with `maxLongEdge` downscaling; returns an image block plus compact JSON metadata text block), and `ocr_screen` (full-resolution SDR local Vision OCR text). `MCP-Protocol-Version` `2025-06-18` and `2025-03-26` are negotiated; sessions default to **no idle time-based expiry** (cleared by `DELETE`, token rotation, listener stop/disable/port change, or app quit).
4. Tools require **Screen Recording** permission and an unlocked active session (never call `requestAccess()` or open System Settings automatically), exclude PinSnap's own windows/pins, and **never read or write the clipboard, write files to disk, record capture history, show overlays, or change activation policy**. Client config conventions vary by AI client (`type: "http"`, URL-only, or header support); external client handshakes are tracked as unverified manual items in [TODO.md](TODO.md).

**Entitlements and privacy**: App Sandbox remains enabled. The only added entitlement is `com.apple.security.network.server` (`true`), whose sole purpose is binding this inbound `127.0.0.1` loopback listener (alongside the existing `network.client` used for update checks and accepted loopback socket responses); no temporary sandbox exceptions, audio-input, automation, or ATS exceptions (`NSAllowsArbitraryLoads`) are added. Screen content may include private messages, passwords, or code: **while PinSnap itself processes and serves data locally and never uploads screenshots, a connected AI client receives the returned screenshots/OCR text and may send them to its cloud model provider.** Enable MCP only for clients you trust with on-screen content, and disable it when not needed.

## Quick Start

PinSnap lives in the menu bar. Click its menu bar icon to access capture, OCR, pin, more capture options (delayed capture and recapture), recording & GIF export, new whiteboard/code card creation, pin management (show/hide/close-all/reopen/restore click-through), MCP server status and controls, settings, update checks, and screen-recording permission status/recheck.

Default global shortcuts (customizable in **Settings → Shortcuts**):

| Action | Shortcut |
| --- | --- |
| Capture screen region | `F1` |
| Pin clipboard content | `F3` |
| Confirm capture (copy & done) | `Enter` |
| Annotate a pinned image | `Space` (or right-click pin → **Annotate**) |
| Cancel capture / close | `Esc` |

During capture, use the floating toolbar below the selection to draw shapes, arrows, mosaics, or apply blur, trigger OCR, start scrolling capture, save, or pin the result. Inside the selection, scrolling zooms the content and takes precedence over opacity-scroll adjustment; resizing/moving the outer frame or starting scrolling capture resets content zoom to 1×.

Handy in-capture shortcuts (only active while not typing in a text field):

| Key | Action |
| --- | --- |
| `C` / `Shift + C` | Copy sampled color / cycle format (HEX, RGB, HSL, HSV) |
| `W` `A` `S` `D` | Nudge color sampling point by 1 physical pixel (before making a selection) |
| `,` / `.` | Step backward / forward through in-memory capture history |
| `U` | Toggle `px` / `pt` size unit |
| Scroll wheel / two-finger scroll inside selection | Zoom captured content (1×–8×) around the pointer while keeping the outer selection frame fixed |
| `0` | Reset in-selection content zoom to 1× |
| Arrow keys / `Shift + Arrow` | Nudge selection / nudge by a larger step |
| `Option + Arrow` / `Option + Shift + Arrow` | Expand / shrink selection from that edge |
| `⌘Z` / `⌘⇧Z` / `⌘S` | Undo / redo / save |

PinSnap needs **Screen Recording** permission on first capture. Grant it in **System Settings → Privacy & Security → Screen Recording** when prompted, then restart PinSnap if macOS asks.

## Settings

Open **Settings…** from the menu bar or press `⌘,`. Changes apply immediately.

- **General**: launch at login, automatic update checks, and UI language.
- **Capture & Pins**: color magnifier during capture, window snapping, copy screenshots as files, default delayed-capture seconds, HDR capture (macOS 15+ Apple Silicon), default pin window shadow and corner radius, and whiteboard background/size.
- **Save & Export**: default save folder (security-scoped bookmark), default format (PNG/JPEG/HEIC/WebP), lossy compression quality, filename template with placeholders, automatic save on copy/pin, and prefer HDR HEIC when eligible.
- **Shortcuts**: click a shortcut button and press the new key combination (duplicate conflicts and registration failures are reported, optional actions default to unassigned), plus application bundle IDs ignored by global hotkeys.
- **MCP**: opt-in local loopback MCP server toggle, port configuration, Screen Recording permission status, config copy/token rotation, and privacy disclosure.

## Requirements

- macOS 14.0 or later
- Screen Recording permission

## Install

### Homebrew (Recommended)

```bash
brew trust solarisbytes/tap # only needed on Homebrew versions enforcing Tap Trust
brew install --cask solarisbytes/tap/pinsnap
```

### One-line Script

Install the latest stable release from GitHub Releases (no `sudo` required):

```bash
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
```

Install to a custom directory or a specific release:

```bash
# User Applications directory
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"

# Specific release URL
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.8.0/PinSnap.zip"
```

You can inspect the installer script before running it: [`Scripts/install-latest.sh`](Scripts/install-latest.sh).

The one-line installer verifies the expected bundle ID, ad hoc signature, and official release `update.json` SHA256 before replacing an existing app. Custom download URLs retain macOS quarantine unless you approve them manually; set `PINSNAP_SHA256` to require a specific archive hash for custom URLs.

### Build from Source

Or build and install from source (uses `MARKETING_VERSION` from `project.yml`, then replaces and launches the app):

```bash
make install                            # install and launch /Applications/PinSnap.app
make install INSTALL_DIR=~/Applications # install and launch in a user directory
```

### Gatekeeper and Screen Recording notes (ad hoc signing — read before updating)

> [!WARNING]
> Official builds are currently **ad hoc signed and not notarized by Apple**. **Manual zip replacement and browser zip downloads** can leave the new app with or inheriting the `com.apple.quarantine` attribute, causing Gatekeeper to block launch ("unidentified developer," "cannot check for malicious software," or "damaged and can't be opened"). This usually does **not** mean the archive or its code signature is broken.

- **How to unblock it:** Prefer the [one-line script](#one-line-script) or Homebrew to install and upgrade—they clear quarantine automatically after verification. If you already replaced the zip manually or updated in-app, run the command below in Terminal (only after confirming the app came from an official Release), or click **Open Anyway** in **System Settings → Privacy & Security** (on macOS 14 and earlier, right-click `PinSnap.app` → **Open** also works):

  ```bash
  xattr -dr com.apple.quarantine /Applications/PinSnap.app
  ```

  *(If installed elsewhere, replace the path, e.g., `~/Applications/PinSnap.app`; prefix with `sudo` if individual files deny removal due to permissions.)*
- **Screen Recording permission:** Because builds are ad hoc signed, the code signature changes on every update and macOS treats the new version as a different app. Homebrew Cask and the one-line installer clear the stale Screen Recording entry when the binary changes during upgrades, and the new version registers itself again on launch; grant Screen Recording permission in **System Settings → Privacy & Security → Screen Recording** and relaunch PinSnap. For manual zip replacement or in-app updates, remove the old PinSnap entry first, then click **Open System Settings** in PinSnap so it re-registers before you grant permission.

### Uninstall

Delete `PinSnap.app`, or run:

```bash
make uninstall                            # removes /Applications/PinSnap.app
make uninstall INSTALL_DIR=~/Applications # removes from a custom directory
```

Uninstall also clears preferences and removes the app container `~/Library/Containers/io.github.solarisbytes.PinSnap` when permitted. macOS protects container folders in Terminal without Full Disk Access; in that case an empty container folder may remain harmlessly and can be deleted in Finder. Screen Recording permission entries in System Settings are managed by macOS and can be removed there if desired.

## CLI / URL Control

Under App Sandbox, PinSnap exposes an allowlisted `pinsnap://` URL scheme (no arbitrary output paths or script execution). From a checkout of this repository, you can trigger actions with the wrapper script (or symlink `Scripts/pinsnap-cli.sh` into your `PATH`):

```bash
./Scripts/pinsnap-cli.sh capture
./Scripts/pinsnap-cli.sh capture-ocr
./Scripts/pinsnap-cli.sh delay 5
./Scripts/pinsnap-cli.sh pin
./Scripts/pinsnap-cli.sh pins toggle   # show | hide | close-all | reopen | restore-mouse
./Scripts/pinsnap-cli.sh whiteboard --color "#1F2937" --width 800 --height 500
./Scripts/pinsnap-cli.sh code-card
```

Delivery is one-way: the script exits with `2` for invalid local arguments, while `0` from `open` only confirms the URL was handed to LaunchServices. Rejected app-side commands are logged by PinSnap. Duplicate query keys, unknown parameters, and output/file paths are rejected.

## Updates

Release builds (and official packages) automatically check `update.json` and show new versions in the menu bar dropdown menu. Updates are never installed silently: click **Download and Install** to download the zip, verify the manifest SHA256 and structural code-signature integrity, and replace and relaunch the app (requesting authorization for the containing folder when needed), or download in your browser instead. Debug builds only check manually from the menu bar.

> **Update trust anchor:** authenticity comes from the fixed HTTPS GitHub release channel plus the manifest SHA256, not from a pinned signing identity. Official builds are ad hoc signed, so the app signature check verifies structural integrity only; if releases move to Developer ID signing, the verifier should pin the expected Team ID/bundle ID.

> [!WARNING]
> **In-app updates need one Gatekeeper approval per upgrade (starting with v0.4.2, guided).** macOS automatically attaches the quarantine flag to files written by sandboxed apps, and the App Sandbox cannot clear it, so the replaced app is blocked on its first launch. Starting with v0.4.2, PinSnap detects this after replacement and pauses with a non-modal guidance window: click **Open System Settings** to trigger the launch block and open Privacy & Security (the guidance window stays open), then approve once via **Open Anyway** — or run the quoted command shown there in Terminal — and click **Continue & Restart**. PinSnap only cleans up the previous bundle and exits after confirming the new instance is running. Clicking **Cancel & Restore Previous Version** or closing the guidance window restores the previous version. On versions before v0.4.2 the block appears without guidance; to unblock manually, run:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/PinSnap.app
> ```
>
> in Terminal, or click **Open Anyway** under **System Settings → Privacy & Security**. Check and re-grant Screen Recording permission after upgrading. To avoid manual steps, prefer upgrading via Homebrew (`brew upgrade --cask solarisbytes/tap/pinsnap`) or the one-line script above.

<details>
<summary><strong>Release pipeline details (for maintainers)</strong></summary>

- **Automated release:** Push a `v*` tag (e.g., `v0.8.0`) or manually trigger the `Release` workflow in GitHub Actions.
- **Homebrew Tap:** Stable releases automatically update [`solarisbytes/homebrew-tap`](https://github.com/solarisbytes/homebrew-tap) when the `HOMEBREW_TAP_TOKEN` secret is configured.
- **Local package:** `./Scripts/package-release.sh v0.8.0` (outputs to `.build/ReleasePackage/`).
- **Versioning:** `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` are the single source of truth; release tags must match, and CI does not override them with tag or run-number values. Debug builds keep `PinSnapReleaseChannel=NO` (manual check); Release builds (including `make install`) and official packages use `YES`.

</details>

## Development

Requires Xcode 16.0+ (full installation) and [Homebrew](https://brew.sh). Local development uses ad hoc signing (`Sign to Run Locally`) and does not require an Apple Developer account.

```bash
./Scripts/bootstrap.sh     # Install tools and generate PinSnap.xcodeproj
./Scripts/verify.sh --fast # Fail-fast checks: repo checks, lint, build/typecheck, core tests
./Scripts/fix.sh           # Auto-fix changed Swift files (format + correctable lint) before verification
./Scripts/verify.sh        # Format check, strict lint, static analysis, and full tests
make run                 # Build Debug and restart PinSnap
make dev                 # Watch sources, rebuild, and restart on save
make help                # List all Make targets (make dev uses an isolated DerivedData-Dev)
```

`project.yml` is the source of truth; the generated `PinSnap.xcodeproj` is not tracked in Git.

## Documentation

- [Contributing Guide](CONTRIBUTING.md)
- [Agent & Contributor Guide](AGENTS.md)
- [TODO / Open Requirements](TODO.md)

## License

[MIT](LICENSE) © solarisbytes
