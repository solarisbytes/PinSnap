#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIGURATION="${1:-Debug}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/.build/DerivedData}"
if [[ "$CONFIGURATION" != "Debug" && "$CONFIGURATION" != "Release" ]]; then
    echo "error: Configuration must be Debug or Release; received: $CONFIGURATION" >&2
    exit 1
fi

# Optionally read Git-ignored local signing config (command-line environment variables take precedence).
SIGNING_ENV_FILE="$ROOT_DIR/.env.signing.local"
if [[ -f "$SIGNING_ENV_FILE" ]]; then
    while IFS='=' read -r raw_key raw_value || [[ -n "$raw_key" ]]; do
        key="$(echo "$raw_key" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        [[ -z "$key" || "$key" == \#* ]] && continue
        value="$(echo "$raw_value" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/^"//;s/"$//;s/^'\''//;s/'\''$//')"
        case "$key" in
            CODE_SIGN_IDENTITY)
                [[ -z "${CODE_SIGN_IDENTITY:-}" ]] && CODE_SIGN_IDENTITY="$value"
                ;;
            DEVELOPMENT_TEAM)
                [[ -z "${DEVELOPMENT_TEAM:-}" ]] && DEVELOPMENT_TEAM="$value"
                ;;
            *)
                ;;
        esac
    done < "$SIGNING_ENV_FILE"
fi

"$ROOT_DIR/Scripts/generate-project.sh"

BUILD_ARGS=(
    -project PinSnap.xcodeproj
    -scheme PinSnap
    -configuration "$CONFIGURATION"
    -destination "platform=macOS,arch=$(uname -m)"
    -derivedDataPath "$DERIVED_DATA_PATH"
)

if [[ -n "${CODE_SIGN_IDENTITY:-}" ]]; then
    BUILD_ARGS+=("CODE_SIGN_IDENTITY=$CODE_SIGN_IDENTITY")
fi

if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    BUILD_ARGS+=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
fi

xcodebuild "${BUILD_ARGS[@]}" build
