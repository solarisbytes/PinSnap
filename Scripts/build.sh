#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIGURATION="${1:-Debug}"
if [[ "$CONFIGURATION" != "Debug" && "$CONFIGURATION" != "Release" ]]; then
    echo "error: 配置只能是 Debug 或 Release，收到：$CONFIGURATION" >&2
    exit 1
fi

"$ROOT_DIR/Scripts/generate-project.sh"

xcodebuild \
    -project PinSnap.xcodeproj \
    -scheme PinSnap \
    -configuration "$CONFIGURATION" \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath .build/DerivedData \
    build
