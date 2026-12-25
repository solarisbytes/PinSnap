#!/usr/bin/env bash
# 本地与 GitHub Release 流水线共用的发布打包脚本：
# 1) 按版本覆盖 MARKETING_VERSION / CURRENT_PROJECT_VERSION 构建 Release（默认通用 arm64+x86_64、ad hoc 签名）；
# 2) 校验签名、权限和架构后生成 zip 与供 App 定期检查使用的 update.json。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

verify_app_policy() {
    local app_path="$1"

    codesign --verify --deep --strict "$app_path"

    # 发布包策略：仅允许 ad hoc 签名、沙盒与必要权限（无 get-task-allow）及 arm64/x86_64 通用二进制。
    local bundle_id signature_info archs_output release_channel
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist")"
    if [[ "$bundle_id" != "io.github.solarisbytes.PinSnap" ]]; then
        echo "error: Bundle ID 异常：$bundle_id" >&2
        return 1
    fi

    signature_info="$(codesign -dv --verbose=4 "$app_path" 2>&1)"
    local adhoc_pattern='flags=0x[0-9a-fA-F]+\(adhoc\)|Signature=adhoc'
    if [[ ! "$signature_info" =~ $adhoc_pattern ]]; then
        echo "error: Release 产物不是 ad hoc 签名（请检查 DEVELOPMENT_TEAM / CODE_SIGN_IDENTITY 环境覆盖）" >&2
        return 1
    fi

    local entitlements_file sandbox_value task_allow_value network_value
    entitlements_file="$(mktemp "${TMPDIR:-/tmp}/pinsnap-entitlements.XXXXXX")"
    if ! codesign -d --xml --entitlements - "$app_path" 2>/dev/null > "$entitlements_file"; then
        rm -f "$entitlements_file"
        echo "error: 无法读取 Release entitlements" >&2
        return 1
    fi
    sandbox_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.app-sandbox' raw -o - "$entitlements_file" 2>/dev/null || true)"
    task_allow_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.get-task-allow' raw -o - "$entitlements_file" 2>/dev/null || true)"
    network_value="$(/usr/bin/plutil -extract 'com\.apple\.security\.network\.client' raw -o - "$entitlements_file" 2>/dev/null || true)"
    rm -f "$entitlements_file"
    if [[ "$sandbox_value" != "true" ]]; then
        echo "error: Release 缺少 App Sandbox" >&2
        return 1
    fi
    if [[ "$task_allow_value" == "true" ]]; then
        echo "error: Release 不得包含 get-task-allow" >&2
        return 1
    fi
    if [[ "$network_value" != "true" ]]; then
        echo "error: Release 缺少版本检查所需的 network.client 权限" >&2
        return 1
    fi

    archs_output="$(lipo -archs "$app_path/Contents/MacOS/PinSnap")"
    if [[ "$archs_output" != "arm64 x86_64" && "$archs_output" != "x86_64 arm64" ]]; then
        echo "error: 发布二进制必须是 arm64 + x86_64 通用架构，实际：$archs_output" >&2
        return 1
    fi

    release_channel="$(/usr/libexec/PlistBuddy -c 'Print :PinSnapReleaseChannel' "$app_path/Contents/Info.plist")"
    if [[ "$release_channel" != "YES" ]]; then
        echo "error: 包内 PinSnapReleaseChannel=$release_channel，应为 YES（否则客户端不会自动检查更新）" >&2
        return 1
    fi

    local binary_path="$app_path/Contents/MacOS/PinSnap"
    if [[ ! -f "$binary_path" ]]; then
        echo "error: Release 缺少主二进制：$binary_path" >&2
        return 1
    fi

    local has_leaked_path=0
    if LC_ALL=C grep -a -q -E '/Users/|actions-runners' "$binary_path"; then
        has_leaked_path=1
    elif [[ -n "${HOME:-}" && "$HOME" != "/" ]] && LC_ALL=C grep -a -q -F "$HOME/" "$binary_path"; then
        has_leaked_path=1
    elif [[ -n "$ROOT_DIR" && "$ROOT_DIR" != "/" ]] && LC_ALL=C grep -a -q -F "$ROOT_DIR" "$binary_path"; then
        has_leaked_path=1
    fi
    if [[ "$has_leaked_path" -eq 0 ]]; then
        local nm_file
        nm_file="$(mktemp "${TMPDIR:-/tmp}/pinsnap-nm.XXXXXX")"
        nm -a --arch=all "$binary_path" 2>/dev/null > "$nm_file" || true
        if [[ -s "$nm_file" ]]; then
            if LC_ALL=C grep -q -E '/Users/|actions-runners' "$nm_file"; then
                has_leaked_path=1
            elif [[ -n "${HOME:-}" && "$HOME" != "/" ]] && LC_ALL=C grep -q -F "$HOME/" "$nm_file"; then
                has_leaked_path=1
            elif [[ -n "$ROOT_DIR" && "$ROOT_DIR" != "/" ]] && LC_ALL=C grep -q -F "$ROOT_DIR" "$nm_file"; then
                has_leaked_path=1
            fi
        fi
        rm -f "$nm_file"
    fi
    if [[ "$has_leaked_path" -ne 0 ]]; then
        echo "error: Release 二进制检测到本机路径残留（已阻止打包）" >&2
        return 1
    fi
}

resolve_project_versions() {
    local expected_version="$1" project_file="$2"
    local line value marketing="" build=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        case "$line" in
            MARKETING_VERSION:*)
                if [[ -z "$marketing" ]]; then
                    value="${line#MARKETING_VERSION:}"
                    value="${value#"${value%%[![:space:]]*}"}"
                    value="${value%"${value##*[![:space:]]}"}"
                    marketing="${value%\"}"
                    marketing="${marketing#\"}"
                fi
                ;;
            CURRENT_PROJECT_VERSION:*)
                if [[ -z "$build" ]]; then
                    value="${line#CURRENT_PROJECT_VERSION:}"
                    value="${value#"${value%%[![:space:]]*}"}"
                    value="${value%"${value##*[![:space:]]}"}"
                    build="${value%\"}"
                    build="${build#\"}"
                fi
                ;;
        esac
    done < "$project_file"

    local version_regex='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
    if [[ ! "$marketing" =~ $version_regex ]]; then
        echo "error: project.yml MARKETING_VERSION 非法：$marketing" >&2
        return 1
    fi
    if [[ ! "$build" =~ ^[0-9]+$ ]]; then
        echo "error: project.yml CURRENT_PROJECT_VERSION 必须是非负整数：$build" >&2
        return 1
    fi
    if [[ "$marketing" != "$expected_version" ]]; then
        echo "error: project.yml MARKETING_VERSION ($marketing) 与发布版本 ($expected_version) 不一致，请先同步版本号并提交后再打包/打 tag" >&2
        return 1
    fi
    printf '%s\t%s\n' "$marketing" "$build"
}

# 内部策略自检入口：供单元测试用命令桩验证正负例，不执行构建。
if [[ "${1:-}" == "--verify-app-policy" ]]; then
    verify_app_policy "${2:?缺少待检查的 .app 路径}"
    exit 0
fi
if [[ "${1:-}" == "--verify-project-version" ]]; then
    resolve_project_versions "${2:?缺少预期版本号}" "${3:-$ROOT_DIR/project.yml}" >/dev/null
    exit 0
fi

RAW_VERSION="${1:-}"
OUTPUT_DIR="${2:-$ROOT_DIR/.build/ReleasePackage}"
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

PROJECT_VERSIONS="$(resolve_project_versions "$VERSION" "$ROOT_DIR/project.yml")"
IFS=$'\t' read -r _ PROJECT_BUILD_NUMBER <<< "$PROJECT_VERSIONS"
BUILD_NUMBER="${3:-${BUILD_NUMBER:-$PROJECT_BUILD_NUMBER}}"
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

verify_app_policy "$APP_PATH"

BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_VERSION" != "$VERSION" ]]; then
    echo "error: 包内版本 $BUNDLE_VERSION 与目标版本 $VERSION 不一致" >&2
    exit 1
fi
BUNDLE_BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_BUILD_NUMBER" != "$BUILD_NUMBER" ]]; then
    echo "error: 包内构建号 $BUNDLE_BUILD_NUMBER 与目标构建号 $BUILD_NUMBER 不一致" >&2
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
MIN_SYSTEM_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
if [[ -z "$MIN_SYSTEM_VERSION" ]]; then
    echo "error: Info.plist 缺少 LSMinimumSystemVersion，无法生成 update.json" >&2
    exit 1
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
    "notes": "支持在应用内自动下载、校验 SHA256 和代码签名并替换重启。安装目录需要授权时按提示选择应用所在文件夹。",
    "sha256": os.environ["SHA256"],
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

DISPLAY_ZIP_PATH="$ZIP_PATH"
DISPLAY_MANIFEST_PATH="$MANIFEST_PATH"
if [[ "$OUTPUT_DIR" == "$ROOT_DIR"/* ]]; then
    DISPLAY_ZIP_PATH="${ZIP_PATH#"$ROOT_DIR"/}"
    DISPLAY_MANIFEST_PATH="${MANIFEST_PATH#"$ROOT_DIR"/}"
fi

echo "已生成发布产物："
echo "  ZIP:      $DISPLAY_ZIP_PATH"
echo "  Manifest: $DISPLAY_MANIFEST_PATH"
echo "  SHA256:   $SHA256"
lipo -archs "$APP_PATH/Contents/MacOS/PinSnap" || true
