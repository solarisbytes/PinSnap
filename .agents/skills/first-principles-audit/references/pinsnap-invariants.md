# PinSnap 审计不变量与高风险回归目录

本文件用于审计时快速加载 PinSnap 的核心不变量。发生冲突时遵循 `SKILL.md` 中的需求来源优先级，并指出契约漂移。

## 1. 应用、会话与资源生命周期

- 应用为菜单栏常驻 agent：`LSUIElement = true`，`NSApp.setActivationPolicy(.accessory)`，日常不显示 Dock 图标；`NSStatusItem` 由 AppDelegate 等长期对象强引用持有。唯一显式例外：用户主动弹出进程外 `NSSavePanel` 期间临时升为 `.regular` 并调用 `NSApp.activate()`，以规避 macOS 14+ agent 应用首次点击“保存”无响应，在保存/取消/异常退出时幂等恢复 `.accessory`。
- 同一时刻最多存在一个活动 CaptureSession。连续 F1、慢截图、权限弹窗期间重复触发不得叠加遮罩或并发写入共享会话状态。
- 所有结束原因（复制、贴图、取消、OCR 复制、失败退出）汇入统一且幂等的清理路径：遮罩/toolbar/放大镜窗口 orderOut 并释放，文本编辑与 session UndoManager 清理，异步任务取消，恢复必要的键盘焦点。
- 取消或退出截图会话绝不能关闭或修改用户已有的 PinItem；新截图会话只清理自己的资源。
- 关闭 Pin、结束会话或应用退出后，不得残留被闭包、全局 monitor、`Timer`、`Task` 或 Manager 强引用持有的窗口和整屏图像。
- AppKit 控件与窗口变更只在主线程/主 Actor 执行；异步截图或 OCR 完成后必须验证会话身份与未取消状态。

## 2. 截图、遮罩与权限边界

- 必须先 `SCScreenshotManager` 截取静态画面，成功后再创建/显示截图遮罩，防止把自身暗色遮罩或工具栏截进背景。
- 用 display ID 将鼠标所在 `NSScreen` 映射到 `SCDisplay`，不能用数组下标假定顺序一致。
- 单屏截图模式只在鼠标所在屏幕创建遮罩并 clamp 选区；已批准的 R11 跨屏单次框选在物理多屏下可为各屏建立协同遮罩并允许跨屏选区（任一分片失败须显式报错且不遗留遮罩，取消/保存面板期间须同时处理全部遮罩窗口）。贴图本身始终允许跨屏拖动。
- 遮罩 `canBecomeKey` 与显示激活行为必须保证 Esc、Enter、方向键可达；不可见/透明遮罩不得残留并拦截底层鼠标。
- 全局快捷键优先 Carbon `RegisterEventHotKey`，默认 F1/F3 可修改并注销；不为此申请 Accessibility 权限，不引入全局 `CGEventTap` 键盘拦截。
- 权限检查/请求使用 Screen Capture 对应 API。拒绝、未重启生效或截图抛错时不得显示空白遮罩或静默进入失败状态；授权引导需有“重新检查”路径。
- 本次截图 UI 不进入背景原图；已有用户贴图默认保留在背景中（除非最新已批准需求修改此规则）。

## 3. 坐标、Retina 与贴图几何

- 明确区分 AppKit 全局 point（左下原点）、Quartz（左上原点）、屏幕局部 point 和 `CGImage` pixel。
- AppKit → Quartz 竖直转换：`quartzY = primaryMaxY - appKitMaxY`；屏幕内顶偏移：`topOffsetY = screenFrame.maxY - appKitRect.maxY`。
- `scaleX = imagePixelWidth / screenFrame.width`、`scaleY = imagePixelHeight / screenFrame.height`，不硬编码 2.0；像素 crop 对齐整数并 clamp 到图像边界。
- 选区尺寸 UI 显示像素；方向键移动 1 截图像素，Shift + 方向键移动 10 截图像素。
- 屏幕 S 上选区生成贴图的初始 AppKit frame 直接等于选区的 point frame；禁止把像素宽高赋给窗口 point 尺寸。
- 剪贴板图像默认 point 尺寸按当前屏幕 scale 推导，初始最大不超过屏幕可视宽高的 80% 且保持宽高比；跨屏拖动不重算视觉 point 尺寸。
- 围绕鼠标缩放需保持光标对应的图像内容点尽量不动；缩放限制 10%～1000%。旋转保持视觉中心，90°/270° 交换窗口宽高，旋转不基于上一次输出反复重采样。

## 4. Pin 交互与鼠标穿透恢复

- Pin 窗口 layer 先以 `.floating` 为基线，必要时调整；空间/全屏行为用显式 `collectionBehavior` 并实测，不默认使用 `.screenSaver` 掩盖问题。
- 拖动超过阈值后不触发双击关闭；旋转四次视觉方向与画质恢复；文本/颜色/图片 Pin 的内容类型与复制行为一致。
- 透明度在 10%～100%，除 Ctrl+滚轮外必须提供替代入口（避免系统辅助功能手势拦截）。
- `ignoresMouseEvents = true` 后 Pin 自身菜单和快捷键不可依赖；菜单栏“取消所有穿透”必须始终可达、幂等，并遍历 `PinManager` 恢复所有 Pin。

## 5. 渲染、标注、色彩与 OCR 一致性

- 复制、图像 Pin 和 PNG 保存共用同一 RenderEngine 输出链路，不得出现各出口裁剪或标注不同。
- 标注坐标绑定原始截图局部 point（绑定内容而非浮动选区），选区移动/调整只改变导出裁剪范围；撤销栈属于当前 CaptureSession。
- 文字编辑时输入法正常工作：Esc 优先结束/取消编辑而非退出会话，`Cmd+Z` 优先交给文本编辑撤销，C 不在文本输入或带修饰键时触发。
- 模糊/马赛克在像素尺度正确计算半径或块大小，模糊结果裁剪回原 extent；遮挡结果必须烘焙进导出像素，不是可移除覆盖层。
- 取色转 sRGB 后生成 `#RRGGBB`；放大镜窗口忽略鼠标事件，不抢 key window，不进入导出。
- OCR 使用本地 Vision `.accurate`，后台执行；语言列表按设备支持校验，结果为空或失败时不以空字符串覆盖用户原剪贴板。

## 6. 文件、沙盒、隐私与测试诚实性

- App Sandbox 开启；文件保存通过 `NSSavePanel` 获得授权。跨启动记住目录若依赖静默写入，必须正确保存/恢复 security-scoped bookmark，失败可回退而不能静默写错位置。
- 用户取消保存或写入失败时不退出截图会话、不关闭 Pin，不破坏旧文件或上次成功路径；只有成功保存才按规则结束截图导出。
- 不把截图/OCR/剪贴板文本写入日志或上传到网络；日志使用 `OSLog.Logger`，SwiftLint 自定义规则禁止 `print`。
- 单元测试不触发真实权限弹窗、不污染用户剪贴板、不依赖物理多屏；权限、多屏、Space 与签名沙盒差异列为真机 `UNVERIFIED` 项而非伪装成 `PASS`。
- 测试通过不能只依赖 mock 自证：坐标、取消竞态、权限失败、渲染像素与失败回滚需有可证伪断言。

## 7. 工程与 CI 不变量

- `project.yml` 是 Xcode 工程唯一事实源，生成的 `.xcodeproj` 不入库；增删 Swift 文件后需运行生成脚本。
- Swift 6 严格并发与 warnings-as-errors 不得通过随意的 `@unchecked Sendable` / `nonisolated(unsafe)` 绕过。
- SwiftFormat 管排版，SwiftLint strict 管质量；ShellCheck 和 actionlint 保护脚本与 workflow。
- `Scripts/verify.sh` 执行 `check-repo.sh` + lint + analyze + test；`check-repo.sh` 直接扫描文件而非依赖在干净 CI 中为空的 `git diff --check`。
- CI 与 Release 流水线统一使用仓库自托管 runner（`[self-hosted, macOS, ARM64]`），`ci.yml` 保留 fork PR 跳过条件并额外验证 Release build；本地构建和测试默认使用 ad hoc 签名（无需开发者账号），CI 通过不等于已真机验证所有 TCC 权限交互。

## 高风险反例清单（优先尝试构造）

以下是从需求审核与工程结构中推导的**高风险模式**，不是声称项目历史上已发生过这些 bug：

| 风险类别 | 优先构造的反例 |
| --- | --- |
| 自截遮罩 | 让截图服务返回慢结果，确认遮罩只在图像返回后显示 |
| Retina 双倍尺寸 | 在 2x 屏截取 400×200 pt，验证图像 800×400 px 但 Pin 窗口为 400×200 pt |
| 负 origin 垂直偏移 | 副屏位于主屏上方/左侧，验证选区 crop 与原位 Pin 均不翻转偏移 |
| 取消竞态 | 发起异步截图后立即 Esc，再让旧请求成功回调，断言不弹窗、不抢焦点 |
| 重复热键重入 | 截图未完成时连发全局快捷键，断言仍只有一个会话 |
| 穿透死锁 | 全部 Pin 开启 `ignoresMouseEvents`，从菜单栏一次恢复，断言全部可交互 |
| 标注坐标漂移 | 添加标注后移动/调整选区，核对导出后标注仍贴在原截图内容位置 |
| 文本/截图按键冲突 | 中文输入法组合输入中按 Enter/Esc/字母 C，核对不会误提交或退出会话 |
| 模糊边缘泄漏 | 在选区边缘施加高斯模糊，核对输出 extent 不变且敏感像素不可直接还原 |
| 失败破坏旧状态 | 注入文件写入失败/空 OCR/无效剪贴板，断言不覆盖旧剪贴板、不关闭健康 Pin |
| 测试假象 | 审查涉及权限/剪贴板的测试是否读写宿主真实环境或把“跳过”计为成功 |
