# ADR-0004：GitHub Releases 分发流水线与客户端定期版本检查

- 状态：Accepted

## 背景与约束

产品已决定从“仅本地构建”推进到通过 GitHub Releases 对外提供 Release 构建产物（更新 ADR-0003 中“分发渠道未决定、不做发布流水线”的部分决策）。同时 App 需要定期检查新版本。当前仍保持个人项目无 Apple Developer 付费证书的约束，构建产物默认继续使用 App Sandbox 与 ad hoc 签名；客户端无第三方运行期依赖（遵循不未经同意引入运行库的规则）。

App Sandbox 默认禁止出站网络，但允许按需声明最小 `com.apple.security.network.client` 权限。ad hoc 签名 + 沙盒组合下，客户端自动下载并无感替换 `/Applications` 内的自身 `.app` 既受沙盒写权限限制，也会触发 Gatekeeper 拦截与 TCC 权限失效风险。

## 决定

- 新增 `.github/workflows/release.yml`（runner 使用 `macos-latest`（与 CI 一致））：支持推送 `v*` 标签或手动输入版本号触发；复用 `./Scripts/package-release.sh` 覆盖 `MARKETING_VERSION`（与 tag 版本一致）和 `CURRENT_PROJECT_VERSION` 构建通用二进制（arm64 + x86_64），经 `codesign --verify` 校验后打包 `PinSnap-<version>.zip`，同时产出内容相同的固定名称 `PinSnap.zip`（供 README 一键 Bash 安装直链使用），上传 `Scripts/install-latest.sh` 安装脚本附件（同卷暂存验签 + 原子替换，失败保留旧 App），并生成固定文件名清单 `update.json`（含版本号、下载地址、发布页地址、SHA256）。
- 使用 runner 自带 `gh` CLI 创建或更新 GitHub Release 并上传资产，不新增第三方 GitHub Action 或 Swift 运行期依赖。带预发布后缀的版本标记为 GitHub prerelease，避免污染 `/releases/latest` 稳定通道。
- 客户端新增无第三方依赖的更新检查（`PinSnap/Update/`）：
  - 读取 `https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json` 固定资产地址，避免 GitHub API 匿名限流；`URLRequest` 忽略本地缓存、超时 15 秒。
  - 版本比较遵循 SemVer 2.0（`v` 前缀、预发布与构建元数据）；清单校验强制 HTTPS、host 为 `github.com` 且路径位于本项目 `releases/` 前缀内、禁止 URL userinfo 凭据、SHA256 非空时校验 64 位 hex 格式。
  - 使用专用 ephemeral `URLSession`（请求空闲超时 15s、总资源超时 30s，无本地缓存），避免慢滴漏请求长期占用 `isChecking` 锁死后续检查。
  - 正式 Release 渠道包（`PinSnapReleaseChannel == "YES"`）默认开启自动检查，周期 6 小时并在启动时按上次成功检查时间补检（UserDefaults 持久化开关与上次成功时间）；本地开发构建默认不自动检查但可手动检查。若清单 `minimumSystemVersion` 高于本机系统，则提示需升级 macOS 而不提示下载。
  - 后台自动发现新版本只通过非模态 toast 和菜单项提示，不弹窗抢焦点；手动触发或点击版本入口时展示非模态窗口，按钮通过 `NSWorkspace` 在浏览器中打开下载链接/发布页。
- entitlements 增加最小出站网络权限 `com.apple.security.network.client`（仅用于访问 GitHub 更新清单）。本轮不引入 Developer ID、Hardened Runtime、公证或 Sparkle。

## 后续实现补充（不改变 ad hoc 与手动下载决策）

- CI 与 Release 当前已统一改为自托管 runner（`[self-hosted, macOS, ARM64]`），替代早期正文中的 `macos-latest` 描述；第三方 GitHub Actions 固定到完整 commit SHA。
- 一键安装脚本除 `codesign --verify` 外，还会核对预期 Bundle ID 与 ad hoc 签名；官方 `latest/download/PinSnap.zip` 默认从同通道 `update.json` 读取 SHA256 与版本号并核对。只有经过该校验的官方直链包才自动清除 quarantine；自定义 URL 包保留隔离属性，不自动去除 Gatekeeper 提示。自定义包也可通过 `PINSNAP_SHA256` 显式要求哈希匹配。
- `Scripts/package-release.sh` 在打包前硬校验 ad hoc 签名、Bundle ID、沙盒、`network.client` 与无 `get-task-allow` 权限及双架构，避免环境变量误覆盖签名策略；官方安装清单缺 SHA/版本字段时 fail-closed。

## 后果与取舍

- 收益：零第三方运行依赖、不破坏沙盒与 ad hoc 开发体验，能稳定完成发版、版本号对齐与客户端周期检查；无 GitHub API 限流风险；下载与更新交互全部非模态，避免已证实的 `NSAlert` 玻璃子窗口问题。
- 代价：ad hoc 包无 Apple 公证，跨机器首次安装仍需用户右键“打开”或在隐私设置放行；替换后屏幕录制权限可能需重新授权；更新只做到“检查 + 提示 + 浏览器下载”，不做无感自替换，也无法离线验证远端包签名可信链（SHA256 随同一 GitHub 渠道发布，仅作信息校验）。
- 未来若需真正的自动下载替换安装，应升级至 Developer ID + 公证（或经验证的自签更新协议与权限设计），并重新评估 Sparkle 2 或专用外部更新器，再立新 ADR 替代本方案的更新部分。
