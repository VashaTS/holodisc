#!/usr/bin/env bash
# End-to-end verification for HoloDisc (macOS):
#   1. Open-source hygiene check (zero private secret managers, Keychain ACL APIs, or personal bundle IDs)
#   2. Full Swift unit + E2E test suite (`swift test`)
#   3. Release `.app` bundle, ad-hoc signature, document UTI check, and isolated GUI launch/quit check
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "▸ [1/3] Open-source hygiene check"
FORBIDDEN_REGEX='1Password|op://Agents|agent-secrets|SecItemCopyMatching|SecItemAdd|SecItemUpdate|com\.cosmo\.holodisc|Hyperspace|Frisson|gemini-2\.5-flash'
if grep -rnE "$FORBIDDEN_REGEX" "$ROOT_DIR/Sources" "$ROOT_DIR/script/build_and_run.sh"; then
  echo "✗ Found private/deprecated reference in Sources/ or script/build_and_run.sh" >&2
  exit 1
fi
echo "✓ Sources and build script clean"

echo "▸ [2/3] Swift unit + E2E tests"
swift test --package-path "$ROOT_DIR"

echo "▸ [3/3] Release app bundle & live GUI verification"
"$ROOT_DIR/script/build_and_run.sh" --verify --release

echo "✓ All HoloDisc E2E checks passed"
