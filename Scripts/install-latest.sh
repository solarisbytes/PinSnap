#!/usr/bin/env bash
# 一键安装 GitHub Releases 最新稳定版 PinSnap（或指定版本下载地址）。
# 用法：
#   curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
#   curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"
#   # 第 1 个参数为安装目录，第 2 个可选参数为指定下载地址（优先级高于 PINSNAP_DOWNLOAD_URL 环境变量）：
#   curl -fsSL .../install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap.zip"
# 仅使用 macOS 自带工具（curl、ditto、codesign、mv、xattr、pgrep/pkill），不依赖 python3 或 Homebrew。
# 安装采用同卷暂存校验 + 原子替换，任一步失败都会保留原有可用应用。
set -euo pipefail

DEST_DIR="${1:-/Applications}"
DOWNLOAD_URL="${2:-${PINSNAP_DOWNLOAD_URL:-https://github.com/solarisbytes/PinSnap/releases/latest/download/PinSnap.zip}}"
NO_RESTART="${PINSNAP_NO_RESTART:-0}"
QUIT_TICKS="${PINSNAP_QUIT_WAIT_TICKS:-25}"

if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: 安装目录不合法：$DEST_DIR" >&2
    exit 1
fi
if [[ ! "$DOWNLOAD_URL" =~ ^(https|file):// ]]; then
    echo "error: 下载地址只允许 https://（或本地测试 file://）协议" >&2
    exit 1
fi
if [[ ! "$QUIT_TICKS" =~ ^[0-9]+$ || "$QUIT_TICKS" -lt 1 ]]; then
    echo "error: PINSNAP_QUIT_WAIT_TICKS 必须是正整数" >&2
    exit 1
fi

TARGET_APP="$DEST_DIR/PinSnap.app"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/PinSnapInstall.XXXXXX")"
STAGE_APP=""
BACKUP_APP=""
COMMITTED=0

cleanup() {
    rm -rf "$WORK_DIR"
    if [[ -n "$STAGE_APP" ]]; then
        rm -rf "$STAGE_APP"
    fi
    if [[ -n "$BACKUP_APP" && -e "$BACKUP_APP" ]]; then
        if [[ "$COMMITTED" == "1" ]]; then
            rm -rf "$BACKUP_APP"
        elif [[ ! -e "$TARGET_APP" ]]; then
            # 兜底：若替换未完成且原目标不在位，尽力从备份恢复
            mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
        fi
    fi
}
trap cleanup EXIT

echo "1/4 下载版本包：$DOWNLOAD_URL"
ZIP_PATH="$WORK_DIR/PinSnap.zip"
UNPACK_DIR="$WORK_DIR/unpack"
mkdir -p "$UNPACK_DIR"
curl -fsSL --retry 3 --connect-timeout 15 -o "$ZIP_PATH" "$DOWNLOAD_URL"

echo "2/4 解压并校验应用包签名..."
ditto -x -k "$ZIP_PATH" "$UNPACK_DIR"
EXTRACTED_APP="$UNPACK_DIR/PinSnap.app"
if [[ ! -d "$EXTRACTED_APP" ]]; then
    echo "error: 压缩包内未找到 PinSnap.app" >&2
    exit 1
fi
codesign --verify --deep --strict "$EXTRACTED_APP"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$EXTRACTED_APP/Contents/Info.plist")"

echo "3/4 准备安装目录：$DEST_DIR"
if ! mkdir -p "$DEST_DIR" 2>/dev/null || [[ ! -w "$DEST_DIR" ]]; then
    echo "error: 目录不存在或不可写：$DEST_DIR（本脚本不使用 sudo）" >&2
    echo "可改装到用户目录，无需 sudo：" >&2
    echo "  curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- \"\$HOME/Applications\"" >&2
    exit 1
fi

if [[ "$NO_RESTART" != "1" ]]; then
    if pgrep -x PinSnap >/dev/null 2>&1; then
        echo "退出正在运行的旧版本 PinSnap..."
        pkill -x PinSnap 2>/dev/null || true
        for _ in $(seq 1 "$QUIT_TICKS"); do
            pgrep -x PinSnap >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi
    if pgrep -x PinSnap >/dev/null 2>&1; then
        echo "error: PinSnap 进程未在限定时间内退出，已中止安装，原有应用未改动。" >&2
        exit 1
    fi
fi

# 先在同文件系统暂存（普通权限拷贝，不搬临时目录特殊 ACL/元数据）并二次验签，再原子 rename 切换
STAGE_APP="$DEST_DIR/.PinSnap.app.staging.$$"
rm -rf "$STAGE_APP"
cp -R "$EXTRACTED_APP" "$STAGE_APP"
codesign --verify --deep --strict "$STAGE_APP"

BACKUP_APP="$DEST_DIR/.PinSnap.app.backup.$$"
rm -rf "$BACKUP_APP"
if [[ -e "$TARGET_APP" ]]; then
    mv "$TARGET_APP" "$BACKUP_APP"
fi
if mv "$STAGE_APP" "$TARGET_APP"; then
    COMMITTED=1
else
    if [[ -e "$BACKUP_APP" ]]; then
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

echo "4/4 安装完成：PinSnap $VERSION -> $TARGET_APP"
if [[ "$NO_RESTART" != "1" ]]; then
    open "$TARGET_APP"
    echo "已启动新版本。若屏幕录制权限失效，请在系统设置中移除旧项后重新授权。"
else
    echo "启动命令：open \"$TARGET_APP\""
fi
