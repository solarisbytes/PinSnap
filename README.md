# PinSnap

PinSnap 是一款基于原生 AppKit 与 ScreenCaptureKit 的轻量级 macOS 截图与贴图工具。目前已实现阶段 1 MVP（菜单栏常驻、全局 F1 截图、框选微调、Enter 复制、选区 F3 贴图），后续阶段能力见需求文档。

## 环境要求

- macOS 14.0+（开发建议使用较新 macOS 与 Xcode）
- Xcode 16.0+（完整安装，非仅 Command Line Tools）
- Homebrew

本地开发、测试和屏幕录制权限调试默认使用 macOS 本地 ad hoc 签名（Sign to Run Locally），**不需要 Apple Developer 账号或证书**。

## 快速开始

```bash
./Scripts/bootstrap.sh   # 安装 XcodeGen / SwiftLint / SwiftFormat 并生成工程
./Scripts/verify.sh      # 格式检查、严格 lint、静态分析、测试
open PinSnap.xcodeproj

# 或直接使用 Make 封装查看/执行目标
make help
make verify
```

也可以使用 Make 一键运行或开启开发自动重载：

```bash
make run   # 编译 Debug 并重启 PinSnap（先关闭已在运行的旧实例）
make dev   # 监听 PinSnap/ 与 project.yml，保存后自动重编译并重启 App；Ctrl+C 停止并关闭 App
```

`make dev` 构建失败时会保留当前运行中的旧实例，避免编译报错打断手测。原生 AppKit 应用的重载方式是“重编译 + 重启进程”，不是保留运行时状态的热替换。

### 一键 Bash 安装（从 GitHub Releases 安装最新稳定版）

首次发布包含安装资产的 Release 之后，可直接在终端执行一行命令：

```bash
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
```

脚本只使用 macOS 自带工具（`curl`、`ditto`、`codesign`、`xattr`），不使用 `sudo`：下载最新稳定版通用二进制包 → 解压并做 `codesign` 校验 → 退出正在运行的旧 PinSnap → 替换到 `/Applications/PinSnap.app` → 清除隔离属性并启动新版本。

安装到用户目录（`/Applications` 不可写时免 sudo 替代方案）或指定其他目录：

```bash
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"
```

- 安装前想先审查脚本内容：[`Scripts/install-latest.sh`](Scripts/install-latest.sh)（Release 附件里的就是该文件原样上传）。
也可安装指定版本而非 `latest`——`bash -s --` 后第 1 个参数是安装目录、第 2 个可选参数是下载地址：

```bash
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap.zip"
```

- 若改用环境变量 `PINSNAP_DOWNLOAD_URL` 指定地址，赋值必须放在**管道右侧 `bash` 前**（`... | PINSNAP_DOWNLOAD_URL="..." bash`），放在 `curl` 前只会传给 `curl` 而传不到脚本。
- 脚本在目标目录同文件系统内先暂存并二次验签，再用原子替换切换；下载、暂存或旧进程退出失败都会保留原有可用 App。
- 当前包为 ad hoc 签名；脚本已清除 `quarantine` 属性，但首次使用若遇权限/TCC 提示仍按下方授权说明处理。

本地源码安装（编译 Release 并复制 `.app`，同时退出正在运行的旧实例）：

```bash
make install                                  # 安装到 /Applications/PinSnap.app（目录需可写，不使用 sudo）
make install INSTALL_DIR=~/Applications       # 免 sudo 安装到用户 Applications 目录
```

安装后通过 `open /Applications/PinSnap.app`、Spotlight 或 Launchpad 启动。卸载直接删除对应目录下的 `PinSnap.app` 即可（不会保留后台守护进程）。

首次截图时需在系统弹窗或菜单栏“屏幕录制权限”引导中授予权限；ad hoc 重新构建后若权限未生效，在系统设置的“屏幕录制”列表中移除旧项或重新开关授权即可。退出请使用菜单栏菜单中的“退出 PinSnap”（或 `Cmd+Q`）。

## 发布与客户端检查更新

也可以让 AI 助手按项目内 [`release` skill](.agents/skills/release/SKILL.md) 执行发布预检、确认后推 tag、CI 发布观察与发布后 `update.json` 验收（在 Pi 中自动加载需先 `/trust` 信任当前项目并重启会话）。

发布使用 GitHub Releases（规则见 [`docs/adr/0004-github-release-and-periodic-update-check.md`](docs/adr/0004-github-release-and-periodic-update-check.md)）：

- **GitHub 自动发布**：推送 `v0.2.0` 形式的版本标签（或在 Actions → `Release` 手动输入版本号），`release.yml` 会在 `macos-latest` runner 上构建 arm64 + x86_64 Release 包并创建 Release，附带 `PinSnap-<version>.zip`、固定名称 `PinSnap.zip`、安装脚本 `install-latest.sh` 与 `update.json`。带 `-` 后缀的版本会发布为 prerelease，不会触发正式通道更新。
- **本地打包验证**：`./Scripts/package-release.sh v0.2.0`（产物写入 `.build/ReleasePackage/`，不会自动上传到 GitHub）。
- **App 检查更新**：正式 Release 流水线构建的包（含 `PinSnapReleaseChannel=YES`）默认开启“自动检查更新”，每 6 小时一次并在启动时按需补检；若新版本的 `minimumSystemVersion` 高于本机系统会提示需升级 macOS 而不误导下载。后台发现新版只弹非模态提示并更新菜单栏入口。本地 `make run` / `make install` 的开发构建默认不自动检查（避免本地版本号未跟随 tag 时误提示降级），但菜单栏“检查更新…”手动检查随时可用。

注意：当前 GitHub Releases 产物为 ad hoc 签名、未做 Apple 公证。首次在机器上安装下载包时如提示无法验证开发者，请右键 `PinSnap.app` 选择“打开”；替换安装后若屏幕录制权限失效，请在系统设置中移除旧权限项后重新授权。更新采用“检查 + 提示 + 浏览器下载替换”，不在沙盒内静默覆盖自身。

常用命令见 [`docs/ENGINEERING.md`](docs/ENGINEERING.md)。`project.yml` 是工程配置唯一事实源，生成的 `PinSnap.xcodeproj` 不入库。

## 文档

- [产品需求与工程技术规范（修订版）](docs/REQUIREMENTS.md)
- [Swift 工程规范与质量策略](docs/ENGINEERING.md)
- [架构决策记录（ADR）](docs/adr/README.md)
- [AI 代理与开发者协作指南](AGENTS.md)
