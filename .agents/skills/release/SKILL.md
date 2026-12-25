---
name: release
description: PinSnap 项目的 GitHub Releases 发布、版本验证与更新通道运维流程。用于用户要求发版/发布 Release、打 v* 标签触发流水线、本地打包发布产物、验证 update.json 是否可被客户端检查到，或需要撤回有问题的 stable 更新版本时使用。只涉及本地普通构建而不对外发布时不要触发远端发布。
---

# PinSnap Release 发布流程（PinSnap）

目标：安全、可重复地通过 GitHub Releases 发布 PinSnap，并确保客户端的 `UpdateService` 能真正发现这次发布。不要只以“workflow 显示绿色”作为发布成功标准——客户端只认 `/releases/latest/download/update.json` 与其中指向的 zip。

## 执行边界与安全规则（最高优先级）

1. **外部副作用必须确认**：commit、`git push`、推 tag、`gh workflow run`、`gh release create/edit/upload/delete` 都会写入远端或公开可见。执行前向用户展示：目标版本/tag、commit SHA、触发方式（推 tag 还是手动 dispatch）、是否为 prerelease，得到用户明确确认后再执行。用户已在本轮明确给出该版本的发布指令时，视为对该版本发布的确认。
2. **Git 安全底线**：不修改全局/本地 Git 配置，不 `--no-verify` 跳过 hooks，不强推或删除远端 tag（`--force` / `git push origin :refs/tags/...`）。已发布版本出错时用“移出 stable 通道 + 发新版本号”处理，不改写已发布历史。
3. **产物隔离**：所有本地产物只放 `.build/`（已被 Git 忽略），绝不提交 zip、`.app`、`update.json`、证书或密钥文件。不在输出中打印 token。

## 阶段 0：契约与仓库状态预检（只读）

在动版本或跑流水线前逐项核对：

```bash
git status --short
git branch --show-current
git remote get-url origin
git tag --sort=-version:refname | head -10
git ls-remote --tags origin 2>/dev/null | tail -20 || true
gh release list --limit 10 2>/dev/null || true
```

检查并处理以下**跨文件硬契约**（任何一处改动都必须三处同步，发现漂移先停下来向用户说明）：

| 契约项 | 位置 1（客户端） | 位置 2（打包/CI） | 期望值 |
| --- | --- | --- | --- |
| 仓库 slug | `PinSnap/Update/UpdateService.swift` 的 `defaultRepositorySlug` 与 `defaultManifestURLString` | `Scripts/package-release.sh` 的 `REPOSITORY_SLUG` 默认值（CI 传入 `${{ github.repository }}`） | `solarisbytes/PinSnap` |
| 清单文件名 | `defaultManifestURLString` 结尾 `.../latest/download/update.json` | `package-release.sh` 输出 `update.json`；`release.yml` 上传 `MANIFEST_PATH` | 固定文件名 `update.json`（不可带版本号） |
| zip 命名 | 清单里的 `downloadURL` 末尾 | `package-release.sh` 的 `PinSnap-$VERSION.zip` 与 `release.yml` 里的 `PinSnap-${VERSION}.zip` | 完全一致 |
| 营销版本 | `project.yml` 的 `MARKETING_VERSION`（`Info.plist` 绑定 `$(MARKETING_VERSION)`） | tag 去 `v` 后必须等于该值；`package-release.sh` 不一致即拒绝打包 | 同一字符串 |
| 构建号 | `project.yml` 的 `CURRENT_PROJECT_VERSION`（`Info.plist` 绑定 `$(CURRENT_PROJECT_VERSION)`） | `release.yml` 不传 `BUILD_NUMBER` / `github.run_number` 覆盖；脚本校验包内值一致 | 同一非负整数字符串 |

其他核对项：
- 工作区是否干净：有未提交改动时，先问清用户是“先提交再发版”还是“取消”；不要把未确认改动夹带进 tag。
- `PinSnap/PinSnap.entitlements` 含 `com.apple.security.network.client`（否则发布包在 App Sandbox 内检查更新会失败）。
- `xcodebuild -version` 可用，`Scripts/package-release.sh` 有执行权限（`test -x`）。

## 阶段 1：确定版本号与发布通道

- **版本格式**：tag 使用 `v` + SemVer，如 `v0.2.0`、`v0.3.0-beta.1`。底层 `package-release.sh` 会拒绝不符合 `X.Y.Z[-suffix]` 的版本（不接受 `v1.0` 两段式）。
- **正式版 vs 预发布**：
  - 正式版（无 `-` 后缀）：发布后会成为 GitHub `/releases/latest`，**所有带更新模块的旧客户端在下次自动/手动检查时会收到提示**。发布前必须明确告知这一点。
  - 预发布（带 `-`，如 `0.3.0-beta.1`）：流水线会加 `--prerelease`，不进入 `/releases/latest`，不会打扰 stable 用户。想验证端到端自动检查链路时，优先用预发布验证流水线 + `releases/download/<tag>/update.json` 检查清单，或明确告知用户它会进入 stable。
- **版本号与构建号单一事实源**：`project.yml` 的 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION` 是唯一事实源，`package-release.sh` 要求发布 tag 的版本与 `MARKETING_VERSION` 完全一致，CI 不再用 `github.run_number` 覆盖构建号，打包后同时断言包内 `CFBundleShortVersionString` 和 `CFBundleVersion` 与目标一致。发版前必须先把 `project.yml` 的 `MARKETING_VERSION` 改为目标版本、`CURRENT_PROJECT_VERSION` 递增为新的整数构建号（当前已发布 `v0.2.0` 对应 build `7`），并同步 `README.md` / `README.zh-CN.md` 中固定下载 URL 示例的 tag（`check-repo.sh` 会校验示例与项目版本一致），本地试打包通过后提交 `chore(release): bump version to v<version>` 并推送，tag 必须指向这个版本同步 commit；发布分支中的 `make install` 也由此自动获得与官方包一致的版本和 build 号（`Release` 配置同时启用 `PINSNAP_RELEASE_CHANNEL=YES`，Debug 保持 `NO`）。
- 若用户没给版本号：根据 `git tag --sort=-version:refname` 最高版本建议一个（默认 patch +1；含新功能可建议 minor +1），向用户展示后**等确认再执行**。

## 阶段 2：本地预验证门禁（不推远端）

按顺序运行并确保全部通过：

```bash
./Scripts/lint.sh          # SwiftFormat + SwiftLint strict
./Scripts/check-repo.sh    # ShellCheck（含 package-release.sh）+ actionlint（含 release.yml）+ plutil + 链接检查
```

单元测试纪律（重要）：
- **桌面有人使用时，不要直接跑 `./Scripts/test.sh` 或 `verify.sh` 全量测试**：部分既有宿主测试会在桌面真实弹出全屏遮罩或悬浮面板。优先跑以下**纯逻辑/无头定向测试**（本 skill 相关与核心逻辑均覆盖）：

```bash
xcodebuild test -project PinSnap.xcodeproj -scheme PinSnap -configuration Debug \
  -derivedDataPath .build/DerivedData CODE_SIGN_IDENTITY=- \
  -only-testing:PinSnapTests/UpdateServiceTests \
  -only-testing:PinSnapTests/ExactSizeInputTests \
  -only-testing:PinSnapTests/CaptureExportFixTests \
  -only-testing:PinSnapTests/GeometryTests \
  -only-testing:PinSnapTests/ScrollStitcherTests
```

- 注意确保 `PinSnap.xcodeproj` 最新：若上述 `-project` 报错或新增过文件，先跑 `./Scripts/generate-project.sh`。

可选但强烈推荐的**本地试打包**（只写 `.build/`，不触网发布）：

```bash
./Scripts/package-release.sh "v<version>" .build/ReleasePackageTest
python3 -m json.tool .build/ReleasePackageTest/update.json
unzip -l ".build/ReleasePackageTest/PinSnap-<version>.zip" | grep -E "PinSnap.app/|__MACOSX" | head -5
```

验收点：`update.json` 的 `version` == `<version>`、`downloadURL` 以 `.zip` 结尾且与产物文件名一致；二进制为通用架构（脚本末尾 `lipo -archs` 输出含 `arm64 x86_64`）；无多余顶层杂物。

## 阶段 3：执行发布（向用户展示计划并确认后执行）

默认优先 **路径 A（GitHub Actions 构建发布）**，保证产物环境与 CI 一致。

### 路径 A：GitHub Actions（推荐）

前置：确认要发布的 commit 已在 `origin` 上。若未推送，展示 commit 后按用户确认执行 `git push origin <branch>`（main 分支禁止强推）。

- **方式 A1：推 tag 触发**（推荐，tag 指向明确）：

```bash
git rev-parse HEAD                      # 记录并展示 SHA
git tag -a "v<version>" -m "PinSnap v<version>"
git push origin "v<version>"
```

  若 `v<version>` 本地或远端已存在：停止并展示冲突，绝不覆盖 tag；询问用户换版本号还是基于该已存在 tag 检查发布状态。

- **方式 A2：Actions 手动触发（不预先推本地 tag）**：

```bash
gh workflow run Release -f version="<version>" --ref <branch>
```

  此时若 tag 不存在，`gh release create` 会在 `github.sha` 创建 tag。

- **观察流水线结果**：

```bash
gh run list --workflow="Release" --limit 5
gh run watch <run-id> --exit-status     # 或 gh run view <run-id> --log-failed（失败时看完整失败步骤，不只看末尾几行）
```

  提醒：CI runner 上的全量 UI 测试不在 Release 流水线中运行（Release 只跑 lint + check-repo + 构建打包），不要误以为 CI 绿了就等于真机 UI 验证过。

### 路径 B：本地打包后手动发布（仅 CI 不可用时兜底）

先向用户说明本地包也是 ad hoc 签名且架构依赖本机脚本（脚本固定 `arm64 x86_64`），确认后：
1. 用 `./Scripts/package-release.sh "v<version>" .build/ReleasePackageManual` 生成产物。
2. 用 `gh release create "v<version>" .build/ReleasePackageManual/PinSnap-<version>.zip .build/ReleasePackageManual/update.json --target "$(git rev-parse HEAD)" --title "PinSnap v<version>" --notes-file <发布说明文件>` 创建并上传；预发布版本必须加 `--prerelease`。
3. 仍需完整执行阶段 4 的远端验收。

## 阶段 4：发布后远端验收（必做）

1. **Release 与双资产存在性**：

```bash
gh release view "v<version>" --json tagName,isDraft,isPrerelease,targetCommitish,assets,url
```

   - `isDraft` 必须为 `false`；`isPrerelease` 必须符合预期通道。
   - `assets` 必须**同时**包含 `PinSnap-<version>.zip` 与 `update.json`（缺 `update.json` 客户端就完全查不到更新），并应包含 README 一键安装命令依赖的固定名称 `PinSnap.zip` 和 `install-latest.sh`。若改动过一键安装脚本，可在 README 对应安装目录下用 `PINSNAP_NO_RESTART=1` 实测或提示用户验证一行命令 `curl -fsSL .../releases/latest/download/install-latest.sh | bash`。

2. **远端 `update.json` 内容验收**（不依赖 GitHub API，直接 curl 发布资产）：

```bash
# 正式版验 /releases/latest 通道；预发布改验 releases/download/<tag>/update.json
curl -fsSL "https://github.com/solarisbytes/PinSnap/releases/download/v<version>/update.json" | python3 -m json.tool
```

   - 核对 `version == <version>`；`downloadURL` 精确指向本 tag 的 zip；`sha256` 为 64 位十六进制。

3. **远端 zip SHA256 与清单一致性**（下载到 `.build/` 临时校验后清理）：

```bash
mkdir -p .build/release-verify
curl -fsSL -o ".build/release-verify/PinSnap-<version>.zip" "<远端 downloadURL>"
shasum -a 256 ".build/release-verify/PinSnap-<version>.zip"
# 与 update.json 中 sha256 比对一致后清理临时下载目录：
rm -rf .build/release-verify
```

4. **客户端能力前提（务必向用户讲清楚）**：已发布的 `v0.1.0–v0.1.2` 正式包都包含更新检查模块且默认开启自动检查，但只有「浏览器下载更新包」提示，**首次升级到 `v0.2.0` 仍需用户手动 zip、一键脚本或 Homebrew 安装一次**；`v0.2.0` 才首次内置应用内自动下载、校验、替换并重启。只有本地 Debug 构建默认关闭自动检查（仍可手动点“检查更新…”），本地 Release（`make install`）使用 `project.yml` 的版本与 build 号并自动检查更新。

## 出错与回滚处理

- **流水线构建失败、Release 未创建**：根据 `gh run view --log-failed` 定位；修复代码后走新 commit 流程，tag 尚未发布成功且经用户同意时可删除**本地**未推 tag 重建；已推 tag 则优先换补丁号或按用户决定处理，不默认强推 tag。
- **Release 已创建但 `update.json` 缺失、内容错误或 zip 有误（且尚未作为 stable 被客户端拉取）**：修复后重跑同一 tag 的 Release workflow（重跑同一 commit 时）或手动用 `gh release upload "v<version>" <zip> update.json --clobber` 覆盖资产，并重新执行阶段 4 验收。若工作流重跑，确认 `release.yml` 的 `gh release upload --clobber` 分支覆盖资产且 Release 仍为非 draft。
- **错误的版本已经进入 stable（正式版且 `/releases/latest` 指向了它）**：
  1. **第一优先级立即止扩散**：将错误 Release 移出 `/releases/latest` 通道：

     ```bash
     gh release edit "v<坏版本>" --prerelease   # GitHub 的 /releases/latest 会自动跳过 prerelease
     # 或紧急情况下 gh release edit "v<坏版本>" --draft（确认后再执行并记录原因）
     ```

     执行后立刻 `curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json` 验证 `latest` 已回退到旧稳定版本（注意 GitHub CDN 可能有短暂缓存，客户端 `URLRequest` 已设置 `reloadIgnoringLocalCacheData`）。
  2. **再发布修复后的新版本号**：修复问题后发一个更新的补丁号 `v<next>`（如坏版本 `0.2.0` 已推送出去，再发 `0.2.1` 覆盖所有已下载到清单缓存的客户端），发布前与用户确认。
  3. **客户端可能已确认自动安装问题版本**：应用内更新需要用户点击「下载并自动安装」确认，不会在后台静默安装，但一旦用户确认就会下载、校验并替换重启。发现坏版本后仍须立即将坏 Release 移出 stable（`--prerelease`）并发布更高版本号的修复版；对已安装问题版本的用户提示使用一键脚本或手动 zip 覆盖恢复，不要指望仅撤回 Release 能回滚已替换的本机 App。含旧版仅浏览器下载模块的客户端不受影响。
- 最后汇报：tag、Release URL、资产列表、远端 `update.json` 实测版本、SHA256 校验结果、是否进入 stable 通道、未真机验证的项。

## 相关文档与代码入口

- 发布流水线：`.github/workflows/release.yml`、`Scripts/package-release.sh`
- 客户端更新检查：`PinSnap/Update/UpdateService.swift`、`UpdateVersion.swift`、`UpdatePromptWindowController.swift`
- 菜单入口：`PinSnap/App/StatusBarController.swift`、`PinSnap/App/AppDelegate+Update.swift`
