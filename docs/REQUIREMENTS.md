# PinSnap 产品需求与工程技术规范（修订版）

> 文档状态：已按技术审核结论修订，可直接作为开发依据  
> 目标平台：macOS 14.0（Sonoma）及以上  
> 开发语言：Swift 5.9+

## 1. 产品目标与范围

PinSnap 是一款参考 Snipaste 核心体验的轻量级原生 Mac 截图与贴图工具。核心闭环为：

**呼出截图 → 框选区域 → 复制 / 贴图 → 对贴图进行拖动、缩放、旋转、调透明度与鼠标穿透。**

产品原则：

- 原生 AppKit 优先，保证窗口层级、全局快捷键、鼠标事件和多屏位置准确可控；设置等普通表单界面可局部使用 SwiftUI。
- 离线优先：截图、标注、OCR 均在本地完成，不上传图像、文本或剪贴板内容。
- 轻量稳定：空闲时仅保留菜单栏状态和必要全局热键，不运行持续屏幕采集流。
- 渐进迭代：严格按阶段 1 → 2 → 3 → 4 验收，未通过 Retina 与多屏测试不得进入下一阶段。
- 首版不做账号、云同步、插件系统、滚动截图、录屏和复杂 AI 功能。

## 2. 技术选型与工程约束

| 模块 | 选型 | 约束 |
| --- | --- | --- |
| 应用形态 | AppKit 生命周期 + `NSApplicationDelegate` | `LSUIElement = true`，并设置 `NSApp.setActivationPolicy(.accessory)`，不显示 Dock 图标 |
| 菜单栏 | `NSStatusItem` + `NSMenu` | AppDelegate 必须强引用持有 status item，避免图标被释放 |
| 普通设置页 | 优先 AppKit；复杂表单可嵌入 SwiftUI | 不为设置页引入额外 UI 框架 |
| 截图 | ScreenCaptureKit：`SCShareableContent` + `SCScreenshotManager` | 单帧异步截图，不使用已弃用的 `CGWindowListCreateImage` 作为主路径，不做持续流式采集 |
| 全局快捷键 | Carbon `RegisterEventHotKey` | 默认 F1 截图、F3 贴图，支持用户修改；不使用 CGEventTap 注册普通快捷键 |
| 截图会话内按键 | 当前 key window 的 `keyDown` / `performKeyEquivalent` | Esc、Enter、方向键、C 等只作用于当前会话，避免全局键盘监听 |
| 贴图窗口 | 自定义 borderless `NSWindow` / `NSPanel` | 必须正确实现 key window 行为、拖动、双击、滚轮和右键菜单 |
| 图像处理 | CoreGraphics / ImageIO / CoreImage | 复制、贴图和保存共用统一渲染结果；注意色彩空间与输出 extent |
| OCR | Vision `VNRecognizeTextRequest` | 离线识别，后台执行，结果回主线程更新 UI |
| 窗口吸附 | `CGWindowListCopyWindowInfo` | 仅做窗口级吸附，并做坐标转换和窗口过滤 |
| 撤销 | 会话级 `UndoManager` + 命令/快照模型 | 标注撤销不污染其他会话 |

### 2.1 签名、沙盒与权限

- 启用 App Sandbox，并配置用户选择文件读写能力；通过 `NSSavePanel` 选择保存位置。
- 若需重启应用后继续静默写入用户上次目录，必须保存并恢复 security-scoped bookmark；否则仅记录非持久授权范围内的默认目录，不承诺跨启动任意路径写入。
- 全局 Carbon 热键和本应用窗口内的鼠标键盘事件不要求辅助功能权限；不得为了普通热键额外请求 Accessibility 权限。
- 屏幕录制权限：
  - 截图前使用 `CGPreflightScreenCaptureAccess()` 检查。
  - 未授权时调用 `CGRequestScreenCaptureAccess()`，并在菜单栏提供清晰的授权引导、打开系统设置按钮和“重新检查权限”入口。
  - 跳转系统设置失败时，提示用户手动前往“系统设置 → 隐私与安全性 → 屏幕与系统音频录制”（系统版本措辞略有差异）。
  - 授权后系统可能要求重启应用；权限未生效时给出可理解提示，不循环弹窗。
- 菜单栏始终提供：截图、剪贴板贴图、取消所有鼠标穿透、快捷键设置、权限状态/重新授权、退出。

### 2.2 全局快捷键规则

- 默认 F1 截图、F3 贴图。macOS 键盘可能要求配合 Fn，首次设置页或菜单中提示用户可改键。
- 快捷键设置需处理注册失败和冲突，并持久化；修改后立即重新注册，不残留旧热键。
- 截图会话中 F3 将当前有效选区贴图并结束会话；非截图状态下 F3 将剪贴板内容贴图。
- 非截图状态下按 F1 不得叠加多个截图会话；若已有截图会话，再次按 F1 将现有截图窗口置前（或忽略），默认采用“忽略重复触发”。

## 3. 不可违反的坐标与 Retina 规范

这是项目最高优先级的底层约束。所有相关转换集中在一个坐标转换模块中，禁止在各 View/Window 内散落手算公式。

### 3.1 坐标空间

必须明确区分：

1. **AppKit 全局 point 坐标**：`NSScreen.frame`、`NSWindow.frame` 使用，原点在主屏左下角，y 向上。
2. **Quartz 全局坐标**：`CGWindow` bounds 等接口使用，原点在主屏左上角，y 向下。
3. **屏幕局部 point 坐标**：相对于某个 `NSScreen.frame`。
4. **截图像素坐标**：`CGImage` 的像素坐标，原点在左上，单位 pixel。

Quartz 与 AppKit 全局矩形转换（主屏 frame 记为 `primary`）：

```text
appKit.maxY = primary.maxY - quartz.origin.y
quartz.origin.y = primary.maxY - appKit.maxY
x 坐标保持不变
```

以屏幕局部左上为基准转换窗口选区到图像时：

```text
localMinX = appKitRect.minX - screenFrame.minX
topOffsetY = screenFrame.maxY - appKitRect.maxY

pixelX = localMinX × scaleX
pixelY = topOffsetY × scaleY
```

其中 `scaleX = imagePixelWidth / screenFrame.width`、`scaleY = imagePixelHeight / screenFrame.height`。默认整屏截图下二者应等于 `backingScaleFactor`，但代码不得盲信固定 2.0。裁剪前对像素矩形做整数像素对齐并 clamp 到图像边界。

### 3.2 尺寸与贴图位置规则

- 选区尺寸标签显示**截图像素值**，格式为 `宽 × 高 px`。
- 方向键每次移动 **1 个截图像素**（换算为 AppKit point 后移动），Shift + 方向键移动 10 个截图像素。
- 在屏幕 S 上截取的选区生成贴图时，贴图初始 AppKit frame 直接等于该选区的 AppKit point 矩形，确保位置与视觉大小完全重合；不得把像素尺寸直接赋给窗口 point 尺寸。
- 剪贴板图像没有原始屏幕 point 尺寸时，按当前鼠标所在屏幕 scale 换算初始 point 尺寸，并限制最大初始尺寸不超过屏幕可视区域宽高的 80%，保持宽高比。
- 支持跨 scale 显示器拖动；拖动跨屏过程中不得突然按新屏幕 scale 重算窗口尺寸。缩放只改变用户设定的 point 尺寸，图像内容始终按宽高比绘制。

### 3.3 坐标测试基线

以下场景全部通过后才算坐标模块合格：

- 2x Retina 内建屏 + 1x 外接屏。
- 副屏位于主屏左侧、上方或下方，导致 `screen.frame.origin` 为负数。
- 在屏幕边缘框选、1～2 px 极小选区、跨 color space 的 P3 屏幕截图。
- 选区贴图后，贴图与原画面像素位置对齐，没有放大一倍、偏移半屏或上下翻转。

## 4. 核心数据模型与渲染架构

阶段 1 虽然不开放标注，也必须按以下分层，避免后期重写：

```text
CaptureSession
  ├─ sourceDisplay / NSScreen 映射
  ├─ 原始 CGImage
  ├─ captureScaleX / captureScaleY
  ├─ selectionRect（屏幕局部 AppKit point 坐标）
  └─ annotations: [Annotation]（阶段 3 启用，存原始截图局部 point 坐标）

PinItem
  ├─ PinContent：image / text / color
  ├─ 原始图像与旋转状态（避免每次旋转重复有损重采样）
  ├─ 窗口 frame、缩放比例、opacity、isMouseTransparent
  └─ 对应 NSWindow / PinView 引用（由 PinManager 统一管理生命周期）
```

统一导出链路：

```text
原始 CGImage + 选区 + 标注模型
        ↓ RenderEngine（CoreGraphics / CoreImage）
    选区 CGImage
        ├→ 系统剪贴板
        ├→ PinItem（图像贴图）
        └→ PNG 文件
```

要求：

- 复制、贴图和保存必须调用同一个 RenderEngine，保证标注、马赛克和裁剪范围一致。
- RenderEngine 根据输出像素尺寸渲染，矢量标注与文字清晰，不先低分辨率裁剪再任意放大。
- 所有截图会话、全局热键回调和窗口操作最终回到主线程更新 AppKit UI。
- 截图会话结束时统一清理 overlay window、局部 monitor、临时文本编辑器和标注撤销栈；已有 PinItem 不受影响。

## 5. 分阶段需求与验收标准

### 阶段 1：MVP 核心闭环（能截、能贴、能复制）

#### 5.1 后台常驻与托盘

- 启动后不显示 Dock 图标和常规主窗口，仅在菜单栏显示 SF Symbol 图标（如 `scissors` 或 `pin.fill`）。
- 菜单包含：截图（显示当前快捷键）、贴图（显示当前快捷键）、取消所有鼠标穿透、设置/快捷键、权限状态与授权引导、退出。
- 退出时注销 Carbon 热键并关闭全部会话窗口；贴图是否随退出关闭按普通 macOS 应用惯例处理（默认关闭，不承诺跨启动恢复贴图）。

#### 5.2 呼出截图与静态遮罩

严格顺序：

1. 检查屏幕录制权限，无权限则引导并中止本次截图。
2. 通过 `SCShareableContent` 找到鼠标所在 `NSScreen` 对应的 `SCDisplay`（用 display ID 匹配，不用数组下标）。
3. 调用 `SCScreenshotManager` **先截取完整静态画面**。
4. 截图成功后再创建覆盖该屏幕 frame 的 borderless 遮罩窗口并显示。
5. 绘制已截图像作为背景，叠加半透明黑色蒙层；当前选区区域绘制为无暗色遮罩的原图高亮区。

窗口要求：

- 自定义 `NSWindow` 子类，`canBecomeKey == true`、`canBecomeMain` 按需；显示后成为 key window，确保 Esc/Enter/方向键可靠。
- 截图窗口使用不会截入自身截图 UI 的生命周期；由于先截图后显示，本次遮罩不会进入原图。后续若截图前已有本应用 overlay，则通过 `excludingWindows` 排除本应用截图 UI；已有用户贴图默认保留在背景中。
- 遮罩只在鼠标所在屏幕创建；截图背景不得拉伸到非当前屏幕。
- 会话状态限制为单实例，连按 F1 不叠加窗口。

#### 5.3 框选与微调

- 鼠标左键拖拽创建选区；拖拽方向支持从任意角开始，最终规范化为标准 CGRect。
- 已有选区后：
  - 拖动选区内部：移动选区，不能超出当前屏幕。
  - 拖动四条边或四角 handle：调整大小，光标样式与 handle 对应。
  - 拖动选区外部空白处：放弃旧选区并开始新框选。
- 最小有效选区为 2×2 截图像素；选区不得越出当前屏幕。
- 实时在选区附近显示 `宽 × 高 px`；标签靠近屏幕边缘时自动调整位置，不超出可视区域。
- 方向键移动 1 截图像素，Shift + 方向键移动 10 截图像素。
- Esc 或鼠标右键单击取消截图并完整清理会话。
- 阶段 1 仅支持当前单屏内选区，不支持跨屏拖拽；阶段 2 完成后贴图本身必须支持跨屏拖动。

#### 5.4 完成复制与一键贴图

- Enter：将有效选区图像写入 `NSPasteboard` 并退出截图模式。
  - 没有有效选区时不退出，显示轻量提示“请先选择截图区域”（不强行默认全屏）。
  - 剪贴板写入带正确像素及 point 尺寸信息的图像，确保常见应用粘贴尺寸正常。
- 双击选区内部：与 Enter 相同，完成复制并退出。
- F3 或阶段内简单“贴图”按钮（若在阶段 1 实现按钮，位置不遮挡选区）：用当前有效选区生成 `PinItem` 并退出截图模式。
- 贴图初始窗口 frame 与原选区在屏幕上的 point frame 完全一致，层级先使用 `.floating`，并保持置顶。

**阶段 1 验收清单**

- 无权限、拒绝权限、授权后重试三条路径均无卡死、无黑屏残留。
- 复制后贴到预览/浏览器，图像尺寸和色彩正确。
- 贴图出现在原位置且尺寸为 1:1 视觉重合，遮罩立即消失。
- 连按 Esc/右键/Enter/F3 不会留下透明全屏窗口；原有贴图不受新截图取消影响。
- 完成 3.3 节全部 Retina 与多屏测试。

### 阶段 2：贴图交互打磨与剪贴板贴图

#### 6.1 PinManager 与基础窗口操作

- `PinManager` 强引用管理全部贴图，支持查询、关闭、恢复交互；贴图关闭时从管理器移除并释放窗口。
- 自定义 borderless 窗口支持左键按住拖动跨显示器移动，不依赖系统标题栏。
- 双击贴图或当贴图为 key window 时按 Esc：关闭该贴图。
- 拖动和双击识别不得互相破坏：拖动超过系统拖动阈值后按移动处理，不触发关闭。
- 点击贴图可使其成为 key window 以响应局部快捷键；激活行为避免抢占用户正在使用的全屏应用。窗口 `collectionBehavior` 和 level 需在全屏 App、多 Space 下真机测试。
- 默认置顶 level 为 `.floating`；如实测被普通窗口或全屏场景遮挡，再评估更高 level，不直接使用 `.screenSaver` 作为默认方案。

#### 6.2 缩放与旋转

- 滚轮上下滚动：围绕鼠标指针对应的图像内容点无级缩放，使缩放前后鼠标指向的图像位置尽量不移动。
- 缩放范围：10%～1000%；超出边界时停止变化。倍率提示如 `120%` 在贴图附近短暂显示（约 0.8 秒后消失），且不单独成为可截图残留窗口。
- 同时考虑触控板较小、高频的 scroll delta 做平滑处理，不得只适配鼠标离散步进。
- 快捷键（贴图为 key window 时）：
  - `1`：逆时针旋转 90°。
  - `2`：顺时针旋转 90°。
- 旋转后保持贴图视觉中心不变；90°/270° 时窗口宽高交换。原始图像保留，输出时根据方向矩阵生成，避免多次重采样。

#### 6.3 透明度与鼠标穿透

- `Ctrl + 滚轮` 调整窗口整体透明度（10%～100%），步进平滑并显示短暂百分比提示。
- 由于 Ctrl + 滚轮可能被 macOS“使用滚动手势缩放”辅助功能拦截，右键菜单和/或贴图局部快捷键必须提供等效透明度增减入口。
- 右键菜单至少包含：复制图像、保存 PNG、调整/重置透明度、鼠标穿透开关（穿透前可进入）、OCR（阶段 4 启用）、关闭贴图。
- 开启鼠标穿透：
  - 设置 `window.ignoresMouseEvents = true`。
  - 贴图仍保持原层级、位置、透明度和可见性，鼠标事件直接落到底层应用。
  - 穿透后贴图自身右键菜单和快捷键不可用，因此菜单栏“取消所有穿透”必须始终可用，将本应用全部贴图恢复为 `ignoresMouseEvents = false`。
  - 提供“取消所有穿透”反馈（如短暂提示或菜单状态更新），操作幂等。

#### 6.4 剪贴板直接贴图（F3）

非截图状态按 F3，按以下优先级读取并渲染：

1. 图像（NSImage / PNG / TIFF 等有效图像数据）→ 图像贴图。
2. 合法颜色代码纯文本 → 色卡贴图。
3. 普通纯文本 → 文本卡片贴图。
4. 无支持内容 → 菜单栏短暂提示，不创建空窗口。

具体规则：

- 颜色支持 `#RGB`、`#RRGGBB`（可选支持 `#RRGGBBAA`），解析失败按普通文本处理；色卡默认约 240×160 pt，并显示颜色 HEX 文本，文本颜色根据背景亮度自动选黑/白保证对比度。
- 文本卡片最大宽度 480 pt，自动换行；最大高度不超过当前屏幕可视高度 70%，超长内容在卡片内滚动，不截断原始文本数据。
- 初始位置默认放在鼠标所在屏幕中心附近并做级联偏移，避免连续 F3 完全重叠；尺寸遵守 3.2 节上限。
- 复制来自贴图的图像时写图像数据；文本卡片提供“复制文本”而非把渲染后的卡片文字当图片是唯一选择（可在菜单同时提供复制图像/复制文本，按内容类型默认处理）。

**阶段 2 验收清单**

- 连续创建 10+ 贴图、跨屏拖动、关闭、穿透与一键恢复均无泄漏或失控窗口。
- 在 1x/2x 屏幕间拖动贴图视觉尺寸稳定，围绕光标缩放无跳点。
- 旋转四次回到初始画面且画质无累积劣化。
- 系统开启 Ctrl+滚轮缩放时，仍能通过替代入口调整透明度。
- F3 对图片、颜色、普通文字、空剪贴板四类输入结果符合优先级。

### 阶段 3：截图标注工具栏与取色器

#### 7.1 浮动工具栏

- 完成有效框选后，在选区下方显示紧凑工具栏；下方空间不足时放到选区上方，始终 clamp 在当前屏幕可视区域内。
- 工具栏不遮挡选区关键内容，鼠标移入选区外工具栏不会误触发“重新框选”。
- 工具按钮至少包含：选择/移动、矩形、椭圆、直线/箭头、画笔、文字、马赛克/模糊、撤销、重做、取色提示、取消、贴图、复制完成。
- 颜色与字号控件仅在对应工具激活时可用；工具栏按钮事件不能误退出截图会话。

#### 7.2 标注模型与撤销

- 支持：矩形框、椭圆框、直线/箭头、自由画笔、文字输入、马赛克或高斯模糊遮挡。
- 标注统一存储在**原始截图局部 point 坐标系**中的模型对象（类型、路径/rect、颜色、线宽、字号、文字内容、遮挡区域等），绑定截图内容而非绑定浮动选区，也不提前永久画进原图。
- 移动或调整选区只改变导出范围，不改变标注在截图内容上的位置；导出时由 RenderEngine 自动裁剪到当前选区。重画选区同样保留标注，用户可通过撤销或“清空标注”移除。
- 支持 `Cmd + Z` 撤销、`Shift + Cmd + Z` 重做，撤销栈仅属于当前 CaptureSession。
- 自由画笔结束、图形拖拽结束、文字提交、马赛克区域提交各记为一个撤销单元，拖动过程中的中间态不刷爆撤销栈。

#### 7.3 文字输入与按键冲突

- 文字输入使用真正的 AppKit 文本控件嵌入 overlay，支持中/英文输入法候选窗，不用自绘字符串替代输入法。
- 编辑中：
  - Enter（未按修饰键）提交当前文字；如需换行，使用 `Option + Enter` 或明确的多行控件规则（首版采用**单行文字标注**，避免多行歧义）。
  - Esc 优先取消/结束当前文字编辑，不直接退出整个截图会话；没有文字编辑时 Esc 才取消截图。
  - `Cmd+Z` 优先交给文本编辑撤销；非文本编辑态才撤销标注。
- 文字未提交或提交失败时不执行截图复制；点击工具栏/按 Enter 前明确结束 first responder 并提交模型。

#### 7.4 马赛克 / 高斯模糊

- 用户拖拽一个或多个遮挡区域；可删除或撤销最近一次区域。
- `CIPixellate` 或 `CIGaussianBlur` 处理时使用原图像素分辨率计算半径/块大小，并乘对应 scale；模糊后必须将输出裁剪回输入 extent，防止边缘扩大或透明边。
- 预览与最终导出共用同一 CoreImage/RenderEngine 参数，避免预览打码但复制后清晰。
- 打码区域属于敏感信息遮挡：导出结果必须是已合成像素，不得把可关闭的覆盖层窗口当打码。

#### 7.5 智能取色放大镜

- 非文本编辑态、非手柄拖拽态移动鼠标时，在光标旁显示局部像素放大镜（可随配置关闭）；放大图像用最近邻采样，保证像素格清晰。
- 显示准星、放大的局部网格、当前像素 HEX 与 RGB。
- 色值先从截图像素转换到统一 sRGB 色彩空间再格式化，避免 Display P3 下数值不一致；HEX 格式默认 `#RRGGBB`。
- 按不带修饰键的 `C`（且不在文字输入状态）：复制 HEX 色值到剪贴板并退出截图模式。`Cmd+C` 不作为取色快捷键，保留系统语义。
- 放大镜靠近屏幕右/下边缘时自动翻转到光标另一侧，窗口本身忽略鼠标事件，不抢焦点、不被导出。

**阶段 3 验收清单**

- 标注在移动/调整选区后仍绑定原截图位置；复制、贴图、保存三种出口渲染结果一致。
- 连续添加、移动、删除和撤销各类标注后 `Cmd+Z` 行为稳定。
- 中文输入法候选、Enter 提交、Esc 分级退出和 Cmd+Z 作用域正确。
- 打码边缘无原图泄漏，Retina 下预览与导出模糊强度一致。
- P3 屏幕取色 HEX 与实际 sRGB 显示颜色一致，C 与 Cmd+C 不混淆。

### 阶段 4：原生高阶能力

#### 8.1 Vision 离线 OCR

入口：

- 截图工具栏“识别文字”（阶段 4 起显示）：识别当前有效选区并复制结果，或显示结果预览后由用户确认复制（默认直接复制并给出识别完成提示）。
- 图像贴图右键“识别文字”：识别该贴图当前完整原始图像（按当前旋转方向渲染后识别，保证文字方向一致），复制结果。

实现要求：

- 使用 `VNRecognizeTextRequest`，`recognitionLevel = .accurate`，开启语言校正；配置 `zh-Hans`、`en-US` 等前通过设备支持的语言列表校验，不支持的语言自动回退。
- 在后台队列执行 `VNImageRequestHandler`，主线程显示 loading 状态并接收结果；同一张图重复识别可做内存级短时缓存。
- 结果按观察到的文本块阅读顺序合并为文本并写剪贴板；无文字或识别失败给出非阻塞提示，不把空字符串覆盖用户原剪贴板（成功且有结果才覆盖）。
- 贴图文字卡片无需再走 OCR，直接提供复制原文本。

#### 8.2 窗口自动吸附（可选开关）

- 默认关闭或可通过设置开启；仅窗口级吸附，不做按钮级 UI 元素识别。
- 使用 `CGWindowListCopyWindowInfo`（`.optionOnScreenOnly`）获取窗口 `kCGWindowBounds`，从 Quartz 坐标转换到当前屏幕局部 AppKit point 坐标。
- 过滤：
  - 非普通 layer（只保留 `kCGWindowLayer == 0`）；
  - alpha 为 0、不可见、尺寸过小（如宽高任一小于 20 pt）；
  - 桌面、Dock、系统背景等不应作为业务窗口的目标（按 owner name / window name / layer 综合过滤）；
  - 本应用所有截图遮罩、工具栏、放大镜和贴图窗口。
- 鼠标悬停约 150～250ms 后显示吸附候选高亮边框；单击未拖拽时可将当前悬停窗口 bounds 作为选区，拖拽则进入手动框选。
- 多个重叠窗口按 WindowServer 返回的前后顺序选最上层候选；本应用窗口绝不可成为吸附目标。
- 吸附仅改变选区，不改变截图背景原图来源；Esc/右键取消规则保持不变。

#### 8.3 快捷保存 PNG（不含自动历史库）

- `Cmd+S`（非文本输入态）保存当前有效选区（包含标注）为 PNG；在贴图右键菜单也可保存图像贴图 PNG。
- 使用 `NSSavePanel` 让用户选择文件和确认覆盖，默认文件名建议 `PinSnap yyyy-MM-dd HH.mm.ss.png`。
- 默认目录使用上次成功保存目录；跨启动恢复目录访问权限时使用 security-scoped bookmark，恢复失败则回退默认目录并重新弹保存面板。
- 写入失败、用户取消、空间不足均不退出截图会话或关闭贴图，并给出错误提示；只有写入成功才关闭当前截图会话（贴图保存成功后贴图保持打开）。
- 本阶段**不做截图历史记录库**，不自动把截图写入磁盘，避免敏感内容留存和范围膨胀。

## 6. 状态机、线程与生命周期约束

### 6.1 截图会话状态机

```text
idle
  → capturing（选择 / 调整选区）
  → annotating（阶段 3 工具状态，仍属同一 CaptureSession）
  → textEditing（阶段 3 子状态）
  → exporting（同步/短暂渲染导出）
  → idle
```

- 全局状态只有 Idle 或 ActiveSession，ActiveSession 只能有一个实例。
- 状态退出必须经过统一 `finishSession(reason:)`（copy / pin / cancel / ocrCopy），保证窗口关闭、键盘焦点恢复、annotation undo 清理执行一次且幂等。
- 异步截图期间设置 `isCapturingTransition`，连续按 F1 忽略，避免权限弹窗或慢速截图导致并发会话。
- 文本编辑、导出渲染不能长时间阻塞主线程；但 AppKit 控件和窗口创建/销毁只能在主线程。

### 6.2 键盘事件优先级

当截图窗口为 key window 时：

1. 文本控件正在编辑且处理了当前按键 → 交给文本控件（Esc 等显式例外按 7.3 规则）。
2. 系统快捷键组合（如 `Cmd+Z`、`Cmd+Shift+Z`、`Cmd+S`）→ `performKeyEquivalent` / 菜单命令。
3. 不带修饰键的会话按键：Esc、Enter、方向键、C 等 → CaptureSession 处理。
4. 其余事件不吞掉，交给响应链。

不使用 `CGEventTap` 全局拦截键盘，避免密码输入风险、辅助功能权限和事件延迟。

## 7. 目录与模块建议（工程创建时遵循）

```text
PinSnap/
  App/
    AppDelegate.swift
    StatusBarController.swift
    HotKeyManager.swift
  Capture/
    CaptureSession.swift
    CaptureManager.swift
    ScreenCaptureService.swift
    CoordinateConverter.swift
    OverlayWindow.swift
    SelectionView.swift
    MagnifierView.swift          # 阶段 3
    ToolbarView.swift            # 阶段 3
  Annotation/
    AnnotationModel.swift        # 阶段 3 定义模型，阶段 1 可仅占位协议
    AnnotationRenderer.swift
    RenderEngine.swift
  Pin/
    PinManager.swift
    PinWindow.swift
    PinView.swift
    PinContent.swift
  Services/
    PasteboardService.swift
    PermissionService.swift
    OCRService.swift             # 阶段 4
    WindowSnappingService.swift  # 阶段 4
    ImageSaveService.swift       # 阶段 4
  Settings/
    SettingsView.swift           # 可用 SwiftUI
    ShortcutStore.swift
  Utilities/
    Geometry+PinSnap.swift
    ColorConversion.swift
```

纯几何计算（Quartz/AppKit 转换、rect 规范化、缩放围绕锚点、旋转中心保持、像素 crop 对齐）必须独立于 NSWindow，可写 XCTest 单元测试。渲染与权限之外的业务逻辑尽量可测试。

## 8. 非功能性要求

- 本地开发、测试和屏幕录制权限验证默认采用 ad hoc 签名（Sign to Run Locally），不要求 Apple Developer 账号、开发者证书或付费会员；对外分发签名仅在后续明确决定对外发布时再讨论。

- 性能：普通 Retina 单屏静态截图与 overlay 展示应尽量在 200ms 左右完成；所有耗时 API 异步化，主线程不做 PNG 大文件编码。
- 内存：关闭截图会话后释放全屏 `CGImage` 引用（若仍存在 Pin 则 Pin 持有裁剪后的图，不持有整屏原图，除非编辑会话需要）。Pin 不保留无关整屏截图。
- 稳定性：所有 window level、screen frame、backing scale 在窗口显示后及 `didChangeScreenParametersNotification` 时重新校验。
- 多屏参数变化：外接显示器断开时，将受影响贴图 frame clamp 回当前可见屏幕区域，避免窗口丢到不存在的坐标空间。
- 隐私：不写截图临时磁盘文件（系统框架必要临时机制除外）、不上传、不在日志中输出 OCR 文本、剪贴板文本或图像内容。
- UI 风格：SF Symbols 图标（如 `scissors`、`pin.fill`、`pencil`、`arrow.uturn.backward`），不依赖外部美术素材；控件具备 tooltip 和可理解的无障碍标签。
- 可恢复性：任何异常退出路径使用 `defer` / 统一清理函数移除 overlay；提供菜单项“取消当前截图”（若存在活动会话）。

## 9. 最终验收总表

每次迭代都必须在 Xcode 真机构建运行，并至少验证：

1. Retina 2x 与 1x 外接屏下截图裁剪边缘误差不超过 1 个截图像素，贴图初始位置 1:1 重合。
2. 鼠标所在屏幕在左/上负坐标位置时，截图、贴图、标注、保存位置仍正确。
3. 未授予屏幕录制权限、授予后未重启、拒绝授权、热键冲突均有明确反馈。
4. 遮罩退出后不存在看不见但拦截鼠标的残留窗口。
5. 连续复制、贴图、取消不覆盖用户无关剪贴板（只有用户明确执行复制动作时才写剪贴板）。
6. 全屏应用、多 Space、多个重叠窗口下，截图 overlay 可见且贴图层级符合预期；若系统安全限制导致无法覆盖某类窗口，给出文档说明而不是通过提高权限绕过。
7. 每个阶段完成后先通过本阶段验收清单，再开始下一阶段开发。
