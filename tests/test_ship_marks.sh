#!/usr/bin/env bash
# tests/test_ship_marks.sh — the release MARKS (design 2026-12-07): release_marks decides what a
# release leaves behind when the run gets that far. tags-and-releases = today's loop; tags = tag +
# push, then the SAME skip path LA_GH_RELEASE_DENIED takes (no gh release create, no assets, no
# post-release hook), announced naming release_marks; none = no tag at all (tag_gate,
# published_tag_check and git tag are skipped), default branch pushed only, release skipped —
# confirm-live still runs because published_surface reads the DEFAULT BRANCH's manifest. No phase
# line may claim a tag or a release that does not exist.
#
# Cases: tags -> tag exists, no gh release create, announcement names release_marks, no "release
# published", refresh still lands; none -> no tag, default == tip, no "tagged" claim, visibility
# still prints VISIBLE; tags-and-releases -> unchanged (gh release create ran).
# Rig: tests/lib/rehearsal.sh (rehearse/ship; file:// origin, stubbed gh recording to $CALLS).
#
# Usage: bash tests/test_ship_marks.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_marks.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

set_marks() {  # set_marks <dir> <marks> — commit release_marks into the worktree's rtc-ship.json
  python3 - "$1/wt/rtc-ship.json" "$2" <<'PY'
import json, sys
p, m = sys.argv[1], sys.argv[2]
d = json.load(open(p)); d["release_marks"] = m
json.dump(d, open(p, "w"))
PY
  ( cd "$1/wt" && git commit -qam "config: release_marks $2" )
}

echo "== release_marks tags: tagged and pushed, release skipped naming the cause =="
D="$TMP/k1"; rehearse "$D"; set_marks "$D" tags
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "exit 0" "0" "$(ship "$D" 0.2.0 'second')"
is "  the tag exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"
is "  gh release create never ran" "0" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"
has "  the skip announcement names release_marks" "$(cat "$D/out")" "⛔ release skipped — release_marks: tags"
is "  no line claims a published release" "0" "$(grep -c 'release published' "$D/out")"
has "  refresh + confirm-live still ran" "$(cat "$D/out")" "installed rehearsal is 0.2.0"

echo "== release_marks none: no tag at all, default pushed, visibility still VISIBLE =="
D="$TMP/k2"; rehearse "$D"; set_marks "$D" none
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "exit 0" "0" "$(ship "$D" 0.2.0 'second')"
is "  no tag" "" "$(git -C "$D/origin.git" tag -l)"
is "  the default branch == the shipped tip" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  no line claims a tag" "0" "$(grep -c 'tagged' "$D/out")"
is "  gh release create never ran" "0" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"
has "  confirm-live still prints VISIBLE" "$(cat "$D/out")" "VISIBLE"
has "  the phase line says no tag" "$(cat "$D/out")" "no tag (release_marks: none)"

echo "== no release_marks key: the built-in default tags-and-releases runs a release (M1) =="
D="$TMP/k4"; rehearse "$D"
is "exit 0" "0" "$(ship "$D" 0.2.0 'second')"
is "  gh release create ran (default marks publish a release)" "1" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"
is "  the tag exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"

echo "== release_marks tags-and-releases: today's loop, unchanged =="
D="$TMP/k3"; rehearse "$D"; set_marks "$D" tags-and-releases
is "exit 0" "0" "$(ship "$D" 0.2.0 'second')"
is "  gh release create ran" "1" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"
is "  the tag exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"
has "  the release was published" "$(cat "$D/out")" "release published"

summary
