# PinSnap 对标 Snipaste 缺失需求清单

本文档梳理 PinSnap 当前实现与 Snipaste（macOS）之间的功能差距，整理为可逐步拆解落地的需求清单。

> 说明：本文档仅记录待评估与待排期的需求，不代表当前版本已实现。PinSnap 启用了 macOS App Sandbox（[`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)），涉及具体功能设计与实现前，请以最新源码、沙盒权限边界和测试为准。

## 1. 背景与现状摘要

在核心「截图 → 标注 → 贴图」闭环上，PinSnap 已基本覆盖 Snipaste 免费版的主干流程，并在以下能力上已形成差异化优势：

- **滚动长截图**：内置垂直拼接与滚动条遮罩（[`ScrollCaptureCoordinator.swift`](../PinSnap/Capture/ScrollCaptureCoordinator.swift)）。
- **内置 OCR 与二维码/条码识别**：支持工具栏、贴图右键及独立 OCR 全局热键（[`OCRService.swift`](../PinSnap/Services/OCRService.swift)、[`BarcodeService.swift`](../PinSnap/Services/BarcodeService.swift)）。
- **更丰富的标注与导出样式**：支持放大镜标注、圆角矩形、虚线/点线、双向箭头、文字底色/描边、标注二次选中编辑、透明度调节，以及圆角与阴影导出样式（[`AnnotationModel.swift`](../PinSnap/Annotation/AnnotationModel.swift)）。
- **精确尺寸与比例控制**：支持输入精确宽高、切换 `px / pt` 单位、锁定常用长宽比 `1:1` / `4:3` / `16:9`（[`Geometry+PinSnap.swift`](../PinSnap/Utilities/Geometry+PinSnap.swift)）。
- **原生开源架构**：基于 AppKit + ScreenCaptureKit，无商业授权限制。

主要差距集中在：**高频交互细节、贴图管理与二次编辑、剪贴板/保存工作流、系统集成及 CLI/生态能力**。

---

## 2. 优先级概览

| 编号 | 需求 | 优先级 | 权限 / 沙盒 / 安全影响 | 建议阶段 |
| :--- | :--- | :---: | :--- | :---: |
| R1 | UI 元素级自动探测 | P0（Spike 已完成） | 实测确认 App Sandbox 拦截跨进程 `AXUIElement`（`kAXErrorCannotComplete`），见 [`r1-sandbox-ax-spike.md`](r1-sandbox-ax-spike.md) | 保持沙盒，决策后续是否做视觉区域探测 |
| R2 | 截图历史回放 | P0（M1 已实现） | 仅内存保存裁剪图/标注，严格控制总内存预算与退出清理 | M1 |
| R3 | 取色器多格式切换与光标微调 | P0（M1 已实现） | 无新增权限 | M1 |
| R4a | 贴图镜像翻转（水平 / 垂直） | P0（M1 已实现） | 无新增权限 | M1 |
| R4b | 贴图二次标注 | P0（M2 已实现） | 无新增权限 | M2 |
| R5 | 贴图管理增强（显隐、关闭全部、缩略图、替换等） | P0（M2 已实现） | 无新增权限 | M2 |
| R6 | 标注工具、Shift 约束、样式记忆与选区按键补齐 | P0（M1 已实现） | 无新增权限 | M1 |
| R7 | 剪贴板 / 拖放外部图片与富文本贴图 | P1（M2 已实现） | App Sandbox 不自动放行剪贴板外部 `file://` URL；已规避访达图标 TIFF 误读、支持拖放外部图片与零网络白名单 HTML/RTF 净化 | M2 |
| R8 | 快捷保存、自动保存与多格式导出 | P1（M2 已实现） | 需通过 `NSOpenPanel` 显式授权目录并持久化 app-scope security-scoped bookmark | M2 |
| R9 | 偏好设置窗口重构与开机自启 | P1（M2 已实现） | 使用系统 `SMAppService`；设置窗口重构前置解锁 R10/R8/R5 | M2（前置） |
| R10 | 全局热键扩展 | P1（M2 已实现） | 无新增权限（依赖 R9 窗口容器升级） | M2 |
| R16 | 延时截图（倒计时触发） | P1（M2 已实现） | 无新增权限 | M2 |
| R11 | 跨屏单次框选 | P1（M3 已实现） | 需处理混合 DPI、坐标换算与多屏内存峰值 | M3 |
| R12 | CLI 命令行控制 | P2（M3 已实现） | 遵循 App Sandbox 边界：使用严格白名单 `pinsnap://` URL Scheme + `Scripts/pinsnap-cli.sh` 触发，拒绝任意写盘路径 | M3 |
| R13 | 白板贴图 | P2（M3 已实现） | 无新增权限（依赖 R4b 二次标注引擎） | M3 |
| R14 | 多语言本地化 | P2（M3 已实现：`zh-Hans`/`en` `.strings`、运行时切换与全部用户可见文案迁移已完成） | 无新增权限 | M3 |
| R15 | 开发者签名与公证 | P2 | 需 Apple Developer 账号，并同步调整打包、一键安装与应用内更新三条签名校验链路 | 按需 |

---

## 3. P0：高频体验补齐

### R1. UI 元素级自动探测（需前置沙盒可行性 Spike）
- **现状与缺口**：[`WindowSnappingService.swift`](../PinSnap/Services/WindowSnappingService.swift) 仅基于 `CGWindowListCopyWindowInfo` 实现窗口级吸附，且菜单中默认关闭；缺乏对按钮、文本框、侧边栏等 UI 控件边界的探测。
- **沙盒与架构约束**：当前应用启用了 `com.apple.security.app-sandbox = true`（[`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)），且 [`package-release.sh`](../Scripts/package-release.sh) 将沙盒作为发布策略硬门禁。在 macOS App Sandbox 下，跨应用调用 `AXUIElement` 遍历其他进程 UI 树默认会被沙盒拦截，仅申请系统辅助功能权限并不足以在沙盒内工作。
- **前置 Spike（M1，已完成）**：
  - 实测报告见 [`r1-sandbox-ax-spike.md`](r1-sandbox-ax-spike.md)。在 macOS 27.2.1 下即使 `AXIsProcessTrusted() == true`，使用 `PinSnap.entitlements` 沙盒签名后跨进程 `AXUIElementCopyElementAtPosition`、`kAXFocusedApplicationAttribute` 及 Finder `kAXWindowsAttribute` 均返回 `kAXErrorCannotComplete (-25204)`；非沙盒对照全部返回 `0` (`kAXErrorSuccess`)。
  - 当前决定：**保持 `com.apple.security.app-sandbox = true` 不变**，不擅自移除沙盒。
  - 后续架构决策分支：(a) 保持 App Sandbox，改为「窗口级吸附 + 基于截屏图像的局部轮廓/视觉区域探测」或放弃控件树探测；(b) 仅在明确接受移除沙盒及其发布策略变更的前提下，再排期实现基于 Accessibility 的控件树探测。
- **需求要点（若决策推进）**：
  - 在截图态支持窗口级 / 元素级吸附切换（如 `Tab` 键）。
  - 若涉及辅助功能权限，仅在用户主动启用时按需请求；未授权时优雅降级为窗口级吸附或自由框选，不阻塞基础截图。
  - 保持坐标转换在纯逻辑层可测，正确处理多显示器与 Retina 缩放。
- **验收标准**：
  - Spike 输出明确结论与取舍记录，不未经决策擅自移除 App Sandbox。
  - 未启用或未授权时截图流程完全正常，无弹窗死循环。

### R2. 截图历史回放
- **现状与缺口**：[`CaptureManager.swift`](../PinSnap/Capture/CaptureManager.swift) 仅记录 `lastRegion` 用于刷新上次选区，不支持在截图态回放前几次截图结果。
- **存储模型与边界定案**：
  - **仅保存裁剪后的图像底图 + 可选矢量标注列表 + 选区位置/尺寸元数据**，不保存 5K/6K 整屏未压缩位图（单张整屏位图可达 50～80 MB，无法与 10～20 条历史共存）。
  - 仅内存保存，退出应用即清理；同时设置**数量上限（默认 10～20 条）**与**总像素字节预算（如 64～128 MB）**，超限时按 FIFO/LRU 淘汰旧记录。
  - 明确回放态行为边界：在截图态通过快捷键（`,` / `.`）前后切换历史记录，预览当时截取的内容并支持继续标注、复制、保存或贴图，**不支持在历史裁剪图外继续向外扩选**；需要重新捕获屏幕内容时使用常规截图或“刷新上次选区”。
- **验收标准**：
  - 无历史记录时按键有清晰非模态提示或无副作用。
  - 达到数量或内存上限时自动淘汰旧记录，无内存持续增长。
  - 单元测试覆盖记录入栈、字节预算淘汰、回放索引边界与清空生命周期。

### R3. 取色器多格式切换与光标微调
- **现状与缺口**：[`MagnifierView.swift`](../PinSnap/Capture/MagnifierView.swift) 展示 HEX 与 RGB，[`ColorConversion.swift`](../PinSnap/Utilities/ColorConversion.swift) 已提供 `hexString` 与 `rgbString`；但按键分发 [`SelectionView+Events.swift`](../PinSnap/Capture/SelectionView+Events.swift) 与取色执行 [`SelectionView+Drawing.swift`](../PinSnap/Capture/SelectionView+Drawing.swift) 中 `C` 键固定复制大写 `#RRGGBB`，不支持切换格式（含 `HSL` / `HSV`），也不支持键盘逐像素微调。
- **需求要点**：
  - 支持在取色放大镜中切换颜色格式（`#RRGGBB`、`#rrggbb`、`RGB(r, g, b)`、`HSL`、`HSV`），使用 `Shift + C` 切换并在放大镜内实时高亮当前复制格式。
  - 持久化记住用户上次选择的颜色格式。
  - 支持 `W / A / S / D`（无选区或未编辑文字/内联输入框时）逐 1 物理像素微调采样点：采用**虚拟采样点像素偏移（鼠标真实移动时重置偏移）**，避免在沙盒与 2x Retina 屏（1 物理像素 = `0.5pt`）下调用 `CGWarpMouseCursorPosition` 产生四舍五入抖动或光标漂移。
- **验收标准**：
  - `ColorConversion` 提供纯函数转换与边界测试（纯黑、纯白、灰阶、饱和色、半透明合成）。
  - 复制结果与放大镜当前选中格式严格一致；`W/A/S/D` 微调在 Retina 屏上可稳定步进单物理像素且边界钳制正确。

### R4a. 贴图镜像翻转（水平 / 垂直）
- **现状与缺口**：[`PinWindow.swift`](../PinSnap/Pin/PinWindow.swift) 与 [`PinContentViews.swift`](../PinSnap/Pin/PinContentViews.swift) 支持缩放、透明度、顺/逆时针 90° 旋转、鼠标穿透、复制/保存/OCR/扫码，但不支持水平或垂直翻转。
- **需求要点**：
  - 图像贴图右键菜单与快捷键支持水平翻转、垂直翻转，且与 `rotationQuarterTurns` 旋转状态正确组合（扩展 [`PinGeometry.swift`](../PinSnap/Pin/PinGeometry.swift) 与 [`RenderEngine.swift`](../PinSnap/Annotation/RenderEngine.swift)）。
  - 复制、保存 PNG、OCR 与二维码/条码识别导出时，结果与贴图当前视觉方向严格一致。
- **验收标准**：
  - 旋转（0°/90°/180°/270°）与水平/垂直翻转的任意组合在显示与导出时像素方向一致，补齐纯几何与渲染单元测试。

### R4b. 贴图二次标注
- **现状与缺口**：已有贴图无法直接再次进入标注态补充箭头、马赛克或文字。
- **需求要点**：
  - 仅面向图像贴图：聚焦后按 `Space` 或右键「标注」进入二次标注模式，支持确认应用或取消还原，不破坏非编辑态拖拽与滚轮缩放。
  - **独立浮动工具栏**：将现有内嵌在全屏 `OverlayWindow` 中的标注工具栏抽离为可吸附在 `PinWindow` 外部的独立浮动 `NSPanel`，确保极小尺寸贴图（如 80×40）也能完整显示工具栏。
  - **坐标系与叠加策略**：进入二次标注前先按当前旋转/翻转视觉方向烘焙为编辑底图，再在贴图逻辑像素坐标系内进行矢量标注与缩放映射，避免“旋转 + 翻转 + 缩放 + 矢量标注”多重变换叠加失真；明确 `hasBakedShadow == true` 时的画布边界（避免重复叠加阴影或裁切标注）。
  - **焦点与快捷键边界**：进入二次标注后 `Esc` 仅取消/退出标注模式而不关闭贴图；处于文本标注编辑态时 `Space` 正常输入空格，不触发退出标注。
- **验收标准**：
  - 标注确认后贴图画面更新且不残留临时工具栏/焦点状态；取消后画面、缩放与窗口位置与操作前完全一致。
  - 缩放态贴图上标注的预览位置与最终导出结果像素对齐（补齐坐标映射测试）。

### R5. 贴图管理增强
- **现状与缺口**：[`PinManager.swift`](../PinSnap/Pin/PinManager.swift) 维护扁平贴图列表，虽已实现 `closeAll()` 但 [`StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) 尚未暴露「关闭全部贴图」菜单入口，也缺少批量显隐、缩略图与内容替换能力。
- **需求要点**：
  - **关闭全部贴图**：在菜单栏暴露「关闭全部贴图」入口（存在贴图时可用）。
  - **隐藏 / 显示全部贴图**：支持菜单项与全局热键一键切换全部贴图显隐，且不丢失每张贴图的位置、缩放、旋转、翻转、透明度与穿透状态。
  - **贴图缩略图模式**：右键或快捷键将大贴图折叠为小尺寸缩略图，再次操作恢复原尺寸与位置。
  - **贴图阴影开关**：支持按贴图或全局开关窗口投影（`hasBakedShadow == true` 时明确禁用或清晰提示，避免叠加双层阴影）。
  - **替换贴图内容（`⌘V`）**：在聚焦的贴图上按 `⌘V` 用当前剪贴板有效内容替换该贴图（复用 `PasteboardService` 安全校验）。实现上需注意 [`PinWindow.swift`](../PinSnap/Pin/PinWindow.swift) 为 `.nonactivatingPanel` 且 `keyDown` 当前忽略含 `.command` 的事件，同时应用为 `LSUIElement` 无主 Edit 菜单，需在 `performKeyEquivalent` 中显式处理 `⌘V` 并在文本输入态下放行正常文本粘贴。
  - **关闭 vs 销毁 / 恢复**：提供“重新打开最近关闭的贴图”（有限历史深度，退出应用即清理），区分临时关闭与彻底销毁。
  - **贴图分组**（可作为 R5 第二子阶段）：支持按组隐藏、显示或切换贴图集合。
- **验收标准**：
  - 隐藏再显示后，所有贴图状态（含鼠标穿透数量与菜单显示）完全一致。
  - `⌘V` 替换失败（剪贴板为空或超限）时保留原贴图内容不变并给出轻量提示。
  - `hasBakedShadow == true` 时不出现双重阴影。

### R6. 标注工具、Shift 约束、样式记忆与选区按键补齐
- **现状与缺口**：
  - [`AnnotationModel.swift`](../PinSnap/Annotation/AnnotationModel.swift) 缺乏独立直线、填充形状、独立荧光笔/高亮笔、橡皮擦；
  - [`SelectionView+Events.swift`](../PinSnap/Capture/SelectionView+Events.swift) 与 [`SelectionView+Drawing.swift`](../PinSnap/Capture/SelectionView+Drawing.swift) 中方向键仅支持平移选区（1px / 10px），不支持键盘扩缩选区，绘制图形/箭头时也不支持 `Shift` 正交/等比约束；
  - [`SelectionView.swift`](../PinSnap/Capture/SelectionView.swift) 每次新建会话均重置颜色、线宽、字号、线型、导出样式与 `px / pt` 单位。
- **需求要点**：
  - **直线工具**：独立于箭头的直线标注，复用实/虚/点线样式与二次选中编辑能力。
  - **形状填充选项**：矩形、圆角矩形、椭圆支持切换“描边 / 填充”（结合现有透明度调节支持半透明填充）。
  - **荧光笔 / 马克笔**：独立工具预设（较粗线宽 + 半透明混合），提升文档高亮标注效率。
  - **橡皮擦（定案为对象级矢量擦除）**：点击或划过命中已有矢量标注即删除，直接复用现有 `AnnotationHistory` 撤销/重做栈，不引入复杂像素蒙版图层。
  - **绘制 `Shift` 辅助约束**：拖拽矩形/圆角矩形/椭圆时按住 `Shift` 约束为正方形/正圆；绘制直线/箭头时按住 `Shift` 吸附水平、垂直与 45° 方向。
  - **标注默认样式与单位跨会话持久化**：记住上次使用的颜色、线宽、字号、线型、箭头样式、填充模式、导出样式与 `px / pt` 单位，并支持一键恢复默认。
  - **键盘扩缩选区（避开系统热键冲突）**：保留方向键平移 1px / `Shift + 方向键` 平移 10px；**避免使用与 macOS 默认 Mission Control / 桌面空间切换冲突的 `Ctrl + 方向键`**，改用 `Option + 方向键` 向对应方向扩大选区、`Option + Shift + 方向键` 从对应边缩小选区，受屏幕边界与最小像素尺寸约束。
- **验收标准**：
  - 新增标注工具与橡皮擦完整支持撤销、重做、选中移动/缩放，预览与最终导出渲染一致。
  - `Shift` 正交/等比约束与键盘扩缩选区均有纯几何单元测试，不越界、不产生非法负宽高，且同步更新工具栏与尺寸显示。

### 截图态快捷键统一规划（避免 M1 键位冲突）

| 按键 | 作用 | 状态 / 所属 |
| :--- | :--- | :--- |
| `Esc` / `Enter` | 取消或关闭当前态 / 确认复制 | 既有 |
| `C` / `Shift + C` | 复制当前格式色值 / 切换取色格式 | 既有 / R3 |
| `W` `A` `S` `D` | 无选区且非输入态下逐 1 物理像素微调采样点 | R3 |
| `U` | 切换 `px / pt` 单位 | 既有 |
| `,` / `.` | 切换上一条 / 下一条截图历史 | R2 |
| `Tab` | 切换窗口级 / 元素级吸附（视 R1 Spike 结论） | R1 |
| `方向键` / `Shift + 方向键` | 平移选区 1px / 10px | 既有 |
| `Option + 方向键` / `Option + Shift + 方向键` | 扩大 / 缩小选区（避开系统 `Ctrl + 方向键`） | R6 |
| `Delete` / `ForwardDelete` | 删除当前选中的标注 | 既有 |
| `⌘Z` / `⌘⇧Z` / `⌘S` / `⌘⇧E` | 撤销 / 重做 / 保存 / 精确尺寸输入 | 既有 |

---

## 4. P1：效率与系统集成

### R7. 剪贴板 / 拖放外部图片与富文本贴图
- **现状与缺口**：[`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift) 当前按 `.png` → `.tiff` → 本应用临时目录 PNG 文件 URL → HEX 色值 → 纯文本顺序读取，不支持访达外部图片文件与 HTML/富文本卡片。
- **沙盒与解析边界**：
  - **外部图片文件权限边界**：在 App Sandbox 下，访达 `⌘C` 复制文件写入剪贴板的 `file://` URL 不会自动获得 Powerbox 文件读取权限。需先验证剪贴板 file promise / sandbox extension 实际行为；若系统不放行任意路径读取，则收敛为支持**拖放图片文件到菜单栏图标/贴图**（`NSDraggingInfo` 由系统自动授予读取权限）或**仅读取已授权目录及本应用临时目录内的图片文件**。
  - **规避访达图标 TIFF 误读**：访达 `⌘C` 复制图片文件时，剪贴板常同时包含低分辨率文件图标的 `.tiff` 与 `file://` URL；当前 `readFirstValidImage()` 优先读取 `.tiff` 会导致误把文件图标当图片贴出。需在识别到同时存在文件 URL 与图标 TIFF 时按预期分流处理。
  - **安全解码限制**：外部静态图片（PNG/JPG/JPEG/WebP/HEIC/TIFF/GIF 首帧）必须沿用像素预算、文件大小上限、符号链接检查与后台解码，不阻塞主线程。
  - **HTML / 富文本贴图**：评估支持有限安全的富文本渲染（禁止加载远程资源、禁止执行脚本、避免任意外部网络请求），仅保留基础排版与文本颜色。
- **验收标准**：
  - 超大尺寸、损坏文件、符号链接绕过均被拦截并给出轻量提示，不卡死主线程。
  - 访达复制图片文件时不会误将文件图标当作图片贴图；若支持 HTML 贴图，单元测试验证无网络请求与脚本执行风险。

### R8. 快捷保存、自动保存与多格式导出
- **现状与缺口**：[`ImageSaveService.swift`](../PinSnap/Services/ImageSaveService.swift) 仅支持弹出 `NSSavePanel` 保存 PNG；虽然已有 `save.lastDirectoryBookmark` 记住上次保存目录，但该 bookmark 是在 `NSSavePanel` 保存单文件后对父目录生成的。在 App Sandbox 下，`NSSavePanel` 仅授权选中的单文件而非父目录，无法用于无弹窗的静默写入新文件。
- **需求要点**：
  - **显式目录授权**：新增默认保存目录设置，必须通过 **`NSOpenPanel`（`canChooseDirectories = true`）** 由用户显式选择目录，并复用 entitlements 中已声明的 `com.apple.security.files.bookmarks.app-scope` 持久化目录级 security-scoped bookmark。
  - **静默快捷保存**：用户配置并授权默认保存目录后，提供无需弹窗的一键保存操作（未配置或授权失效时引导选择或回退到 `NSSavePanel`）。
  - **自动保存（可选，默认关闭）**：支持按规则在“复制/贴图”时同步落盘，并允许单次跳过。
  - **文件命名模板**：支持常用占位符（如 `{yyyy}`、`{MM}`、`{dd}`、`{HH}`、`{mm}`、`{ss}`、`{counter}`），对路径分隔符、控制字符与 `..` 做严格净化防止路径穿越。
  - **多格式导出**：在 PNG 之外支持 JPG（含质量调节）、HEIC / WebP（取决于系统 ImageIO 编码能力）。
- **验收标准**：
  - 命名模板解析为纯函数，覆盖非法字符、路径穿越拦截、重名冲突递增与空模板回退默认值。
  - 默认保存目录失效、被删除或权限丢失时给出明确提示并允许重新授权，不静默丢图。

### R9. 偏好设置窗口重构与开机自启
- **现状与缺口**：[`ShortcutSettingsWindowController.swift`](../PinSnap/Settings/ShortcutSettingsWindowController.swift) 当前为固定 `470×480` 不可滚动窗口，仅承载 5 个快捷键、忽略应用 Bundle ID 与“复制为文件对象”，高度已接近上限；同时尚未接入 `SMAppService` 登录项。
- **需求要点**：
  - **R9a 设置窗口重构（前置依赖）**：将设置窗口升级为轻量分栏/Tab 或可滚动原生 AppKit 布局（如：通用 / 截图 / 贴图 / 保存 / 快捷键 / 更新），为 R5、R8、R10、R16 的新增设置项提供承载空间。
  - **R9b 开机自启**：使用 macOS 14+ 原生 `SMAppService.mainApp` 实现开机自启开关，并正确反映系统设置中的真实状态（含 `.requiresApproval` 引导提示）。
- **验收标准**：
  - 不引入第三方登录项依赖；快捷键数量扩展后窗口布局不溢出、不截断。
  - 开机自启开关状态与系统实际注册状态同步，测试环境可注入 mock 服务验证各状态分支。

### R10. 全局热键扩展
- **现状与缺口**：[`ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) 当前定义 5 个全局热键：`capture`、`pin`、`captureLastRegionCopy`、`captureLastRegionPin`、`captureOCR`。
- **需求要点**：
  - 依赖 **R9a 设置窗口重构**完成后落地，随对应功能补充可选热键（**保持 `defaultShortcut == nil`**，避免占用用户现有快捷键，且与当前 `rawKeyCode < 0` 清除逻辑一致）：
    - 隐藏 / 显示全部贴图（随 R5）
    - 取消全部鼠标穿透
    - 重新打开最近关闭的贴图（随 R5）
    - 延时截图（随 R16）
    - 打开白板贴图（随 R13）
  - 继续复用现有冲突检测、录制时挂起全局热键及失败回滚机制。
- **验收标准**：
  - 新增热键与旧版 `UserDefaults` 存储兼容，升级不丢失已有配置。
  - 冲突检测与回滚单元测试覆盖新动作。

### R16. 延时截图（倒计时触发）
- **现状与缺口**：当前仅支持立即截屏，截取右键菜单、悬停提示（Hover Tooltip）或系统弹出层时不便操作。
- **需求要点**：
  - 支持从菜单栏或可选全局热键触发倒计时截图（预设 3 秒 / 5 秒，或可在设置中自定义秒数）。
  - 倒计时期间展示轻量非模态浮层提示（忽略鼠标事件、不抢焦点，且截屏时排除该浮层窗口），支持 `Esc` 或菜单项随时取消。
  - 已有活动截图/滚动截图会话时拒绝叠加触发，遵循现有单会话并发约束。
- **验收标准**：
  - 倒计时状态机与取消/重入保护具备独立单元测试（不依赖固定 `sleep`）。
  - 截屏画面不包含倒计时提示浮层。

### R11. 跨屏单次框选
- **现状与缺口**：[`CaptureSession.swift`](../PinSnap/Capture/CaptureSession.swift) 基于鼠标所在的单一显示器创建全屏遮罩，无法在一次拖拽中跨越两块显示器。
- **需求要点**：
  - 为所有显示器协同建立截图遮罩与选区坐标系，支持跨屏拖拽并正确拼接不同屏幕的图像。
  - 正确处理混合 DPI（如 Retina 内屏 + 非 Retina 外屏）、非对齐排列与负坐标原点。
  - 评估多屏同时截帧的内存峰值与取消释放路径，并在真机多屏清单中明确手动验证项。
- **验收标准**：
  - 纯坐标映射与跨屏裁剪拼接函数具备完备单元测试（含混合缩放与负偏移布局）。
  - 取消或完成后所有屏幕的遮罩窗口一次性释放。

---

## 5. P2：生态与进阶能力

### R12. CLI 命令行控制
- **现状与缺口**：应用不支持通过命令行参数或外部脚本触发截图、贴图或指定区域捕获。
- **沙盒 IPC 边界**：
  - 在 App Sandbox 下，`DistributedNotificationCenter` 会丢弃跨进程 `userInfo` 且无法返回同步退出码；`/tmp` 等公共路径下的 Unix Domain Socket 也会受沙盒访问限制。
  - 因此需先明确 CLI 定位并分层设计：
    - **轻量单向触发**：通过严格校验参数的自定义 URL Scheme 触发截图、贴图剪贴板、显隐贴图或打开白板（拒绝任意外部写盘路径参数，防止路径穿越与越权写入）。
    - **若需同步退出码 / 返回结果**：需评估基于 App Group 共享容器的受限同用户本地通信通道（涉及新增 entitlement 与安全审计）。
- **验收标准**：
  - 明确参数校验、越权拒绝、错误码与超时行为；无命令行请求时常驻内存与启动速度不受影响。

### R13. 白板贴图
- **现状与缺口**：暂无创建纯色空白贴图窗口并在其上直接绘制/标注的能力。
- **需求要点**：
  - 支持创建自定义底色与默认尺寸的白板贴图，复用 **R4b** 的贴图二次标注能力与浮动工具栏。
  - 可作为临时草稿板、屏幕演示写字板使用，支持清空、复制、保存 PNG。

### R14. 多语言本地化
- **现状与缺口**：历史版本中菜单、工具栏提示、弹窗及设置界面文案曾硬编码为简体中文。
- **需求要点**：
  - 迁移为 String Catalog（`.xcstrings`）或标准 `.strings`，优先支持简体中文（`zh-Hans`）与英文（`en`）。
  - 与 [`README.md`](../README.md) / [`README.zh-CN.md`](../README.zh-CN.md) 的双语定位保持一致。
- **M3 落地范围**：已提供 `zh-Hans.lproj` / `en.lproj` 标准 `.strings` 与应用内语言偏好切换，覆盖菜单栏、贴图右键菜单、设置窗口、截图工具栏与提示、权限/错误弹窗、保存面板、滚动长截图面板、更新提示与安装错误、剪贴板/OCR/条码状态提示等全部用户可见文案；源码不再保留内联中文 fallback 或硬编码中文字符串，并由单元测试门禁校验 key 完整性、占位符一致性与禁止硬编码中文。

### R15. 开发者签名与公证
- **现状与缺口**：当前发行产物为 ad hoc 签名、未公证；用户手动下载压缩包会被 Gatekeeper 拦截，升级后屏幕录制权限也更容易失效。
- **需求要点**：
  - 具备 Apple Developer 账号后，在发布流水线中可选启用 Developer ID 签名、公证与 stapling，保持本地开发仍默认 ad hoc 签名免账号运行。
  - **必须同步改造三条现有强校验链路**：
    1. [`Scripts/package-release.sh`](../Scripts/package-release.sh) 当前硬编码仅接受 ad hoc 签名；
    2. [`Scripts/install-latest.sh`](../Scripts/install-latest.sh) 当前硬编码仅接受 ad hoc 签名包；
    3. [`PinSnap/Update/UpdateBundleVerifier.swift`](../PinSnap/Update/UpdateBundleVerifier.swift) 当前仅验证签名有效，未校验签名身份连续性（Team ID / designated requirement）。
  - 同步更新对应发布/安装边界测试，并明确从 ad hoc 版本升级到 Developer ID 版本的平滑过渡与校验策略。
  - 注意：日常开发与 CI 不以付费账号为前提。

---

## 6. 建议推进路线

1. **M1（打磨日常高频手顺 + 关键可行性验证）**：
   - R3 取色器多格式与虚拟像素微调
   - R6 标注工具、Shift 约束、样式记忆与无冲突键盘扩缩选区
   - R4a 贴图水平/垂直翻转
   - R2 截图历史回放（裁剪图内存栈）
   - R1 沙盒下 `AXUIElement` 可行性 Spike（输出决策结论，不阻塞 M1 交付）
2. **M2（强化贴图、工作流与系统集成）**：
   - R9a 偏好设置窗口重构（前置解锁）
   - R5 贴图显隐 / 关闭全部 / 缩略图 / 阴影 / `⌘V` 替换 / 恢复最近关闭
   - R10 全局热键扩展
   - R4b 贴图二次标注（抽离独立浮动工具栏）
   - R16 延时截图
   - R8 显式目录授权的快捷保存、自动保存与多格式导出
   - R9b 开机自启（`SMAppService`）
   - R7 剪贴板/拖放外部图片与安全富文本贴图
   - R1（按 M1 Spike 结论决定落地方案或调整范围）
3. **M3（进阶与生态扩展）**：
   - R11 跨屏单次框选 → R13 白板贴图 → R14 多语言本地化 → R12 CLI 控制（遵循沙盒 IPC 边界）→ R15 开发者签名、公证与校验链路升级（条件具备时）。

## 7. 实施时的通用约束

- 遵循仓库既有工程约定：纯计算逻辑与 AppKit/系统服务分离，补充独立单元测试（不触发真实权限弹窗、不污染用户剪贴板、不使用固定 `sleep`）。
- 新增或改动权限、沙盒 entitlements、剪贴板读取、文件写入、IPC 或发布签名校验边界时，遵循最小权限原则并按 [`.agents/skills/security-and-hardening/SKILL.md`](../.agents/skills/security-and-hardening/SKILL.md) 检查。
- 无法在无头测试中验证的权限、窗口层级、多显示器与交互行为，交付时统一列入“需真机手动验证”。
