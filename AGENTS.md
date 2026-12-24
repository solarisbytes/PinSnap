# AGENTS.md

本文件只说明在本仓库中工作的执行约定。产品需求、功能优先级和阶段验收规则统一维护在 `docs/REQUIREMENTS.md`，不要在本文件重复或改写它们。

## 仓库概览

- 原生 macOS 应用，使用 AppKit，最低部署版本为 macOS 14.0。
- 工程由 XcodeGen 生成：`project.yml` 是唯一事实源，`PinSnap.xcodeproj` 是本地生成物且不入库。
- Swift 使用 6.0 语言模式、严格并发检查和 warnings-as-errors。
- 开发工具由 `Brewfile` 管理：XcodeGen、SwiftLint、SwiftFormat、ShellCheck、actionlint。
- 最低使用 Xcode 16.0 生成/编译；XcodeGen 配置中的工程兼容版本固定为 16.0。
- 当前仅有最小启动骨架与宿主单元测试；业务实现范围以用户当前指令和需求文档为准。

## 开始前

1. 先运行 `git status --short`，保留并避免覆盖用户已有的未提交修改。
2. 涉及功能行为、界面或交互时，阅读 `docs/REQUIREMENTS.md` 中对应章节；不要只凭历史对话猜测需求。
3. 涉及目录结构、并发、测试或日志时，阅读 `docs/ENGINEERING.md`。
4. 修改代码前先确认它属于用户当前要求；不要顺手提前实现后续阶段功能或做大范围重构。

## 目录与文件入口

- `project.yml`：target、scheme、依赖和构建设置。
- `PinSnap/`：应用源码、Info.plist 与 entitlements。
- `PinSnapTests/`：单元测试与 App 宿主集成测试。
- `Scripts/`：本地与 CI 共用的校验脚本。
- `.agents/skills/`：项目本地 skills（同名时优先使用项目版本；含 `release`、`first-principles-audit`、`security-and-hardening`）。
- `.github/workflows/`：CI 与 GitHub Releases 打包发布配置。
- `docs/REQUIREMENTS.md`：产品需求与验收标准。
- `docs/ENGINEERING.md`：工程、并发与测试规范。
- `docs/adr/`：难以逆转的架构与工程决策记录。

新增、移动或删除 Swift 文件，或修改 `project.yml` 后，必须重新生成工程。不要直接手改生成后的 `.pbxproj`。

## 常用命令

在仓库根目录执行：

```bash
./Scripts/bootstrap.sh          # 首次安装 Homebrew 工具并生成工程
./Scripts/generate-project.sh   # 根据 project.yml 生成工程
./Scripts/format.sh             # 实际改写 Swift 源码格式（非只读）
./Scripts/lint.sh               # SwiftFormat 检查 + SwiftLint strict（只读源码）
./Scripts/check-repo.sh         # Shell/Workflow/Plist/链接/文本卫生检查
./Scripts/build.sh              # Debug 构建（传 Release 构建发布配置）
./Scripts/dev.sh                # 监听源码自动重编译并重启 Debug App（等价 make dev）；make run 单次构建重启
./Scripts/install.sh            # 构建 Release 并安装到指定目录（默认 /Applications，等价 make install）
./Scripts/uninstall.sh          # 卸载 PinSnap.app 并清理本地偏好（默认 /Applications，等价 make uninstall）
./Scripts/package-release.sh    # 打包 Release 通用二进制 zip + update.json（供 GitHub Releases 流水线与本地产物验证）
./Scripts/analyze.sh            # Xcode 静态分析
./Scripts/test.sh               # 运行单元测试
./Scripts/verify.sh             # lint + analyze + test + git diff --check
```

约定：

- 脚本使用 `.build/DerivedData`；测试结果写入 `.build/TestResults.xcresult`，二者均被 Git 忽略。
- 本地构建与测试默认使用 ad hoc 签名（`CODE_SIGN_IDENTITY=-`，即 Sign to Run Locally），不需要 Apple Developer 账号或证书。不要把 Developer ID、公证或付费账号写成日常开发前提。
- 查看 `.xcresult` 摘要可用 `xcrun xcresulttool`；失败时从完整 `xcodebuild` 输出和结果包定位原因，不只截最后几行报错。

## 编码约定

- 遵循 `.swiftformat` 和 `.swiftlint.yml`；需要调整格式时优先运行 `Scripts/format.sh`，不要手工对抗格式化器。
- 使用 4 空格缩进。避免可恢复路径上的 `force unwrap`、`force try` 和 `fatalError`。
- AppKit UI 和窗口生命周期默认在主 Actor 隔离上下文中处理。不要用无依据的 `@unchecked Sendable`、`nonisolated(unsafe)` 绕过并发编译检查。
- 纯计算逻辑与窗口、系统服务分开，保持可独立测试。只在系统副作用或跨边界测试确有需要时引入协议抽象。
- 日志使用 `OSLog.Logger`，不使用 `print()`；不记录敏感用户数据、凭据或大段原始内容。
- 不新增运行期第三方依赖，除非用户明确同意。开发工具依赖优先通过 `Brewfile` 声明。
- 需要修改 entitlements、沙盒或隐私权限声明时，采用最小权限并同步相关工程文档。

## 测试要求

- 新增纯逻辑必须补对应测试，重点覆盖边界、异常和确定性行为。
- 新纯逻辑测试可使用 Swift Testing（`@Test`、`#expect`）；AppKit/XCTest 特性场景可使用 XCTest，遵循 `docs/ENGINEERING.md` 的选择原则。
- 单元测试不得触发真实权限弹窗、污染用户剪贴板、依赖物理多屏布局或使用固定 `sleep` 等待竞态。
- 测试应相互独立、顺序无关、可重复运行。
- 当前没有业务 UI 自动化测试；凡无法自动覆盖的权限、窗口层级、多显示器和交互行为，在交付说明中列为“需真机手动验证”，不得宣称已验证通过。

## 推荐工作流程

1. 阅读相关代码与文档，确认最小改动方案。
2. 实现代码与测试；新增文件后运行 `./Scripts/generate-project.sh`。
3. 格式化并执行完整验证：

   ```bash
   ./Scripts/format.sh
   ./Scripts/verify.sh
   ```

   也可使用 `make help` 查看等价 Make 入口。`verify.sh` 不依赖 `git diff --check` 做仓库卫生门禁，因为它无法覆盖未跟踪文件和 CI 干净工作区。

4. 检查 `git diff` 和 `git status --short`：
   - 没有无关修改或用户文件被覆盖；
   - 没有 `.build/`、`.xcodeproj/`、`.xcresult`、证书或个人 Xcode 状态文件进入待提交范围；
   - 脚本和生成配置一致，文档没有过时描述。
5. 汇报修改文件、核心变化、实际运行的命令与结果、尚未验证的项目。

## 文档维护边界

- 产品需求、交互规则和阶段验收变化：更新 `docs/REQUIREMENTS.md`。
- 编码、并发、测试、lint 或签名策略变化：更新 `docs/ENGINEERING.md` 及相关配置文件。
- 常用脚本或环境准备方式变化：同步更新 `README.md` 和本文件。
- 新增难以逆转的架构决策时在 `docs/adr/` 新建编号 ADR 并更新其 README 索引；不要把产品需求正文复制进 `AGENTS.md`。

## 安全与 Git 边界

- 不执行 `git reset --hard`、强制清理未跟踪文件、改写历史或强制推送。
- 不擅自 commit、push、创建 PR；除非用户明确要求。
- 不修改全局 Git 配置。`Scripts/setup-hooks.sh` 会修改当前仓库的 `core.hooksPath`，仅在用户需要启用 hooks 时运行。
- 不读取、打印或提交证书、私钥、token 等敏感文件。不要用跳过 hooks（如 `--no-verify`）掩盖失败。
