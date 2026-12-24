#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

"$ROOT_DIR/Scripts/generate-project.sh"
rm -rf .build/TestResults.xcresult

xcodebuild \
    -project PinSnap.xcodeproj \
    -scheme PinSnap \
    -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath .build/DerivedData \
    -resultBundlePath .build/TestResults.xcresult \
    test
