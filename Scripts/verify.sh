#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
mkdir -p .build

MODE="${1:-}"
if (($# > 1)) || [[ -n "$MODE" && "$MODE" != "--fast" ]]; then
    echo "error: usage: ./Scripts/verify.sh [--fast]" >&2
    exit 2
fi

run_step() {
    local label="$1"
    local log_file="$2"
    shift 2

    if [[ "${VERIFY_VERBOSE:-0}" == "1" ]]; then
        "$@"
        return
    fi

    local status=0
    "$@" >"$log_file" 2>&1 || status=$?
    if ((status == 0)); then
        echo "OK: $label"
        return 0
    fi

    local display_log="${log_file#"$ROOT_DIR"/}"
    local tail_lines=40
    [[ -n "${CI:-}" ]] && tail_lines=120
    echo "FAILED: $label (full log: $display_log)" >&2
    grep -E -A 3 '(^| )(error:|warning:|✘|↳|Expectation failed|Test .* failed|TEST FAILED|ARCHIVE FAILED|ANALYZE FAILED|BUILD FAILED)' "$log_file" | tail -n 120 >&2 || true
    echo "--- tail -n $tail_lines ($display_log) ---" >&2
    tail -n "$tail_lines" "$log_file" >&2 || true
    return "$status"
}

if [[ -z "$MODE" ]]; then
    "$ROOT_DIR/Scripts/check-repo.sh"
    "$ROOT_DIR/Scripts/lint.sh"
    run_step "Static analysis" "$ROOT_DIR/.build/verify-analyze.log" "$ROOT_DIR/Scripts/analyze.sh"
    run_step "Full unit tests" "$ROOT_DIR/.build/verify-test.log" "$ROOT_DIR/Scripts/test.sh"

    echo "All local checks passed. Test results are in .build/TestResults.xcresult."
    exit 0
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

run_step "Build for testing (Debug)" "$ROOT_DIR/.build/verify-fast-build.log" \
    xcodebuild "${XCODEBUILD_ARGS[@]}" build-for-testing

ONLY_TESTING_ARGS=()
for target in "${CORE_TEST_TARGETS[@]}"; do
    ONLY_TESTING_ARGS+=("-only-testing:$target")
done

run_step "Core tests (${#CORE_TEST_TARGETS[@]} suites)" "$ROOT_DIR/.build/verify-fast-test.log" \
    xcodebuild "${XCODEBUILD_ARGS[@]}" test-without-building "${ONLY_TESTING_ARGS[@]}"

echo "Fast verification passed (static checks, build/typecheck, core tests)."
