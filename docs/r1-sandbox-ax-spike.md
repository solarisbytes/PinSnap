# R1 Feasibility Spike Report: `AXUIElement` Under App Sandbox

## 1. Test Background and Goal

PinSnap currently enables the macOS App Sandbox ([`PinSnap/PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)), and the release script [`Scripts/package-release.sh`](../Scripts/package-release.sh) enforces `com.apple.security.app-sandbox = true` as a hard gate.

This spike empirically tests: **with entitlements identical to PinSnap's official release, is cross-process `AXUIElement` UI element inspection available even when system Accessibility permission is granted**, providing evidence for the R1 architecture decision.

## 2. Test Environment and Method

- OS version: macOS 27.2.1 (Build `26B131`)
- Signing configuration: ad hoc (`codesign --force --sign - --entitlements PinSnap/PinSnap.entitlements`)
- Sandbox comparison group: compile the same probe Swift source into a minimal `.app` bundle (`LSUIElement = true`, `CFBundlePackageType = APPL`), sign it with PinSnap's full entitlements, and run it directly.
- Non-sandbox control group: compile the same source as a binary without App Sandbox and run it under the same OS and permission state.
- Core probe calls:
  1. `AXIsProcessTrusted()`
  2. `AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), 200, 200, &element)`
  3. `AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute, &focusedApp)`
  4. `AXUIElementCreateApplication(finderPID)` -> `AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &windows)`

## 3. Measured Results

| Probe | App Sandbox Enabled (`PinSnap.entitlements`) | App Sandbox Disabled (control) |
| :--- | :--- | :--- |
| `AXIsProcessTrusted()` | `true` | `true` |
| `AXUIElementCopyElementAtPosition(200, 200)` | `error = -25204` (`kAXErrorCannotComplete`), `hasElement = false` | `error = 0` (`kAXErrorSuccess`), `hasElement = true` |
| `kAXFocusedApplicationAttribute` | `error = -25204` (`kAXErrorCannotComplete`), `hasValue = false` | `error = 0` (`kAXErrorSuccess`), `hasValue = true` |
| `com.apple.finder` -> `kAXWindowsAttribute` | `error = -25204` (`kAXErrorCannotComplete`), `count = 0` | `error = 0` (`kAXErrorSuccess`), `count = 1` |

> Note: during testing we also observed that signing a bare Mach-O CLI binary directly with `app-sandbox` triggers `exit=133`; after packaging as a `.app` bundle the process starts normally, but all cross-process AX IPC is still consistently blocked by the sandbox with `kAXErrorCannotComplete (-25204)`. The temporary `/tmp/pinsnap-ax-spike` directory was removed after verification.

## 4. Conclusion

1. **Under the current App Sandbox configuration, cross-process `AXUIElement` inspection is unavailable.** Even when `AXIsProcessTrusted()` returns `true`, the system sandbox still blocks Accessibility queries to the system-wide element and other app processes (such as Finder).
2. This result is consistent with the current sandbox release gate in [`Scripts/package-release.sh`](../Scripts/package-release.sh); without changing the app sandbox policy, cross-process control-tree inspection cannot be achieved by simply requesting Accessibility permission.

## 5. Architecture Branch Comparison and Recommendation

| Branch | Approach | Pros | Costs / Risks |
| :--- | :--- | :--- | :--- |
| **Branch A (recommended)** | **Keep App Sandbox**, continue using `CGWindowListCopyWindowInfo` for window-level snapping, and later evaluate lightweight screenshot-based local visual edge/region detection in M2 as needed | No permission expansion, keeps least privilege and release gate, no Accessibility prompt burden | Cannot obtain hidden control semantic bounds without obvious visual edges |
| **Branch B** | **Remove App Sandbox** and traverse the UI control tree via cross-process `AXUIElement` | Can match Snipaste's precise control-level snapping experience | Requires changing `PinSnap.entitlements`, the [`Scripts/package-release.sh`](../Scripts/package-release.sh) gate, and security boundaries; cannot ship on the Mac App Store; significantly expands the app permission surface |

**Current decision**: per this round's agreement, **keep `PinSnap/PinSnap.entitlements` and App Sandbox unchanged** and do not remove the sandbox unilaterally. In M2, decide based on user feedback whether to add lightweight screenshot-pixel-based local visual edge snapping, or pursue Branch B only as a separate project if the App Sandbox distribution boundary is explicitly abandoned in the future.
