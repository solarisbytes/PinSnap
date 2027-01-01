#!/usr/bin/env bash
# Read-only post-release acceptance check for published GitHub Releases, update.json, and zip assets.
set -euo pipefail

RAW_VERSION="${1:-}"
REPOSITORY_SLUG="${2:-${REPOSITORY_SLUG:-solarisbytes/PinSnap}}"
PLUTIL="/usr/bin/plutil"

if [[ -z "$RAW_VERSION" ]] || (($# > 2)); then
    echo "error: usage: ./Scripts/verify-release.sh <vX.Y.Z[-suffix]> [owner/repo]" >&2
    exit 2
fi

for tool in gh curl shasum; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: required tool not found: $tool" >&2
        exit 1
    fi
done

if [[ ! -x "$PLUTIL" ]]; then
    echo "error: required tool not found: $PLUTIL" >&2
    exit 1
fi

SLUG_REGEX='^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
if [[ ! "$REPOSITORY_SLUG" =~ $SLUG_REGEX ]]; then
    echo "error: repository slug must match owner/repo: $REPOSITORY_SLUG" >&2
    exit 1
fi

VERSION="${RAW_VERSION#v}"
VERSION_REGEX='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
if [[ ! "$VERSION" =~ $VERSION_REGEX ]]; then
    echo "error: version does not follow semantic version format (X.Y.Z[-suffix]): $RAW_VERSION" >&2
    exit 1
fi

TAG="v$VERSION"
CHANNEL="stable"
EXPECTED_PRERELEASE="false"
CHANNEL_BASE="https://github.com/$REPOSITORY_SLUG/releases/latest/download"
if [[ "$VERSION" == *-* ]]; then
    CHANNEL="prerelease"
    EXPECTED_PRERELEASE="true"
    CHANNEL_BASE="https://github.com/$REPOSITORY_SLUG/releases/download/$TAG"
fi
MANIFEST_URL="$CHANNEL_BASE/update.json"
FIXED_ZIP_URL="$CHANNEL_BASE/PinSnap.zip"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pinsnap-release-verify.XXXXXX")"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

RELEASE_JSON="$TMP_DIR/release.json"
MANIFEST_JSON="$TMP_DIR/update.json"
ZIP_FILE="$TMP_DIR/PinSnap-$VERSION.zip"
FIXED_ZIP_FILE="$TMP_DIR/PinSnap.zip"
CURL_ARGS=(-fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 120)

json_raw() {
    local file="$1"
    local key="$2"
    "$PLUTIL" -extract "$key" raw -o - "$file" 2>/dev/null || true
}

require_valid_json() {
    local file="$1"
    local source_desc="$2"
    if ! "$PLUTIL" -convert json -o /dev/null "$file" >/dev/null 2>&1; then
        echo "error: invalid JSON $source_desc" >&2
        exit 1
    fi
}

fail_with_errors() {
    local err
    for err in "$@"; do
        echo "error: $err" >&2
    done
    exit 1
}

contains_item() {
    local needle="$1"
    shift
    local item
    for item in "$@"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

verify_zip_sha256() {
    local url="$1"
    local dest="$2"
    local label="$3"
    local expected="$4"

    curl "${CURL_ARGS[@]}" "$url" -o "$dest"
    local actual
    actual="$(shasum -a 256 "$dest" | awk '{print $1}')"
    if [[ "$actual" != "$expected" ]]; then
        echo "error: downloaded $label SHA256 ($actual) does not match manifest ($expected)" >&2
        exit 1
    fi
}

gh release view "$TAG" --repo "$REPOSITORY_SLUG" --json tagName,isDraft,isPrerelease,assets,url >"$RELEASE_JSON"
require_valid_json "$RELEASE_JSON" "returned by gh release view"

RELEASE_TAG="$(json_raw "$RELEASE_JSON" tagName)"
IS_DRAFT="$(json_raw "$RELEASE_JSON" isDraft)"
IS_PRERELEASE="$(json_raw "$RELEASE_JSON" isPrerelease)"
RELEASE_URL="$(json_raw "$RELEASE_JSON" url)"
ASSET_COUNT="$(json_raw "$RELEASE_JSON" assets)"

errors=()
if [[ "$RELEASE_TAG" != "$TAG" ]]; then
    errors+=("tagName='$RELEASE_TAG', expected '$TAG'")
fi
if [[ "$IS_DRAFT" != "false" ]]; then
    errors+=("release is still marked as draft")
fi
if [[ "$IS_PRERELEASE" != "$EXPECTED_PRERELEASE" ]]; then
    errors+=("isPrerelease='$IS_PRERELEASE', expected '$EXPECTED_PRERELEASE'")
fi

asset_names=()
if [[ "$ASSET_COUNT" =~ ^[0-9]+$ ]]; then
    for ((i = 0; i < ASSET_COUNT; i++)); do
        name="$(json_raw "$RELEASE_JSON" "assets.$i.name")"
        [[ -n "$name" ]] && asset_names+=("$name")
    done
fi

required_assets=("PinSnap-$VERSION.zip" "PinSnap.zip" "update.json" "install-latest.sh")
missing_assets=()
for req in "${required_assets[@]}"; do
    if ! contains_item "$req" "${asset_names[@]}"; then
        missing_assets+=("$req")
    fi
done
if ((${#missing_assets[@]} > 0)); then
    errors+=("missing required assets: ${missing_assets[*]}")
fi

if ((${#errors[@]} > 0)); then
    fail_with_errors "${errors[@]}"
fi

ASSETS_CSV="$(printf '%s\n' "${asset_names[@]}" | LC_ALL=C sort | paste -sd ',' - | sed 's/,/, /g')"

curl "${CURL_ARGS[@]}" "$MANIFEST_URL" -o "$MANIFEST_JSON"
require_valid_json "$MANIFEST_JSON" "in $MANIFEST_URL"

MANIFEST_VERSION="$(json_raw "$MANIFEST_JSON" version)"
MANIFEST_TAG="$(json_raw "$MANIFEST_JSON" tag)"
DOWNLOAD_URL="$(json_raw "$MANIFEST_JSON" downloadURL)"
RELEASE_NOTES_URL="$(json_raw "$MANIFEST_JSON" releaseNotesURL)"
MIN_SYSTEM_VERSION="$(json_raw "$MANIFEST_JSON" minimumSystemVersion)"
EXPECTED_SHA256="$(json_raw "$MANIFEST_JSON" sha256)"

EXPECTED_DOWNLOAD_URL="https://github.com/$REPOSITORY_SLUG/releases/download/$TAG/PinSnap-$VERSION.zip"
EXPECTED_NOTES_URL="https://github.com/$REPOSITORY_SLUG/releases/tag/$TAG"
MIN_SYS_REGEX='^[0-9]+(\.[0-9]+){0,2}$'
SHA256_REGEX='^[0-9a-f]{64}$'

manifest_errors=()
if [[ "$MANIFEST_VERSION" != "$VERSION" ]]; then
    manifest_errors+=("manifest version='$MANIFEST_VERSION', expected '$VERSION'")
fi
if [[ "$MANIFEST_TAG" != "$TAG" ]]; then
    manifest_errors+=("manifest tag='$MANIFEST_TAG', expected '$TAG'")
fi
if [[ "$DOWNLOAD_URL" != "$EXPECTED_DOWNLOAD_URL" ]]; then
    manifest_errors+=("manifest downloadURL='$DOWNLOAD_URL', expected '$EXPECTED_DOWNLOAD_URL'")
fi
if [[ "$RELEASE_NOTES_URL" != "$EXPECTED_NOTES_URL" ]]; then
    manifest_errors+=("manifest releaseNotesURL='$RELEASE_NOTES_URL', expected '$EXPECTED_NOTES_URL'")
fi
if [[ ! "$MIN_SYSTEM_VERSION" =~ $MIN_SYS_REGEX ]]; then
    manifest_errors+=("manifest minimumSystemVersion is invalid: '$MIN_SYSTEM_VERSION'")
fi
if [[ ! "$EXPECTED_SHA256" =~ $SHA256_REGEX ]]; then
    manifest_errors+=("manifest sha256 is not a 64-char lowercase hex digest: '$EXPECTED_SHA256'")
fi

if ((${#manifest_errors[@]} > 0)); then
    fail_with_errors "${manifest_errors[@]}"
fi

verify_zip_sha256 "$DOWNLOAD_URL" "$ZIP_FILE" "PinSnap-$VERSION.zip" "$EXPECTED_SHA256"
verify_zip_sha256 "$FIXED_ZIP_URL" "$FIXED_ZIP_FILE" "PinSnap.zip" "$EXPECTED_SHA256"

echo "Release acceptance passed:"
echo "  Tag:      $TAG ($CHANNEL)"
echo "  Version:  $VERSION (min macOS $MIN_SYSTEM_VERSION)"
echo "  URL:      $RELEASE_URL"
echo "  Assets:   $ASSETS_CSV"
echo "  Manifest: $MANIFEST_URL"
echo "  SHA256:   $EXPECTED_SHA256 (verified PinSnap-$VERSION.zip and PinSnap.zip)"
