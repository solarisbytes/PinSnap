#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DEST_DIR="${1:-/Applications}"
SOURCE_APP=".build/DerivedData/Build/Products/Release/PinSnap.app"
TARGET_APP="$DEST_DIR/PinSnap.app"

if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: 安装目录不合法：$DEST_DIR" >&2
    exit 1
fi

echo "构建 Release 版本..."
./Scripts/build.sh Release

if [[ ! -d "$SOURCE_APP" ]]; then
    echo "error: 未找到构建产物 $SOURCE_APP" >&2
    exit 1
fi

if ! mkdir -p "$DEST_DIR" 2>/dev/null || [[ ! -w "$DEST_DIR" ]]; then
    echo "error: 目录不可写：$DEST_DIR" >&2
    echo "可改用免 sudo 的用户目录：./Scripts/install.sh ~/Applications" >&2
    exit 1
fi

# 退出正在运行的旧实例，避免替换后内存中仍是旧版本。
if pgrep -x PinSnap >/dev/null 2>&1; then
    pkill -x PinSnap 2>/dev/null || true
    for _ in $(seq 1 20); do
        pgrep -x PinSnap >/dev/null 2>&1 || break
        sleep 0.2
    done
fi

rm -rf "$TARGET_APP"
ditto "$SOURCE_APP" "$TARGET_APP"
xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
fi

echo "已安装到：$TARGET_APP"
echo "启动命令：open \"$TARGET_APP\""
