#!/usr/bin/env bash
# 本地与 GitHub Release 流水线共用的发布打包脚本：
# 1) 按版本覆盖 MARKETING_VERSION / CURRENT_PROJECT_VERSION 构建 Release（默认通用 arm64+x86_64、ad hoc 签名）；
# 2) 校验签名与包内版本号后生成 zip 和供 App 定期检查使用的 update.json。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

RAW_VERSION="${1:-}"
OUTPUT_DIR="${2:-$ROOT_DIR/.build/ReleasePackage}"
BUILD_NUMBER="${3:-${BUILD_NUMBER:-$(git rev-list --count HEAD)}}"
REPOSITORY_SLUG="${REPOSITORY_SLUG:-solarisbytes/PinSnap}"
CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"

if [[ -z "$RAW_VERSION" ]]; then
    echo "error: 用法：Scripts/package-release.sh <版本或标签，如 v0.2.0> [输出目录] [构建号]" >&2
    exit 1
fi

VERSION="${RAW_VERSION#v}"
VERSION_REGEX='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
if [[ ! "$VERSION" =~ $VERSION_REGEX ]]; then
    echo "error: 版本号不符合语义化版本格式（X.Y.Z[-suffix]）：$RAW_VERSION" >&2
    exit 1
fi

if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "error: 构建号必须是非负整数：$BUILD_NUMBER" >&2
    exit 1
fi

echo "生成 Xcode 工程..."
./Scripts/generate-project.sh

echo "构建 Release 包（版本 ${VERSION}，构建号 ${BUILD_NUMBER}）..."
BUILD_ARGS=(
    -project PinSnap.xcodeproj
    -scheme PinSnap
    -configuration Release
    -destination "generic/platform=macOS"
    -derivedDataPath .build/DerivedData
    "ARCHS=arm64 x86_64"
    "ONLY_ACTIVE_ARCH=NO"
    "MARKETING_VERSION=$VERSION"
    "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
    "PINSNAP_RELEASE_CHANNEL=YES"
    "CODE_SIGN_IDENTITY=$CODE_SIGN_IDENTITY"
)
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    BUILD_ARGS+=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
fi
xcodebuild "${BUILD_ARGS[@]}" build

APP_PATH=".build/DerivedData/Build/Products/Release/PinSnap.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "error: 未找到 Release 产物 $APP_PATH" >&2
    exit 1
fi

codesign --verify --deep --strict "$APP_PATH"
BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_VERSION" != "$VERSION" ]]; then
    echo "error: 包内版本 $BUNDLE_VERSION 与目标版本 $VERSION 不一致" >&2
    exit 1
fi
RELEASE_CHANNEL="$(/usr/libexec/PlistBuddy -c 'Print :PinSnapReleaseChannel' "$APP_PATH/Contents/Info.plist")"
if [[ "$RELEASE_CHANNEL" != "YES" ]]; then
    echo "error: 包内 PinSnapReleaseChannel=${RELEASE_CHANNEL}，应为 YES（否则客户端不会自动检查更新）" >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
ZIP_NAME="PinSnap-$VERSION.zip"
ZIP_PATH="$OUTPUT_DIR/$ZIP_NAME"
FIXED_ZIP_PATH="$OUTPUT_DIR/PinSnap.zip"
MANIFEST_PATH="$OUTPUT_DIR/update.json"
rm -f "$ZIP_PATH" "$FIXED_ZIP_PATH" "$MANIFEST_PATH"

ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"
# 固定名称副本供一键安装脚本与 release/latest 直链下载使用（内容完全相同）
cp "$ZIP_PATH" "$FIXED_ZIP_PATH"

SHA_OUTPUT="$(shasum -a 256 "$ZIP_PATH")"
SHA256="${SHA_OUTPUT%% *}"
TAG="v$VERSION"
DOWNLOAD_URL="https://github.com/$REPOSITORY_SLUG/releases/download/$TAG/$ZIP_NAME"
RELEASE_NOTES_URL="https://github.com/$REPOSITORY_SLUG/releases/tag/$TAG"
MIN_SYSTEM_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
if [[ -z "$MIN_SYSTEM_VERSION" ]]; then
    MIN_SYSTEM_VERSION="14.0"
fi

VERSION="$VERSION" TAG="$TAG" DOWNLOAD_URL="$DOWNLOAD_URL" RELEASE_NOTES_URL="$RELEASE_NOTES_URL" \
    SHA256="$SHA256" MIN_SYSTEM_VERSION="$MIN_SYSTEM_VERSION" \
    python3 - "$MANIFEST_PATH" <<'PY'
import json
import os
import sys

payload = {
    "version": os.environ["VERSION"],
    "tag": os.environ["TAG"],
    "minimumSystemVersion": os.environ["MIN_SYSTEM_VERSION"],
    "downloadURL": os.environ["DOWNLOAD_URL"],
    "releaseNotesURL": os.environ["RELEASE_NOTES_URL"],
    "notes": "下载 zip 解压后替换原应用。首次打开如提示未验证开发者，请右键选择“打开”。",
    "sha256": os.environ["SHA256"],
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

echo "已生成发布产物："
echo "  ZIP:      $ZIP_PATH"
echo "  Manifest: $MANIFEST_PATH"
echo "  SHA256:   $SHA256"
lipo -archs "$APP_PATH/Contents/MacOS/PinSnap" || true
