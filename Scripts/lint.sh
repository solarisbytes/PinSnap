#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
mkdir -p .build

for tool in swiftformat swiftlint; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: $tool not found; run ./Scripts/bootstrap.sh first" >&2
        exit 1
    fi
done

swiftformat_log=".build/swiftformat-lint.log"
if ! swiftformat --lint --config .swiftformat PinSnap PinSnapTests >"$swiftformat_log" 2>&1; then
    cat "$swiftformat_log" >&2
    exit 1
fi
swiftlint lint --quiet --config .swiftlint.yml --cache-path .build/swiftlint.cache
echo "Lint passed (SwiftFormat + SwiftLint)."
