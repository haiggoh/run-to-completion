#!/usr/bin/env bash
# tests/test_ship_modes.sh — the release MODES + the backup push floor (design 2026-12-07):
# --mode <m> in any position overrides the configured release_mode for THIS run; every mode except
# local-only pushes the branch FIRST, unforced, before any gate (a red gate leaves the work pushed
# on its branch, never local). branch-backup pushes and exits 0 with no gates; dev-push merges and
# pushes the default branch with no tag and no release; pre-release adds --prerelease --latest=false
# to gh release create; full-ship is today's loop. No origin remote -> exit 2. A held branch still
# refuses every merging mode (hold_check on the gate branch) but branch-backup is allowed.
#
# Cases: branch-backup pushes == HEAD, default unchanged, no tag, exit 0; diverged origin/<br> ->
# exit 1, origin sha unchanged, nothing forced; dev-push merges (default == tip), no tag, no
# gh release create; configured release_mode dev-push without --mode behaves the same; pre-release
# calls carry --prerelease and --latest=false; full-ship with a FAILING gate exits 1 AND the branch
# is on origin (floor held); full-ship with diverged origin/<br> warns and still succeeds; no origin
# -> exit 2 "no remote"; committed HOLD + --mode dev-push/pre-release -> exit 1, HOLD + branch-backup
# -> exit 0.
# Rig: tests/lib/rehearsal.sh (rehearse/ship; file:// origin, stubbed gh recording to $CALLS).
#
# Usage: bash tests/test_ship_modes.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_modes.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

diverge_origin_branch() {  # make origin/<br> diverge from the worktree HEAD (nothing forced)
  local d=$1
  ( cd "$d/main" && git checkout -q -b tmpdiv && echo div >> CHANGELOG.md \
      && git commit -qam div && git push -q origin tmpdiv:feat/ship \
      && git checkout -q main && git branch -qD tmpdiv )
}
add_hold() {  # commit .rtc/HOLD in the worktree
  mkdir -p "$1/wt/.rtc"
  printf 'waiting for release approval\nheld-since: 2026-12-07\n' > "$1/wt/.rtc/HOLD"
  ( cd "$1/wt" && git add .rtc/HOLD && git commit -qm 'chore(hold): hold feat/ship' )
}

echo "== branch-backup: pushes the branch unforced, no gates, exit 0 =="
D="$TMP/m1"; rehearse "$D"
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD); MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "exit 0" "0" "$(ship "$D" --mode branch-backup)"
is "  origin/feat/ship == worktree HEAD" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)"
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  no tag" "" "$(git -C "$D/origin.git" tag -l)"
has "  the backup line names the branch" "$(cat "$D/out")" "branch backup: feat/ship pushed"

echo "== branch-backup with a diverged origin/<br>: exit 1, nothing forced =="
D="$TMP/m2"; rehearse "$D"; diverge_origin_branch "$D"
DIVERGED=$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)
is "exit 1" "1" "$(ship "$D" --mode branch-backup)"
has "  names the refusal" "$(cat "$D/out")" "backup push refused"
is "  origin/feat/ship sha unchanged (nothing forced)" "$DIVERGED" "$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)"

echo "== dev-push: merge + push default, no tag, no release =="
D="$TMP/m3"; rehearse "$D"
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "exit 0" "0" "$(ship "$D" --mode dev-push)"
is "  the default branch == the branch tip" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  no tag" "" "$(git -C "$D/origin.git" tag -l)"
is "  gh release create never ran" "0" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"
has "  the phase line says no tag" "$(cat "$D/out")" "no tag (release_mode: dev-push)"

echo "== configured release_mode dev-push, no --mode: same behaviour =="
D="$TMP/m4"; rehearse "$D"
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["release_mode"] = "dev-push"
json.dump(d, open(p, "w"))
PY
( cd "$D/wt" && git commit -qam 'config: dev-push' )
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "exit 0" "0" "$(ship "$D")"
is "  the default branch == the branch tip" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  no tag" "" "$(git -C "$D/origin.git" tag -l)"
is "  gh release create never ran" "0" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"

echo "== pre-release: gh release create carries --prerelease --latest=false =="
D="$TMP/m5"; rehearse "$D"
is "exit 0" "0" "$(ship "$D" --mode pre-release 0.2.0 'second')"
has "  the release call is a prerelease" "$(cat "$D/calls")" "--prerelease"
has "  and not latest" "$(cat "$D/calls")" "--latest=false"
is "  a tag exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"

echo "== full-ship with a FAILING gate: exit 1, but the branch IS on origin (floor held) =="
D="$TMP/m6"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
printf '#!/usr/bin/env bash\nexit 1\n' > "$D/wt/.rtc/pre-flight.sh"; chmod +x "$D/wt/.rtc/pre-flight.sh"
( cd "$D/wt" && git add .rtc && git commit -qm pf )
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD); MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "exit 1" "1" "$(ship "$D" 0.2.0 'second')"
is "  origin/feat/ship == worktree HEAD (backup pushed before the gate)" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)"
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"

echo "== full-ship with a diverged origin/<br>: warns, still succeeds =="
D="$TMP/m7"; rehearse "$D"; diverge_origin_branch "$D"
is "exit 0" "0" "$(ship "$D" 0.2.0 'second')"
has "  the warning is printed" "$(cat "$D/out")" "⚠ backup push refused (origin/feat/ship diverged)"
is "  a tag exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"

echo "== no origin remote: exit 2 naming the choice =="
D="$TMP/m8"; rehearse "$D"
git -C "$D/wt" remote remove origin
is "exit 2" "2" "$(ship "$D" --mode dev-push)"
has "  the message names the remedy" "$(cat "$D/out")" "no remote: choose local-only or add a private remote"

echo "== --mode pre-release + configured release_marks none is rejected at the door (M1) =="
D="$TMP/m12"; rehearse "$D"
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["release_marks"] = "none"
json.dump(d, open(p, "w"))
PY
( cd "$D/wt" && git commit -qam 'config: no marks' )
MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "exit 2" "2" "$(ship "$D" --mode pre-release 0.2.0 'second')"
has "  the message says why" "$(cat "$D/out")" "pre-release needs a tag"
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  no tag" "" "$(git -C "$D/origin.git" tag -l)"
is "  the branch was NOT pushed (door fires before the backup push)" "1" "$(git -C "$D/origin.git" rev-parse -q --verify refs/heads/feat/ship >/dev/null 2>&1 && echo 0 || echo 1)"

echo "== an invalid policy value in a real ship exits 2 at the door, before any push (M1) =="
D="$TMP/m13"; rehearse "$D"
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["release_mode"] = "nightly"
json.dump(d, open(p, "w"))
PY
( cd "$D/wt" && git commit -qam 'config: nightly' )
MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "exit 2" "2" "$(ship "$D" 0.2.0 'second')"
has "  the error names key and value" "$(cat "$D/out")" '"release_mode": '"'"'nightly'"'"' is not one of'
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  the branch was NOT pushed" "1" "$(git -C "$D/origin.git" rev-parse -q --verify refs/heads/feat/ship >/dev/null 2>&1 && echo 0 || echo 1)"

echo "== a committed HOLD refuses dev-push and pre-release, but branch-backup is allowed =="
D="$TMP/m9"; rehearse "$D"; add_hold "$D"
MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "dev-push exits 1" "1" "$(ship "$D" --mode dev-push)"
has "  naming the hold" "$(cat "$D/out")" "is HELD for release approval"
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
D="$TMP/m10"; rehearse "$D"; add_hold "$D"
MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "pre-release exits 1" "1" "$(ship "$D" --mode pre-release 0.2.0 'second')"
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
D="$TMP/m11"; rehearse "$D"; add_hold "$D"
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "branch-backup on a held branch exits 0" "0" "$(ship "$D" --mode branch-backup)"
is "  and the branch is pushed" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)"

summary
