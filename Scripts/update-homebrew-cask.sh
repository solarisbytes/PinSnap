#!/usr/bin/env bash
# Generate/update the Homebrew Cask file (Casks/pinsnap.rb) from the release update.json artifact.
# Usage: Scripts/update-homebrew-cask.sh <update.json path> <output pinsnap.rb path> [owner/repo]
set -euo pipefail

MANIFEST_PATH="${1:-}"
OUTPUT_PATH="${2:-}"
REPOSITORY_SLUG="${3:-${REPOSITORY_SLUG:-solarisbytes/PinSnap}}"

if [[ -z "$MANIFEST_PATH" || -z "$OUTPUT_PATH" ]]; then
    echo "error: Usage: Scripts/update-homebrew-cask.sh <update.json path> <output pinsnap.rb path> [owner/repo]" >&2
    exit 1
fi

if [[ ! -f "$MANIFEST_PATH" ]]; then
    echo "error: Manifest file not found: $MANIFEST_PATH" >&2
    exit 1
fi

python3 - "$MANIFEST_PATH" "$OUTPUT_PATH" "$REPOSITORY_SLUG" <<'PY'
import json
import re
import sys
from pathlib import Path

manifest_path = Path(sys.argv[1])
output_path = Path(sys.argv[2])
repository_slug = sys.argv[3]

if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository_slug):
    raise SystemExit(f"error: Invalid repository slug: {repository_slug}")

data = json.loads(manifest_path.read_text(encoding="utf-8"))
version = str(data.get("version", "")).strip()
sha256 = str(data.get("sha256", "")).strip().lower()
min_os = str(data.get("minimumSystemVersion", "14.0")).strip()
download_url = str(data.get("downloadURL", "")).strip()

if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
    raise SystemExit(f"error: Only stable semantic versions (X.Y.Z) are supported; current version: {version!r}")

if not re.fullmatch(r"[0-9a-f]{64}", sha256):
    raise SystemExit(f"error: Invalid sha256: {sha256!r}")

expected_url = f"https://github.com/{repository_slug}/releases/download/v{version}/PinSnap-{version}.zip"
if download_url != expected_url:
    raise SystemExit(f"error: downloadURL ({download_url!r}) does not match expected ({expected_url!r})")

macos_symbols = {
    "13": ":ventura",
    "14": ":sonoma",
    "15": ":sequoia",
    "26": ":tahoe",
}
major_os = min_os.split(".", 1)[0]
if major_os not in macos_symbols:
    raise SystemExit(f"error: Unmapped minimumSystemVersion: {min_os!r}")
macos_symbol = macos_symbols[major_os]

cask_content = f'''cask "pinsnap" do
  version "{version}"
  sha256 "{sha256}"

  url "https://github.com/{repository_slug}/releases/download/v#{{version}}/PinSnap-#{{version}}.zip"
  name "PinSnap"
  desc "Lightweight native macOS screenshot and pinning tool"
  homepage "https://github.com/{repository_slug}"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: {macos_symbol}

  app "PinSnap.app"

  uninstall quit: "io.github.solarisbytes.PinSnap"

  caveats <<~EOS
    PinSnap is currently ad hoc signed and not notarized.
    If macOS blocks the first launch, run:
      xattr -dr com.apple.quarantine "/Applications/PinSnap.app"
    or right-click PinSnap.app and choose Open.
  EOS
end
'''

output_path.parent.mkdir(parents=True, exist_ok=True)
output_path.write_text(cask_content, encoding="utf-8")
print(f"Generated Homebrew Cask: {output_path} (version={version})")
PY
