#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

# Separate DerivedData prevents dev ad-hoc signing builds from racing with test/analyze/verify over the same signed products.
export DERIVED_DATA_PATH="$ROOT_DIR/.build/DerivedData-Dev"
APP_BINARY="$DERIVED_DATA_PATH/Build/Products/Debug/PinSnap.app/Contents/MacOS/PinSnap"
APP_LOG=".build/dev-app.log"
app_pid=""

stop_app() {
    if [[ -n "$app_pid" ]] && kill -0 "$app_pid" 2>/dev/null; then
        kill "$app_pid" 2>/dev/null || true
        wait "$app_pid" 2>/dev/null || true
    fi
    app_pid=""
}

cleanup() {
    stop_app
    exit 0
}
trap cleanup INT TERM

snapshot() {
    find PinSnap project.yml -type f \
        \( -name '*.swift' -o -name '*.plist' -o -name '*.entitlements' -o -name 'project.yml' \) \
        -exec cksum {} + | sort
}

build_and_launch() {
    echo "[$(date '+%H:%M:%S')] Building Debug..."
    if ./Scripts/build.sh; then
        stop_app
        mkdir -p .build
        "$APP_BINARY" > "$APP_LOG" 2>&1 &
        app_pid=$!
        echo "[$(date '+%H:%M:%S')] Started PinSnap (PID $app_pid); stdout/stderr in $APP_LOG"
    else
        echo "[$(date '+%H:%M:%S')] Build failed: keeping the current running instance; save code changes to retry automatically."
    fi
}

echo "PinSnap dev mode: watching PinSnap/ and project.yml; rebuilds and restarts on change (Ctrl+C stops and closes the app)"
last_state="$(snapshot)"
build_and_launch

while true; do
    sleep 1
    current_state="$(snapshot)"
    if [[ "$current_state" != "$last_state" ]]; then
        # Coalesce rapid formatter/editor writes and avoid retriggering mid-build.
        sleep 1
        last_state="$(snapshot)"
        build_and_launch
    fi
done
