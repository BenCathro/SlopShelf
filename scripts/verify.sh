#!/bin/zsh
# Uniform verification & hygiene entry point for Slop Shelf.
# Usage:
#   ./scripts/verify.sh hygiene           # Fast static hygiene checks (seconds)
#   ./scripts/verify.sh fast [filter]     # Hygiene + targeted swift test (default: VersionComparison)
#   ./scripts/verify.sh full              # Hygiene + full swift test suite
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

MODE="${1:-fast}"
FILTER="${2:-VersionComparison}"

run_hygiene() {
  local failed=0

  # 1. Flag accidental scripts/.build_number bumps in non-release working trees
  if git diff --name-only -- scripts/.build_number 2>/dev/null | grep -q 'scripts/.build_number'; then
    echo "WARN: scripts/.build_number is modified (run 'git checkout -- scripts/.build_number' unless releasing)."
  fi

  # 2. Flag stray print() calls in GUI Swift paths (excluding CLI harness in SlopShelfApp.swift)
  local prints
  prints=$(grep -rnE '(^|[^A-Za-z0-9_])print\(' Sources/ShelfCore Sources/ShelfUI Sources/Tools 2>/dev/null || true)
  if [[ -n "$prints" ]]; then
    echo "FAIL: Found raw print() in GUI sources (use ShelfLogger.shared.log instead):"
    echo "$prints"
    failed=1
  fi

  # 3. Flag raw Process() spawns outside ProcessRunner.swift and intentional detached relaunchers
  local raw_procs
  raw_procs=$(grep -rnE '\bProcess\(\)' Sources/ 2>/dev/null \
    | grep -vE '^Sources/ShelfCore/(ProcessRunner|AppUpdater|ShelfPermissions)\.swift:' || true)
  if [[ -n "$raw_procs" ]]; then
    echo "FAIL: Found raw Process() outside ProcessRunner.swift:"
    echo "$raw_procs"
    failed=1
  fi

  # 4. Screen Recording opens System Settings directly; this call would add a macOS pop-up on top
  local screen_prompts
  screen_prompts=$(grep -rn 'CGRequestScreenCaptureAccess' Sources Resources/SlopKit 2>/dev/null || true)
  if [[ -n "$screen_prompts" ]]; then
    echo "FAIL: Found CGRequestScreenCaptureAccess (use ShelfPermissions.openSystemSettings(for: .screenRecording)):"
    echo "$screen_prompts"
    failed=1
  fi

  if [[ "$failed" -ne 0 ]]; then
    return 1
  fi
  echo "OK: Hygiene checks passed."
}

case "$MODE" in
  hygiene)
    run_hygiene
    ;;
  fast)
    run_hygiene
    swift test --filter "$FILTER"
    ;;
  full)
    run_hygiene
    swift test
    ;;
  *)
    echo "Usage: $0 [hygiene | fast [test-filter] | full]"
    exit 2
    ;;
esac
