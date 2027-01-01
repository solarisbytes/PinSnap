# PinSnap

[English](README.md) | [简体中文](README.zh-CN.md)

[![CI](https://github.com/solarisbytes/PinSnap/actions/workflows/ci.yml/badge.svg)](https://github.com/solarisbytes/PinSnap/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/solarisbytes/PinSnap)](https://github.com/solarisbytes/PinSnap/releases)
[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-black)](https://github.com/solarisbytes/PinSnap)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

基于原生 AppKit 与 ScreenCaptureKit 的轻量级 macOS 截图与贴图工具。集截图、标注、贴图、录屏、文字识别与代码卡片于一体，原生流畅、沙盒安全、本地识别保护隐私。

![PinSnap 预览：截图选区、标注工具栏与代码卡片](images/hero.jpg)

## 功能亮点

- **截图**：选区与多屏截图，支持像素放大镜与颜色吸取、窗口吸附、延时截图、精确尺寸输入、宽高比、选区内画面缩放（1×–8×）、重复上次区域（复制或贴图）、滚动截图拼接与内存历史回溯。
- **标注**：矩形、圆角矩形、椭圆、直线、单向/双向箭头、铅笔、荧光笔、带背景/描边的文字、步骤序号、放大镜标注、马赛克、高斯模糊与橡皮擦，支持线型、填充模式、透明度、撤销/重做，以及可选的圆角 + 阴影导出样式。
- **贴图**：将截图、剪贴板图片、纯文本/富文本或颜色卡片置顶悬浮显示。支持透明度（10%–100%）、缩放（10%–1000%）、阴影与圆角、鼠标穿透、缩略图模式、旋转翻转，并可**直接在贴图上复制、保存、OCR、识别条码或二次标注**；同时支持白板贴图与文本贴图“作为代码卡片打开”。
- **识别**：基于 Apple Vision 的本地离线 OCR、二维码/条形码识别、纯文本/富文本复制，以及 HEX、RGB、HSL、HSV 颜色值复制。
- **白板与代码卡片**：一键创建自定义尺寸的浅色/深色白板贴图；或将代码片段转为可读卡片，支持语法高亮、8 套主题、渐变/纯色/透明背景、可选窗口圆点、深色/浅色窗口外观、字体/字号/内边距/圆角/宽度/行号配置、行内标注（高亮、模糊、Diff +/−、淡化其他行），以及 2×/3× Retina 导出。
- **HDR 截图（可选开启）**：在 macOS 15+ Apple Silicon 上于设置中开启 HDR 后，可将 EDR 高光保留到 Gain Map HEIC 文件或 HEIC+PNG 剪贴板副本中。带标注、内容缩放、跨屏跨块以及 JPEG/PNG/WebP 导出与贴图保持 SDR；macOS 14 与 Intel 保持原有 SDR 路径。
- **屏幕录制**：从菜单栏或自定义快捷键打开独立的录制选区浮层，拖动框选后可调整范围，再通过录制专用工具栏点击“开始录制”（不经过截图工具栏）；将单个屏幕内的选区录制为无声 H.264 MP4（默认 30 fps），提供常驻可见红框与非激活 Stop/Cancel 控制条、时长/大小上限保护，并通过授权目录书签或保存面板原子写入。
- **GIF 动图导出**：通过菜单栏“录屏与导出”子菜单，可在本地把上次保存的录制或所选 MP4 转为 GIF，源 MP4 保持不变。输出限制为宽度 ≤960 像素、总像素 ≤960×540、10 fps、无限循环，单次最长 15 秒；超过时须明确指定起止时间。转换过程会按素材显示方向处理画面、显示进度并支持取消，文件以原子方式写入所选目标。
- **导出**：复制到剪贴板，或保存为 PNG、JPEG、HEIC、WebP。可配置默认保存目录（安全作用域书签）、文件名模板（`{yyyy}` `{MM}` `{dd}` `{HH}` `{mm}` `{ss}` `{counter}`）、有损压缩质量、快捷保存（`⌥⌘S`）、复制/贴图时自动保存，以及“以文件形式复制截图”的临时文件模式。
- **原生与隐私**：纯菜单栏运行（无 Dock 图标）、开启 App Sandbox 沙盒、本地端侧识别、开机自启、全局快捷键自定义、按应用忽略快捷键、中英文双语界面，以及可选启用的仅本机回环 MCP 服务器。

### 截图与标注

框选区域、使用取色放大镜查看像素、用马赛克或模糊处理敏感信息，并添加图形、箭头、文字和步骤序号。浮动工具栏会随当前工具切换选项行，选区可直接复制、贴图、保存、OCR 或继续进入滚动截图。

![截图与标注预览](images/annotation-demo.png)

### 代码卡片

把代码片段变成干净易读的卡片，支持语法高亮、8 套主题（Xcode Dark/Light、Dracula、One Dark、GitHub Dark/Light、Nord、Tokyo Night）、渐变/纯色/透明背景、可选窗口圆点、深色/浅色窗口外观、字体/字号/内边距/圆角/宽度/行号配置，以及行内标注（高亮、模糊、Diff +/−、淡化其他行）。支持 2×/3× Retina 导出，由 PinSnap 内置 `CodeCardRenderer` 直接渲染。

![PinSnap 代码卡片效果](images/code-card.png)

## 本地 MCP 服务器（供 AI 工具调用）

PinSnap 内置**可选启用（默认关闭）**的本地 MCP（Model Context Protocol）服务器，通过 Streamable HTTP 向兼容的桌面 AI 客户端提供实时截图与本地文字识别能力。监听器严格绑定在 IPv4 本机回环地址（默认 `http://127.0.0.1:43789/mcp`，端口可在 `1024`–`65535` 间修改），绝不绑定局域网网卡、不广播 Bonjour 服务，也不开启任何 CORS 跨域头。

1. 打开 **设置 → MCP**（或通过菜单栏 **MCP 服务** 子菜单），阅读隐私提示后开启 **本地 MCP 服务**，可按需修改端口（修改即时生效）。就绪后设置页显示 `正在监听 · 127.0.0.1:<端口>`，托盘菜单显示 `运行中 (:<端口>)`。
2. 在设置页点击 **复制配置** 或在托盘 **MCP 服务** 子菜单点击 **复制客户端配置**（仅在启用 MCP 后由用户主动点击时写入剪贴板，也是 MCP 功能唯一的剪贴板写入操作）。它会复制包含 URL 与 `Authorization: Bearer <token>` 请求头的 `mcpServers` JSON 片段。256 位随机 Bearer 令牌保存在 **macOS 钥匙串**（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），绝不会显示在设置界面、`UserDefaults` 或 URL 中。点击 **轮换令牌** 会立即使旧令牌、全部会话及进行中的请求失效。参考片段如下（仅为占位符，请使用“复制配置”获取真实可用配置）：
   ```json
   {
     "mcpServers": {
       "pinsnap": {
         "type": "http",
         "url": "http://127.0.0.1:43789/mcp",
         "headers": {
           "Authorization": "Bearer TEST_ONLY_REPLACE_WITH_TOKEN_FROM_SETTINGS"
         }
       }
     }
   }
   ```
3. 将复制的配置填入支持 HTTP 传输的 MCP 客户端。提供 3 个工具：`list_displays`（显示器几何与权限/会话状态，不抓取像素）、`capture_screen`（整屏或显示器本地左上角坐标 `rect` 区域，输出 SDR PNG/JPEG，支持 `maxLongEdge` 等比缩小；返回图片块与紧凑 JSON 元数据文本块）和 `ocr_screen`（全分辨率 SDR 本地 Vision 文字识别）。支持协商 `2025-06-18` 与 `2025-03-26` 协议版本；会话默认**无空闲超时**（仅由 `DELETE`、轮换令牌、关闭/停用/改端口或退出应用清除）。
4. 截图/OCR 工具要求已授予**屏幕录制权限**且屏幕未锁定（绝不主动调用系统权限弹窗或打开系统设置），自动排除 PinSnap 自身窗口与贴图，且**绝不读写剪贴板、绝不写入磁盘文件、绝不记录截图历史、不弹出选区界面、不改变应用激活策略**。各 AI 客户端配置字段约定略有差异（`type: "http"` 等）；外部客户端实测兼容性属于尚未完成的人工验证项，详见 [TODO.md](TODO.md)。

**权限与隐私**：App Sandbox 保持开启，唯一新增沙盒权限是 `com.apple.security.network.server`（`true`），仅用于绑定上述 `127.0.0.1` 入站本机回环监听器（原有的 `network.client` 继续用于更新检查及回环响应通信）；未添加任何临时沙盒例外、录音、自动化或 ATS 例外（`NSAllowsArbitraryLoads`）。屏幕内容可能包含私信、密码或代码：**PinSnap 本身只在本地处理并返回数据，绝不把截图上传到 PinSnap 服务器；但连接的 AI 客户端会拿到返回的截图/OCR 文本，并可能把它们发送给其云端模型服务商。** 请仅对可信客户端启用，不用时请关闭。

## 快速上手

PinSnap 常驻菜单栏，点击菜单栏图标即可使用截图、OCR、贴图、更多截取（延时截图与重复上次区域）、录屏与 GIF 导出、新建白板/代码卡片、贴图管理（显示/隐藏/全部关闭/重新打开/恢复鼠标穿透）、MCP 服务状态与快捷控制、设置、更新检查，以及屏幕录制权限状态/重新检查。

默认全局快捷键（均可在 **设置 → 快捷键** 中自定义）：

| 操作 | 快捷键 |
| --- | --- |
| 区域截图 | `F1` |
| 贴出剪贴板内容 | `F3` |
| 确认截图（复制并完成） | `Enter` |
| 贴图二次标注 | `Space`（或右键贴图 → **标注**） |
| 取消截图 / 关闭 | `Esc` |

截图过程中可使用选区下方的浮动工具栏绘制图形、箭头、马赛克或模糊，也可以一键 OCR 识别、开始滚动截图、保存或贴图。选区内滚动用于缩放框内画面（优先于滚轮调节透明度）；移动/缩放外框或开始滚动截图会将框内缩放重置为 1×。

截图模式下的实用快捷键（未在输入文本时生效）：

| 按键 | 作用 |
| --- | --- |
| `C` / `Shift + C` | 复制当前取色值 / 切换颜色格式（HEX、RGB、HSL、HSV） |
| `W` `A` `S` `D` | 以 1 个物理像素微调取色点（尚未框选区域时） |
| `,` / `.` | 在内存历史记录中切换上一张 / 下一张截图 |
| `U` | 切换 `px` / `pt` 尺寸单位 |
| 选区内滚轮 / 双指滚动 | 外框不变，围绕鼠标位置缩放框内画面（1×–8×） |
| `0` | 重置框内缩放为 1× |
| 方向键 / `Shift + 方向键` | 微调选区位置 / 大步微调选区 |
| `Option + 方向键` / `Option + Shift + 方向键` | 沿对应边缘扩大 / 缩小选区 |
| `⌘Z` / `⌘⇧Z` / `⌘S` | 撤销 / 重做 / 保存 |

首次截图时 macOS 会要求 **屏幕录制** 权限。请在 **系统设置 → 隐私与安全性 → 屏幕录制** 中授权，并按系统提示重启 PinSnap。

## 设置

从菜单栏打开 **设置…**（或按 `⌘,`）。所有更改均即时生效。

- **通用**：开机自启、自动检查更新与界面语言。
- **截图与贴图**：截图时启用取色放大镜、窗口吸附、以文件形式复制截图、默认延时截图秒数、HDR 截图（macOS 15+ Apple Silicon）、新贴图默认窗口阴影与圆角，以及白板背景与尺寸。
- **保存与导出**：默认保存目录（安全作用域书签）、默认格式（PNG/JPEG/HEIC/WebP）、有损压缩质量、文件名模板占位符、复制/贴图时自动保存、优先保存 HDR HEIC。
- **快捷键**：点击快捷键按钮后按下新的组合键（重复冲突与注册失败会即时提示，可选动作默认不分配快捷键），以及全局快捷键忽略的应用列表。
- **MCP**：可选启用的仅本机回环 MCP 服务器开关、端口配置、屏幕录制权限状态、客户端配置复制与令牌轮换，以及隐私说明。

## 环境要求

- macOS 14.0 或更高版本
- 屏幕录制权限

## 安装

### Homebrew（推荐）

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
curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.8.0/PinSnap.zip"
```

安装前可审查脚本：[`Scripts/install-latest.sh`](Scripts/install-latest.sh)。一键安装会校验 Bundle ID、ad hoc 签名和官方 `update.json` 中的 SHA256；自定义下载地址不会自动移除 macOS 隔离属性，可通过 `PINSNAP_SHA256` 指定必须匹配的压缩包哈希。

### 从源码编译安装

或从源码编译安装（版本号取自 `project.yml` 的 `MARKETING_VERSION`，安装后会替换并启动应用）：

```bash
make install                            # 安装并启动到 /Applications/PinSnap.app
make install INSTALL_DIR=~/Applications # 安装并启动到用户目录
```

### Gatekeeper 与屏幕录制权限说明（ad hoc 签名，必读）

> [!WARNING]
> 当前官方产物为 **ad hoc 签名、未 Apple 公证**。**手动解压替换 zip 和浏览器下载 zip** 都可能让新 App 带有或继承 macOS 的 `com.apple.quarantine` 隔离属性，从而在首次启动或替换后被 Gatekeeper 拦截（提示“无法验证开发者”“无法检查是否包含恶意软件”或“已损坏，无法打开”）。这通常不代表压缩包或签名损坏。

- **解除拦截的方法：** 优先使用上面的[一键脚本](#一键脚本)或 Homebrew 安装/升级，它们会在校验通过后自动移除隔离属性。若已经手动替换或做了应用内更新，可在终端执行以下命令（请确认 App 来自官方 Release 后再执行），或在 **系统设置 → 隐私与安全性** 中点击 **仍要打开**（macOS 14 及更早版本也可右键 `PinSnap.app` 选择“打开”）：

  ```bash
  xattr -dr com.apple.quarantine /Applications/PinSnap.app
  ```

  *（如安装到其他目录，请替换为实际路径，例如 `~/Applications/PinSnap.app`；个别文件权限不足时可在命令前加 `sudo`。）*
- **屏幕录制权限：** 由于采用 ad hoc 签名，每次更新的代码签名都会变化，macOS 会把它当作新应用。Homebrew Cask 和一键脚本会在升级且二进制变化时自动清除旧的屏幕录制权限条目，新版本启动时也会主动重新登记；随后在 **系统设置 → 隐私与安全性 → 屏幕录制** 中重新授权并重启 PinSnap 即可。手动替换 zip 或应用内更新时，请先移除旧的 PinSnap 条目，再点击 PinSnap 引导弹窗中的“打开系统设置”重新登记后授权。

### 卸载

卸载可删除 `PinSnap.app`，或运行：

```bash
make uninstall                            # 移除 /Applications/PinSnap.app
make uninstall INSTALL_DIR=~/Applications # 移除自定义目录下的应用
```

卸载脚本还会清理偏好设置，并在系统允许时删除应用容器目录 `~/Library/Containers/io.github.solarisbytes.PinSnap`。若没有完全磁盘访问权限，macOS 可能保护容器目录本身而留下空的壳目录，不影响使用，可在访达中手动删除。系统设置中的屏幕录制权限项由 macOS 管理，需要时可手动移除。

## 命令行 / URL 控制

在保持 App Sandbox 开启的前提下，PinSnap 提供严格白名单校验的 `pinsnap://` URL Scheme（拒绝任意写盘路径与脚本执行参数）。在仓库目录中可通过包装脚本触发（也可将 `Scripts/pinsnap-cli.sh` 软链接到 `PATH` 目录中作为全局命令使用）：

```bash
./Scripts/pinsnap-cli.sh capture
./Scripts/pinsnap-cli.sh capture-ocr
./Scripts/pinsnap-cli.sh delay 5
./Scripts/pinsnap-cli.sh pin
./Scripts/pinsnap-cli.sh pins toggle   # show | hide | close-all | reopen | restore-mouse
./Scripts/pinsnap-cli.sh whiteboard --color "#1F2937" --width 800 --height 500
./Scripts/pinsnap-cli.sh code-card
```

该通道为单向触发：本地参数不合法时脚本退出码为 `2`；`open` 返回 `0` 仅表示 URL 已交给 LaunchServices，不代表 App 已执行完毕。App 侧拒绝的命令只记录日志；重复查询键、未知参数与任何写盘路径参数都会被拒绝。

## 检查更新

正式版（及官方发布包）会自动检查 `update.json` 并在菜单栏下拉菜单中显示新版本提示，**不会后台静默安装**：点击「下载并自动安装」后，App 会下载 zip、校验官方清单 SHA256 与代码签名的结构完整性，在必要时请求授权应用所在文件夹后替换并重启，也可改用浏览器下载。Debug 构建仅支持在菜单栏手动检查。

> **更新信任锚点：** 真实性来自固定的 HTTPS GitHub 发布通道与清单中的 SHA256，而非固定的签名身份。官方产物使用 ad hoc 签名，因此应用签名校验只验证结构完整性；若未来改用 Developer ID 签名，校验器应固定期望的 Team ID/Bundle ID。

> [!WARNING]
> **应用内更新每次升级需要一次 Gatekeeper 批准（v0.4.2 起带引导）。** macOS 会自动给沙盒应用写入的文件附加隔离属性，且 App Sandbox 无法清除它，因此替换后的 App 首次启动会被拦截。v0.4.2 起，PinSnap 会在替换完成后自动检测并弹出非模态引导窗口：点“打开系统设置”触发一次启动拦截并打开隐私与安全性（引导窗口保持打开），然后通过“仍要打开”批准一次——或在终端执行窗口中给出的带引号命令——再点“继续重启”。PinSnap 只有在确认新实例已运行后才清理旧版本并退出。点击“取消并恢复原版本”或直接关闭引导窗口会恢复原版本。v0.4.2 之前的版本拦截时无引导，需手动执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/PinSnap.app
> ```
>
> 或在 **系统设置 → 隐私与安全性** 中点击 **仍要打开**。升级成功后请检查并重新授予屏幕录制权限。希望免去手动处理的，建议改用 Homebrew（`brew upgrade --cask solarisbytes/tap/pinsnap`）或上方一键脚本升级。

<details>
<summary><strong>发布流水线细节（维护者用）</strong></summary>

- **自动发布：** 推送 `v*` 标签（如 `v0.8.0`）或在 GitHub Actions 中手动触发 `Release` 工作流。
- **Homebrew Tap：** 配置 `HOMEBREW_TAP_TOKEN` Secret 后，正式版发布会同步更新 [`solarisbytes/homebrew-tap`](https://github.com/solarisbytes/homebrew-tap)。
- **本地打包：** `./Scripts/package-release.sh v0.8.0`（输出到 `.build/ReleasePackage/`）。
- **版本与构建：** `project.yml` 的 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION` 是营销版本与构建号单一事实源；发布 tag 必须与之相同，CI 与本地打包都直接使用这两个值。Debug 构建使用 `PinSnapReleaseChannel=NO` 仅手动检查，`Release`（含 `make install`）与官方发布包使用 `YES` 自动检查更新。

</details>

## 开发

需要 Xcode 16.0+（完整安装）和 [Homebrew](https://brew.sh)。本地开发默认使用 ad hoc 签名（Sign to Run Locally），不需要 Apple Developer 账号。

```bash
./Scripts/bootstrap.sh     # 安装工具并生成 PinSnap.xcodeproj
./Scripts/verify.sh --fast # 快速失败检查：仓库检查、lint、编译/类型检查与核心单测
./Scripts/fix.sh           # 验证前自动修复改动的 Swift 文件（格式与可自动修复的 lint）
./Scripts/verify.sh        # 格式检查、严格 lint、静态分析与全量测试
make run                 # 编译 Debug 并重启 PinSnap
make dev                 # 监听源码改动，自动重编译并重启
make help                # 查看所有 Make 目标（make dev 使用独立的 DerivedData-Dev）
```

`project.yml` 是工程配置唯一事实源，生成的 `PinSnap.xcodeproj` 不入库。

## 文档

- [贡献指南](CONTRIBUTING.md)
- [协作指南（AGENTS.md）](AGENTS.md)
- [待办清单（TODO.md）](TODO.md)

## 开源许可

[MIT](LICENSE) © solarisbytes
