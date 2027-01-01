#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

for tool in shellcheck actionlint plutil python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: $tool not found; run ./Scripts/bootstrap.sh first" >&2
        exit 1
    fi
done

while IFS= read -r script; do
    bash -n "$script"
    if [[ ! -x "$script" ]]; then
        echo "error: Script is missing executable permission: $script" >&2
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
import subprocess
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
    errors.append(f'project.yml: invalid MARKETING_VERSION: {marketing_version!r}')
if not re.fullmatch(r'[0-9]+', build_version):
    errors.append(f'project.yml: CURRENT_PROJECT_VERSION must be a non-negative integer: {build_version!r}')
if '    PINSNAP_RELEASE_CHANNEL: "NO"' not in project_yml:
    errors.append('project.yml: base must keep PINSNAP_RELEASE_CHANNEL="NO" (Debug manual checks)')
if '      PINSNAP_RELEASE_CHANNEL: "YES"' not in project_yml:
    errors.append('project.yml: Release must set PINSNAP_RELEASE_CHANNEL="YES"')
if re.search(r'(?m)^\s*packages\s*:', project_yml):
    errors.append('project.yml: runtime package dependencies are not allowed without explicit approval')

for dependency_name in ('Package.resolved', 'Package.swift'):
    for path in root.rglob(dependency_name):
        if any(part in ignored_dirs for part in path.parts):
            continue
        errors.append(f'{path.relative_to(root)}: unexpected Swift package dependency file')

with open(root / 'PinSnap/Info.plist', 'rb') as info_file:
    info_plist = plistlib.load(info_file)
expected_info_values = {
    'CFBundleShortVersionString': '$(MARKETING_VERSION)',
    'CFBundleVersion': '$(CURRENT_PROJECT_VERSION)',
    'PinSnapReleaseChannel': '$(PINSNAP_RELEASE_CHANNEL)',
}
for key, expected in expected_info_values.items():
    if info_plist.get(key) != expected:
        errors.append(f'PinSnap/Info.plist: {key} must be bound to {expected}')
if 'NSAllowsArbitraryLoads' in info_plist:
    errors.append('PinSnap/Info.plist: NSAllowsArbitraryLoads is forbidden')
if 'NSBonjourServices' in info_plist:
    errors.append('PinSnap/Info.plist: NSBonjourServices is forbidden')
if 'NSAppTransportSecurity' in info_plist:
    errors.append('PinSnap/Info.plist: NSAppTransportSecurity exceptions are forbidden')

with open(root / 'PinSnap/PinSnap.entitlements', 'rb') as entitlements_file:
    entitlements = plistlib.load(entitlements_file)
expected_entitlements = {
    'com.apple.security.app-sandbox': True,
    'com.apple.security.files.bookmarks.app-scope': True,
    'com.apple.security.files.user-selected.read-write': True,
    'com.apple.security.network.client': True,
    'com.apple.security.network.server': True,
}
if entitlements != expected_entitlements:
    errors.append('PinSnap/PinSnap.entitlements: must match the reviewed least-privilege set')

release_workflow = (root / '.github/workflows/release.yml').read_text(encoding='utf-8')
if 'github.run_number' in release_workflow:
    errors.append('release.yml: build number must come from project.yml CURRENT_PROJECT_VERSION, not drift to run_number')

concurrency_baseline = {
    'PinSnap/Capture/MmapBuffer.swift': 1,
    'PinSnap/Capture/PollingScrollFrameSource.swift': 1,
    'PinSnap/Capture/ScrollCaptureTypes.swift': 2,
    'PinSnap/Capture/ScrollFrameSource.swift': 1,
    'PinSnap/Recording/RecordingCoordinator+Lifecycle.swift': 1,
    'PinSnap/Recording/ScreenRecordingSource.swift': 1,
    'PinSnap/Recording/VideoAssetWriter.swift': 3,
    'PinSnap/Update/BoundedPackageDownloader.swift': 1,
    'PinSnap/Update/UpdateToolRunner.swift': 1,
}
concurrency_pattern = re.compile(r'@unchecked\s+Sendable|nonisolated\(unsafe\)')
for path in sorted((root / 'PinSnap').rglob('*.swift')):
    count = len(concurrency_pattern.findall(path.read_text(encoding='utf-8')))
    allowed = concurrency_baseline.get(str(path.relative_to(root)), 0)
    if count > allowed:
        errors.append(
            f'{path.relative_to(root)}: concurrency bypass count {count} exceeds reviewed baseline {allowed}'
        )

mcp_dir = root / 'PinSnap/MCP'
mcp_forbidden = (
    'NSPasteboard',
    'CaptureHistoryStore',
    'SCScreenshotManager',
    'CGRequestScreenCaptureAccess',
    'requestAccess()',
    'URLSession',
    'Process.executableURL',
    '0.0.0.0',
    '"::"',
    '"::0"',
    'NWEndpoint.Host.ipv6',
    'NWListener.Service',
    'Access-Control-Allow-',
    'NSBonjourServices',
)
for path in sorted(mcp_dir.rglob('*.swift')):
    content = path.read_text(encoding='utf-8')
    for token in mcp_forbidden:
        if token in content:
            errors.append(f'{path.relative_to(root)}: forbidden MCP token: {token}')
    if path.name != 'MCPTCPTransport.swift' and re.search(r'\bNWListener\s*\(', content):
        errors.append(f'{path.relative_to(root)}: NWListener may only be constructed in MCPTCPTransport.swift')
transport = mcp_dir / 'MCPTCPTransport.swift'
if not transport.exists():
    errors.append('PinSnap/MCP/MCPTCPTransport.swift: missing loopback transport')
elif 'host: NWEndpoint.Host("127.0.0.1")' not in transport.read_text(encoding='utf-8'):
    errors.append('PinSnap/MCP/MCPTCPTransport.swift: listener must bind to 127.0.0.1')

swift_comment_or_string_pattern = re.compile(
    r'"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|/\*[\s\S]*?\*/|//[^\n]*'
)


def strip_swift_comments_and_strings(text):
    return swift_comment_or_string_pattern.sub(lambda match: '\n' * match.group(0).count('\n'), text)


real_clipboard_pattern = re.compile(
    r'NSPasteboard\.general\b|NSPasteboard\(name:\s*\.general\)|NSPasteboard\.Name\.general\b'
)
permission_prompt_pattern = re.compile(
    r'\b(?:CGRequestScreenCaptureAccess\s*\(|AXIsProcessTrustedWithOptions\s*\(|SCShareableContent\.getExcludingDesktopWindows\s*\(|SCShareableContent\.current\b)'
)
blocking_sleep_pattern = re.compile(r'\b(?:Thread\.sleep|usleep)\s*\(')
task_sleep_pattern = re.compile(r'\bTask\.sleep\s*\(')
task_sleep_baseline = {
    'PinSnapTests/CaptureExportTests.swift': 1,
    'PinSnapTests/CaptureManagerTests.swift': 1,
    'PinSnapTests/ConcurrentQuickSaveTests.swift': 1,
    'PinSnapTests/DelayedCaptureControllerTests.swift': 2,
    'PinSnapTests/MCPLoopbackIntegrationTests.swift': 1,
    'PinSnapTests/OCRWarmupTests.swift': 1,
    'PinSnapTests/OCRWorkflowTests.swift': 1,
    'PinSnapTests/ScrollCaptureTestSupport.swift': 1,
    'PinSnapTests/UpdatePackageSafetyTests.swift': 1,
    'PinSnapTests/WorkflowRegressionTests.swift': 1,
}
for path in sorted((root / 'PinSnapTests').rglob('*.swift')):
    relative = str(path.relative_to(root))
    content = path.read_text(encoding='utf-8')
    code = strip_swift_comments_and_strings(content)
    if real_clipboard_pattern.search(code):
        errors.append(f'{relative}: tests must not access the real clipboard')
    if permission_prompt_pattern.search(code):
        errors.append(f'{relative}: tests must not invoke real system permission or live display capture APIs')
    if blocking_sleep_pattern.search(code):
        errors.append(f'{relative}: tests must not use blocking Thread.sleep or usleep')
    sleep_count = len(task_sleep_pattern.findall(code))
    allowed_sleeps = task_sleep_baseline.get(relative, 0)
    if sleep_count > allowed_sleeps:
        errors.append(
            f'{relative}: Task.sleep count {sleep_count} exceeds reviewed baseline {allowed_sleeps}; use deterministic signals instead'
        )

tracked_output = b''
if (root / '.git').exists():
    try:
        tracked_output = subprocess.run(
            ['git', 'ls-files', '-z'], cwd=root, check=True, capture_output=True
        ).stdout
    except (OSError, subprocess.CalledProcessError) as error:
        errors.append(f'git ls-files failed while checking tracked artifacts: {error}')
forbidden_top_level_dirs = {'.build', 'DerivedData', 'build'}
forbidden_suffixes = {
    '.xcresult',
    '.cer',
    '.p12',
    '.mobileprovision',
    '.provisionprofile',
    '.key',
    '.pem',
    '.p8',
}

def is_forbidden_tracked_path(path):
    return (
        (path.parts and path.parts[0] in forbidden_top_level_dirs)
        or any(part.endswith('.xcodeproj') for part in path.parts)
        or path.suffix in forbidden_suffixes
        or (path.name.startswith('.env') and path.name != '.env.example')
    )

for tracked in tracked_output.decode('utf-8').split('\0'):
    if tracked and is_forbidden_tracked_path(Path(tracked)):
        errors.append(f'{tracked}: generated, build, certificate, or secret file must not be tracked')

expected_tag = f'v{marketing_version}'
for readme_name in ('README.md', 'README.zh-CN.md'):
    readme_text = (root / readme_name).read_text(encoding='utf-8')
    for example_tag in re.findall(r'releases/download/(v[^/]+)/', readme_text):
        if example_tag != expected_tag:
            errors.append(f'{readme_name}: fixed download example {example_tag} must match project.yml {expected_tag}')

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
        errors.append(f'{relative}: missing trailing newline')
    for number, line in enumerate(content.splitlines(), start=1):
        if line.endswith((' ', '\t')) and path.suffix != '.md':
            errors.append(f'{relative}:{number}: trailing whitespace')

allowed_chinese_paths = {Path('README.zh-CN.md')}
allowed_cjk_phrases_by_path = {Path('README.md'): ('\u7b80\u4f53\u4e2d\u6587',)}
cjk_pattern = re.compile(r'[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]')
for path in sorted(files):
    if 'zh-Hans.lproj' in path.parts or path.relative_to(root) in allowed_chinese_paths:
        continue
    try:
        content = path.read_text(encoding='utf-8')
    except UnicodeDecodeError:
        continue
    for number, line in enumerate(content.splitlines(), start=1):
        checked_line = line
        for phrase in allowed_cjk_phrases_by_path.get(path.relative_to(root), ()):
            checked_line = checked_line.replace(phrase, '')
        if cjk_pattern.search(checked_line):
            errors.append(f'{path.relative_to(root)}:{number}: CJK text is only allowed in translation files')

link_pattern = re.compile(r'(?<!!)\[[^]]+\]\(([^)]+)\)')
for path in sorted(path for path in files if path.suffix == '.md'):
    content = path.read_text(encoding='utf-8')
    for raw_target in link_pattern.findall(content):
        target = raw_target.split('#', 1)[0].strip()
        if not target or target.startswith(('http://', 'https://', 'mailto:')):
            continue
        resolved = (path.parent / target).resolve()
        if not resolved.exists():
            errors.append(f'{path.relative_to(root)}: Markdown link does not exist -> {raw_target}')

if errors:
    print('\n'.join(f'error: {item}' for item in errors), file=sys.stderr)
    sys.exit(1)

print(f'Repository check passed ({len(files)} text files checked).')
PY
