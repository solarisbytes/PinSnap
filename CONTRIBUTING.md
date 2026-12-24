# 参与贡献

感谢参与 PinSnap。

1. 阅读 [AGENTS.md](AGENTS.md) 获取仓库执行规则。
2. 工程、并发与测试约定见 [docs/ENGINEERING.md](docs/ENGINEERING.md)，架构决策见 [docs/adr/README.md](docs/adr/README.md)。
3. 首次运行 `./Scripts/bootstrap.sh`，日常完整验证使用 `./Scripts/verify.sh`（或 `make verify`）；运行 `make help` 可查看全部快捷命令。
4. 修改 `project.yml` 或增删源码文件后运行 `./Scripts/generate-project.sh`，不要提交生成的 `.xcodeproj`。
5. 通过 Pull Request 提交变更，并如实填写已执行的自动验证和仍需人工真机验证的项目。

如需启用本地提交前 lint，可显式执行 `./Scripts/setup-hooks.sh`；完整测试仍由 CI 保证。
