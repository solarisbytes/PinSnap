# R1 App Sandbox 下 `AXUIElement` 可行性 Spike 报告

## 1. 测试背景与目标

PinSnap 当前启用了 macOS App Sandbox（[`PinSnap/PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)），且发布脚本 [`Scripts/package-release.sh`](../Scripts/package-release.sh) 将 `com.apple.security.app-sandbox = true` 作为硬性门禁。

本 Spike 旨在实测：**在与 PinSnap 正式发布完全一致的 entitlements 下，即使系统辅助功能权限已授权，跨进程 `AXUIElement` UI 元素探测是否可用**，为 R1 架构决策提供实证依据。

## 2. 测试环境与方法

- 系统版本：macOS 27.2.1（Build `26B131`）
- 签名配置：ad hoc（`codesign --force --sign - --entitlements PinSnap/PinSnap.entitlements`）
- 沙盒对比组：将同一份探测 Swift 源码编译打包为最小 `.app` bundle（`LSUIElement = true`、`CFBundlePackageType = APPL`），使用 PinSnap 完整 entitlements 签名后直接运行。
- 非沙盒对照组：同一份源码编译为未开启 App Sandbox 的二进制，在相同系统与权限状态下运行。
- 核心探测调用：
  1. `AXIsProcessTrusted()`
  2. `AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), 200, 200, &element)`
  3. `AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute, &focusedApp)`
  4. `AXUIElementCreateApplication(finderPID)` → `AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &windows)`

## 3. 实测结果

| 探测项 | 开启 App Sandbox（`PinSnap.entitlements`） | 未开启 App Sandbox（对照） |
| :--- | :--- | :--- |
| `AXIsProcessTrusted()` | `true` | `true` |
| `AXUIElementCopyElementAtPosition(200, 200)` | `error = -25204` (`kAXErrorCannotComplete`), `hasElement = false` | `error = 0` (`kAXErrorSuccess`), `hasElement = true` |
| `kAXFocusedApplicationAttribute` | `error = -25204` (`kAXErrorCannotComplete`), `hasValue = false` | `error = 0` (`kAXErrorSuccess`), `hasValue = true` |
| `com.apple.finder` → `kAXWindowsAttribute` | `error = -25204` (`kAXErrorCannotComplete`), `count = 0` | `error = 0` (`kAXErrorSuccess`), `count = 1` |

> 说明：测试过程中还观察到直接对裸 Mach-O CLI 二进制签署 `app-sandbox` 会直接触发 `exit=133`；打包为 `.app` bundle 后进程可正常启动，但全部跨进程 AX IPC 仍被沙盒稳定拦截并返回 `kAXErrorCannotComplete (-25204)`。验证完成后已删除 `/tmp/pinsnap-ax-spike` 临时目录。

## 4. 结论

1. **在当前 App Sandbox 配置下，跨进程 `AXUIElement` 探测不可用**。即使 `AXIsProcessTrusted()` 返回 `true`，系统沙盒仍会拦截对系统全局与其他应用进程（如 Finder）的 Accessibility 查询。
2. 这一结果与 [`Scripts/package-release.sh`](../Scripts/package-release.sh) 当前的沙盒发布门禁一致；若不改变应用沙盒策略，无法通过单纯申请辅助功能权限实现跨进程控件树探测。

## 5. 架构分支对比与建议

| 分支 | 方案描述 | 优点 | 代价 / 风险 |
| :--- | :--- | :--- | :--- |
| **分支 A（推荐）** | **保持 App Sandbox**，继续使用 `CGWindowListCopyWindowInfo` 窗口级吸附，后续在 M2 按需评估「基于截屏图像的局部视觉边缘/区域探测」 | 零权限扩张、保持最小权限与发布门禁、无辅助功能弹窗负担 | 无法获取无明显视觉边界的隐藏控件语义边界 |
| **分支 B** | **移除 App Sandbox**，改用跨进程 `AXUIElement` 遍历 UI 控件树 | 可对齐 Snipaste 的精确控件级吸附体验 | 需修改 `PinSnap.entitlements`、[`Scripts/package-release.sh`](../Scripts/package-release.sh) 门禁与安全边界；无法上架 Mac App Store；显著扩大应用权限面 |

**当前决策**：按本轮约定 **保持 `PinSnap/PinSnap.entitlements` 与 App Sandbox 不变**，不擅自移除沙盒。建议在 M2 根据用户反馈决定是否基于截屏像素做轻量的局部视觉边缘吸附，或仅在未来明确放弃 App Sandbox 分发边界后单独立项推进分支 B。
