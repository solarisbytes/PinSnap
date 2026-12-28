#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
mkdir -p .build

for tool in swiftformat swiftlint; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: $tool not found; run ./Scripts/bootstrap.sh first" >&2
        exit 1
    fi
done

collect_explicit_swift_files() {
    local path
    for path in "$@"; do
        if [[ -d "$path" ]]; then
            find "$path" -type f -name '*.swift'
        else
            printf '%s\n' "$path"
        fi
    done | sort -u
}

changed_swift_files() {
    local candidate
    {
        if git rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
            git diff --name-only --diff-filter=ACMR HEAD -- PinSnap PinSnapTests
        fi
        git ls-files --others --exclude-standard -- PinSnap PinSnapTests
    } | while IFS= read -r candidate; do
        if [[ "$candidate" == *.swift && -f "$candidate" ]]; then
            printf '%s\n' "$candidate"
        fi
    done | sort -u
}

if (($# > 0)); then
    for path in "$@"; do
        if [[ ! -e "$path" ]]; then
            echo "error: path does not exist: $path" >&2
            exit 1
        elif [[ -d "$path" ]] || [[ "$path" == *.swift ]]; then
            continue
        else
            echo "error: not a Swift file or directory: $path" >&2
            exit 1
        fi
    done
fi

files=()
if (($# > 0)); then
    while IFS= read -r file; do
        files+=("$file")
    done < <(collect_explicit_swift_files "$@")
else
    while IFS= read -r file; do
        files+=("$file")
    done < <(changed_swift_files)
fi

if ((${#files[@]} == 0)); then
    echo "No changed Swift files to fix under PinSnap or PinSnapTests."
    exit 0
fi

printf 'Auto-fixing %d Swift file(s):\n' "${#files[@]}"
printf '  %s\n' "${files[@]}"

swiftformat --config .swiftformat "${files[@]}"
swiftlint lint --fix --config .swiftlint.yml --cache-path .build/swiftlint.cache "${files[@]}"
swiftformat --config .swiftformat "${files[@]}"

swiftformat --lint --config .swiftformat "${files[@]}"
swiftlint lint --config .swiftlint.yml --cache-path .build/swiftlint.cache "${files[@]}"
