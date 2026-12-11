#!/usr/bin/env bash
# tests/test_ship_cleanup_optouts.sh — cleanup never touches the canonical checkout or default branch; the opt-outs.
#
# Part of the ship-loop rehearsal (the rig and its rationale: tests/lib/rehearsal.sh).
# Usage: bash tests/test_ship_cleanup_optouts.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/rehearsal.sh"

# Shipping the canonical checkout itself is refused at the door (exit 2, rtc 1.5.0): that tree is
# what every other worktree is measured against, and a ship that ran there could only fail its git
# steps AFTER the rebase had already run in it — the pre-door behaviour this case used to pin.
# The refusal is asserted here too so the cleanup rig's shape (RTC_SKIP_TESTS=1, stubs on PATH,
# canonical checkout as the target) can never silently regress the door.
D="$TMP/u10"; rehearse "$D"
before_main=$(git -C "$D/origin.git" rev-parse refs/heads/main)
rc=$( cd "$D/main" && CALLS="$D/calls" PATH="$D/bin:$PATH" RTC_SKIP_TESTS=1 \
      RTC_SKIP_REFRESH=1 RTC_MAIN="$D/main" RTC_BACKUP_DIR="$TMP/bk" RTC_TAG_VISIBILITY_DELAY=0 \
      PUBLISHED_VERSION=0.1.0 RTC_SHIP_LOG_DIR="$D/logs" bash "$ROOT/bin/rtc-ship.sh" "$D/main" 0.1.0 'canonical' >"$D/out" 2>&1; echo $? )
is "shipping the canonical checkout is refused at the door" "2" "$rc"
is "  and the checkout is NOT removed" "0" "$([ -d "$D/main" ] && echo 0 || echo 1)"
is "  and the refusal names the canonical checkout" "1" "$(grep -c 'canonical checkout' "$D/out")"
is "  and origin is untouched" "$before_main" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"

# What this case actually proves, and what it does NOT. Measured 2026-10-27 by deleting each
# safeguard from the script in turn: git refuses to delete a branch that is checked out, and refuses
# to delete the branch a remote's HEAD points at, so both `$DEFAULT_BRANCH` skips are unreachable
# during a real ship — the ship has already required $MAIN to be on $DEFAULT_BRANCH, which puts the
# default branch in `in_wt` and therefore behind the in_wt test. This test pins the OUTCOME (the
# default branch survives even when origin/HEAD points somewhere else, which is the echoprism
# `master` shape and the case where git's own protection stops applying), not either skip line.
# Deleting the remote skip leaves this test green — that is a true negative, documented in the
# script, not a gap in this test.
D="$TMP/u11"; rehearse "$D"
( cd "$D/main" || exit 1
  # origin/HEAD must point at a branch that is (a) NOT the default branch this repo's config names,
  # and (b) deliberately UNMERGED, so the sweep never reaches it. Both matter: if it pointed at a
  # merged branch, `git push --delete` would refuse it as the remote's current branch and the
  # "the sweep still sweeps" assertion could never pass.
  git checkout -q -b trunk
  echo unreleasable > unreleasable.txt
  git add -A && git -c user.email=t@t -c user.name=t commit -qm unreleasable
  git push -q origin trunk
  git checkout -q main
  git -C "$D/origin.git" symbolic-ref HEAD refs/heads/trunk
  # a MERGED topic branch, to prove the sweep still sweeps when it should
  git branch topic && git push -q origin topic )
is "a config-named default branch survives when origin/HEAD points elsewhere" "0" "$(ship_c "$D")"
is "  origin/main is NOT deleted" "main" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x main || echo '')"
is "  while the merged topic branch IS swept" "" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x topic || echo '')"
is "  and the unmerged branch origin/HEAD points at is left alone" "trunk" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x trunk || echo '')"

# The opt-outs. Reaping is the default (every u-test above runs with it on); the user may skip
# it for ONE ship (--no-reap, transient), permanently ("reap": false in rtc-ship.json), or via
# the pre-existing environment route (RTC_SKIP_CLEANUP=1). A skip is ANNOUNCED, never silent:
# a tool that quietly stops tidying looks broken from its own output.
D="$TMP/u12"; rehearse "$D"
( cd "$D/main" && git branch topic/merged )
is "the default ship reaps (baseline for the opt-outs)" "0" "$(ship_c "$D")"
is "  the merged branch is gone" "" "$(branches "$D/main" | grep -x 'topic/merged' || echo '')"

D="$TMP/u13"; rehearse "$D"
( cd "$D/main" && git branch topic/merged )
rc=$(ship "$D" 0.2.0 'second' --no-reap)
is "--no-reap ships" "0" "$rc"
is "  and the merged branch SURVIVES" "topic/merged" "$(branches "$D/main" | grep -x 'topic/merged' || echo '')"
is "  and the shipped worktree survives" "0" "$([ -d "$D/wt" ] && echo 0 || echo 1)"
has "  and the skip is announced" "$(cat "$D/out")" "cleanup: skipped (--no-reap)"
is "  and no orphan warning with --no-reap" "0" "$(grep -c 'no longer exists' "$D/out")"
# A transient skip is PERMANENT in effect — nothing reaps later — so it names what it leaves and the
# exact prune line (2026-12-10: four --no-reap ships left 4 worktrees + 8 branches nobody tracked).
has "  and it says the skip is permanent" "$(cat "$D/out")" "PERMANENT: nothing reaps these later"
has "  and it names the kept worktree and its branch" "$(cat "$D/out")" "/u13/wt (branch feat/ship)"
has "  and the kept origin branch" "$(cat "$D/out")" "kept: origin/feat/ship"
has "  and a prune line that removes the worktree BEFORE the branch" "$(cat "$D/out")" \
    "/u13/wt' && git branch -d 'feat/ship' && git push origin --delete 'feat/ship'"

D="$TMP/u13b"; rehearse "$D"
rc=$(ship_c "$D" RTC_SKIP_CLEANUP=1)
is "RTC_SKIP_CLEANUP=1 ships" "0" "$rc"
has "  and it gets the same leftover report as --no-reap" "$(cat "$D/out")" "PERMANENT: nothing reaps these later"
has "  naming the kept worktree" "$(cat "$D/out")" "/u13b/wt (branch feat/ship)"
has "  with the prune line" "$(cat "$D/out")" "/u13b/wt' && git branch -d 'feat/ship'"
has "  including the origin branch" "$(cat "$D/out")" "git branch -d 'feat/ship' && git push origin --delete 'feat/ship'"

# The push floor only WARNS when origin refuses the feature branch and the ship goes on (merge push
# is the real publish), so a release can end with no origin/<br>: then no origin line, no push part.
D="$TMP/u13c"; rehearse "$D"
cat > "$D/origin.git/hooks/pre-receive" <<'HOOK'
#!/bin/sh
while read -r _old _new ref; do case "$ref" in refs/heads/feat/*) exit 1 ;; esac; done
HOOK
chmod +x "$D/origin.git/hooks/pre-receive"
rc=$(ship_c "$D" RTC_SKIP_CLEANUP=1)
is "a ship whose feature-branch push origin refuses still ships" "0" "$rc"
is "  (precondition: origin really has no feat/ship)" "" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x feat/ship || echo '')"
has "  it still names the kept worktree" "$(cat "$D/out")" "/u13c/wt (branch feat/ship)"
is "  but no kept: origin line" "0" "$(grep -c 'kept: origin/' "$D/out")"
is "  and no push part in the prune line" "0" "$(grep -c 'push origin --delete' "$D/out")"

# 2026-12-11 (peer review, user decision d77af606): a worktree path WITH A SPACE must print a
# prune line that is quoted AND executes as-is when pasted.
D="$TMP/u13d"; rehearse "$D"
git -C "$D/main" worktree remove --force "$D/wt"
git -C "$D/main" worktree add -q "$D/my wt" feat/ship
rc=$( cd "$D/main" && env CALLS="$D/calls" PATH="$D/bin:$PATH" RTC_SKIP_TESTS=1 RTC_SKIP_CLEANUP=1 \
      RTC_PLUGIN_CACHE="$D/cache" RTC_BACKUP_DIR="$TMP/bk" RTC_TAG_VISIBILITY_DELAY=0 \
      PUBLISHED_VERSION=0.2.0 RTC_SHIP_LOG_DIR="$D/logs" bash "$ROOT/bin/rtc-ship.sh" "$D/my wt" 0.2.0 'second' >"$D/out" 2>&1; echo $? )
is "u13d: a ship from a space-in-path worktree still ships" "0" "$rc"
has "  and its prune line quotes the space path" "$(cat "$D/out")" "git worktree remove '$D/my wt'"
prune=$(grep 'prune when done:' "$D/out" | sed 's/.*prune when done: //')
orig=$PWD
cd / || exit 1   # leave the scratch tree before the pasted prune removes it (getcwd noise)
out=$(bash -c "$prune" 2>&1); prc=$?
is "  and the printed prune line executes as-is (space in path)" "0" "$prc"
cd "$orig" || exit 1

# 2026-12-11 (QC): $MAIN is quoted too — a CANONICAL checkout path with a space must not break
# the pasted prune line's leading `cd`.
D="$TMP/sp ace"; rehearse "$D"
rc=$( cd "$D/main" && env CALLS="$D/calls" PATH="$D/bin:$PATH" RTC_SKIP_TESTS=1 RTC_SKIP_CLEANUP=1 \
      RTC_MAIN="$D/main" RTC_PLUGIN_CACHE="$D/cache" RTC_BACKUP_DIR="$TMP/bk" RTC_TAG_VISIBILITY_DELAY=0 \
      PUBLISHED_VERSION=0.2.0 RTC_SHIP_LOG_DIR="$D/logs" bash "$ROOT/bin/rtc-ship.sh" "$D/wt" 0.2.0 'second' >"$D/out" 2>&1; echo $? )
is "u13e: a ship with a space in the CANONICAL path still ships" "0" "$rc"
has "  and the prune line quotes the canonical path" "$(cat "$D/out")" "cd '$D/main' &&"
prune=$(grep 'prune when done:' "$D/out" | sed 's/.*prune when done: //')
orig=$PWD
cd / || exit 1
bash -c "$prune" >/dev/null 2>&1; prc=$?
is "  and the prune line executes as-is (space in MAIN)" "0" "$prc"
cd "$orig" || exit 1

D="$TMP/u14"; rehearse "$D"
( cd "$D/main" && git branch topic/merged )
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p)); d["reap"] = False
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
( cd "$D/wt" && git add -A && git commit -qm 'opt out of reaping' )
rc=$(ship_c "$D")
is "a config reap:false ships" "0" "$rc"
is "  and the merged branch SURVIVES" "topic/merged" "$(branches "$D/main" | grep -x 'topic/merged' || echo '')"
is "  and the shipped worktree survives" "0" "$([ -d "$D/wt" ] && echo 0 || echo 1)"
has "  and the skip names the config route" "$(cat "$D/out")" "reap"
is "  and no orphan warning with reap:false" "0" "$(grep -c 'no longer exists' "$D/out")"
# A policy is a deliberate choice, never nagged: one quiet line, no leftover report.
has "  and the skip says it is kept by policy" "$(cat "$D/out")" "cleanup: skipped (reap:false in rtc-ship.json) — kept by policy"
is "  and no leftover report for a policy skip" "0" "$(grep -c 'PERMANENT' "$D/out")"
is "  and no kept:/prune lines for a policy skip" "0" "$(grep -c 'kept:\|prune when done' "$D/out")"

# Policy AND a one-ship opt-out together: the flag is the stronger signal, so the leftover report wins.
D="$TMP/u14b"; rehearse "$D"
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p)); d["reap"] = False
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
( cd "$D/wt" && git add -A && git commit -qm 'opt out of reaping' )
rc=$(ship "$D" 0.2.0 'second' --no-reap)
is "reap:false plus --no-reap ships" "0" "$rc"
has "  and the leftover report is printed (flag beats the quiet policy line)" "$(cat "$D/out")" \
    "PERMANENT: nothing reaps these later"
is "  and the quiet policy line is NOT used" "0" "$(grep -c 'kept by policy' "$D/out")"

D="$TMP/u15"; rehearse "$D"
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p)); d["reap"] = "flase"
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
( cd "$D/wt" && git add -A && git commit -qm 'typo the opt-out' )
rc=$(ship_c "$D")
is "a NON-boolean reap value fails the ship BEFORE any irreversible step" "2" "$rc"
has "  naming the bad value" "$(cat "$D/out")" "flase"
is "  and nothing was published" "0" "$(grep -c 'release published' "$D/out")"

summary
