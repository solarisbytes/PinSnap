.PHONY: help bootstrap generate format lint check lint-ci build run dev install uninstall analyze test release verify hooks

INSTALL_DIR ?= /Applications

.DEFAULT_GOAL := help

help: ## 显示所有可用目标
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  make %-12s %s\n", $$1, $$2}'

bootstrap: ## 安装开发工具并生成 Xcode 工程
	./Scripts/bootstrap.sh

generate: ## 根据 project.yml 生成 Xcode 工程
	./Scripts/generate-project.sh

format: ## 使用 SwiftFormat 格式化 Swift 源码
	./Scripts/format.sh

lint: ## 检查 Swift 代码格式与 lint
	./Scripts/lint.sh

check: ## 检查 Shell、Workflow、Plist、链接和文本卫生
	./Scripts/check-repo.sh

lint-ci: lint check ## 执行所有非编译类检查

build: ## 编译 Debug 版本
	./Scripts/build.sh

run: build ## 编译 Debug 并重启 PinSnap
	pkill -x PinSnap 2>/dev/null || true
	open .build/DerivedData/Build/Products/Debug/PinSnap.app

dev: ## 监听源码变化，自动重编译并重启 PinSnap（Ctrl+C 停止）
	./Scripts/dev.sh

install: ## 按 project.yml 版本编译 Release、安装并重启到 INSTALL_DIR（默认 /Applications）
	./Scripts/install.sh "$(INSTALL_DIR)"

uninstall: ## 从 INSTALL_DIR 卸载 PinSnap.app 并清理本地偏好设置
	./Scripts/uninstall.sh "$(INSTALL_DIR)"

analyze: ## 运行 Xcode 静态分析
	./Scripts/analyze.sh

test: ## 运行单元测试
	./Scripts/test.sh

release: ## 编译本地 Release 版本（官方 zip 打包用 Scripts/package-release.sh）
	./Scripts/build.sh Release

verify: ## 执行提交前完整验证
	./Scripts/verify.sh

hooks: ## 为此仓库启用可选 pre-commit hook
	./Scripts/setup-hooks.sh
