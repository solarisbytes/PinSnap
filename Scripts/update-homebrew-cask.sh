#!/usr/bin/env bash
# Generate/update the Homebrew Cask file (Casks/pinsnap.rb) from the release update.json artifact.
# Usage: Scripts/update-homebrew-cask.sh <update.json path> <output pinsnap.rb path> [owner/repo]
set -euo pipefail

MANIFEST_PATH="${1:-}"
OUTPUT_PATH="${2:-}"
REPOSITORY_SLUG="${3:-${REPOSITORY_SLUG:-solarisbytes/PinSnap}}"
PLUTIL="/usr/bin/plutil"

if [[ -z "$MANIFEST_PATH" || -z "$OUTPUT_PATH" ]]; then
    echo "error: Usage: Scripts/update-homebrew-cask.sh <update.json path> <output pinsnap.rb path> [owner/repo]" >&2
    exit 1
fi

if [[ ! -f "$MANIFEST_PATH" ]]; then
    echo "error: Manifest file not found: $MANIFEST_PATH" >&2
    exit 1
fi

if [[ ! "$REPOSITORY_SLUG" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    echo "error: Invalid repository slug: $REPOSITORY_SLUG" >&2
    exit 1
fi

read_manifest_string() {
    local key="$1"
    "$PLUTIL" -extract "$key" raw -o - "$MANIFEST_PATH" 2>/dev/null || true
}

VERSION="$(read_manifest_string version)"
SHA256="$(read_manifest_string sha256 | tr '[:upper:]' '[:lower:]')"
MIN_OS="$(read_manifest_string minimumSystemVersion)"
MIN_OS="${MIN_OS:-14.0}"
DOWNLOAD_URL="$(read_manifest_string downloadURL)"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: Only stable semantic versions (X.Y.Z) are supported; current version: $VERSION" >&2
    exit 1
fi

if [[ ! "$SHA256" =~ ^[0-9a-f]{64}$ ]]; then
    echo "error: Invalid sha256: $SHA256" >&2
    exit 1
fi

EXPECTED_URL="https://github.com/$REPOSITORY_SLUG/releases/download/v$VERSION/PinSnap-$VERSION.zip"
if [[ "$DOWNLOAD_URL" != "$EXPECTED_URL" ]]; then
    echo "error: downloadURL ($DOWNLOAD_URL) does not match expected ($EXPECTED_URL)" >&2
    exit 1
fi

case "${MIN_OS%%.*}" in
    13) MACOS_SYMBOL=":ventura" ;;
    14) MACOS_SYMBOL=":sonoma" ;;
    15) MACOS_SYMBOL=":sequoia" ;;
    26) MACOS_SYMBOL=":tahoe" ;;
    *)
        echo "error: Unmapped minimumSystemVersion: $MIN_OS" >&2
        exit 1
        ;;
esac

mkdir -p "$(dirname "$OUTPUT_PATH")"
cat > "$OUTPUT_PATH" <<EOF
cask "pinsnap" do
  version "$VERSION"
  sha256 "$SHA256"

  url "https://github.com/$REPOSITORY_SLUG/releases/download/v#{version}/PinSnap-#{version}.zip"
  name "PinSnap"
  desc "Lightweight native macOS screenshot and pinning tool"
  homepage "https://github.com/$REPOSITORY_SLUG"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: $MACOS_SYMBOL

  app "PinSnap.app"

  uninstall quit: "io.github.solarisbytes.PinSnap"

  preflight do
    installed = appdir/"PinSnap.app"
    if installed.directory?
      result = system_command("/usr/bin/codesign",
                              args: ["-dv", "--verbose=4", installed],
                              must_succeed: false, print_stderr: false)
      cdhash = (result.stdout + result.stderr)[/^CDHash=(.+)$/, 1].to_s.strip
      (staged_path/".pinsnap-old-cdhash").write(cdhash) unless cdhash.empty?
    end
  end

  postflight do
    old_hash_path = staged_path/".pinsnap-old-cdhash"
    if old_hash_path.file?
      old_hash = old_hash_path.read.strip
      old_hash_path.delete
      installed = appdir/"PinSnap.app"
      result = system_command("/usr/bin/codesign",
                              args: ["-dv", "--verbose=4", installed],
                              must_succeed: false, print_stderr: false)
      new_hash = (result.stdout + result.stderr)[/^CDHash=(.+)$/, 1].to_s.strip
      if !new_hash.empty? && new_hash != old_hash
        system_command("/usr/bin/tccutil",
                       args: ["reset", "ScreenCapture", "io.github.solarisbytes.PinSnap"],
                       must_succeed: false, print_stderr: false)
      end
    end
  end

  caveats <<~EOS
    PinSnap is currently ad hoc signed and not notarized.
    If macOS blocks the first launch, run:
      xattr -dr com.apple.quarantine "/Applications/PinSnap.app"
    or right-click PinSnap.app and choose Open.
    Because ad hoc signatures change on every release, upgrades clear the stale
    Screen Recording permission entry. After launching the new version, PinSnap
    registers again; grant Screen Recording permission in System Settings and
    relaunch PinSnap. If it still fails, remove the old PinSnap entry in System
    Settings -> Privacy & Security -> Screen Recording, then open System Settings
    from PinSnap's permission alert and grant it again.
  EOS
end
EOF

echo "Generated Homebrew Cask: $OUTPUT_PATH (version=$VERSION)"
