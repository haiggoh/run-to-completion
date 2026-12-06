#!/usr/bin/env bash
# .rtc/post-bump.sh — run by `rtc-ship.sh --bump-versions` after the version surfaces are written
# (cwd = the worktree, RTC_VERSION = the new version). Regenerates portable/, which embeds the
# manifest version and the skill text, so a bump can never leave it stale for the gate.
set -euo pipefail
case "${1:-}" in
  -h|--help)
    printf 'Usage: bash %s [--help]\n\n%s\n' "$0" \
      "Rebuild portable/ after a version bump (called by rtc-ship.sh --bump-versions; RTC_VERSION is informational)."
    exit 0 ;;
  "") ;;
  *) echo "post-bump.sh: unknown argument: $1" >&2; exit 2 ;;
esac
python3 scripts/build-portable.py
