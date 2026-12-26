#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DEST_DIR="${1-/Applications}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-.build/DerivedData}"
SOURCE_APP="$DERIVED_DATA_PATH/Build/Products/Release/PinSnap.app"
TARGET_APP="$DEST_DIR/PinSnap.app"
EXPECTED_BUNDLE_ID="io.github.solarisbytes.PinSnap"

# Ad hoc signatures change on every build, so macOS keeps a stale Screen Recording TCC entry after upgrades. Clear it
# outside the sandbox so the new binary can register a fresh entry when it requests access.
app_cdhash() {
    /usr/bin/codesign -dv --verbose=4 "$1" 2>&1 | /usr/bin/awk -F= '/^CDHash=/{print $2; exit}' || true
}

reset_screen_capture_permission() {
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" tccutil reset ScreenCapture "$EXPECTED_BUNDLE_ID" >/dev/null 2>&1 || true
}

if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: Invalid install directory: $DEST_DIR" >&2
    exit 1
fi

echo "Building Release version..."
DERIVED_DATA_PATH="$DERIVED_DATA_PATH" /bin/bash "$ROOT_DIR/Scripts/build.sh" Release

if [[ ! -d "$SOURCE_APP" ]]; then
    echo "error: Build product not found: $SOURCE_APP" >&2
    exit 1
fi

if ! mkdir -p "$DEST_DIR" 2>/dev/null || [[ ! -w "$DEST_DIR" ]]; then
    echo "error: Directory is not writable: $DEST_DIR" >&2
    echo "Use a user directory without sudo instead: ./Scripts/install.sh ~/Applications" >&2
    exit 1
fi

# Stop the old instance running for the current user so the replacement is not stale in memory.
CURRENT_UID="$(id -u)"
if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
    pkill -u "$CURRENT_UID" -x PinSnap 2>/dev/null || true
    for _ in $(seq 1 20); do
        pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1 || break
        sleep 0.2
    done
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        echo "error: PinSnap did not exit within the time limit; installation aborted and the existing app was not modified." >&2
        exit 1
    fi
fi

STAGING_DIR=""
BACKUP_DIR=""
BACKUP_APP=""
COMMITTED=0
WAS_UPGRADE=0
OLD_CDHASH=""

cleanup() {
    if [[ -n "$STAGING_DIR" ]]; then
        rm -rf "$STAGING_DIR"
    fi
    if [[ -n "$BACKUP_DIR" ]]; then
        if [[ -n "$BACKUP_APP" && ( -e "$BACKUP_APP" || -L "$BACKUP_APP" ) ]]; then
            if [[ "$COMMITTED" == "1" ]]; then
                rm -rf "$BACKUP_APP"
            elif [[ ! -e "$TARGET_APP" && ! -L "$TARGET_APP" ]]; then
                mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
            fi
        fi
        rm -rf "$BACKUP_DIR"
    fi
}
trap cleanup EXIT

STAGING_DIR="$(mktemp -d "$DEST_DIR/.PinSnap.app.staging.XXXXXX")"
STAGE_APP="$STAGING_DIR/PinSnap.app"
cp -R "$SOURCE_APP" "$STAGE_APP"

if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
    WAS_UPGRADE=1
    OLD_CDHASH="$(app_cdhash "$TARGET_APP")"
    BACKUP_DIR="$(mktemp -d "$DEST_DIR/.PinSnap.app.backup.XXXXXX")"
    BACKUP_APP="$BACKUP_DIR/PinSnap.app"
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
xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
fi

if [[ "$WAS_UPGRADE" == "1" ]]; then
    NEW_CDHASH="$(app_cdhash "$TARGET_APP")"
    if [[ -z "$OLD_CDHASH" || -z "$NEW_CDHASH" || "$OLD_CDHASH" != "$NEW_CDHASH" ]]; then
        reset_screen_capture_permission
    fi
fi

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TARGET_APP/Contents/Info.plist")"
echo "Installed to: $TARGET_APP"
if open "$TARGET_APP"; then
    echo "Started PinSnap $INSTALLED_VERSION"
else
    echo "Warning: App replaced, but automatic launch failed; open it manually: $TARGET_APP" >&2
fi
