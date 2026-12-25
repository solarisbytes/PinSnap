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
import plistlib
import re
import sys

root = Path.cwd()
ignored_dirs = {'.git', '.build', 'DerivedData', 'build', 'xcuserdata'}
text_suffixes = {'.swift', '.md', '.sh', '.yml', '.yaml', '.json', '.plist', '.entitlements', '.gitignore'}
explicit_files = {'.editorconfig', '.gitignore', '.swiftformat', '.swiftlint.yml', 'Brewfile', 'Makefile'}
errors = []

project_yml = (root / 'project.yml').read_text(encoding='utf-8')
project_values = {}
for raw_line in project_yml.splitlines():
    line = raw_line.strip()
    for key in ('MARKETING_VERSION', 'CURRENT_PROJECT_VERSION'):
        if line.startswith(key + ':') and key not in project_values:
            value = line.split(':', 1)[1].strip().strip('"\'')
            project_values[key] = value
marketing_version = project_values.get('MARKETING_VERSION', '')
build_version = project_values.get('CURRENT_PROJECT_VERSION', '')
if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?', marketing_version):
    errors.append(f'project.yml: MARKETING_VERSION 非法：{marketing_version!r}')
if not re.fullmatch(r'[0-9]+', build_version):
    errors.append(f'project.yml: CURRENT_PROJECT_VERSION 必须是非负整数：{build_version!r}')
if '    PINSNAP_RELEASE_CHANNEL: "NO"' not in project_yml:
    errors.append('project.yml: base 必须保持 PINSNAP_RELEASE_CHANNEL="NO"（Debug 手动检查）')
if '      PINSNAP_RELEASE_CHANNEL: "YES"' not in project_yml:
    errors.append('project.yml: Release 必须设置 PINSNAP_RELEASE_CHANNEL="YES"')

with open(root / 'PinSnap/Info.plist', 'rb') as info_file:
    info_plist = plistlib.load(info_file)
expected_info_values = {
    'CFBundleShortVersionString': '$(MARKETING_VERSION)',
    'CFBundleVersion': '$(CURRENT_PROJECT_VERSION)',
    'PinSnapReleaseChannel': '$(PINSNAP_RELEASE_CHANNEL)',
}
for key, expected in expected_info_values.items():
    if info_plist.get(key) != expected:
        errors.append(f'PinSnap/Info.plist: {key} 必须绑定 {expected}')

release_workflow = (root / '.github/workflows/release.yml').read_text(encoding='utf-8')
if 'github.run_number' in release_workflow:
    errors.append('release.yml: 构建号必须来自 project.yml CURRENT_PROJECT_VERSION，不能改用 run_number 漂移')

expected_tag = f'v{marketing_version}'
for readme_name in ('README.md', 'README.zh-CN.md'):
    readme_text = (root / readme_name).read_text(encoding='utf-8')
    for example_tag in re.findall(r'releases/download/(v[^/]+)/', readme_text):
        if example_tag != expected_tag:
            errors.append(f'{readme_name}: 固定下载示例 {example_tag} 应与 project.yml {expected_tag} 一致')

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
