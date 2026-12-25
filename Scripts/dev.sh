#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

# 独立 DerivedData，避免 dev 自动签名构建与 test/analyze/verify 并发改写同一签名产物。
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
    echo "[$(date '+%H:%M:%S')] 开始构建 Debug..."
    if ./Scripts/build.sh; then
        stop_app
        mkdir -p .build
        "$APP_BINARY" > "$APP_LOG" 2>&1 &
        app_pid=$!
        echo "[$(date '+%H:%M:%S')] 已启动 PinSnap (PID $app_pid)，stdout/stderr 见 $APP_LOG"
    else
        echo "[$(date '+%H:%M:%S')] 构建失败：保留当前运行实例，修改代码保存后会自动重试。"
    fi
}

echo "PinSnap dev 模式：监听 PinSnap/ 与 project.yml，变化后自动重编译并重启（Ctrl+C 停止并关闭 App）"
last_state="$(snapshot)"
build_and_launch

while true; do
    sleep 1
    current_state="$(snapshot)"
    if [[ "$current_state" != "$last_state" ]]; then
        # 合并格式化器或编辑器短时间内的连续写入，并避免在构建中途再次触发。
        sleep 1
        last_state="$(snapshot)"
        build_and_launch
    fi
done
