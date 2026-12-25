#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

for tool in shellcheck actionlint plutil python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: 未找到 $tool，请先执行 ./Scripts/bootstrap.sh" >&2
        exit 1
    fi
done

while IFS= read -r script; do
    bash -n "$script"
    if [[ ! -x "$script" ]]; then
        echo "error: 脚本缺少可执行权限：$script" >&2
        exit 1
    fi
done < <(find Scripts .githooks -type f -name '*.sh' -o -path '.githooks/pre-commit')

shellcheck -x Scripts/*.sh .githooks/pre-commit
actionlint

plutil -lint PinSnap/Info.plist PinSnap/PinSnap.entitlements

python3 - <<'PY'
from pathlib import Path
import re
import sys

root = Path.cwd()
ignored_dirs = {'.git', '.build', 'DerivedData', 'build', 'xcuserdata'}
text_suffixes = {'.swift', '.md', '.sh', '.yml', '.yaml', '.json', '.plist', '.entitlements', '.gitignore'}
explicit_files = {'.editorconfig', '.gitignore', '.swiftformat', '.swiftlint.yml', 'Brewfile', 'Makefile'}
errors = []

files = []
for path in root.rglob('*'):
    if not path.is_file() or any(part in ignored_dirs for part in path.parts):
        continue
    if any(part.endswith('.xcodeproj') for part in path.parts):
        continue
    if path.suffix in text_suffixes or path.name in explicit_files:
        files.append(path)

for path in sorted(files):
    try:
        content = path.read_text(encoding='utf-8')
    except UnicodeDecodeError:
        continue
    relative = path.relative_to(root)
    if content and not content.endswith('\n'):
        errors.append(f'{relative}: 文件末尾缺少换行')
    for number, line in enumerate(content.splitlines(), start=1):
        if line.endswith((' ', '\t')) and path.suffix != '.md':
            errors.append(f'{relative}:{number}: 存在行尾空格')

link_pattern = re.compile(r'(?<!!)\[[^]]+\]\(([^)]+)\)')
for path in sorted(path for path in files if path.suffix == '.md'):
    content = path.read_text(encoding='utf-8')
    for raw_target in link_pattern.findall(content):
        target = raw_target.split('#', 1)[0].strip()
        if not target or target.startswith(('http://', 'https://', 'mailto:')):
            continue
        resolved = (path.parent / target).resolve()
        if not resolved.exists():
            errors.append(f'{path.relative_to(root)}: Markdown 链接不存在 -> {raw_target}')

if errors:
    print('\n'.join(f'error: {item}' for item in errors), file=sys.stderr)
    sys.exit(1)

print(f'仓库检查通过（检查 {len(files)} 个文本文件）。')
PY
