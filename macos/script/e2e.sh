#!/usr/bin/env bash
# End-to-end verification for HoloDisc (macOS):
#   1. Open-source hygiene & community health check (zero private secret managers,
#      Keychain ACL APIs, personal bundle IDs/paths, or leaked API key prefixes)
#   2. Full Swift unit + E2E test suite (`swift test`)
#   3. Release `.app` bundle, ad-hoc signature, document UTI check, and isolated GUI launch/quit check
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "▸ [1/3] Open-source hygiene & community health check"
REQUIRED_DOCS=(
  LICENSE
  README.md
  SECURITY.md
  CONTRIBUTING.md
  CODE_OF_CONDUCT.md
  ARCHITECTURE.md
  THIRD_PARTY_NOTICES.md
  CHANGELOG.md
)
for doc in "${REQUIRED_DOCS[@]}"; do
  if [ ! -f "$ROOT_DIR/$doc" ]; then
    echo "✗ Missing required open-source document: $doc" >&2
    exit 1
  fi
done

FORBIDDEN_REGEX='1Password|op://Agents|agent-secrets|SecItemCopyMatching|SecItemAdd|SecItemUpdate|com\.cosmo\.holodisc|Hyperspace|Frisson|gemini-2\.5-flash|/Users/[A-Za-z0-9._-]+/|sk-proj-|sk-ant-|AIzaSy|ghp_|msy_'
if grep -rnE "$FORBIDDEN_REGEX" \
  "$ROOT_DIR/Sources" \
  "$ROOT_DIR/script/build_and_run.sh" \
  "$ROOT_DIR/script/release.sh" \
  "$ROOT_DIR/README.md" \
  "$ROOT_DIR/SECURITY.md" \
  "$ROOT_DIR/CONTRIBUTING.md" \
  "$ROOT_DIR/ARCHITECTURE.md"; then
  echo "✗ Found private, deprecated, or secret-like reference in public sources/docs" >&2
  exit 1
fi
echo "✓ Open-source docs, sources, and release scripts clean"

echo "▸ [2/3] Swift unit + E2E tests"
swift test --package-path "$ROOT_DIR"

echo "▸ [3/3] Release app bundle & live GUI verification"
"$ROOT_DIR/script/build_and_run.sh" --verify --release

echo "✓ All HoloDisc E2E checks passed"
