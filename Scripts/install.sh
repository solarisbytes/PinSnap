#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DEST_DIR="${1-/Applications}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-.build/DerivedData}"
SOURCE_APP="$DERIVED_DATA_PATH/Build/Products/Release/PinSnap.app"
TARGET_APP="$DEST_DIR/PinSnap.app"

if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: 安装目录不合法：$DEST_DIR" >&2
    exit 1
fi

echo "构建 Release 版本..."
DERIVED_DATA_PATH="$DERIVED_DATA_PATH" /bin/bash "$ROOT_DIR/Scripts/build.sh" Release

if [[ ! -d "$SOURCE_APP" ]]; then
    echo "error: 未找到构建产物 $SOURCE_APP" >&2
    exit 1
fi

if ! mkdir -p "$DEST_DIR" 2>/dev/null || [[ ! -w "$DEST_DIR" ]]; then
    echo "error: 目录不可写：$DEST_DIR" >&2
    echo "可改用免 sudo 的用户目录：./Scripts/install.sh ~/Applications" >&2
    exit 1
fi

# 退出当前用户正在运行的旧实例，避免替换后内存中仍是旧版本。
CURRENT_UID="$(id -u)"
if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
    pkill -u "$CURRENT_UID" -x PinSnap 2>/dev/null || true
    for _ in $(seq 1 20); do
        pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1 || break
        sleep 0.2
    done
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        echo "error: PinSnap 进程未在限定时间内退出，已中止安装，原有应用未改动。" >&2
        exit 1
    fi
fi

STAGING_DIR=""
BACKUP_DIR=""
BACKUP_APP=""
COMMITTED=0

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
    echo "error: 替换应用失败，已恢复原版本。" >&2
    exit 1
fi
xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
fi

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TARGET_APP/Contents/Info.plist")"
echo "已安装到：$TARGET_APP"
if open "$TARGET_APP"; then
    echo "已启动 PinSnap $INSTALLED_VERSION"
else
    echo "警告：应用已替换，但自动启动失败，请手动打开：$TARGET_APP" >&2
fi
