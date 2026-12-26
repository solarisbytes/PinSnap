# PinSnap Code Snippet Beautifier Requirements and Architecture Design Document

> Note: this document records the requirements, finalized interaction/architecture decisions, and phased implementation plan for PinSnap's "code snippet beautifier" module, **and does not mean the current version has implemented it**. PinSnap enables the macOS App Sandbox ([`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)) and follows Swift 6 strict concurrency, macOS 14.0+ native AppKit, and zero runtime third-party dependency constraints ([`AGENTS.md`](../AGENTS.md)).
>
> **UI Evolution Note (2026-12)**: The original left/right split-pane layout described in §2 and §3.1 was superseded by a Ray.so-style single-canvas WYSIWYG editor (`CodeCardCanvasView`) with a floating bottom control dock (`CodeCardDockView`), inline editing with `NSLayoutManager` temporary syntax highlighting, line annotations hidden by default behind right-click / `More` popover, and a Pin icon button + primary Copy split button (`Copy | chevron`). Offline `CodeCardRenderer` export, security boundaries, and resource bounds remain unchanged.

## 1. Feature Overview

Add a "code snippet beautifier" module to PinSnap that quickly renders **plain-text code** into high-resolution shareable images with syntax highlighting, a simulated macOS terminal window frame, and gradient/solid/transparent backgrounds, seamlessly reusing the existing **copy to clipboard, multi-format save, and screen pin (Pin)** pipelines.

### Relationship to Existing Capture Capabilities

- **Input form**: this module targets **plain-text code** (copied to clipboard, edited manually, or dragged in as a source file). PinSnap handles lexical highlighting and vector layout rendering rather than wrapping a screenshot of code on screen.
- **Pipeline reuse**: the rendered high-resolution `CGImage` plugs directly into the existing export and pin systems; after pinning, users can still use PinSnap's existing re-annotation, scaling, opacity, and click-through capabilities.

---

## 2. Confirmed Core Decisions

| Decision | Conclusion | Notes |
| :--- | :--- | :--- |
| **Primary trigger path** | **Global shortcut first + text pin to beautifier** | After copying code, press the global shortcut to open the code card window directly and auto-load clipboard content for immediate rendering; also provide the menu bar "New Code Card" entry and the **text/rich-text pin context menu "Beautify as Code Card…"** entry. **Do not** silently poll the clipboard in the background and show a floating bar. |
| **Syntax highlighting approach** | **Pure Swift zero-dependency lexical highlighter** | Keep zero runtime third-party dependencies; do not introduce Tree-sitter or WKWebView, ensuring fast cold start, tiny size, offline availability, and full unit testability. |
| **Window interaction layout** | **Left/right split pane** | Left side is the code editor and line-level action area; right side is the clean live preview canvas and compact style controls; editing cursor/selection is fully isolated from the preview canvas. |
| **Rendering architecture** | **Decoupled model and rendering (CoreGraphics + CoreText)** | Export does not snapshot `NSTextView`; a pure data model is rendered by an offline vector renderer into 2x/3x `CGImage`, guaranteeing no cursor residue, sharp edges, and headless testability. |

---

## 3. Functional Requirements

### 3.1 Entry Points and Input

| Feature | Requirement | Implementation and Interaction Details |
| :--- | :--- | :--- |
| **Global shortcut (primary path)** | One-key wake-up and automatic rendering after copying code | Add an action to `HotKeyAction` in [`ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) (customizable in Preferences); when triggered, if the clipboard has valid plain text, auto-load it and immediately render a preview using the last style, otherwise open a blank editor window. |
| **Menu bar entry** | Easy discovery and trigger without a shortcut | Add a "New Code Card" menu item in [`StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) (same level as "New Whiteboard Pin"); when opening the menu, optionally detect the clipboard and indicate loading from clipboard in the title. |
| **One-click text pin to beautifier** | Reuse the existing "pin from clipboard" muscle memory | Add "Beautify as Code Card…" to the `.text` and `.richText` main context menus in [`PinWindow+Menu.swift`](../PinSnap/Pin/PinWindow+Menu.swift); clicking extracts the pin's plain text (`plainText`), opens the code card window directly, and renders a live preview. Keep the original pin by default without auto-destroying it to avoid accidental data loss. |
| **Drag source files** | Drag in a source file to open directly | Extend the menu bar drop receiver [`StatusBarOverlays.swift`](../PinSnap/App/StatusBarOverlays.swift) (image files still pin as before; text/source files route to the code card window), and also support dropping directly onto the code card editor window, auto-filling the filename title and selecting the language by extension. |
| **Code editing and title** | Multi-line editing and custom window title | The left side supports paste, multi-line editing, standard `⌘C / ⌘V / ⌘X / ⌘Z / ⌘A` undo and clipboard operations; supports custom window title/filename at the top (such as `main.swift`), automatically hiding the title text when empty. |
| **Automation extension (optional)** | URL scheme trigger | Reserve a `pinsnap://code-card` entry connected to `URLCommandRouter` in [`AppDelegate+URLCommands.swift`](../PinSnap/App/AppDelegate+URLCommands.swift) for Raycast / Shortcuts integration. |

### 3.2 Syntax Highlighting and Themes

| Feature | Requirement | Implementation and Interaction Details |
| :--- | :--- | :--- |
| **Multi-language support** | Auto-detect and manually select mainstream languages | Pure Swift zero-dependency lexical highlighter covering first: Swift, Python, JavaScript, TypeScript, Go, Rust, Bash / Shell, JSON, HTML, CSS, SQL, C / C++ / Java, and Plain Text. |
| **Language detection priority** | Reduce misclassification of short snippets | Three-level strategy: **1) filename extension match** (such as `.swift`, `.py`, `.ts`) > **2) heuristic keyword/syntax feature scoring** > **3) manual dropdown selection (persist last language preference)**. |
| **Editor color themes** | 6–10 built-in classic dark/light themes | Cover dark and light modes; initial suggestions: Xcode Dark, Xcode Light, Dracula, One Dark, GitHub Dark, GitHub Light, Nord, Tokyo Night. Each theme defines unified semantic color slots (background, foreground, comments, keywords, strings, numbers, types, functions/attributes, operators, line numbers, highlight/diff backgrounds). |

### 3.3 Visual Style and Layout Customization

| Feature | Requirement | Implementation and Interaction Details |
| :--- | :--- | :--- |
| **Terminal window appearance** | macOS terminal chrome style | Simulate a macOS window title bar (red/yellow/green traffic-light buttons, toggleable or hidden for minimalism), rounded corners, and soft multi-layer shadows; support switching dark/light window chrome or matching the current syntax theme automatically. |
| **Background style** | Gradient, solid, and transparent backgrounds | Built-in curated gradient presets (multi-direction linear gradients), solid backgrounds (custom color values), and transparent backgrounds (export alpha-channel PNG; preview shows a checkerboard). |
| **Layout and typography parameters** | Live-adjust canvas and font | Support adjusting: 1) canvas padding (such as 16 / 32 / 48 / 64pt presets or slider); 2) code font size (11–24pt); 3) monospace font switching (enumerate installed monospace fonts via `NSFontManager`, default `SF Mono` / `Menlo`); 4) show/hide line numbers toggle; 5) card width strategy (fit longest line or preset width steps; very long lines support soft wrapping with no line numbers on continuation lines); 6) Tab expansion width (2 / 4 spaces) and fixed line height (avoid line-spacing jitter from mixed CJK/Emoji). |
| **Style preference memory** | Carry habits into the next open | Following `WhiteboardPreferencesStore` in [`WhiteboardFactory.swift`](../PinSnap/Pin/WhiteboardFactory.swift), persist theme, background, padding, font size, font, line-number toggle, export scale, and related preferences. |

### 3.4 Line-Level Emphasis (Phase 2 Advanced)

| Feature | Requirement | Implementation and Interaction Details |
| :--- | :--- | :--- |
| **Line focus and dimming (Dim)** | Highlight core code lines | Support clicking or dragging to select code lines in the left editor gutter, then one-click "Highlight"; when "Dim Others" is enabled, lower the opacity of unfocused lines to emphasize the target. |
| **Gaussian blur redaction (Blur)** | Hide sensitive information | Apply **real pixel-level Gaussian blur** to selected lines (CoreImage `CIGaussianBlur` rendered locally with strict edge cropping to prevent blur spill into adjacent lines), for hiding API keys, internal domains, or credentials; never fake it with a translucent overlay. |
| **Git Diff markers** | Color added/removed lines | Support green (added `+`) or red (removed `-`) full-line backgrounds and gutter markers for specified lines; support **auto-detecting pasted `git diff` text** (convert leading `+` / `-` per line into diff markers, optionally hiding leading symbols). |
| **Editing-linked no-drift markers** | Markers shift with line edits | The line marker model must observe text line insertions/deletions and automatically shift subsequent line indexes when newlines are inserted/deleted, preventing highlight/blur/diff misalignment after editing code. |

### 3.5 Export and Reuse of Existing Pipelines

| Feature | Requirement | Implementation and Interaction Details |
| :--- | :--- | :--- |
| **High-resolution lossless rendering** | Output 2x / 3x high-res PNG | The offline renderer generates sRGB `CGImage` directly at the specified scale (default 2x, optional 3x), ensuring no input cursor, no selection highlight, no scrollbar residue, and sharp edges/rounded shadows. |
| **Copy to clipboard** | Reuse copy capability | Connect to `writeImage(_:pointSize:)` in [`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift), compatible with the existing "copy as file object" toggle and temporary file cleanup. |
| **Save / quick save** | Reuse multi-format export | Connect to `saveImageWithPanelAsync` and `quickSaveAsync` in [`ImageSaveService.swift`](../PinSnap/Services/ImageSaveService.swift) (PNG lossless by default, preserving existing naming templates and authorized-directory silent saves). |
| **Screen pin (Pin)** | Reuse pin and re-annotation | Connect to `addPin(image:frame:hasBakedShadow:)` in [`PinManager.swift`](../PinSnap/Pin/PinManager.swift): pass `hasBakedShadow: true` when the card has a background/shadow to avoid double system shadows; restore system shadow as needed when the background is transparent with no expanded shadow. |

---

## 4. Architecture Design and Module Plan

To follow PinSnap's convention of decoupling pure logic from AppKit/system services, add a dedicated directory `PinSnap/CodeCard/` (after adding files, run `./Scripts/generate-project.sh` to regenerate the project):

```text
PinSnap/CodeCard/
├── CodeCardDocument.swift          # Pure data model: source, title, language, style config, line annotation state
├── CodeCardPreferencesStore.swift  # UserDefaults preference persistence and boundary normalization
├── CodeCardTheme.swift             # Color themes and preset gradient/solid backgrounds (Sendable pure value types)
├── CodeSyntaxHighlighter.swift     # Zero-dependency pure Swift lexical highlighter + filename/heuristic language detection
├── CodeCardLayout.swift            # Pure layout metrics: tab expansion, soft wrapping, line number width, canvas and shadow expansion
├── CodeCardRenderer.swift          # CoreGraphics + CoreText (+ Phase 2 CoreImage Blur) offline renderer
├── CodeCardPreviewView.swift       # Right-side clean live preview canvas (rendered output + checkerboard backdrop)
├── CodeCardEditorView.swift        # Left-side code editor + line gutter (Phase 2 hosts line marker clicks)
└── CodeCardWindowController.swift  # Split-pane main window, style toolbar, export actions, .accessory focus management
```

### Existing Code Integration Points

1. **Shortcuts and settings**: [`PinSnap/Settings/ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) adds `HotKeyAction.openCodeCard`, automatically exposed as a recording row in the Preferences shortcut list.
2. **Menu bar, drop routing, and pin context menu**: [`PinSnap/App/StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) adds the "New Code Card" menu item; [`PinSnap/Pin/PinWindow+Menu.swift`](../PinSnap/Pin/PinWindow+Menu.swift) and [`PinSnap/Pin/PinManager.swift`](../PinSnap/Pin/PinManager.swift) add the "Beautify as Code Card…" callback for `.text` / `.richText` pins; [`PinSnap/App/AppDelegate.swift`](../PinSnap/App/AppDelegate.swift) / [`PinSnap/App/AppDelegate+URLCommands.swift`](../PinSnap/App/AppDelegate+URLCommands.swift) wire up shortcuts, pin-to-beautifier callbacks, dropped file type routing, and quit cleanup.
3. **Localization**: add matching entries to [`PinSnap/Resources/zh-Hans.lproj/Localizable.strings`](../PinSnap/Resources/zh-Hans.lproj/Localizable.strings) and [`PinSnap/Resources/en.lproj/Localizable.strings`](../PinSnap/Resources/en.lproj/Localizable.strings).

### `.accessory` Menu Bar App Window Focus Policy

- PinSnap runs under `NSApp.setActivationPolicy(.accessory)`; when opening the code card window, call `NSApp.activate()` and ensure the window can become `keyWindow`.
- Explicitly handle standard editing shortcuts (`⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⇧⌘Z`) and card export shortcuts (such as `⌘↩` copy image, `⌘S` save, `⇧⌘P` pin), and avoid conflicts with global or single-key hotkeys when focus is in the code editor.

---

## 5. Non-Functional Requirements, Security Boundaries, and Resource Limits

1. **Live preview performance**
   - Switching theme, background, padding, font size, or line numbers refreshes in real time with imperceptible latency.
   - During high-frequency typing, lightly coalesce lexical highlighting and preview redraws (such as 16–50ms debounce or background computation + main-thread display + generation-based cancellation of stale tasks) to avoid main-thread stalls.
2. **Rendering purity**
   - Preview canvas and final export both go through `CodeCardRenderer`; exported images must never contain input cursor, focus ring, selection background, or scrollbars.
3. **Sandbox and external file safety (following [`security-and-hardening`](../.agents/skills/security-and-hardening/SKILL.md))**
   - Strictly validate dragged code files: pair `startAccessingSecurityScopedResource()` with release, reject symlink escapes and binary files, limit single-file size (suggested `<= 256 KB`), and only accept safe text decoding such as UTF-8.
   - Do not add extra sandbox entitlements (continue using existing `com.apple.security.files.user-selected.read-write`).
4. **OOM-prevention rendering bounds**
   - Limit max rendered lines (such as truncating/notifying at 200 lines by default), max expanded characters per line (such as 500 characters), and max exported bitmap pixel dimensions (such as long edge `<= 8192 px`, total pixel limit aligned with [`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift)) to prevent huge pasted text from exhausting memory.
5. **Privacy protection**
   - Do not poll the clipboard in the background; read the clipboard only when the user explicitly triggers the shortcut or menu action.
   - `OSLog.Logger` logs only language type, line count, render duration, and error codes; **never log source code text or sensitive content in filenames**.

---

## 6. Phased Implementation Roadmap

### Phase 1 (Core MVP Loop)

- Global shortcut trigger (auto-load clipboard code and render immediately) + menu bar "New Code Card" entry + **text/rich-text pin context menu "Beautify as Code Card…" entry** + drag source file to open.
- Split-pane window (left source/title editor + right live card preview and compact style controls) and `.accessory` focus/editing shortcut adaptation.
- Zero-dependency pure Swift lexical highlighter (covering 10+ mainstream languages) + extension-first language detection + 6–8 classic light/dark themes.
- Terminal window chrome, preset gradient/solid/transparent backgrounds, padding / font size / system monospace font / line numbers / card width / preference persistence.
- CoreGraphics + CoreText offline renderer (2x/3x PNG), directly connected to existing **copy, save, quick-save, and pin** pipelines.
- Chinese/English localization and pure-logic unit test coverage.

### Phase 2 (Advanced Line-Level Emphasis and Linkage)

- Line emphasis state model and edit-linked shifting: highlight, dim others (Dim), real pixel-level Gaussian blur (Blur), Git Diff (`+`/`-`) markers.
- Auto-detect pasted `git diff` / patch text and convert to diff markers in one click.
- Optional extensions: `pinsnap://code-card` URL command and "render silently with last style and copy" quick action.

---

## 7. Acceptance and Testing Strategy

### Automated Unit Tests (Headless, Deterministic)

- **Lexical highlighting and language detection**: cover keywords, single/multi-line comments, escaped strings, numeric literals, nested/boundary inputs for each supported language, plus extension detection and heuristic fallback.
- **Layout and boundary protection**: cover tab expansion, soft wrapping, line number width, mixed CJK/English height, empty text, very long single lines, many-line truncation, and max pixel protection.
- **Offline rendering output**: verify 2x / 3x output pixel dimensions match exactly, transparent backgrounds preserve alpha, dark/light theme backgrounds sample correctly, and Phase 2 blurred lines actually blur without spilling into adjacent lines.
- **Line marker linkage (Phase 2)**: verify highlight/blur/diff line indexes shift together when inserting/deleting newlines before/after marked lines, and are properly cleaned up when deleting the target line.
- **External file read boundaries**: verify oversized files, binary files, and invalid paths are safely rejected without polluting the clipboard or triggering permission dialogs.

### Manual Real-Device Verification Needed

- In `.accessory` mode, response feel of pressing the global shortcut after copying code from any foreground app (Xcode, VS Code, Safari, Terminal) to open the window, auto-load, and render immediately.
- Whether the plain-text / rich-text pin context menu "Beautify as Code Card…" correctly loads plain text for rendering and preserves the original pin.
- Whether `⌘C / ⌘V / ⌘X / ⌘Z / ⌘A` in the code editor interact properly with CJK IME composition and do not conflict with global hotkeys.
- Sandbox authorization and routing behavior when dragging source files onto the menu bar icon and window.
- Preview sharpness on Retina and non-Retina multi-display setups, 2x/3x export edge sharpness, and `hasBakedShadow` shadow appearance and re-annotation overlay after pinning.
