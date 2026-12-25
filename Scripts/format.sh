#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v swiftformat >/dev/null 2>&1; then
    echo "error: swiftformat not found; run ./Scripts/bootstrap.sh first" >&2
    exit 1
fi

swiftformat --config .swiftformat PinSnap PinSnapTests
