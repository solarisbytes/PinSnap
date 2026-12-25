#!/usr/bin/env bash
# Remove installed PinSnap.app from the specified directory (default /Applications) and clean local preferences.
set -euo pipefail

# Use the default directory only when no argument is passed; an explicit empty string must error and not fall back to /Applications.
DEST_DIR="${1-/Applications}"
if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: Invalid uninstall directory: ${DEST_DIR}" >&2
    exit 1
fi
if [[ -z "${HOME:-}" || "$HOME" == "/" ]]; then
    echo "error: Invalid HOME path" >&2
    exit 1
fi

TARGET_APP="$DEST_DIR/PinSnap.app"
BUNDLE_ID="io.github.solarisbytes.PinSnap"
CONTAINER_DIR="$HOME/Library/Containers/$BUNDLE_ID"
APP_EXISTED=0

if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
    APP_EXISTED=1
    # Stop the running instance for the current user so background processes do not keep occupying the menu bar or shortcuts.
    CURRENT_UID="$(id -u)"
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        pkill -u "$CURRENT_UID" -x PinSnap 2>/dev/null || true
        for _ in $(seq 1 20); do
            pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi

    LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$LSREGISTER" ]]; then
        "$LSREGISTER" -u "$TARGET_APP" >/dev/null 2>&1 || true
    fi

    rm -rf "$TARGET_APP"
    echo "Removed PinSnap.app from ${DEST_DIR}"
fi

# Clear preferences through system preference services (including sandbox container domains), then remove the sandbox container as best we can.
# macOS protects ~/Library/Containers entries: without Full Disk Access the container shell directory may not be removable with rm.
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
CONTAINER_PREFS="$CONTAINER_DIR/Data/Library/Preferences/$BUNDLE_ID"
defaults delete "$CONTAINER_PREFS" >/dev/null 2>&1 || true
if [[ -d "$CONTAINER_DIR" ]]; then
    rm -rf "$CONTAINER_DIR" >/dev/null 2>&1 || true
fi

if [[ -d "$CONTAINER_DIR" ]]; then
    echo "Cleared PinSnap preferences; macOS protected the container directory itself, and leaving the empty shell does not affect the system:"
    echo "  ${CONTAINER_DIR}"
    echo "To remove the directory shell too, move it to Trash in Finder (or grant Terminal Full Disk Access)."
else
    echo "Cleared PinSnap local preferences and container directory."
fi

if [[ "$APP_EXISTED" -eq 0 && ! -d "$CONTAINER_DIR" ]]; then
    echo "No installed PinSnap.app found; only preference cleanup was performed."
fi
