# 架构决策记录（ADR）

这里只记录会影响后续开发、难以随手逆转或需要团队长期记住的架构与工程决策。普通命名、局部 UI 细节和短期实现技巧不写 ADR。

## 格式

每个文件按四段简短描述，控制在 1～2 页：

1. 状态（Accepted / Superseded by ADR-NNNN）
2. 背景与约束
3. 决定
4. 后果与取舍（包含放弃了什么）

编号递增且不复用；决策被推翻时不篡改历史正文，新建 ADR 标记替代旧记录。

## 当前记录

- [0001：AppKit 窗口与交互、Carbon 全局热键](0001-appkit-and-carbon-hotkeys.md)
- [0002：使用 XcodeGen 生成不入库的 Xcode 工程](0002-xcodegen-generated-project.md)
- [0003：本地优先、App Sandbox 与 ad hoc 签名](0003-local-sandbox-and-adhoc-signing.md)
- [0004：GitHub Releases 分发流水线与客户端定期版本检查](0004-github-release-and-periodic-update-check.md)
