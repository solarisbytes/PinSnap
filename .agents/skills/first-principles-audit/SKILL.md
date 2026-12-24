---
name: first-principles-audit
description: Adversarial, falsification-first system audit for macOS/Swift features, commits, PRs, or roadmap phases — verifies requirement traceability, invariants, lifecycle cleanup, concurrency safety, privacy/permission boundaries, Retina/multi-display assumptions, and counterexample tests. Use when asked for 第一性原理审计 / 深度审计 / 系统不变量审计 / 发布前系统排查 / first-principles, design, invariant, or failure-mode audit, especially after ordinary diff code review. Skip for pure docs, copy tweaks, formatting, or obvious single-line fixes.
---

# First-Principles System Audit（PinSnap）

这不是第二轮逐行 diff code review。唯一目标是回答：

> **在原始需求、工程约束和真实 macOS 运行环境下，这个改动在所有关键路径与失败路径上是否仍然成立？**

采用 **证伪优先（falsification-first）** 立场：注释、命名和通过的 happy-path 测试都只是待验证的声明。只相信可追溯的数据流、状态转换、资源所有权和失败分支。

## 执行模式与边界

- **上下文隔离**：审计本会话刚实现的内容时，如环境支持子代理，派发**只读、全新上下文**的子代理，只提供 diff/文件范围、需求来源和不变量参考，不附带实现者的解释与结论。全新会话直接执行可内联进行。无法隔离时继续内联执行，并在报告中标记为 **same-context degraded self-audit**。
- **默认只读**：审计阶段不修改工作区文件；输出报告并等待确认后再修复。用户明确要求“审计并修复”时，也先给出精简审计结论，再改代码。允许使用只读命令（`git show`、`git diff`、配置与测试检查）核实证据。
- **不适用场景**：纯文档排版、文案/i18n 微调、纯格式化、机械重命名或显而易见的单行修复。

## 审计流程

### 1. 定义范围、需求来源与切片

在阅读实现细节前记录：

1. **审计目标**：commit/PR/branch（如 `git show --stat <ref>`）、工作区 diff、涉及文件与跨层调用链（AppKit 窗口/事件、Session/Manager、ScreenCaptureKit、RenderEngine、Pasteboard/文件、Swift 并发边界、CI/构建设置）。
2. **需求来源（严格按优先级，绝不从实现反推需求）**：
   1. 用户当前明确指令、Issue/PR 验收条件；
   2. `docs/adr/` 中已接受的架构决策记录与 [`references/pinsnap-invariants.md`](references/pinsnap-invariants.md)；
   3. `docs/ENGINEERING.md` 工程契约及公开代码接口契约。
   `AGENTS.md` 是代理执行流程约束而非产品需求来源。实现与更高优先级来源冲突时，记录为 finding；若需求本身互相矛盾，先列为契约缺口而非替用户擅自选边。
3. **真实运行矩阵（按改动裁剪）**：macOS 14 最低版本与当前 CI/本机较新版本；App Sandbox 开启与本地 ad hoc 签名测试环境；已授权/未授权/拒绝后重试/需重启的屏幕录制权限；1x 与 2x 显示器、负 origin 副屏、不同屏幕 scale；多 Space/全屏 App；键鼠与触控板；中文输入法；断屏或显示器参数变化。不适用的项写 N/A，不强行展开。
4. **切片规则**：大范围审计（如跨越 3 个以上子系统或整个阶段）按“截图会话 / 贴图生命周期 / 渲染与导出 / 系统权限与外部边界 / 工程与测试”切片；可选并行只读子代理，最后必须做共享契约的跨切片检查。
5. **项目不变量**：审计 PinSnap 时，同时加载 [`references/pinsnap-invariants.md`](references/pinsnap-invariants.md)，并与 `docs/adr/`、`docs/ENGINEERING.md` 及现有契约交叉核对。若参考文件与用户当前明确指令或已接受 ADR 冲突，以需求来源优先级规则处理并在报告中指出漂移。

### 2. 重建最小系统模型

逐行看代码前，用四条轴线建立精简模型（只保留与目标相关的部分）：

- **数据与图像流**：屏幕帧/剪贴板/文本 → 权限与校验 → 选区/裁剪（point vs pixel）→ 标注/色彩/方向处理 → CGImage/文本 → 剪贴板、PinWindow 或磁盘文件。
- **状态机与生命周期**：idle/capturing/textEditing/exporting、异步截图中取消、重复 F1/F3、Pin 创建/关闭/旋转/穿透、应用退出、窗口或显示器断开、异常后的清理路径。
- **进程与信任边界**：macOS TCC 屏幕录制权限、App Sandbox 与文件授权、全局 Carbon 事件与本应用键盘事件、用户剪贴板、文件系统/书签、ScreenCaptureKit 与其他应用窗口、日志与错误提示。
- **资源与平台假设**：图像像素与内存占用、标注/撤销栈规模、OCR 任务并发与取消、缩放/透明度边界、主线程负载、display ID 与 `NSScreen` 映射、窗口 scale 和 Space 归属。

### 3. 通过六个视角证伪并追踪需求

#### 3.1 状态机、回滚与并发

- 多步操作的部分失败：权限拒绝、截图失败、导出失败、文件写入失败、窗口创建异常时，是否遗留遮罩、临时窗口、任务、监听器或半更新状态？
- 所有结束路径是否汇入幂等的统一清理；取消后旧异步结果回来是否还会创建窗口或覆盖新会话状态？
- 检查重复触发、重入、关闭与回调交错；`Task` 生命周期、取消检查、`@MainActor` 隔离、Sendable 跨越边界、`[weak self]` 语义是否正确。
- Pin 的所有权是否同时被 `PinManager` 和窗口/闭包以不形成循环引用的方式管理；关闭、穿透恢复和退出后是否仍有不可见对象响应事件。

#### 3.2 需求语义与失败显式化

- 被忽略的返回值、吞掉的 `Error`、静默 fallback 到全屏/空选区/默认尺寸，是否违反用户预期或掩盖权限/导出失败。
- 极端输入：极小或越界选区、空选区复制、剪贴板为空/图片与文本同时存在/非法颜色代码、超长文本、透明/颜色空间不同的图像、0% 或过大缩放值、OCR 无结果。
- 失败时不得破坏 healthy prior state（例如剪贴板已有内容、原有贴图、上次成功保存路径），并向用户提供可行动反馈而非只写控制台日志。

#### 3.3 信任边界、安全与隐私

- 权限最小化：是否为了普通热键或窗口事件引入 Accessibility/CGEventTap，或申请无关沙盒例外；TCC 权限拒绝与系统设置跳转为失败是否被诚实处理。
- 剪贴板与截图生命周期：单元测试或后台逻辑是否意外读写真实剪贴板；取消/退出后是否释放整屏图像；OCR 文本、截图、窗口标题、文件路径是否进入日志。
- 文件边界：`NSSavePanel` 覆盖确认、沙盒授权与 security-scoped bookmark 解析失败、符号链接/不存在目录/不可写路径、原子性或失败不删旧文件、PNG 编码失败处理。
- 网络与外部输入：核心功能是否意外依赖联网、远程字体/资源或未校验的外部 URL/颜色字符串长度；离线 OCR 是否确实在本地完成。

#### 3.4 坐标、图像与持久化契约

- AppKit 全局 point（左下原点）、Quartz（左上原点）、屏幕局部 point、`CGImage` pixel 是否混用；非零/负 `screen.frame.origin` 下公式是否仍成立。
- `scaleX/scaleY` 是否由实际图像尺寸推导且做像素对齐与边界 clamp；窗口 point 尺寸是否错误地直接赋图像像素宽高；跨 1x/2x 屏拖动是否改变视觉尺寸。
- 贴图原位贴合、围绕光标缩放锚点、90° 旋转中心与宽高交换、旋转四次后画面方向是否正确；是否反复重采样导致画质下降。
- 标注是否绑定原始截图内容坐标而非浮动选区；预览与导出的裁剪、线宽、字号、马赛克半径和色彩是否一致；模糊 extent 是否裁回。
- sRGB 转换后 HEX/RGB 是否准确；剪贴板 NSImage 的像素与 point 表示是否导致粘贴缩放；security-scoped bookmark 与持久化设置是否有版本/损坏容错。

#### 3.5 资源边界与运行时性能

- 全屏原图、裁剪图、模糊中间图、OCR 位图、撤销快照是否会同时长期驻留；关闭 Pin 或结束会话后是否仍被闭包、缓存或 window delegate 持有。
- 超大剪贴板图片/长文本、大量标注路径、高倍放大镜、连续滚轮缩放是否造成主线程卡顿、O(n²) 重绘或不可控内存增长。
- 全局热键回调、异步权限/截图/OCR 是否快速返回并在正确 actor 执行 UI；重复操作是否有节流或明确幂等语义。
- 窗口 `level`、`collectionBehavior`、`ignoresMouseEvents`、key/main window 状态在 Space 切换、全屏 App、断屏重连和 `didChangeScreenParameters` 后是否仍合理。

#### 3.6 UI 边界状态与反例测试

- 空选区、选区贴屏幕边缘、工具栏上下空间不足、文本未提交、中文输入法组合输入、鼠标穿透后无法点击自身、透明度过低难以找回、Esc 分级退出。
- 键盘焦点是否真实落在预期窗口；截图快捷键再次触发、F3 在会话内外的语义切换、右键取消与右键菜单是否冲突。
- 测试是否真正注入失败：权限拒绝、ScreenCaptureKit 抛错、旧请求晚于取消完成、PNG 写入失败、bookmark 失效、空 OCR、剪贴板类型混合、1x/负 origin 坐标，而不是只断言 happy path 或测试 mock 自身。

**需求可追溯矩阵（必填）**：将本次相关的验收标准或契约逐项映射到 `Requirement | Implementation | Happy Path | Failure/Edge Path | Test | Status`，状态只能为 `PASS`、`PARTIAL`、`GAP`、`UNVERIFIED`。缺少失败路径验证的需求不得标为 `PASS`（仅能静态确认或需真机权限验证的标 `UNVERIFIED` 并说明证据边界）。超过 15 行时汇总各类计数，并完整展开所有非 `PASS` 行。

### 4. 对每个 Finding 自我证伪（降噪门）

发出 finding 前先尝试推翻它：

- 阅读完整调用方、被调方和上游 guard，不能只看 diff hunk。
- 给出具体可达触发链：`真实入口 + 输入/系统状态 → 文件:行 → 被违反的契约 → 实际结果`。
- 检查项目是否已有上层处理、测试配置或 macOS 保证覆盖该情况。
- 静态无法确认可达性或依赖真机行为的，放入 **Audit Blind Spots** 标为 `UNVERIFIED`，不要夸大为 High/Critical。

## 严重度与准出门槛

- **Critical**：隐私/权限边界突破、敏感内容泄露、不可逆数据丢失、系统被透明遮罩长期锁死或必现主流程崩溃。**阻塞完成与发布。**
- **High**：违反核心需求或架构不变量、截图/选区/贴图明显错位、取消后残留拦截窗口、状态损坏或关键失败被静默吞掉。**必须修复并针对性复审。**
- **Medium**：特定边界/显示器/输入法/异常顺序下退化，明显资源或性能风险，或缺少关键反例测试。**修复，或由用户明确记录接受的权衡。**
- **Low**：轻微契约不一致、局部可维护性或可观测性缺口。**可选跟进。**

## 报告结构

严格按以下结构输出（略过纯格式 nitpick）：

1. **Verdict & Risk Summary** — 总体结论、审计模式（`Fresh-context` / `Inline` / `Same-context degraded`）、审计范围与最高风险。
2. **Requirement Traceability Matrix** — 列：`Requirement | Implementation | Happy Path | Failure/Edge Path | Test | Status`；大矩阵附状态计数。
3. **Findings**（按 Critical → Low 排序）— 每项包含：
   - **Severity & Category**（`Invariant Violation` | `Requirement Gap` | `Privacy/Security` | `Concurrency/Lifecycle` | `Coordinate/Rendering` | `Resource` | `Test Gap` | `Contract Drift`）
   - **Evidence**：`path/to/file:line` 与调用链
   - **Failure Scenario**：具体输入/状态与系统实际行为
   - **Impact**：用户、隐私、数据或可用性后果
   - **Fix Direction**：最小正确修复 + 必补反例测试
4. **Verified Invariants** — 已确认成立的不变量和失败路径，给出文件/测试证据，只写事实，不写空泛表扬。
5. **Audit Blind Spots & Static Assumptions** — 未运行的权限流程、物理多屏、全屏 Space、签名沙盒或真机手感等验证边界。
6. **Recommended Fix Order & Verification Commands** — 使用仓库真实存在的脚本命令。

零发现时也必须完整给出第 1、2、4、5 节，绝不只输出一句 “LGTM”。

## 与普通 Code Review 配合及复审

- **Diff Code Review** 负责局部逻辑、可读性和常规 bug；**First-Principles Audit** 负责系统模型、需求忠实度、生命周期/失败路径、权限隐私边界、图像坐标契约、资源边界和反例测试。重大阶段交付前两者都执行。
- 修复落地后，仅针对修改文件、先前非 `PASS` 的矩阵行和新增失败路径做**定向复审**。自动“修复—复审”最多循环 2～3 轮，仍未解决的问题升级给用户决策。
