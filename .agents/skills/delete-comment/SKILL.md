---
name: delete-comment
description: Audit and remove low-value code comments in PinSnap — extract non-doc comments across Swift sources, classify before editing, encode local invariants in code or tests, move architectural rationale into docs/adr, and verify with repo scripts. Use when asked to audit or delete comments（审计/清理/删除注释）, or when migrating comment rationale into ADRs.
---

# Delete Comments（PinSnap）

在 `PinSnap/**` 和 `PinSnapTests/**` 中保持注释高信噪比的可重复流程。
编辑前必须先对每条目标注释完成分类；在不变量尚未落入代码、测试或 ADR 之前，绝不删除它。

## 1. 界定范围并提取注释

先确定目标范围（指定文件、模块目录或当前 diff），再提取范围内的注释：

- 当前仓库尚未配置独立的注释计数脚本或 `.comment-baseline.json`；使用只读搜索提取非文档注释：
  - `rg -n '(^|[^:])//|/\*' PinSnap PinSnapTests`（按目标路径缩小范围）
  - 注意过滤 Swift 字符串字面量中的 `//`（如 URL）、Swift 文档注释（`///`、`/** ... */`）和工具指令（`// swiftlint:`、`// swiftformat:`）。
  - `// MARK:` 不自动豁免：作为章节分隔符时按 **Tautology** 评估，仅在大文件确实需要辅助跳转时保留。
  - 若未来仓库引入了注释检查脚本，则以该脚本作为计数与豁免规则的唯一事实源。
- 目标范围较大（全仓扫描，或单文件注释超过 30 行）时，按子系统（`Annotation/`、`Capture/`、`Pin/`、`Services/`、`Settings/`、`Update/`、`Utilities/`、`PinSnapTests/`）或注释最多的前 N 个文件分批处理，不要一次审计全仓。

**完成标准**：开始任何编辑前，目标范围内的每条注释块都已登记在分类表中（`file:line | Category | Action`）。

## 2. 分类每条注释

必须结合上下文实现与调用方判断——绝不能只看单行注释文本就下结论：

- **Tautology** — 复述代码本身已表达的内容（如分段横幅、重复方法/类型语义的说明、测试步骤标题）。
- **Stale** — 引用已删除代码、过时行为或早已不再需要的 workaround。
- **Covered** — 重复 `docs/adr/` 或 `docs/ENGINEERING.md` 中已有依据（先核对 `docs/adr/README.md`）。
- **Local Invariant** — 局限于单个函数、类型或 View 的非显式约束（如 AppKit 时序、point 与 pixel 坐标对齐、取消竞态、Retina scale 边界、剪贴板/窗口边界）。
- **Architectural Decision** — 跨模块不变量、生命周期顺序、macOS / ScreenCaptureKit / Carbon 平台怪癖、App Sandbox / TCC 权限与隐私边界，或持久化/更新契约。
- **Excuse** — `TODO`、`FIXME`、`HACK`、`for now`、`temporary` 等为权宜方案辩解的注释。

## 3. 按分类执行动作

- **Tautology / Stale / Covered**：直接删除注释。
- **Local Invariant**（按优先级）：
  1. 用代码结构或回归测试表达该约束（如 `assert`、`assertionFailure`、`precondition`、命名常量/辅助函数或反例测试），然后删除注释。遵循 `AGENTS.md`：避免在可恢复路径上引入 `force unwrap`、`force try` 或 `fatalError`。
  2. 仅当注释描述真正的类型、方法或模块公开 API 契约时，提升为 Swift 文档注释（`///` 或 `/** ... */`）。绝不要为了规避检查而把实现细节注释改写成文档注释。
  3. 如果删除一条简短的局部不变量会带来静默回归风险，且代码结构与测试都难以清晰表达，则原地保留，不要为了消注释而制造碎片化微 ADR。
- **Architectural Decision**：先检查 `docs/adr/README.md`。
  - 若已有 ADR 覆盖该主题，直接更新该 ADR，不要重复编号。
  - 否则按 `docs/adr/README.md` 的四段模板（状态 / 背景与约束 / 决定 / 后果与取舍）新增下一个编号 ADR，并同步更新 `docs/adr/README.md` 索引；若新增或变更了长期架构不变量，再同步链接到 `AGENTS.md`。
  - 确认 ADR 已完整记录该理由后，删除行内叙述性注释。
- **Excuse**：核实该 hack 是否已过时（删除）或可顺手干净修复。对确实遗留的技术债，先向用户列出清单并确认后再创建 GitHub Issue（`gh issue create`），修复或跟踪后再删除注释。

## 4. 注释基线（可选）

- 当前仓库尚未引入 `.comment-baseline.json` 或注释棘轮脚本，清理时跳过此步；除非用户明确要求，否则不要顺手新增基线文件或 CI 门禁。
- 若未来配置了注释基线脚本，删除注释后运行其只降不升的更新命令；清理过程中绝不使用放宽上限的参数，并将更新后的基线文件与删注释改动一起提交。

## 5. 验证

按改动范围运行 `AGENTS.md` 约定的检查命令：

- `./Scripts/lint.sh`（SwiftFormat 只读检查 + SwiftLint strict）
- 涉及 Markdown 或 ADR 变动时：`./Scripts/check-repo.sh`（末尾换行、行尾空格、相对链接）
- 修改了 `PinSnap/` 或 `PinSnapTests/`（含用于替代注释的断言、常量、重命名或测试）时：运行 `./Scripts/verify.sh`（`check-repo + lint + analyze + test`）
- 如因重命名或格式化产生格式差异，先运行 `./Scripts/format.sh` 再重跑验证。

保持生产运行时行为不变——改动范围严格限定在注释删除、ADR 更新，以及不改变语义的测试、断言或命名调整。若无必要修改生产逻辑，不要顺手重构。
