.PHONY: help bootstrap generate format fix lint check lint-ci build run dev install uninstall analyze test release verify verify-fast hooks

INSTALL_DIR ?= /Applications

.DEFAULT_GOAL := help

help: ## Show all available targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  make %-12s %s\n", $$1, $$2}'

bootstrap: ## Install developer tools and generate the Xcode project
	./Scripts/bootstrap.sh

generate: ## Generate the Xcode project from project.yml
	./Scripts/generate-project.sh

format: ## Format Swift sources with SwiftFormat
	./Scripts/format.sh

fix: ## Auto-fix formatting and correctable lint in changed Swift files
	./Scripts/fix.sh

lint: ## Check Swift formatting and lint
	./Scripts/lint.sh

check: ## Check Shell, workflows, Plist, links, and text hygiene
	./Scripts/check-repo.sh

lint-ci: lint check ## Run all non-build checks

build: ## Build the Debug version
	./Scripts/build.sh

run: build ## Build Debug and restart PinSnap
	pkill -x PinSnap 2>/dev/null || true
	open .build/DerivedData/Build/Products/Debug/PinSnap.app

dev: ## Watch sources, rebuild, and restart PinSnap (Ctrl+C to stop)
	./Scripts/dev.sh

install: ## Build Release from project.yml version, install, and restart into INSTALL_DIR (default /Applications)
	./Scripts/install.sh "$(INSTALL_DIR)"

uninstall: ## Uninstall PinSnap.app from INSTALL_DIR and clean local preferences
	./Scripts/uninstall.sh "$(INSTALL_DIR)"

analyze: ## Run Xcode static analysis
	./Scripts/analyze.sh

test: ## Run unit tests
	./Scripts/test.sh

release: ## Build local Release version (use Scripts/package-release.sh for official zip packaging)
	./Scripts/build.sh Release

verify: ## Run full pre-commit verification
	./Scripts/verify.sh

verify-fast: ## Run fail-fast static checks, build/typecheck, and core tests
	./Scripts/verify.sh --fast

hooks: ## Enable the optional pre-commit hook for this repository
	./Scripts/setup-hooks.sh
