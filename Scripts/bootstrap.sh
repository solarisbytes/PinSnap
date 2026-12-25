#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v brew >/dev/null 2>&1; then
    echo "error: Homebrew not found; install it first: https://brew.sh" >&2
    exit 1
fi

brew bundle install --file=Brewfile
"$ROOT_DIR/Scripts/generate-project.sh"

echo "Bootstrap complete. Run ./Scripts/verify.sh for full verification."
