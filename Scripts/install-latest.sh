#!/usr/bin/env bash
# 一键安装 GitHub Releases 最新稳定版 PinSnap（或指定版本下载地址）。
# 用法：
#   curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash
#   curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- "$HOME/Applications"
#   # 第 1 个参数为安装目录，第 2 个可选参数为指定下载地址（优先级高于 PINSNAP_DOWNLOAD_URL 环境变量）：
#   curl -fsSL .../install-latest.sh | bash -s -- /Applications "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap.zip"
# 自定义包可通过 PINSNAP_SHA256 提供预期 SHA256 做完整性校验；非官方 URL 不会自动清除 quarantine。
# 仅使用 macOS 自带工具，不依赖 python3 或 Homebrew。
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
STAGING_DIR=""
BACKUP_DIR=""
STAGE_APP=""
BACKUP_APP=""
COMMITTED=0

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
                # 兜底：若替换未完成且原目标不在位，尽力从备份恢复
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
        echo "error: 应用 Bundle ID 不符合预期（$bundle_id）" >&2
        return 1
    fi
    signature_info="$(codesign -dv --verbose=4 "$app" 2>&1)" || return 1
    local adhoc_pattern='flags=0x[0-9a-fA-F]+\(adhoc\)|Signature=adhoc'
    if [[ ! "$signature_info" =~ $adhoc_pattern ]]; then
        echo "error: 仅接受符合发布策略的 ad hoc 签名包" >&2
        return 1
    fi
}

echo "1/4 下载版本包：$DOWNLOAD_URL"
ZIP_PATH="$WORK_DIR/PinSnap.zip"
UNPACK_DIR="$WORK_DIR/unpack"
mkdir -p "$UNPACK_DIR"
if [[ "$DOWNLOAD_URL" =~ ^https:// ]]; then
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-filesize 524288000 -o "$ZIP_PATH" "$DOWNLOAD_URL"
else
    curl -fsSL --retry 3 --connect-timeout 15 --max-filesize 524288000 -o "$ZIP_PATH" "$DOWNLOAD_URL"
fi

# 官方直链下载时读取同一稳定通道的 update.json 校验版本与 SHA256；自定义 URL 可用 PINSNAP_SHA256 显式指定。
if [[ "$IS_OFFICIAL_URL" == "1" && ( -z "$EXPECTED_SHA256" || -z "$EXPECTED_VERSION" ) ]]; then
    MANIFEST_URL="${PINSNAP_MANIFEST_URL:-$DEFAULT_MANIFEST_URL}"
    if [[ ! "$MANIFEST_URL" =~ ^https:// ]]; then
        echo "error: 更新清单地址必须使用 HTTPS" >&2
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
        echo "error: 官方 update.json 缺少有效的 sha256 或 version 字段，已中止安装" >&2
        exit 1
    fi
    if [[ ! "$EXPECTED_VERSION" =~ ^[0-9A-Za-z.+-]+$ ]]; then
        echo "error: 官方 update.json 的 version 格式无效，已中止安装" >&2
        exit 1
    fi
fi
if [[ -n "$EXPECTED_SHA256" ]]; then
    if [[ ! "$EXPECTED_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
        echo "error: SHA256 格式无效" >&2
        exit 1
    fi
    ACTUAL_SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
    if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
        echo "error: 安装包 SHA256 校验不匹配，已中止安装" >&2
        exit 1
    fi
    echo "SHA256 校验通过。"
fi

echo "2/4 解压并校验应用包签名..."
ditto -x -k "$ZIP_PATH" "$UNPACK_DIR"
EXTRACTED_APP="$UNPACK_DIR/PinSnap.app"
if [[ -L "$EXTRACTED_APP" || ! -d "$EXTRACTED_APP" ]]; then
    echo "error: 压缩包内未找到合法的 PinSnap.app 目录" >&2
    exit 1
fi
verify_bundle "$EXTRACTED_APP"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$EXTRACTED_APP/Contents/Info.plist")"
if [[ -n "$EXPECTED_VERSION" && "$VERSION" != "$EXPECTED_VERSION" ]]; then
    echo "error: 应用版本 $VERSION 与清单版本 $EXPECTED_VERSION 不一致" >&2
    exit 1
fi

echo "3/4 准备安装目录：$DEST_DIR"
if ! mkdir -p "$DEST_DIR" 2>/dev/null || [[ ! -w "$DEST_DIR" ]]; then
    echo "error: 目录不存在或不可写：$DEST_DIR（本脚本不使用 sudo）" >&2
    echo "可改装到用户目录，无需 sudo：" >&2
    echo "  curl -fsSL https://github.com/solarisbytes/PinSnap/releases/latest/download/install-latest.sh | bash -s -- \"\$HOME/Applications\"" >&2
    exit 1
fi

if [[ "$NO_RESTART" != "1" ]]; then
    CURRENT_UID="$(id -u)"
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        echo "退出正在运行的旧版本 PinSnap..."
        pkill -u "$CURRENT_UID" -x PinSnap 2>/dev/null || true
        for _ in $(seq 1 "$QUIT_TICKS"); do
            pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi
    if pgrep -u "$CURRENT_UID" -x PinSnap >/dev/null 2>&1; then
        echo "error: PinSnap 进程未在限定时间内退出，已中止安装，原有应用未改动。" >&2
        exit 1
    fi
fi

# 同文件系统随机目录暂存，避免可预测路径被预置符号链接。
STAGING_DIR="$(mktemp -d "$DEST_DIR/.PinSnap.app.staging.XXXXXX")"
STAGE_APP="$STAGING_DIR/PinSnap.app"
cp -R "$EXTRACTED_APP" "$STAGE_APP"
verify_bundle "$STAGE_APP"

if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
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
    echo "error: 替换应用失败，已恢复原版本。" >&2
    exit 1
fi

# 只有经过官方 update.json 校验的官方直链包才自动去 quarantine；自定义 URL 留给用户显式放行。
if [[ "$IS_OFFICIAL_URL" == "1" && -n "$EXPECTED_SHA256" ]]; then
    xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
fi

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
