#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

"$ROOT_DIR/Scripts/check-repo.sh"
"$ROOT_DIR/Scripts/lint.sh"
"$ROOT_DIR/Scripts/analyze.sh"
"$ROOT_DIR/Scripts/test.sh"

echo "全部本地校验通过。测试结果位于 .build/TestResults.xcresult。"
