# Swift 工程规范与质量策略

本文定义日常开发规范。架构决策见 [`adr/README.md`](adr/README.md)，AI 代理约束见根目录 `AGENTS.md`。

## 1. 工具分工

| 工具 | 职责 | 不负责 |
| --- | --- | --- |
| XcodeGen（`project.yml`） | 声明 target、scheme、构建设置，生成 `.xcodeproj` | 不做源码模板生成 |
| SwiftFormat | 缩进、换行、空格、换行宽度等确定性格式 | 语义正确性与并发安全 |
| SwiftLint | 代码坏味道、强制解包、命名、复杂度与自定义安全规则 | 替代格式化器或编译器类型检查 |
| Xcode 编译器 / `SWIFT_STRICT_CONCURRENCY` | 类型检查、Swift 6 严格并发检查、警告视为错误 | 运行时业务验证 |
| ShellCheck / actionlint | Shell 脚本与 GitHub Actions YAML 静态检查 | Swift 代码质量 |
| `Scripts/check-repo.sh` | Plist、权限位、Markdown 相对链接与文本换行卫生 | 替代 Git index diff |
| `xcodebuild analyze` | Clang 静态分析 | 覆盖所有 Swift 业务路径 |
| XCTest / Swift Testing | 单元测试和集成测试 | 真机权限与显示器手感验收 |
| GitHub Actions | 在干净 macOS 环境重复执行同一套脚本 | 替代本地完整验证 |

刻意只使用一套格式化器（SwiftFormat）和一套 linter（SwiftLint）。两者职责重叠的规则已在配置中关闭，避免互相改写对方格式。`.swiftformat` 设置 `--wrap-return-type never`，使多行函数签名的 `rethrows -> T {` 保持同行，与 SwiftLint `opening_brace` 兼容。

开发工具通过根目录 `Brewfile` 管理，不引入运行期第三方框架，也不把 linter 二进制或 `Pods` 提交进仓库。Xcode 工程文件不入库，`project.yml` 是唯一事实源。

## 2. 常用命令

首次克隆：

```bash
./Scripts/bootstrap.sh
./Scripts/verify.sh
```

日常命令：

```bash
./Scripts/format.sh       # 实际修改源码格式
./Scripts/lint.sh         # SwiftFormat --lint + SwiftLint strict
./Scripts/check-repo.sh   # ShellCheck、actionlint、Plist、链接、文本卫生
./Scripts/generate-project.sh
./Scripts/build.sh        # 默认 Debug；./Scripts/build.sh Release 构建 Release
./Scripts/package-release.sh <版本或标签> [输出目录] [构建号]  # 构建通用 Release、zip 与 update.json 发布产物
./Scripts/analyze.sh
./Scripts/test.sh         # 结果：.build/TestResults.xcresult
./Scripts/verify.sh       # check-repo + lint + analyze + test
```

新增、移动或删除源码文件，或修改 `project.yml` 后，重新生成工程。打开 Xcode 前运行：

```bash
./Scripts/generate-project.sh
open PinSnap.xcodeproj
```

所有脚本也可通过 `make help` 查看 Make 入口（如 `make lint`、`make check`、`make release`、`make verify`）。Makefile 只是薄封装，不在其中复制构建逻辑。日常手测可用 `make run`（编译并重启一次）或 `make dev`（即 `Scripts/dev.sh`：监听 `PinSnap/` 与 `project.yml` 变化，自动重编译并重启 App，构建失败时保留旧实例，`Ctrl+C` 关闭由它启动的进程）。`Scripts/dev.sh` 使用独立的 `.build/DerivedData-Dev`，避免 dev 监听器的本地签名构建与 `test.sh` / `analyze.sh` 并发改写同一 app 包；`Scripts/build.sh` 支持通过环境变量 `DERIVED_DATA_PATH` 指定构建目录。本地安装用 `make install`（即 `Scripts/install.sh`）：构建 Release、退出旧实例后用 `ditto` 安装到 `INSTALL_DIR`（默认 `/Applications`，不用 sudo；也可传 `~/Applications`），卸载用 `make uninstall`（即 `Scripts/uninstall.sh`）。

### 可选 pre-commit

```bash
./Scripts/setup-hooks.sh
```

该脚本只设置当前仓库的 `core.hooksPath` 为 `.githooks`，不改全局配置。它只跑速度较快的 lint；完整 verify 由开发者和 CI 执行。不要用 `--no-verify` 常态化跳过检查。

## 3. Swift 语言与并发规范

- 当前使用 Swift 6 语言模式、严格并发检查和 warnings-as-errors。配置是底线，不用 `@unchecked Sendable`、无依据的 `nonisolated` 或强制类型转换把警告压过去。
- AppKit UI、窗口控制器、菜单和鼠标/键盘事件处理默认处于 `@MainActor`。
- 后台任务只处理值类型的图像数据、纯几何或独立解析工作；通过 async/await 返回结果，回主线程后再更新 UI。
- 跨 actor 传递的数据优先使用值类型（`struct`）；引用类型跨并发域时必须证明其安全，不轻易声明 `@unchecked Sendable`。
- 生命周期长、可取消的异步任务保存在明确所有者中，取消会话时同时取消任务；不随意用游离的 `Task {}` 捕获 self 形成不可控生命周期。
- 闭包捕获优先显式思考强弱引用；`[weak self]` 后按整段操作语义决定是否 `[strong self]`，不要机械地在每个语句后 `guard let self`。
- 优先 `guard` 提前返回；可恢复的输入/权限/IO 错误使用带上下文的 `Error`，不在产品代码使用 `fatalError` 或强制解包（真正不可恢复的程序不变量也需写明原因）。
- 字典、Set 遍历顺序不稳定；截图窗口列表、OCR 结果等需要确定输出顺序的地方显式排序或使用输入顺序。
- 类型名使用 UpperCamelCase，方法/属性 lowerCamelCase；缩写遵循系统风格（`URL`、`ID`、`PNG` 等）。文件名与主要类型一致，扩展文件命名 `Type+Feature.swift`。

## 4. 架构与可测试性边界

- AppKit 适配层（窗口、View、NSEvent、NSPasteboard）与纯业务逻辑分离。纯逻辑放在不依赖窗口实例的类型中，方便无 UI 单元测试。
- 坐标转换、选区规范化、像素对齐、围绕光标缩放、旋转后 frame、颜色转换属于**纯函数优先**模块，必须配确定性测试。
- 权限、热键、屏幕截取、剪贴板、文件系统、当前时间属于系统副作用，通过轻量协议或注入参数隔离。测试不弹真实权限框、不依赖物理多屏、不读写用户真实剪贴板。
- 不为“可 mock”给所有类型套一层空协议；只有在需要替换系统副作用、控制依赖方向或编写测试时才抽象。
- 避免全局可变单例。服务可由 App 层组合根（composition root）创建，再注入会话/管理器。
- 不使用 KVO/swizzle 掩盖控制流问题；能用目标-动作、闭包回调、Combine/async stream 清晰表达时选最简单且生命周期可控的方式。
- 目录按领域组织而非按文件类型堆满 `Models/`、`Views/`，避免提前拆出过度零碎的微小程序包。

## 5. 测试策略

### 分层

1. **纯单元测试（主体）**
   - 新纯逻辑可用 Swift Testing（`@Test`、`#expect`）；需要 Objective-C 运行时、AppKit 宿主集成或 XCTest 特殊断言时用 XCTest。同一个小测试目标内不要无理由混写同一功能的两套框架。
   - 测试名称表达行为和条件，不仅叫 `test1`。一个测试聚焦一个可说明的行为。
   - 必测边界：空值、最小/最大、负坐标、1x/2x/非整数 scale、边界像素、重叠区域、权限拒绝、取消竞态。
2. **App 宿主集成测试**
   - 使用 `PinSnapTests` target。验证依赖 AppKit 的窗口属性、配置、模型转换，但不调用真实截图权限。
3. **UI / 手工验收**
   - 菜单栏、全局热键、全屏 Space、多显示器、输入法、屏幕录制权限提示对 XCUITest 成本高，放在后续核心链路稳定后少量建设。
   - 因此刻意不创建“只能启动 App 然后断言 true”的空 UI 测试 target。当前用单元测试验证纯逻辑与启动配置，用 CI 保证可构建和测试，真机交互按 PR 模板的“需人工真机验证”项与对应 ADR 约束人工验收。

### 测试纪律

- 测试相互独立、顺序无关、可重复运行；不依赖执行先后或共享文件残留。
- 不用固定 `sleep` 等待竞态（例如固定睡 30ms 后断言后台没做事）：负断言优先 `await task.value` 或可控门闩（continuation），正断言使用带明确超时 deadline 的条件等待（如 2 秒超时）和事件通知。
- 不为了覆盖率写只测 getter 的低价值断言；优先覆盖会直接导致截错位置、贴错大小、残留窗口、泄漏隐私的逻辑。
- CI 开启 scheme 覆盖率收集，用于观察趋势，暂不设一刀切百分比门槛（防止为数字写无效测试）。

## 6. 运行时诊断、性能测量与 ADR

### Main Thread Checker

- `project.yml` 在 scheme 的 `run` 和 `test` 中显式设置 `disableMainThreadChecker: false`（XcodeGen 对默认值省略 XML 属性，Xcode 默认开启 Main Thread Checker）。
- 本地 Xcode Run/Test 与 `xcodebuild test` 都应保留此检查。命中主线程检查时不要关闭开关，应把对应 AppKit 操作移回 `@MainActor` 并补充回归测试。
- 静态分析无法替代此运行时检查；TSan 只在并发代码增多后按需单独运行。

### OSSignposter 性能埋点

统一使用 `PinSnap/Utilities/PerformanceSignpost.swift`，避免散落区间状态或忘记 `endInterval`：

```swift
let image = try PerformanceSignpost.measure("CaptureScreen") {
    // 同步耗时工作
}

let text = try await PerformanceSignpost.measureAsync("RecognizeText") {
    // 异步耗时工作
}

PerformanceSignpost.emitEvent("CaptureHotKeyPressed")
```

- 区间名使用短的 `StaticString` 常量（如 `CaptureScreen`、`RenderAnnotations`、`SavePNG`），不要拼接用户输入、文件名或随机 ID 造成高基数标签。
- 工具使用 `Bundle.main.bundleIdentifier` 作为 subsystem、`performance` 作为 category；在 Instruments 的 Points of Interest 或 OSLog 控制台中按 category 过滤。
- 测量封装通过 `defer` 保证同步/异步闭包抛错时也结束区间；离散事件只用来标记会话开始、取消等时间点，不用它代替错误处理。
- 优先在实际跨服务边界埋点，不要给每个小函数包一层测量，避免日志与符号点噪声。

### 架构决策记录（ADR）

架构决策放在 `docs/adr/`，索引与模板规则见 [`adr/README.md`](adr/README.md)。只记录难以逆转或影响多方协作的决定；推翻旧决策时新增编号替代，不篡改历史结论。

## 7. 日志、错误与隐私

- 使用系统 `OSLog.Logger`（按子系统/类别创建），不要用散落 `print`；SwiftLint 会拦截直接 `print()`。
- 日志用于诊断状态变化、耗时和错误类别，不记录截图内容、OCR 文本、剪贴板文本、完整用户路径或窗口标题。
- 确需记录敏感字段时使用统一隐私标记，并牢记 `.private` 也不能成为随意记录敏感数据的理由。
- 面向用户的错误信息说明发生了什么、用户下一步怎么做（重试权限、打开系统设置、更换快捷键），不把底层英文 `NSError` 原样堆给用户。

## 8. 签名、权限与 Entitlements

- 仓库开启 App Sandbox，默认使用 **ad hoc 签名**（`CODE_SIGN_IDENTITY = "-"`，即 Xcode 的 Sign to Run Locally）。不需要 Apple ID、付费 Developer 账号或开发者证书，本地可以直接运行、测试并使用沙盒。
- `Scripts/build.sh` 会读取被 Git 忽略的 `.env.signing.local` 中的 `CODE_SIGN_IDENTITY` / `DEVELOPMENT_TEAM`（显式环境变量优先）来固定本机 TCC 签名身份；这会让本地构建变为开发者证书签名并可能带 `get-task-allow`。核对沙盒或发布权限时应以 `codesign -d --entitlements` 检查实际产物，不能仅凭“本地默认 ad hoc”推断。
- `project.yml` 对 Release 配置设置 `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO`（否则 Xcode 对 ad hoc Release 也会注入 `get-task-allow`）；Debug 保持默认可调试。`Scripts/package-release.sh` 同时作为发布产物硬门禁，强制校验预期 Bundle ID、ad hoc 签名、`app-sandbox`、`network.client`、无 `get-task-allow`、`arm64 + x86_64` 通用架构和 `PinSnapReleaseChannel=YES`（策略支持 `--verify-app-policy` 独立测试）。
- ad hoc 签名下测试屏幕录制权限属于正常本地工作流。如果重新构建后 macOS 要求重新授权，通常与 TCC 识别到的应用代码签名身份/二进制哈希变化有关；在系统设置中移除旧项或重新开关授权后重试即可，不需要为此购买开发者账号。
- 只声明真正需要的 entitlements。全局热键若使用 Carbon 不应添加 Accessibility 权限；不得为了方便申请全磁盘访问。`com.apple.security.network.client` 仅用于 GitHub Releases 版本检查（见 ADR-0004）。
- GitHub Releases 产物按 ADR-0004 使用 ad hoc 签名与 App Sandbox，更新机制为客户端周期检查 + 非模态提示 + 浏览器下载，不静默替换自身；Developer ID、Hardened Runtime、notarization 与真正自动替换安装留待后续独立 ADR 决策。

## 9. Pull Request / 提交检查清单

- [ ] `./Scripts/verify.sh` 本地通过（含仓库卫生检查、严格 lint、分析与测试）。
- [ ] 修改文件后重新运行 XcodeGen，且没有直接手改生成后的 `.pbxproj`。
- [ ] 新增纯逻辑包含边界测试；未引入真实权限弹窗、剪贴板污染或固定 sleep。
- [ ] SwiftFormat 与 SwiftLint strict 无告警，编译器 warnings-as-errors 通过。
- [ ] 未提交 `.build`、`.xcodeproj`、证书、用户配置或测试敏感截图。
- [ ] 需求或工程规范变化已同步对应文档（产品规则不改写进 `AGENTS.md`）。

第三方 GitHub Actions 固定到完整 commit SHA（注释保留对应版本 tag 便于阅读），由 Dependabot 定期提交 SHA 更新；不在自托管 runner 上直接执行可变 tag。

CI 与 Release 流水线统一使用仓库自托管 runner（标签 `[self-hosted, macOS, ARM64]`，当前为所有者 Mac 上的 `mac-arm64-01`，避免 GitHub 托管 `macos-*` 池容量排队导致无法合并或发版），工具链随本机 Xcode 更新。自托管 runner 安装于 `<runner-dir>`，以 launchd 服务运行（管理命令：`./svc.sh start|stop|status`）；需保持该机器开机且已登录才能执行流水线。CI 额外执行 Release build 验证编译。

自托管 runner 安全与分支保护约束：

- **禁止 fork PR 在自托管 runner 上执行代码**：`ci.yml` 的 `verify` job 必须保留条件 `if: github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository`（fork PR 的 job 会被跳过而不在本机运行，因此也不要把外部贡献者的 fork PR 当作已完成完整测试）。不得为了让 fork PR 跑测试而移除该条件，除非将测试拆回 GitHub 托管 runner。
- **分支保护保留逃生口**：`main` 保留 `verify` 必需状态检查（`strict=true`）与 PR 合并要求，但关闭 `enforce_admins`，以便在自托管 runner 离线等异常情况下管理员可通过 `--admin` 紧急合并。

工程配置声明 Xcode 16.0 兼容级别；本机可以使用更高 Xcode 版本，但若引入更高版本独有的工程对象格式，需评估协作者的最低 Xcode 版本，并在本机升级 Xcode 后留意 warnings-as-errors 下的新告警。
