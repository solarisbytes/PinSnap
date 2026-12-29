#!/usr/bin/env bash
# Release packaging script shared by local builds and the GitHub Release workflow:
# 1) Build Release with MARKETING_VERSION / CURRENT_PROJECT_VERSION overridden for the version (universal arm64+x86_64, ad-hoc signed by default);
# 2) Verify signature, entitlements, and architectures, then generate the zip and update.json for periodic app checks.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

verify_app_policy() {
    local app_path="$1"

    codesign --verify --deep --strict "$app_path"

    # Release package policy: only ad-hoc signing, sandbox plus required entitlements (no get-task-allow), and universal arm64/x86_64 binaries are allowed.
    local bundle_id signature_info archs_output release_channel
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist")"
    if [[ "$bundle_id" != "io.github.solarisbytes.PinSnap" ]]; then
        echo "error: Invalid Bundle ID: $bundle_id" >&2
        return 1
    fi

    signature_info="$(codesign -dv --verbose=4 "$app_path" 2>&1)"
    local adhoc_pattern='flags=0x[0-9a-fA-F]+\(adhoc\)|Signature=adhoc'
    if [[ ! "$signature_info" =~ $adhoc_pattern ]]; then
        echo "error: Release product is not ad-hoc signed (check DEVELOPMENT_TEAM / CODE_SIGN_IDENTITY overrides)" >&2
        return 1
    fi

    local entitlements_file sandbox_value task_allow_value network_value network_server_value
    entitlements_file="$(mktemp "${TMPDIR:-/tmp}/pinsnap-entitlements.XXXXXX")"
    if ! codesign -d --xml --entitlements - "$app_path" 2>/dev/null > "$entitlements_file"; then
        rm -f "$entitlements_file"
        echo "error: Unable to read Release entitlements" >&2
        return 1
    fi
    sandbox_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.app-sandbox' raw -o - "$entitlements_file" 2>/dev/null || true)"
    task_allow_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.get-task-allow' raw -o - "$entitlements_file" 2>/dev/null || true)"
    network_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.network\.client' raw -o - "$entitlements_file" 2>/dev/null || true)"
    network_server_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.network\.server' raw -o - "$entitlements_file" 2>/dev/null || true)"
    rm -f "$entitlements_file"
    if [[ "$sandbox_value" != "true" ]]; then
        echo "error: Release is missing App Sandbox" >&2
        return 1
    fi
    if [[ "$task_allow_value" == "true" ]]; then
        echo "error: Release must not include get-task-allow" >&2
        return 1
    fi
    if [[ "$network_value" != "true" ]]; then
        echo "error: Release is missing network.client required for update checks" >&2
        return 1
    fi
    if [[ "$network_server_value" != "true" ]]; then
        echo "error: Release is missing network.server required for local loopback MCP listener" >&2
        return 1
    fi

    archs_output="$(lipo -archs "$app_path/Contents/MacOS/PinSnap")"
    if [[ "$archs_output" != "arm64 x86_64" && "$archs_output" != "x86_64 arm64" ]]; then
        echo "error: Release binary must be universal arm64 + x86_64; actual: $archs_output" >&2
        return 1
    fi

    release_channel="$(/usr/libexec/PlistBuddy -c 'Print :PinSnapReleaseChannel' "$app_path/Contents/Info.plist")"
    if [[ "$release_channel" != "YES" ]]; then
        echo "error: Bundle PinSnapReleaseChannel=$release_channel; expected YES (otherwise the client will not auto-check updates)" >&2
        return 1
    fi

    local binary_path="$app_path/Contents/MacOS/PinSnap"
    if [[ ! -f "$binary_path" ]]; then
        echo "error: Release is missing main binary: $binary_path" >&2
        return 1
    fi

    local has_leaked_path=0
    if LC_ALL=C grep -a -q -E '/Users/|actions-runners' "$binary_path"; then
        has_leaked_path=1
    elif [[ -n "${HOME:-}" && "$HOME" != "/" ]] && LC_ALL=C grep -a -q -F "$HOME/" "$binary_path"; then
        has_leaked_path=1
    elif [[ -n "$ROOT_DIR" && "$ROOT_DIR" != "/" ]] && LC_ALL=C grep -a -q -F "$ROOT_DIR" "$binary_path"; then
        has_leaked_path=1
    fi
    if [[ "$has_leaked_path" -eq 0 ]]; then
        local nm_file
        nm_file="$(mktemp "${TMPDIR:-/tmp}/pinsnap-nm.XXXXXX")"
        nm -a --arch=all "$binary_path" 2>/dev/null > "$nm_file" || true
        if [[ -s "$nm_file" ]]; then
            if LC_ALL=C grep -q -E '/Users/|actions-runners' "$nm_file"; then
                has_leaked_path=1
            elif [[ -n "${HOME:-}" && "$HOME" != "/" ]] && LC_ALL=C grep -q -F "$HOME/" "$nm_file"; then
                has_leaked_path=1
            elif [[ -n "$ROOT_DIR" && "$ROOT_DIR" != "/" ]] && LC_ALL=C grep -q -F "$ROOT_DIR" "$nm_file"; then
                has_leaked_path=1
            fi
        fi
        rm -f "$nm_file"
    fi
    if [[ "$has_leaked_path" -ne 0 ]]; then
        echo "error: Release binary contains local path residue (packaging blocked)" >&2
        return 1
    fi
}

resolve_project_versions() {
    local expected_version="$1" project_file="$2"
    local line value marketing="" build=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        case "$line" in
            MARKETING_VERSION:*)
                if [[ -z "$marketing" ]]; then
                    value="${line#MARKETING_VERSION:}"
                    value="${value#"${value%%[![:space:]]*}"}"
                    value="${value%"${value##*[![:space:]]}"}"
                    marketing="${value%\"}"
                    marketing="${marketing#\"}"
                fi
                ;;
            CURRENT_PROJECT_VERSION:*)
                if [[ -z "$build" ]]; then
                    value="${line#CURRENT_PROJECT_VERSION:}"
                    value="${value#"${value%%[![:space:]]*}"}"
                    value="${value%"${value##*[![:space:]]}"}"
                    build="${value%\"}"
                    build="${build#\"}"
                fi
                ;;
        esac
    done < "$project_file"

    local version_regex='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
    if [[ ! "$marketing" =~ $version_regex ]]; then
        echo "error: Invalid project.yml MARKETING_VERSION: $marketing" >&2
        return 1
    fi
    if [[ ! "$build" =~ ^[0-9]+$ ]]; then
        echo "error: project.yml CURRENT_PROJECT_VERSION must be a non-negative integer: $build" >&2
        return 1
    fi
    if [[ "$marketing" != "$expected_version" ]]; then
        echo "error: project.yml MARKETING_VERSION ($marketing) does not match release version ($expected_version); sync and commit the version before packaging/tagging" >&2
        return 1
    fi
    printf '%s\t%s\n' "$marketing" "$build"
}

# Internal policy self-check entry point: lets unit tests verify positive/negative cases with command stubs without building.
if [[ "${1:-}" == "--verify-app-policy" ]]; then
    verify_app_policy "${2:?missing .app path to check}"
    exit 0
fi
if [[ "${1:-}" == "--verify-project-version" ]]; then
    resolve_project_versions "${2:?missing expected version}" "${3:-$ROOT_DIR/project.yml}" >/dev/null
    exit 0
fi

RAW_VERSION="${1:-}"
OUTPUT_DIR="${2:-$ROOT_DIR/.build/ReleasePackage}"
REPOSITORY_SLUG="${REPOSITORY_SLUG:-solarisbytes/PinSnap}"
CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"

if [[ -z "$RAW_VERSION" ]]; then
    echo "error: Usage: Scripts/package-release.sh <version or tag, e.g. v0.2.0> [output directory] [build number]" >&2
    exit 1
fi

VERSION="${RAW_VERSION#v}"
VERSION_REGEX='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
if [[ ! "$VERSION" =~ $VERSION_REGEX ]]; then
    echo "error: Version does not follow semantic version format (X.Y.Z[-suffix]): $RAW_VERSION" >&2
    exit 1
fi

PROJECT_VERSIONS="$(resolve_project_versions "$VERSION" "$ROOT_DIR/project.yml")"
IFS=$'\t' read -r _ PROJECT_BUILD_NUMBER <<< "$PROJECT_VERSIONS"
BUILD_NUMBER="${3:-${BUILD_NUMBER:-$PROJECT_BUILD_NUMBER}}"
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "error: Build number must be a non-negative integer: $BUILD_NUMBER" >&2
    exit 1
fi

echo "Generating Xcode project..."
./Scripts/generate-project.sh

echo "Building Release package (version ${VERSION}, build ${BUILD_NUMBER})..."
BUILD_ARGS=(
    -project PinSnap.xcodeproj
    -scheme PinSnap
    -configuration Release
    -destination "generic/platform=macOS"
    -derivedDataPath .build/DerivedData
    "ARCHS=arm64 x86_64"
    "ONLY_ACTIVE_ARCH=NO"
    "MARKETING_VERSION=$VERSION"
    "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
    "PINSNAP_RELEASE_CHANNEL=YES"
    "CODE_SIGN_IDENTITY=$CODE_SIGN_IDENTITY"
)
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    BUILD_ARGS+=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
fi
xcodebuild "${BUILD_ARGS[@]}" build

APP_PATH=".build/DerivedData/Build/Products/Release/PinSnap.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "error: Release product not found: $APP_PATH" >&2
    exit 1
fi

verify_app_policy "$APP_PATH"

BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_VERSION" != "$VERSION" ]]; then
    echo "error: Bundle version $BUNDLE_VERSION does not match target version $VERSION" >&2
    exit 1
fi
BUNDLE_BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_BUILD_NUMBER" != "$BUILD_NUMBER" ]]; then
    echo "error: Bundle build number $BUNDLE_BUILD_NUMBER does not match target build number $BUILD_NUMBER" >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
ZIP_NAME="PinSnap-$VERSION.zip"
ZIP_PATH="$OUTPUT_DIR/$ZIP_NAME"
FIXED_ZIP_PATH="$OUTPUT_DIR/PinSnap.zip"
MANIFEST_PATH="$OUTPUT_DIR/update.json"
rm -f "$ZIP_PATH" "$FIXED_ZIP_PATH" "$MANIFEST_PATH"

ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"
# Fixed-name copy for the one-line installer and release/latest direct downloads (identical content)
cp "$ZIP_PATH" "$FIXED_ZIP_PATH"

SHA_OUTPUT="$(shasum -a 256 "$ZIP_PATH")"
SHA256="${SHA_OUTPUT%% *}"
TAG="v$VERSION"
DOWNLOAD_URL="https://github.com/$REPOSITORY_SLUG/releases/download/$TAG/$ZIP_NAME"
RELEASE_NOTES_URL="https://github.com/$REPOSITORY_SLUG/releases/tag/$TAG"
MIN_SYSTEM_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
if [[ -z "$MIN_SYSTEM_VERSION" ]]; then
    echo "error: Info.plist is missing LSMinimumSystemVersion; unable to generate update.json" >&2
    exit 1
fi

VERSION="$VERSION" TAG="$TAG" DOWNLOAD_URL="$DOWNLOAD_URL" RELEASE_NOTES_URL="$RELEASE_NOTES_URL" \
    SHA256="$SHA256" MIN_SYSTEM_VERSION="$MIN_SYSTEM_VERSION" \
    python3 - "$MANIFEST_PATH" <<'PY'
import json
import os
import sys

payload = {
    "version": os.environ["VERSION"],
    "tag": os.environ["TAG"],
    "minimumSystemVersion": os.environ["MIN_SYSTEM_VERSION"],
    "downloadURL": os.environ["DOWNLOAD_URL"],
    "releaseNotesURL": os.environ["RELEASE_NOTES_URL"],
    "notes": "Supports in-app download, SHA256 and code signature verification, replacement, and restart. When the install directory needs authorization, choose the folder containing the app as prompted.",
    "sha256": os.environ["SHA256"],
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

DISPLAY_ZIP_PATH="$ZIP_PATH"
DISPLAY_MANIFEST_PATH="$MANIFEST_PATH"
if [[ "$OUTPUT_DIR" == "$ROOT_DIR"/* ]]; then
    DISPLAY_ZIP_PATH="${ZIP_PATH#"$ROOT_DIR"/}"
    DISPLAY_MANIFEST_PATH="${MANIFEST_PATH#"$ROOT_DIR"/}"
fi

echo "Release artifacts generated:"
echo "  ZIP:      $DISPLAY_ZIP_PATH"
echo "  Manifest: $DISPLAY_MANIFEST_PATH"
echo "  SHA256:   $SHA256"
lipo -archs "$APP_PATH/Contents/MacOS/PinSnap" || true
