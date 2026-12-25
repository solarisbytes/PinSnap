# PinSnap 代码美化生成模块需求与架构设计文档（Code Snippet Beautifier）

> 说明：本文档记录 PinSnap「代码美化生成模块」的需求规格、已拍板交互/架构决策与分期实施计划，**不代表当前版本已实现**。PinSnap 启用了 macOS App Sandbox（[`PinSnap.entitlements`](../PinSnap/PinSnap.entitlements)），并遵循 Swift 6 严格并发、macOS 14.0+ 原生 AppKit 及零运行期第三方依赖约束（[`AGENTS.md`](../AGENTS.md)）。

## 1. 功能概述

在 PinSnap 中新增「代码美化生成」模块，将**纯文本代码**快速渲染为带有语法高亮、模拟 macOS 终端窗口边框与渐变/纯色/透明背景的高清分享图片，并无缝复用现有**复制到剪贴板、多格式保存与屏幕贴图（Pin）**管线。

### 与现有截图能力的关系

- **输入形态**：本模块面向**纯文本代码**（剪贴板复制、手动编辑或拖入源码文件），由 PinSnap 负责词法高亮与矢量重排渲染，而不是对屏幕上的代码截图套壳。
- **管线复用**：渲染产出的高清 `CGImage` 直接接入现有导出与贴图体系，贴图后可继续叠加 PinSnap 现有二次标注、缩放、透明度与鼠标穿透能力。

---

## 2. 已确认的核心决策

| 决策项 | 结论 | 说明 |
| :--- | :--- | :--- |
| **主触发路径** | **全局快捷键优先 + 文本贴图转美化** | 复制代码后按全局快捷键，直接打开代码卡片窗口并自动载入剪贴板内容即时渲染；同时提供菜单栏「新建代码卡片」与**文本/富文本贴图右键「美化为代码卡片…」**入口，**不做**后台静默轮询剪贴板弹悬浮条。 |
| **语法高亮方案** | **纯 Swift 零依赖词法高亮器** | 保持项目零运行期第三方依赖，不引入 Tree-sitter 或 WKWebView，确保冷启动快、体积极小、离线可用且可完全单元测试。 |
| **窗口交互布局** | **左右分栏** | 左侧为代码编辑与行级操作区，右侧为纯净实时预览画布与紧凑样式控制栏；编辑态光标/选区与预览画布彻底隔离。 |
| **渲染架构** | **模型与渲染解耦（CoreGraphics + CoreText）** | 导出不截 `NSTextView`，由纯数据模型经离线矢量渲染器生成 2x/3x `CGImage`，保证零光标残留、边缘锐利且无头可测。 |

---

## 3. 功能需求明细

### 3.1 入口与输入

| 功能点 | 需求描述 | 落地与交互细节 |
| :--- | :--- | :--- |
| **全局快捷键（主路径）** | 复制代码后一键唤醒并自动渲染 | 在 [`ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) 的 `HotKeyAction` 中新增动作（支持偏好设置自定义）；触发时若剪贴板存在有效纯文本则自动载入并立刻按上次样式渲染预览，若剪贴板非文本则打开空白编辑窗口。 |
| **菜单栏入口** | 方便发现与无快捷键触发 | 在 [`StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) 新增「新建代码卡片」菜单项（与「新建白板贴图」同级）；展开菜单时可按需检测剪贴板并在文案中提示从剪贴板载入。 |
| **文本贴图一键转美化** | 复用现有“剪贴板贴图”肌肉记忆 | 在 [`PinWindow+Menu.swift`](../PinSnap/Pin/PinWindow+Menu.swift) 的 `.text` 与 `.richText` 右键主菜单中新增「美化为代码卡片…」；点击后提取贴图纯文本（`plainText`）直接打开代码卡片窗口并即时渲染预览，原贴图默认保留不自动销毁，避免误操作丢失内容。 |
| **拖拽代码文件** | 拖入源码文件直接打开 | 扩展菜单栏拖放接收层 [`StatusBarOverlays.swift`](../PinSnap/App/StatusBarOverlays.swift)（图片文件继续走贴图，文本/源码文件分流至代码卡片窗口），同时支持直接拖放到代码卡片编辑窗口，自动填充文件名标题并按后缀选中语言。 |
| **代码编辑与标题** | 多行编辑与窗口标题自定义 | 左侧支持粘贴、多行编辑、标准 `⌘C / ⌘V / ⌘X / ⌘Z / ⌘A` 撤销与剪贴板操作；支持在顶部自定义窗口标题/文件名（如 `main.swift`），留空时自动隐藏标题文本。 |
| **自动化扩展（可选）** | URL Scheme 触发 | 预留 `pinsnap://code-card` 入口接入 [`AppDelegate+URLCommands.swift`](../PinSnap/App/AppDelegate+URLCommands.swift) 的 `URLCommandRouter`，便于 Raycast / 快捷指令联动。 |

### 3.2 语法高亮与主题

| 功能点 | 需求描述 | 落地与交互细节 |
| :--- | :--- | :--- |
| **多语言支持** | 自动识别与手动选择主流语言 | 纯 Swift 零依赖词法高亮器，首批覆盖：Swift、Python、JavaScript、TypeScript、Go、Rust、Bash / Shell、JSON、HTML、CSS、SQL、C / C++ / Java 及 Plain Text。 |
| **语言识别优先级** | 降低短片段误判率 | 采用三级策略：**① 文件名后缀匹配**（如 `.swift`、`.py`、`.ts`） > **② 启发式关键字/语法特征打分** > **③ 手动下拉切换（持久化记住上次语言偏好）**。 |
| **编辑器配色主题** | 内置 6~10 套经典深浅主题 | 覆盖深色与浅色模式，首批建议内置：Xcode Dark、Xcode Light、Dracula、One Dark、GitHub Dark、GitHub Light、Nord、Tokyo Night。每套主题定义统一的语义色槽（背景、前景色、注释、关键字、字符串、数字、类型、函数/属性、运算符、行号、高亮/Diff 底色）。 |

### 3.3 视觉样式与布局定制

| 功能点 | 需求描述 | 落地与交互细节 |
| :--- | :--- | :--- |
| **终端窗口外观** | macOS 终端窗壳风格 | 模拟 macOS 窗口标题栏（红/黄/绿三色圆点按钮，支持显示或简洁隐藏）、圆角、柔和多层投影，支持切换深/浅窗口底色或跟随当前语法主题自动匹配。 |
| **背景样式** | 渐变、纯色与透明背景 | 内置多组高颜值预设渐变背景（多方向线性渐变）、纯色背景（支持自定义色值）与透明背景（导出带 Alpha 通道的透明 PNG，预览区以棋盘格示意）。 |
| **布局与排版参数** | 实时调节画布与字体 | 支持调节：① 画布内边距 Padding（如 16 / 32 / 48 / 64pt 档位或滑块）；② 代码字号（11~24pt）；③ 等宽字体切换（通过 `NSFontManager` 枚举系统已安装的等宽字体，默认 `SF Mono` / `Menlo`）；④ 显示/隐藏行号开关；⑤ 卡片宽度策略（自适应最长行或预设宽度档位，超长行支持软折行且续行不显示行号）；⑥ Tab 展开宽度（2 / 4 空格）与固定行高（避免中英文/Emoji 混排导致行距抖动）。 |
| **样式偏好记忆** | 下次打开延续习惯 | 参照 [`WhiteboardFactory.swift`](../PinSnap/Pin/WhiteboardFactory.swift) 的 `WhiteboardPreferencesStore`，持久化记住主题、背景、Padding、字号、字体、行号开关、导出倍率等偏好。 |

### 3.4 行级强调（Phase 2 进阶）

| 功能点 | 需求描述 | 落地与交互细节 |
| :--- | :--- | :--- |
| **行聚焦与变暗（Dim）** | 突出核心代码行 | 支持在左侧编辑器行号槽（Gutter）点选或框选代码行，一键设置「高亮强调」；开启「其余行变暗（Dim）」时，降低未聚焦行不透明度以突出重点。 |
| **高斯模糊打码（Blur）** | 隐藏敏感信息 | 对选中行应用**真实像素级高斯模糊**（CoreImage `CIGaussianBlur` 局部渲染并严格裁切边界，防止模糊像素污染相邻行），用于隐藏 API Key、内网域名或账号密码，严禁仅叠半透明遮罩敷衍。 |
| **Git Diff 标记** | 新增/删除行着色 | 支持为指定行设置绿色（新增 `+`）或红色（删除 `-`）整行底色与行号槽标记；支持**自动识别粘贴的 `git diff` 文本**（按行首 `+` / `-` 转换为 Diff 标记并可选隐藏前导符号）。 |
| **编辑联动不漂移** | 增删行时标记同步 | 行级标记模型需监听文本行增删变化，插入/删除换行时自动平移后续行索引，避免修改代码后高亮/模糊/Diff 错位。 |

### 3.5 导出与现有管线复用

| 功能点 | 需求描述 | 落地与交互细节 |
| :--- | :--- | :--- |
| **高清无损渲染** | 输出 2x / 3x 高分 PNG | 由离线渲染器按指定倍率（默认 2x，可选 3x）直接生成 sRGB `CGImage`，确保无输入光标、无选区高亮、无滚动条残留，边缘与圆角投影锐利。 |
| **复制到剪贴板** | 复用复制能力 | 接入 [`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift) 的 `writeImage(_:pointSize:)`，兼容现有“复制为文件对象”开关与临时文件清理机制。 |
| **保存 / 快速保存** | 复用多格式导出 | 接入 [`ImageSaveService.swift`](../PinSnap/Services/ImageSaveService.swift) 的 `saveImageWithPanelAsync` 与 `quickSaveAsync`（默认 PNG 无损，保留已有命名模板与授权目录静默保存）。 |
| **屏幕贴图（Pin）** | 复用贴图与二次标注 | 接入 [`PinManager.swift`](../PinSnap/Pin/PinManager.swift) 的 `addPin(image:frame:hasBakedShadow:)`：当卡片含背景/投影时传 `hasBakedShadow: true` 避免叠加双层系统阴影；透明背景无外扩投影时按需恢复系统投影。 |

---

## 4. 架构设计与模块规划

为符合 PinSnap「纯逻辑与 AppKit/系统服务解耦」的工程约定，建议新增独立目录 `PinSnap/CodeCard/`（新增文件后需运行 `./Scripts/generate-project.sh` 重新生成工程）：

```text
PinSnap/CodeCard/
├── CodeCardDocument.swift          # 纯数据模型：源码、标题、语言、样式配置、行级标注状态
├── CodeCardPreferencesStore.swift  # UserDefaults 偏好持久化与边界归一化
├── CodeCardTheme.swift             # 配色主题与预设渐变/纯色背景定义（Sendable 纯值类型）
├── CodeSyntaxHighlighter.swift     # 零依赖纯 Swift 词法高亮器 + 文件名/启发式语言识别
├── CodeCardLayout.swift            # 纯排版度量：Tab 展开、软折行、行号宽度、画布与投影外扩尺寸计算
├── CodeCardRenderer.swift          # CoreGraphics + CoreText（+ Phase 2 CoreImage Blur）离线渲染器
├── CodeCardPreviewView.swift       # 右侧纯净实时预览画布（直接呈现渲染结果 + 棋盘格底纹）
├── CodeCardEditorView.swift        # 左侧代码编辑器 + 行号槽（Phase 2 承载行级标记点击）
└── CodeCardWindowController.swift  # 左右分栏主窗口、样式工具栏、导出动作与 .accessory 焦点管理
```

### 现有代码集成点

1. **快捷键与设置**：[`PinSnap/Settings/ShortcutStore.swift`](../PinSnap/Settings/ShortcutStore.swift) 新增 `HotKeyAction.openCodeCard`，并在偏好设置快捷键列表自动暴露录制项。
2. **菜单栏、拖放分流与贴图右键**：[`PinSnap/App/StatusBarController.swift`](../PinSnap/App/StatusBarController.swift) 增加「新建代码卡片」菜单项；[`PinSnap/Pin/PinWindow+Menu.swift`](../PinSnap/Pin/PinWindow+Menu.swift) 与 [`PinSnap/Pin/PinManager.swift`](../PinSnap/Pin/PinManager.swift) 为 `.text` / `.richText` 贴图新增「美化为代码卡片…」回调；[`PinSnap/App/AppDelegate.swift`](../PinSnap/App/AppDelegate.swift) / [`PinSnap/App/AppDelegate+URLCommands.swift`](../PinSnap/App/AppDelegate+URLCommands.swift) 接入快捷键、贴图转美化回调、拖放文件类型分流与退出清理。
3. **本地化**：同步补充 [`PinSnap/Resources/zh-Hans.lproj/Localizable.strings`](../PinSnap/Resources/zh-Hans.lproj/Localizable.strings) 与 [`PinSnap/Resources/en.lproj/Localizable.strings`](../PinSnap/Resources/en.lproj/Localizable.strings)。

### `.accessory` 菜单栏应用窗口焦点策略

- PinSnap 运行在 `NSApp.setActivationPolicy(.accessory)` 下，代码卡片窗口打开时需调用 `NSApp.activate()` 并确保窗口可成为 `keyWindow`。
- 需显式处理标准编辑快捷键（`⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⇧⌘Z`）以及卡片导出快捷键（如 `⌘↩` 复制图像、`⌘S` 保存、`⇧⌘P` 贴图），并在焦点位于代码编辑器内时避免与全局或单键热键冲突。

---

## 5. 非功能性需求、安全边界与资源上限

1. **实时预览性能**
   - 切换主题、背景、Padding、字号或行号时无感知延迟实时刷新。
   - 高频打字时对词法高亮与预览重绘做轻量合并（如 16~50ms 防抖或后台计算 + 主线程回显 + generation 取消过期任务），避免主线程卡顿。
2. **渲染纯净度**
   - 预览画布与最终导出统一走 `CodeCardRenderer`，导出图像绝不包含输入光标、焦点边框、选中底色或滚动条。
3. **沙盒与外部文件安全（遵循 [`security-and-hardening`](../.agents/skills/security-and-hardening/SKILL.md)）**
   - 拖入代码文件时严格校验：`startAccessingSecurityScopedResource()` 配对释放、拒绝符号链接逃逸与二进制文件、限制单文件体积上限（建议 `<= 256 KB`），仅接受 UTF-8 等安全文本解码。
   - 不新增额外 sandbox entitlement（继续使用现有 `com.apple.security.files.user-selected.read-write`）。
4. **防 OOM 渲染边界**
   - 限制最大渲染行数（如默认截断/提示上限 200 行）、最大单行展开字符数（如 500 字符）与导出位图最大像素尺寸（如长边 `<= 8192 px`、总像素上限对齐 [`PasteboardService.swift`](../PinSnap/Services/PasteboardService.swift)），防止粘贴超大文本撑爆内存。
5. **隐私保护**
   - 不在后台轮询剪贴板；仅在用户主动触发快捷键或菜单操作时读取剪贴板。
   - `OSLog.Logger` 仅记录语言类型、行数、渲染耗时与错误码，**禁止记录源码正文或文件名中的敏感内容**。

---

## 6. 分期实施路线

### Phase 1（核心闭环 MVP）

- 全局快捷键触发（自动载入剪贴板代码并即时渲染）+ 菜单栏「新建代码卡片」入口 + **文本/富文本贴图右键「美化为代码卡片…」入口** + 拖拽源码文件打开。
- 左右分栏窗口（左侧源码/标题编辑 + 右侧实时卡片预览与紧凑样式调节栏）及 `.accessory` 焦点/编辑快捷键适配。
- 零依赖纯 Swift 词法高亮器（覆盖主流 10+ 语言）+ 后缀优先语言识别 + 6~8 套经典明暗主题。
- 终端窗口壳、预设渐变/纯色/透明背景、Padding / 字号 / 系统等宽字体 / 行号 / 卡片宽度 / 偏好持久化。
- CoreGraphics + CoreText 离线渲染器（2x/3x PNG），直连现有**复制、保存、快存与贴图**管线。
- 中英文本地化与纯逻辑单元测试覆盖。

### Phase 2（进阶行级强调与联动）

- 行级强调状态模型与编辑联动平移：高亮强调、其余行变暗（Dim）、真像素级高斯模糊（Blur）、Git Diff（`+`/`-`）标记。
- 自动识别粘贴的 `git diff` / patch 文本并一键转为 Diff 标记。
- 可选扩展：`pinsnap://code-card` URL 命令与“按上次样式一键静默渲染并复制”快捷动作。

---

## 7. 验收与测试策略

### 自动化单元测试（无头、确定性）

- **词法高亮与语言识别**：覆盖各支持语言的关键字、单/多行注释、转义字符串、数字字面量、嵌套/边界输入，以及后缀识别与启发式回退。
- **布局与边界保护**：覆盖 Tab 展开、软折行、行号宽度、中英文混排高度、空文本、超长单行、超多行截断与最大像素保护。
- **离线渲染输出**：验证 2x / 3x 输出像素尺寸精确匹配、透明背景保留 Alpha 通道、深/浅主题背景采样正确、Phase 2 模糊行像素发生真实模糊且不越界影响邻行。
- **行级标记联动（Phase 2）**：验证在标记行前后插入/删除换行时，高亮/模糊/Diff 行索引同步平移且删除目标行时正确清理。
- **外部文件读取边界**：验证超体积文件、二进制文件与非法路径被安全拒绝，不污染剪贴板或触发权限弹窗。

### 需真机手动验证项

- `.accessory` 模式下全局快捷键从任意前台 App（Xcode、VS Code、Safari、终端）复制代码后一键唤起窗口、自动载入并立即渲染的响应手感。
- 纯文本 / 富文本贴图右键点击「美化为代码卡片…」是否正确带入纯文本渲染且保留原贴图。
- 代码编辑区 `⌘C / ⌘V / ⌘X / ⌘Z / ⌘A` 与中文输入法组合态（IME）交互是否正常，以及不与全局热键冲突。
- 拖拽源码文件至菜单栏图标和窗口的沙盒授权与分流表现。
- Retina 与非 Retina 多显示器下的预览清晰度、2x/3x 导出边缘锐利度，以及贴图后 `hasBakedShadow` 阴影表现与二次标注叠加效果。
