---
name: security-and-hardening
description: Security review and hardening for native macOS Swift/AppKit apps — sandbox and entitlements, TCC permissions, screen capture and clipboard privacy, untrusted image/text decoding, file/bookmark boundaries, safe process/URL handling, Keychain, dependencies, CI, and local data lifecycle. Use when implementing or auditing permissions, screenshots/OCR, clipboard, files, external input, IPC/processes, network, secrets, or release hardening. Skip pure formatting or trivial internal geometry changes with no external input or privileged effect.
---

# Security and Hardening（原生 macOS / Swift）

目标不是罗列 OWASP Web 检查项，而是保护本机用户的数据、权限、文件和隐私，同时保持工具轻量可运行。把每个跨边界输入当作不可信数据，把每项系统权限当作需要明确理由的授权。

## 工作模式与边界

根据用户指令选择模式：

1. **安全开发（默认在写相关功能时执行）**：在设计和实现时应用下方规则，并为拒绝路径写测试；不要为了“安全”阻塞无关的普通业务开发。
2. **安全审查（用户要求安全审计/审查）**：默认只读，不改代码。输出威胁模型、可达证据、严重度、最小修复与验证方案；等用户确认后再修复。
3. **修复模式**：先给出简短问题与修复边界，再做最小改动、补反例测试并运行仓库验证脚本。

安全审查发现的是**具体可达风险**，不是“凡是可能有危险都报 Critical”。每条 finding 必须给出真实入口、前置条件、数据流证据和影响。

## 1. 先建最小威胁模型

开始相关功能或审查前，快速列出：

- **保护资产**：屏幕图像（常含密码/聊天/代码/密钥）、剪贴板内容、OCR 文本、颜色/文本卡片、用户选择的保存路径、未来可能存在的 API token、应用配置。
- **潜在攻击者或风险源**：
  - 本机另一个低权限进程（可向剪贴板写恶意/超大内容、创建同名或符号链接文件）；
  - 精心构造的图像、颜色/文本串、文件名或外部 URL；
  - 另一个能看到屏幕或误触穿透贴图的人；
  - 恶意或被攻破的第三方依赖、CI action 或构建脚本（若未来引入）。
- **入口与信任边界**：F1/F3 等用户触发、NSPasteboard、ScreenCaptureKit/CGImage 解码、Vision OCR、NSSavePanel/NSOpenPanel URL、security-scoped bookmark、自定义 URL scheme/Apple Events/Process（若未来添加）、网络 URLSession（若未来添加）。
- **明确不在威胁模型中的内容**：例如本机 root 用户可读取进程内存——普通沙盒应用无法防御 root；但不应因此放弃对同权限进程、日志、磁盘文件和屏幕窥视的防护。

## 2. 三级规则

### Always Do（必须做到）

- **最小权限**：只声明实际使用的 App Sandbox entitlements 和 TCC 权限；先请求用户动作触发权限，不启动即要一串权限。
- **外部输入有界**：剪贴板文本、图像像素数、文件名/路径、标注数量、OCR 结果和收藏/历史数据都要有明确大小、数量或超时边界。
- **按用户意图访问数据**：截图只在用户明确触发时进行；剪贴板只在 F3 或用户点“贴图/复制”时读取，不做后台持续轮询监听。
- **本地隐私默认**：截图、OCR、剪贴板图像与文本默认只存内存、本地处理，不上传、不写分析日志、不进崩溃描述字符串。
- **安全文件写入**：通过 `NSSavePanel`/`NSOpenPanel` 获取用户授权 URL；跨启动访问用 security-scoped bookmark 并配对 `startAccessing...` / `stopAccessing...`（`defer`）。
- **可安全恢复失败**：取消授权、取消保存、解码失败、权限拒绝时不退出到异常状态、不覆盖用户旧剪贴板、不破坏已有文件或正常贴图。
- **清理窗口与资源**：截图取消统一清理无边框全屏窗口、监听器和 `Task`；不可留下透明且拦截鼠标的 overlay。
- **秘密不落地到仓库**：密钥、token、私钥、provisioning 证书与口令不进源码、测试 fixture 或 Git 历史；`.gitignore` 忽略本机秘密文件，`.env.example` 只能放假占位符。

### Ask First（改动前必须征得用户确认）

- 新增网络通信、遥测、崩溃上传、云 OCR 或自动更新下载。
- 新增登录项自启动、launchd daemon、特权 helper、AppleScript/Apple Events 控制其他应用、自定义全局事件监听或 Accessibility 权限。
- 关闭 App Sandbox、关闭 library validation、新增 JIT、开放临时例外或修改签名/entitlements 来“绕过”系统限制。
- 把截图、OCR、剪贴板内容或文件路径持久化到磁盘，或新增截图历史库（会改变隐私和生命周期边界）。
- 引入第三方运行库、Swift 宏、二进制 XCFramework 或具有构建插件的 SPM 包。
- 读取/写入 iCloud Drive、其他应用容器或用户常用目录之外的共享位置，或使用安全作用域外的持久文件授权。

### Never Do（绝不作为常规解决方案）

- 绝不在日志、UI 错误弹窗或诊断文件中输出完整截图、OCR 文本、剪贴板正文、token 或敏感 URL 参数。
- 绝不为了省事关闭 App Sandbox、关闭 TLS 证书校验、允许任意网络 ATS 例外或使用 `disable-library-validation`。
- 绝不拼接字符串调用 `/bin/sh -c` / `zsh -c` 执行文件名、剪贴板内容或窗口标题。
- 绝不通过合成 Cmd+V、伪造鼠标键盘事件替用户操作其他应用来规避权限或剪贴板确认。
- 绝不把恶意/不可信 HTML、SVG、富文本或 URL 当可执行内容直接加载；不自动打开剪贴板里的链接、文件或应用。
- 绝不把 `print`、宽泛 `NSLog` 或未脱敏 `String(describing: error)` 当成安全的错误展示；底层错误可能包含完整路径。
- 绝不在文件保存失败、权限失败或 OCR 无结果时用空内容/空图片覆盖用户原有剪贴板或目标文件。

## 3. macOS 权限、沙盒与 Entitlements

### 权限不是一回事

- **App Sandbox**：限制进程能访问的文件、网络、IPC 等资源，由签名 entitlement 生效。
- **TCC（隐私与安全性）**：例如“屏幕与系统音频录制”，由系统针对具体应用身份记录用户授权，沙盒 entitlement 不能替代它。
- **Accessibility（辅助功能）**：本项目的 Carbon 全局热键和自身窗口事件不应需要它；确需新增时必须单独解释与征得同意。

### 检查规则

- 保持 `PinSnap/PinSnap.entitlements` 最小。沙盒应用文件访问优先 Powerbox（`NSSavePanel` / `NSOpenPanel`），不要用扩大临时例外替代正确书签。
- 检查生成后的实际 entitlements，而不是只看源文件。Debug 与测试宿主可能由 Xcode 额外注入 `get-task-allow` 或调试/测试所需的临时权限，应区分构建类型分析，并额外检查非调试 Release 产物：

```bash
APP='.build/DerivedData/Build/Products/Debug/PinSnap.app'
plutil -p "$APP/Contents/Info.plist"
codesign -d --xml --entitlements - "$APP"
codesign --verify --strict "$APP"
```

- 本地 ad hoc 签名不需要开发者账号；若权限状态因重编译变化，应解释 TCC 行为并引导重新开关/移除旧授权，不要为了“稳定权限”随意改变 Bundle ID 或关闭沙盒。
- 警惕环境变量和动态库注入配置：不在 launchd/应用包装脚本里设置 `DYLD_INSERT_LIBRARIES` 等；生产发布配置若未来增加，再审查 Hardened Runtime 例外。
- 锁屏、睡眠或用户会话切换时检查贴图隐私：包含截图内容的置顶窗口不应在锁屏界面或屏保上继续暴露。结合 `NSWorkspace` 会话/屏幕状态通知设计隐藏或暂停策略，并测试恢复后状态。

## 4. 不可信图像、文本与剪贴板

### 图像与解码

- 支持粘贴图像、文件 URL 图像或未来导入图像时，先检查**元数据里的像素宽/高与类型**，再决定解码；文件字节小不代表解码后 bitmap 小（解压炸弹）。
- 设定并文档化资源预算，例如最大总像素数、最大宽高、最大解码字节预算（具体数值随产品需求确定）；超限时报错并释放中间对象，不先全尺寸解码再检查。
- 优先 ImageIO `CGImageSource` 检查 properties、按目标尺寸解码；避免在主线程直接 `NSImage(contentsOf:)` 解码超大不可信文件。
- 不要把 `NSImage` 非空当成所有像素安全解码成功；绘制/导出仍可能失败，导出函数要能返回错误并捕获异常边界（Swift 错误而非依赖 NSException 控制正常流程）。
- 不凭扩展名信任格式；扩展名只作提示，最终类型由 ImageIO 可解码类型和实际解码结果确认。
- 不为了处理一个格式引入庞大原生 C/C++ 解码库；确需引入时审计更新、内存安全历史与模糊测试条件。

### 文本与富文本

- 剪贴板纯文本默认用普通 `NSTextField` / 文本控件显示，保持纯文本语义；不要用可执行 HTML/JS 的 WebView 渲染文本卡片。
- 谨慎使用 `NSAttributedString` 的 HTML 导入器：它可能解析附件、远程资源或复杂样式。默认纯文本，确需富文本时用白名单样式自绘或明确拒绝外链资源。
- 自动检测链接、颜色或路径只用于展示时也不要触发动作；点击打开 URL/文件必须限定 scheme（例如 `https`），并由用户显式点击/确认。
- 文本卡片长度、行数和布局成本需封顶；原始文本若允许复制完整内容，应与 UI 截断显示策略区分清楚，并在 UI 提示“仅显示部分内容”。

### 剪贴板礼仪

- 只有用户明确“复制结果/复制色值”等动作才写 `NSPasteboard`。
- 写入时尽量只声明必要类型，不无故清除粘贴板全部类型或留下应用私有标记干扰其他程序。
- 退出应用时**不要清空用户剪贴板**——那可能毁掉用户刚复制的重要数据。
- 单元测试通过注入的 pasteboard 抽象（如内存 fake）测试，禁止读写真实 `NSPasteboard.general`。

## 5. 文件、路径、书签与临时文件

- `NSOpenPanel`/`NSSavePanel` 返回的安全作用域 URL 只在授权范围内使用；访问前 `startAccessingSecurityScopedResource()`，结束后 `defer { url.stopAccessingSecurityScopedResource() }`，不要把返回 Bool 当成是否必须调用而不检查配对语义。
- 持久化 bookmark 使用适合当前沙盒的创建选项（需要跨启动持久访问时按文档使用 security-scoped bookmark），恢复时处理 `isStale`：刷新失败则丢弃并重新让用户选择，不能硬用失效路径。
- 不信任文件名和路径字符串：规范化后仍需在授权目录语义内使用；处理符号链接时考虑 `resolvingSymlinksInPath()` 与目标真实路径，但不要试图在公共共享目录靠字符串前缀防 TOCTOU。
- 不在 `/tmp` 使用可预测固定文件名写截图；确需临时文件时放在沙盒容器私有目录或 `FileManager` 安全创建的临时目录，限制 POSIX 权限为仅当前用户（0600/0700），并用 `defer` 删除。
- 原子写入（`.atomic` 或安全替换）减少半文件，但仍须处理空间不足、权限撤销、目标被替换、编码失败。保存失败不得先删除用户原来的同名文件。
- 删除文件只针对本次明确创建且已跟踪的临时文件；绝不根据未校验输入执行递归删除目录。

## 6. 进程、URL、网络与自动化（若未来添加）

### Process / 命令执行

- 能直接调用 Apple 原生 API（ImageIO、Vision、NSWorkspace、ScreenCaptureKit）就不要拉起外部命令。
- 必须执行固定工具时：
  - 设置固定绝对路径 `Process.executableURL`，不依赖可变 `PATH` 搜索同名恶意二进制；
  - 参数通过 `arguments: [String]` 数组逐项传递，不拼 shell 字符串；
  - 限制参数长度、枚举开关与超时，超时用受控终止并清理子进程管道，防止管道缓冲区写满死锁；
  - 读取 stdout/stderr 时设大小上限并持续排空，不在主线程同步阻塞等待。

### URL 与网络

- 当前产品默认离线。新增联网前必须明确目的、域名、数据字段和用户开关，且写入文档。
- 保留 ATS 默认保护，不添加 `NSAllowsArbitraryLoads`。外部请求使用 `https`，自定义证书 challenge 不能无条件接受 `serverTrust`。
- 敏感请求使用独立 `URLSessionConfiguration.ephemeral`（按需关闭 URLCache、Cookie 存储），设置超时与响应字节上限，限制重定向次数与目标 scheme/host，防把数据重定向到意外域名或本地内网服务。
- 下载文件按不可信数据处理：先落受限临时位置、校验大小与类型、不自动执行或打开。

### Apple Events / 自动化

- 未来若用 AppleScript/Apple Events 操作其他 App，需要明确 `com.apple.security.automation.apple-events` entitlement 与 Hardened Runtime 对应 entitlement（仅在对应分发构建中），按 bundle ID 最小目标控制，不接收未校验脚本字符串执行。

## 7. 内存安全、Keychain 与秘密管理

### Swift 与指针边界

- 优先 `Data`、数组和 CoreGraphics 值语义接口；必须接触 `UnsafePointer`/`UnsafeMutableRawBufferPointer` 时，将作用域限制在 `withUnsafeBytes` 等闭包内，不把临时 buffer 指针返回或跨异步保存。
- 注意 `Data` 与图像像素分配不是自动“安全擦除”的：释放引用、减少不必要复制即可；不要宣称 Swift 托管内存能被绝对零化。
- 文件大小转 `Int`、宽度×高度×字节数等计算使用安全乘法/检查溢出，防整数溢出导致越界分配。

### Keychain（未来存 token/密钥时）

- 凭证放 Keychain（`Security` 框架），不要放 `UserDefaults`、明文 plist、钥匙串以外的 JSON 或硬编码源码。
- 使用明确 service/account 与最小 access group；不为了测试方便设置过宽的 accessibility（锁屏后不可读通常更适合长期后台凭证）。
- 日志和错误信息不打印 `OSStatus` 以外的 secret 数据或完整钥匙串返回字典。

### 发现秘密已提交

1. 视为已泄露，先提醒用户在提供方**撤销/轮换**，单纯删除文件不够。
2. 清理当前工作树与 Git 历史（如用户授权）并检查 CI 日志/产物是否暴露。
3. 加防复发配置或测试，不用真实秘密格式造测试样例（测试用明显假的 `TEST_ONLY_...`）。

## 8. 依赖、SPM、宏与供应链

- 运行时依赖优先系统框架；引入 SPM 包前检查维护活跃度、许可证、传递依赖、是否包含 binary target、宏或构建插件。包插件/宏在构建机器上执行代码，属于高信任边界。
- 应用项目的 `Package.resolved` 应提交（若引入 SPM）；不要忽略锁定文件。升级依赖单独成变更，阅读 release note 与权限/脚本变化。
- CI 第三方 GitHub Actions 尽量固定到完整 commit SHA 而非可变分支/tag，并开启 Dependabot 更新固定值。
- 开发工具 Brewfile 虽只用于本地/CI，也能执行安装脚本；CI 和文档固定可信来源，不从个人 fork 无审查拉取脚本执行。
- 安全依赖检查可选 OSV-Scanner、GitHub Dependabot security alerts；不要因为某个工具当前未安装就声称“已做依赖漏洞扫描”。扫描到告警也要判断受影响版本与代码路径可达性。

## 9. CI 与构建脚本安全

- Workflow 保持最小 `permissions`（默认 `contents: read`）；给发布 job 写权限必须是独立显式流程。
- 默认使用 `pull_request`，谨慎对待 `pull_request_target`：绝不在能访问秘密的 `pull_request_target` job 中 checkout 并执行不可信 PR 代码。
- 不把不可信的 PR 标题、分支名、commit message 直接插值进 shell `run:`；需要时通过环境变量传值并仍按不可信字符串处理，避免表达式直接拼接导致 shell 注入。
- 不在 CI 上传构建目录里的用户配置、DerivedData 中可能含环境路径信息以外的秘密或真实截图 fixture。
- `CODE_SIGN_IDENTITY=-` 的本地/CI ad hoc 签名不会泄露密钥；若未来接入 Developer ID 证书，证书密码与私钥只放 GitHub Secrets，临时 keychain 在 job 结束后清理。

## 10. 安全测试矩阵

单元测试全部使用 fake/in-memory 边界，优先注入以下反例：

- 剪贴板为空、多种表示优先级、超大文本、图片元数据尺寸超限/损坏编码；
- 权限返回未授权、拒绝、请求后仍未生效，截图服务抛错或慢返回后被取消；
- 保存面板取消、目录不可写、磁盘写入失败、bookmark stale/无法访问、路径含空格/换行/Unicode；
- 输出编码失败或打码导出失败时旧剪贴板与旧文件保持不变；
- OCR 空结果/失败时不覆盖原剪贴板；
- 锁屏/会话切换时敏感贴图的隐藏策略（可在状态逻辑层单测）；
- entitlements/plist 配置检查：源码 entitlements 只声明预期权限；二进制检查区分 Debug/测试宿主注入项与 Release 项，确认没有意外 `NSAllowsArbitraryLoads`、生产环境 `get-task-allow` 或未解释的沙盒例外。

命令行验证（不要只检查源码 plist）：

```bash
./Scripts/verify.sh
APP='.build/DerivedData/Build/Products/Debug/PinSnap.app'
codesign -d --xml --entitlements - "$APP"
plutil -p "$APP/Contents/Info.plist"
```

如已引入 SPM 外部依赖，再额外运行对应依赖图和漏洞扫描命令（先确认命令在当前工具链真实存在）：

```bash
swift package show-dependencies
```

## 11. 安全审查报告格式

安全审查按以下结构简洁输出：

1. **结论与信任边界摘要**：审查范围、资产、攻击者/输入源、总体结论。
2. **Findings（Critical → Low）**：每项给出
   - 严重度与类别（`Privacy`、`Sandbox/TCC`、`File/Path`、`Untrusted Decode`、`Process/URL`、`Secrets`、`Supply Chain/CI`、`Memory Safety`）；
   - 可达证据：`path:line`、输入与调用链、前置条件；
   - 最坏与最可能实际影响；
   - 最小修复（优先移除危险能力而非加补丁式过滤）与反例测试。
3. **已确认的安全控制**：列出实际从代码、entitlements、测试或配置验证到的控制。
4. **需真机/系统确认项**：TCC 弹窗与持久性、锁屏行为、沙盒容器访问、签名的 entitlements 等，标为 `UNVERIFIED` 而非假定安全。

严重度参考：

- **Critical**：秘密/私钥泄露到仓库或公开产物、恶意输入导致远程代码执行、无授权持续上传或大规模外泄截图。
- **High**：敏感截图/剪贴板数据非预期外泄或落盘、沙盒/文件权限被实质绕过、shell 命令注入可达、保存失败破坏用户原文件。
- **Medium**：可被本机输入触发的明显内存/CPU 耗尽、锁屏暴露敏感贴图、权限失败恢复错误、第三方依赖缺少关键校验但有触发条件。
- **Low**：防护深度不足、日志暴露非敏感内部路径、配置缺少冗余检查且已有上游控制缓解。

不要用 Web 专属条目（如 CSRF、httpOnly Cookie、SQL 参数化）凑报告；只有项目未来真的引入对应技术栈时才检查它们。
