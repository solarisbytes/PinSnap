#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v brew >/dev/null 2>&1; then
    echo "error: 未找到 Homebrew，请先安装：https://brew.sh" >&2
    exit 1
fi

brew bundle install --file=Brewfile
"$ROOT_DIR/Scripts/generate-project.sh"

echo "初始化完成。可执行 ./Scripts/verify.sh 运行完整检查。"
