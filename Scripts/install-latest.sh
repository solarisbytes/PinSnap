#!/usr/bin/env bash
# One-line installer for the latest stable PinSnap from GitHub Releases (or a specific version download URL).
# Usage:
#   curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
#   curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"
#   # Arg 1 is the install directory; optional arg 2 is a version-specific zip URL (takes priority over PINSNAP_DOWNLOAD_URL).
# Custom packages can provide an expected SHA256 via PINSNAP_SHA256 for integrity verification; non-official URLs do not auto-remove quarantine.
# Uses only built-in macOS tools; no python3 or Homebrew dependency.
set -euo pipefail

DEST_DIR="${1-/Applications}"
DEFAULT_DOWNLOAD_URL="https://github.com/solarisbytes/PinSnap/releases/latest/download/PinSnap.zip"
DEFAULT_MANIFEST_URL="https://github.com/solarisbytes/PinSnap/releases/latest/download/update.json"
DOWNLOAD_URL="${2:-${PINSNAP_DOWNLOAD_URL:-$DEFAULT_DOWNLOAD_URL}}"
NO_RESTART="${PINSNAP_NO_RESTART:-0}"
QUIT_TICKS="${PINSNAP_QUIT_WAIT_TICKS:-25}"
EXPECTED_BUNDLE_ID="io.github.solarisbytes.PinSnap"
EXPECTED_SHA256="$(printf '%s' "${PINSNAP_SHA256:-}" | tr '[:upper:]' '[:lower:]')"
EXPECTED_VERSION="${PINSNAP_EXPECTED_VERSION:-}"
IS_OFFICIAL_URL=0
if [[ "$DOWNLOAD_URL" == "$DEFAULT_DOWNLOAD_URL" ]]; then
    IS_OFFICIAL_URL=1
fi

if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: Invalid install directory: $DEST_DIR" >&2
    exit 1
fi
if [[ ! "$DOWNLOAD_URL" =~ ^(https|file):// ]]; then
    echo "error: Download URL must use https:// (or file:// for local tests)" >&2
    exit 1
fi
if [[ ! "$QUIT_TICKS" =~ ^[0-9]+$ || "$QUIT_TICKS" -lt 1 ]]; then
    echo "error: PINSNAP_QUIT_WAIT_TICKS must be a positive integer" >&2
    exit 1
fi

TARGET_APP="$DEST_DIR/PinSnap.app"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/PinSnapInstall.XXXXXX")"
STAGING_DIR=""
BACKUP_DIR=""
STAGE_APP=""
BACKUP_APP=""
COMMITTED=0
WAS_UPGRADE=0
OLD_CDHASH=""
PERMISSION_RESET=0

# Ad hoc signatures change on every release, so macOS keeps a stale Screen Recording TCC entry after upgrades. Clear it
# outside the sandbox so the new binary can register a fresh entry when it requests access.
app_cdhash() {
    /usr/bin/codesign -dv --verbose=4 "$1" 2>&1 | /usr/bin/awk -F= '/^CDHash=/{print $2; exit}' || true
}

reset_screen_capture_permission() {
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" tccutil reset ScreenCapture "$EXPECTED_BUNDLE_ID" >/dev/null 2>&1 || true
}

cleanup() {
    rm -rf "$WORK_DIR"
    if [[ -n "$STAGING_DIR" ]]; then
        rm -rf "$STAGING_DIR"
    fi
    if [[ -n "$BACKUP_DIR" ]]; then
        if [[ -n "$BACKUP_APP" && ( -e "$BACKUP_APP" || -L "$BACKUP_APP" ) ]]; then
            if [[ "$COMMITTED" == "1" ]]; then
                rm -rf "$BACKUP_APP"
            elif [[ ! -e "$TARGET_APP" && ! -L "$TARGET_APP" ]]; then
                # Fallback: if replacement did not finish and the original target is missing, restore from backup as best we can
                mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
            fi
        fi
        rm -rf "$BACKUP_DIR"
    fi
}
trap cleanup EXIT

verify_bundle() {
    local app="$1"
    codesign --verify --deep --strict "$app"
    local bundle_id signature_info
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$bundle_id" != "$EXPECTED_BUNDLE_ID" ]]; then
        echo "error: Unexpected app Bundle ID ($bundle_id)" >&2
        return 1
    fi
    signature_info="$(codesign -dv --verbose=4 "$app" 2>&1)" || return 1
    local adhoc_pattern='flags=0x[0-9a-fA-F]+\(adhoc\)|Signature=adhoc'
    if [[ ! "$signature_info" =~ $adhoc_pattern ]]; then
        echo "error: Only ad-hoc signed packages matching the release policy are accepted" >&2
        return 1
    fi
}

echo "1/4 Downloading package: $DOWNLOAD_URL"
ZIP_PATH="$WORK_DIR/PinSnap.zip"
UNPACK_DIR="$WORK_DIR/unpack"
mkdir -p "$UNPACK_DIR"
if [[ "$DOWNLOAD_URL" =~ ^https:// ]]; then
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-filesize 524288000 -o "$ZIP_PATH" "$DOWNLOAD_URL"
else
    curl -fsSL --retry 3 --connect-timeout 15 --max-filesize 524288000 -o "$ZIP_PATH" "$DOWNLOAD_URL"
fi

# For official direct downloads, read update.json from the same stable channel to verify version and SHA256; custom URLs can specify PINSNAP_SHA256 explicitly.
if [[ "$IS_OFFICIAL_URL" == "1" && ( -z "$EXPECTED_SHA256" || -z "$EXPECTED_VERSION" ) ]]; then
    MANIFEST_URL="${PINSNAP_MANIFEST_URL:-$DEFAULT_MANIFEST_URL}"
    if [[ ! "$MANIFEST_URL" =~ ^https:// ]]; then
        echo "error: Update manifest URL must use HTTPS" >&2
        exit 1
    fi
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-filesize 1048576 -o "$WORK_DIR/update.json" "$MANIFEST_URL"
    if [[ -z "$EXPECTED_SHA256" ]]; then
        EXPECTED_SHA256="$(/usr/bin/plutil -extract sha256 raw -o - "$WORK_DIR/update.json" 2>/dev/null || true)"
        EXPECTED_SHA256="$(printf '%s' "$EXPECTED_SHA256" | tr '[:upper:]' '[:lower:]')"
    fi
    if [[ -z "$EXPECTED_VERSION" ]]; then
        EXPECTED_VERSION="$(/usr/bin/plutil -extract version raw -o - "$WORK_DIR/update.json" 2>/dev/null || true)"
    fi
fi
if [[ "$IS_OFFICIAL_URL" == "1" ]]; then
    if [[ -z "$EXPECTED_SHA256" || -z "$EXPECTED_VERSION" ]]; then
        echo "error: Official update.json is missing a valid sha256 or version field; installation aborted" >&2
        exit 1
    fi
    if [[ ! "$EXPECTED_VERSION" =~ ^[0-9A-Za-z.+-]+$ ]]; then
        echo "error: Official update.json has an invalid version format; installation aborted" >&2
        exit 1
    fi
fi
if [[ -n "$EXPECTED_SHA256" ]]; then
    if [[ ! "$EXPECTED_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
        echo "error: Invalid SHA256 format" >&2
        exit 1
    fi
    ACTUAL_SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
    if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
        echo "error: Package SHA256 mismatch; installation aborted" >&2
        exit 1
    fi
    echo "SHA256 verification passed."
fi

echo "2/4 Extracting and verifying app bundle signature..."
ditto -x -k "$ZIP_PATH" "$UNPACK_DIR"
EXTRACTED_APP="$UNPACK_DIR/PinSnap.app"
if [[ -L "$EXTRACTED_APP" || ! -d "$EXTRACTED_APP" ]]; then
    echo "error: No valid PinSnap.app bundle found in the archive" >&2
    exit 1
fi
verify_bundle "$EXTRACTED_APP"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$EXTRACTED_APP/Contents/Info.plist")"
if [[ -n "$EXPECTED_VERSION" && "$VERSION" != "$EXPECTED_VERSION" ]]; then
    echo "error: App version $VERSION does not match manifest version $EXPECTED_VERSION" >&2
    exit 1
fi

echo "3/4 Preparing install directory: $DEST_DIR"
if ! mkdir -p "$DEST_DIR" 2>/dev/null || [[ ! -w "$DEST_DIR" ]]; then
    echo "error: Directory does not exist or is not writable: $DEST_DIR (this script does not use sudo)" >&2
    echo "You can install to a user directory without sudo:" >&2
    echo "  curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- \"\$HOME/Applications\"" >&2
    exit 1
fi

if [[ "$NO_RESTART" != "1" ]]; then
    CURRENT_UID="$(id -u)"
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        echo "Stopping running old version of PinSnap..."
        pkill -u "$CURRENT_UID" -x PinSnap 2>/dev/null || true
        for _ in $(seq 1 "$QUIT_TICKS"); do
            pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        echo "error: PinSnap did not exit within the time limit; installation aborted and the existing app was not modified." >&2
        exit 1
    fi
fi

# Stage in a random directory on the same filesystem to avoid predictable paths pre-populated with symlinks.
STAGING_DIR="$(mktemp -d "$DEST_DIR/.PinSnap.app.staging.XXXXXX")"
STAGE_APP="$STAGING_DIR/PinSnap.app"
cp -R "$EXTRACTED_APP" "$STAGE_APP"
verify_bundle "$STAGE_APP"

if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
    WAS_UPGRADE=1
    OLD_CDHASH="$(app_cdhash "$TARGET_APP")"
    BACKUP_DIR="$(mktemp -d "$DEST_DIR/.PinSnap.app.backup.XXXXXX")"
    BACKUP_APP="$BACKUP_DIR/PinSnap.app"
fi
if [[ -n "$BACKUP_APP" ]]; then
    mv "$TARGET_APP" "$BACKUP_APP"
fi
if mv "$STAGE_APP" "$TARGET_APP"; then
    COMMITTED=1
else
    if [[ -n "$BACKUP_APP" && ( -e "$BACKUP_APP" || -L "$BACKUP_APP" ) ]]; then
        mv "$BACKUP_APP" "$TARGET_APP"
    fi
    echo "error: Failed to replace app; the original version was restored." >&2
    exit 1
fi

# Only official direct-download packages validated by official update.json auto-remove quarantine; custom URLs require explicit user approval.
if [[ "$IS_OFFICIAL_URL" == "1" && -n "$EXPECTED_SHA256" ]]; then
    xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
fi

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
fi

if [[ "$WAS_UPGRADE" == "1" ]]; then
    NEW_CDHASH="$(app_cdhash "$TARGET_APP")"
    if [[ -z "$OLD_CDHASH" || -z "$NEW_CDHASH" || "$OLD_CDHASH" != "$NEW_CDHASH" ]]; then
        reset_screen_capture_permission
        PERMISSION_RESET=1
    fi
fi

echo "4/4 Installation complete: PinSnap $VERSION -> $TARGET_APP"
if [[ "$NO_RESTART" != "1" ]]; then
    open "$TARGET_APP"
    if [[ "$PERMISSION_RESET" == "1" ]]; then
        echo "Started the new version. Grant Screen Recording permission again in System Settings when prompted."
    else
        echo "Started the new version."
    fi
else
    echo "Launch command: open \"$TARGET_APP\""
fi
