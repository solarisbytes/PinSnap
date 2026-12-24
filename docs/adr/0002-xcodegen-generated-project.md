# ADR-0002：使用 XcodeGen 生成不入库的 Xcode 工程

- 状态：Accepted

## 背景与约束

多人或 AI 代理直接修改 `.pbxproj` 容易产生 UUID 和合并冲突，也难以审查 target/scheme 配置变化。同时仍希望开发者生成后可以用标准 Xcode 工程打开和调试。

## 决定

- `project.yml` 是 target、scheme、构建配置的唯一事实源。
- 通过 `Scripts/generate-project.sh` 生成 `PinSnap.xcodeproj`，生成物加入 `.gitignore`。
- `Scripts/build.sh`、`analyze.sh`、`test.sh` 在构建前自动重新生成工程。
- XcodeGen 工程兼容级别显式设为 Xcode 16.0；工具本身由 `Brewfile` 安装。

## 后果与取舍

配置 diff 清晰、可审查，本地与 CI 使用相同生成入口。代价是首次克隆或只拉取了文件列表变化后，必须先运行脚本再打开 Xcode；在 Xcode UI 里直接修改的构建设置会在下次生成时丢失。用生成脚本自动前置运行降低遗忘概率，不把生成物提交入库。
