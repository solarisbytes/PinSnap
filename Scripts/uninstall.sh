#!/usr/bin/env bash
# 从指定目录移除已安装的 PinSnap.app（默认 /Applications），并清理本地偏好设置。
set -euo pipefail

# 仅在未传参数时使用默认目录；显式传空字符串应报错，不能回退到 /Applications。
DEST_DIR="${1-/Applications}"
if [[ -z "$DEST_DIR" || "$DEST_DIR" == "/" ]]; then
    echo "error: 卸载目录不合法：${DEST_DIR}" >&2
    exit 1
fi
if [[ -z "${HOME:-}" || "$HOME" == "/" ]]; then
    echo "error: HOME 路径不合法" >&2
    exit 1
fi

TARGET_APP="$DEST_DIR/PinSnap.app"
BUNDLE_ID="io.github.solarisbytes.PinSnap"
CONTAINER_DIR="$HOME/Library/Containers/$BUNDLE_ID"
APP_EXISTED=0

if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
    APP_EXISTED=1
    # 退出当前用户正在运行的实例，避免后台残留进程继续占用菜单栏或快捷键。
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
    echo "已从 ${DEST_DIR} 移除 PinSnap.app"
fi

# 通过系统偏好服务清理配置（含沙盒容器内偏好域），再尽力删除沙盒容器。
# macOS 保护 ~/Library/Containers 目录项：无完全磁盘访问权限时容器壳目录可能无法直接 rm。
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
CONTAINER_PREFS="$CONTAINER_DIR/Data/Library/Preferences/$BUNDLE_ID"
defaults delete "$CONTAINER_PREFS" >/dev/null 2>&1 || true
if [[ -d "$CONTAINER_DIR" ]]; then
    rm -rf "$CONTAINER_DIR" >/dev/null 2>&1 || true
fi

if [[ -d "$CONTAINER_DIR" ]]; then
    echo "已清理 PinSnap 偏好设置；macOS 保护了容器目录本身，空目录壳保留不影响系统："
    echo "  ${CONTAINER_DIR}"
    echo "如需连目录壳一并删除，可在访达中将其移入废纸篓（或给终端授予完全磁盘访问权限）。"
else
    echo "已清理 PinSnap 本地偏好设置与容器目录。"
fi

if [[ "$APP_EXISTED" -eq 0 && ! -d "$CONTAINER_DIR" ]]; then
    echo "未找到已安装的 PinSnap.app，仅执行了偏好清理。"
fi
