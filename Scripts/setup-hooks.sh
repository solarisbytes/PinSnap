#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

chmod +x .githooks/pre-commit
git config --local core.hooksPath .githooks

echo "Enabled .githooks for this repository (only modifies this repo's Git config). Scripts/verify.sh --fast runs before commits."
