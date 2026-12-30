#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:-}"
if (($# > 1)); then
    echo "error: usage: ./Scripts/verify.sh [--fast]" >&2
    exit 2
fi

if [[ -z "$MODE" ]]; then
    "$ROOT_DIR/Scripts/check-repo.sh"
    "$ROOT_DIR/Scripts/lint.sh"
    "$ROOT_DIR/Scripts/analyze.sh"
    "$ROOT_DIR/Scripts/test.sh"

    echo "All local checks passed. Test results are in .build/TestResults.xcresult."
    exit 0
fi

if [[ "$MODE" != "--fast" ]]; then
    echo "error: usage: ./Scripts/verify.sh [--fast]" >&2
    exit 2
fi

"$ROOT_DIR/Scripts/check-repo.sh"
"$ROOT_DIR/Scripts/lint.sh"
"$ROOT_DIR/Scripts/generate-project.sh"

DESTINATION="platform=macOS,arch=$(uname -m)"
DERIVED_DATA_PATH="$ROOT_DIR/.build/DerivedData"
CORE_TEST_TARGETS=(
    PinSnapTests/GeometryTests
    PinSnapTests/CoordinateConverterTests
    PinSnapTests/ColorConversionTests
    PinSnapTests/RenderEngineTransformTests
    PinSnapTests/MCPValidationOrderTests
    PinSnapTests/MCPJSONRPCEnvelopeTests
)

XCODEBUILD_ARGS=(
    -project PinSnap.xcodeproj
    -scheme PinSnap
    -configuration Debug
    -destination "$DESTINATION"
    -derivedDataPath "$DERIVED_DATA_PATH"
)

xcodebuild "${XCODEBUILD_ARGS[@]}" build-for-testing

ONLY_TESTING_ARGS=()
for target in "${CORE_TEST_TARGETS[@]}"; do
    ONLY_TESTING_ARGS+=("-only-testing:$target")
done

xcodebuild "${XCODEBUILD_ARGS[@]}" test-without-building "${ONLY_TESTING_ARGS[@]}"

echo "Fast verification passed (static checks, build/typecheck, core tests)."
