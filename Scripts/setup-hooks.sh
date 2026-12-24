#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

chmod +x .githooks/pre-commit
git config --local core.hooksPath .githooks

echo "已为此仓库启用 .githooks（仅修改本仓库 Git 配置）。提交前会运行 Scripts/lint.sh。"
