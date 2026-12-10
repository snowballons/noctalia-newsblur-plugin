#!/usr/bin/env bash
# tools/luau_check.sh — run luau-analyze --check on every .luau source file
#
# §14.5 requires luau-analyze (not lua5.4 loadfile) for the release checklist.
#
# Usage:
#   bash tools/luau_check.sh
#
# Install luau-analyze first if needed:
#   bash tools/install_luau.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

ANALYZE="${LUAU_ANALYZE:-luau-analyze}"

if ! command -v "$ANALYZE" &>/dev/null; then
  echo "error: luau-analyze not found on PATH" >&2
  echo "Run: bash tools/install_luau.sh" >&2
  exit 1
fi

echo "luau-analyze: $($ANALYZE --version 2>&1 | head -1)"
echo ""

# Collect every .luau file in the package (excludes tools/ — mock_runtime.lua
# is plain Lua 5.4, not Luau).
mapfile -d '' SOURCES < <(find . \
  -not -path './.git/*' \
  -not -path './tools/*' \
  -not -path './docs/*' \
  -name '*.luau' -print0 | sort -z)

if [[ ${#SOURCES[@]} -eq 0 ]]; then
  echo "No .luau files found." >&2
  exit 1
fi

echo "Checking ${#SOURCES[@]} files…"
FAILURES=0

for FILE in "${SOURCES[@]}"; do
  if ! "$ANALYZE" --check "$FILE" 2>&1; then
    FAILURES=$((FAILURES + 1))
  fi
done

echo ""
if [[ $FAILURES -eq 0 ]]; then
  echo "All files passed."
else
  echo "${FAILURES} file(s) had errors." >&2
  exit 1
fi
