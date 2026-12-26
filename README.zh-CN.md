# PinSnap

[English](README.md) | 简体中文

基于原生 AppKit 与 ScreenCaptureKit 的轻量级 macOS 截图与贴图工具。

## 环境要求

- macOS 14.0+

## 安装

### Homebrew

```bash
brew trust solarisbytes/tap # 启用 Tap Trust 校验的 Homebrew 版本需要先信任该 tap
brew install --cask solarisbytes/tap/pinsnap
```

### 一键脚本

从 GitHub Releases 一键安装最新稳定版（无需 `sudo`）：

```bash
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
```

安装到自定义目录或指定版本：

```bash
# 安装到用户目录
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"

# 安装指定版本
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.4.0/PinSnap.zip"
```

安装前可审查脚本：[`Scripts/install-latest.sh`](Scripts/install-latest.sh)。一键安装会校验 Bundle ID、ad hoc 签名和官方 `update.json` 中的 SHA256；自定义下载地址不会自动移除 macOS 隔离属性，可通过 `PINSNAP_SHA256` 指定必须匹配的压缩包哈希。

或从源码编译安装（版本号取自 `project.yml` 的 `MARKETING_VERSION`，安装后会替换并启动应用）：

```bash
make install                            # 安装并启动到 /Applications/PinSnap.app
make install INSTALL_DIR=~/Applications # 安装并启动到用户目录
```

> **提示：** 当前产物为 ad hoc 签名、未公证。
>
> - **首次打开被 Gatekeeper 拦截（提示“无法验证开发者”或“已损坏，无法打开”）：** 通过浏览器下载的压缩包会被 macOS 附加 `com.apple.quarantine` 隔离属性。推荐使用上面的[一键脚本](#一键脚本)安装（会在校验官方 `update.json` 的 SHA256 后自动移除隔离属性）；若手动下载 zip 安装，请在 **系统设置 → 隐私与安全性** 中点击 **仍要打开**（macOS 14 及更早版本也可右键 `PinSnap.app` 选择“打开”），或在终端执行以下命令移除隔离属性：
>
>   ```bash
>   xattr -dr com.apple.quarantine /Applications/PinSnap.app
>   ```
>
>   *（如安装到其他目录，请替换为实际路径，例如 `~/Applications/PinSnap.app`。）*
> - **屏幕录制权限：** 由于采用 ad hoc 签名，每次更新的代码签名都会变化，macOS 会把它当作新应用。Homebrew Cask 和一键脚本会在升级且二进制变化时自动清除旧的屏幕录制权限条目，新版本启动时也会主动重新登记；随后在 **系统设置 → 隐私与安全性 → 屏幕录制** 中重新授权并重启 PinSnap 即可。手动替换 zip 或应用内更新时，请先移除旧的 PinSnap 条目，再点击 PinSnap 引导弹窗中的“打开系统设置”重新登记后授权。

卸载可删除 `PinSnap.app`，或运行：

```bash
make uninstall                            # 移除 /Applications/PinSnap.app
make uninstall INSTALL_DIR=~/Applications # 移除自定义目录下的应用
```

卸载脚本还会清理偏好设置，并在系统允许时删除应用容器目录 `~/Library/Containers/io.github.solarisbytes.PinSnap`。若没有完全磁盘访问权限，macOS 可能保护容器目录本身而留下空的壳目录，不影响使用，可在访达中手动删除。系统设置中的屏幕录制权限项由 macOS 管理，需要时可手动移除。

## 开发

需要 Xcode 16.0+（完整安装）和 [Homebrew](https://brew.sh)。本地开发默认使用 ad hoc 签名（Sign to Run Locally），不需要 Apple Developer 账号。

```bash
./Scripts/bootstrap.sh   # 安装工具并生成 PinSnap.xcodeproj
./Scripts/verify.sh      # 格式检查、严格 lint、静态分析与测试
make run                 # 编译 Debug 并重启 PinSnap
make dev                 # 监听源码改动，自动重编译并重启
make help                # 查看所有 Make 目标（make dev 使用独立的 DerivedData-Dev）
```

`project.yml` 是工程配置唯一事实源，生成的 `PinSnap.xcodeproj` 不入库。

## 发布与更新

- **自动发布：** 推送 `v*` 标签（如 `v0.4.0`）或在 GitHub Actions 中手动触发 `Release` 工作流。
- **Homebrew Tap：** 配置 `HOMEBREW_TAP_TOKEN` Secret 后，正式版发布会同步更新 [`solarisbytes/homebrew-tap`](https://github.com/solarisbytes/homebrew-tap)。
- **本地打包：** `./Scripts/package-release.sh v0.4.0`（输出到 `.build/ReleasePackage/`）。
- **版本与构建：** `project.yml` 的 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION` 是营销版本与构建号单一事实源；发布 tag 必须与之相同，CI 与本地打包都直接使用这两个值。Debug 构建使用 `PinSnapReleaseChannel=NO` 仅手动检查，`Release`（含 `make install`）与官方发布包使用 `YES` 自动检查更新。
- **检查更新：** Release 构建自动检查 `update.json`；Debug 本地开发构建仅在菜单栏手动检查。提示新版本时可点击「下载并自动安装」，App 会下载 zip、校验官方清单 SHA256 与应用签名，在必要时请求授权应用所在文件夹后替换并重启；失败会自动恢复原版本或保留未改动的原应用，也可改用浏览器下载。更新只在你确认点击后执行，不会在后台静默安装。

## 命令行 / URL 控制

在保持 App Sandbox 开启的前提下，PinSnap 提供严格白名单校验的 `pinsnap://` URL Scheme（拒绝任意写盘路径与脚本执行参数）。可直接通过包装脚本触发：

```bash
./Scripts/pinsnap-cli.sh capture
./Scripts/pinsnap-cli.sh capture-ocr
./Scripts/pinsnap-cli.sh delay 5
./Scripts/pinsnap-cli.sh pin
./Scripts/pinsnap-cli.sh pins toggle   # show | hide | close-all | reopen | restore-mouse
./Scripts/pinsnap-cli.sh whiteboard --color "#1F2937" --width 800 --height 500
./Scripts/pinsnap-cli.sh code-card
```

该通道为单向触发（无同步结果回传或命令超时通道）：本地参数不合法时脚本退出码为 `2`；`open` 返回 `0` 仅表示 URL 已交给 LaunchServices，不代表 App 已执行完毕。App 侧拒绝的命令只记录日志；重复查询键、未知参数与任何写盘路径参数都会被拒绝。

## 文档

- [协作指南（AGENTS.md）](AGENTS.md)
