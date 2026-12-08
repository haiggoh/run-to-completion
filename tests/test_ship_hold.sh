#!/usr/bin/env bash
# tests/test_ship_hold.sh — the release HOLD (design 2026-12-07): a branch whose COMMITTED tree
# carries .rtc/HOLD is refused at the merge, on the throwaway gate branch, so every merging mode
# passes the one barrier and .rtc/HOLD can never reach the default branch. Only the COMMITTED file
# holds: an uncommitted .rtc/HOLD warns (⚠ uncommitted .rtc/HOLD) and does not block the ship.
# The --mode-specific refusal cases (dev-push / pre-release refuse, branch-backup allowed) live in
# tests/test_ship_modes.sh, where --mode exists (Task 3).
#
# Cases: committed HOLD + full ship → exit 1, default branch unchanged, no tag, names the hold;
# uncommitted HOLD only → ship proceeds (exit 0) with the warning, and the default branch does NOT
# carry .rtc/HOLD.
# Rig: tests/lib/rehearsal.sh (rehearse/ship; file:// origin, stubbed gh recording to $CALLS).
#
# Usage: bash tests/test_ship_hold.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_hold.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

echo "== a COMMITTED .rtc/HOLD refuses the ship before any merge =="
D="$TMP/h1"; rehearse "$D"
MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
mkdir -p "$D/wt/.rtc"
printf 'waiting for release approval\nheld-since: 2026-12-07\nlift: ship-config only, after a release-shaped dogfood\n' > "$D/wt/.rtc/HOLD"
( cd "$D/wt" && git add .rtc/HOLD && git commit -qm 'chore(hold): hold feat/ship for release approval' )
is "the ship exits 1" "1" "$(ship "$D" 0.2.0 'second')"
has "  the refusal names the hold and the lift path" "$(cat "$D/out")" "is HELD for release approval: waiting for release approval"
has "  the refusal names ship-config and the dogfood" "$(cat "$D/out")" "lift it with ship-config (needs a release-shaped dogfood)"
is "  the default branch is UNCHANGED" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  no tag was pushed" "" "$(git -C "$D/origin.git" tag -l)"
is "  the default branch does NOT carry .rtc/HOLD" "1" "$(git -C "$D/origin.git" cat-file -e refs/heads/main:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"

echo "== an UNCOMMITTED .rtc/HOLD only warns; the ship proceeds =="
D="$TMP/h2"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
printf 'not committed\n' > "$D/wt/.rtc/HOLD"
is "the ship succeeds" "0" "$(ship "$D" 0.2.0 'second')"
has "  the output warns about the uncommitted HOLD" "$(cat "$D/out")" "⚠ uncommitted .rtc/HOLD"
is "  the default branch does NOT carry .rtc/HOLD" "1" "$(git -C "$D/origin.git" cat-file -e refs/heads/main:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"

summary
