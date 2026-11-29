#!/usr/bin/env bash
# tests/test_c1_failed_ship_branch.sh — C1: a FAILED ship must not rewrite the local branch.
# The rebase + every gate run on a throwaway rtc-gate/* branch; on failure the real branch keeps
# its sha (identical before/after) and a follow-up push of it stays fast-forward. A leftover
# rtc-gate checkout from an interrupted ship is refused at the door, never shipped.
#
# The failure must happen AFTER the rebase for this to discriminate: a door-level mismatch
# (manifest vs version argument) stops the ship before the rebase and passes under the old
# in-place rebase too. So the split is planted in a DECLARED version_file, which only the
# post-rebase gates (tag_gate/version_gate) read.
#
# Usage: bash tests/test_c1_failed_ship_branch.sh
set -uo pipefail
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

echo "== C1: a failed ship leaves the real branch at its original sha =="

# The branch is OUT in the world (origin/feat/ship exists): a rewritten local branch would
# diverge from it and the next push of the SAME work would be non-fast-forward — the 3x incident.
D="$TMP/c1"; rehearse "$D"
git -C "$D/wt" push -q origin feat/ship

# origin/main advances AFTER the push: the ship now MUST rebase, and a rebase rewrites shas.
git -C "$D/main" commit -q --allow-empty -m "advance main"
git -C "$D/main" push -q origin main

# The gate must fail AFTER the rebase, not at the door: the worktree manifest still says 0.2.0
# (= the version argument, so the door passes), but a DECLARED version_file disagrees — only the
# post-rebase gates can see that split.
printf '0.0.1\n' > "$D/wt/VERSION"
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p)); d["version_file"] = "VERSION"
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
git -C "$D/wt" add VERSION rtc-ship.json
git -C "$D/wt" -c user.email=t@t -c user.name=t commit -qm "declare a split version_file"

BEFORE=$(git -C "$D/wt" rev-parse feat/ship)
rc=$(ship "$D" 0.2.0 'test')
AFTER=$(git -C "$D/wt" rev-parse feat/ship)

is "ship fails at the post-rebase gate (rc 1)" "1" "$rc"
has "  the failure is the version split, not the door" "$(cat "$D/out")" "says 0.0.1"
is "real branch sha unchanged after the failed ship" "$BEFORE" "$AFTER"
is "worktree back on the real branch" "feat/ship" "$(git -C "$D/wt" branch --show-current)"
is "no rtc-gate throwaway branch survives" "0" \
   "$(git -C "$D/wt" for-each-ref --format='%(refname:short)' 'refs/heads/rtc-gate/*' | wc -l | tr -d ' ')"
git -C "$D/wt" push --dry-run origin feat/ship >/dev/null 2>&1
is "follow-up push of the real branch is fast-forward" "0" "$?"

echo "== C1b: a leftover rtc-gate checkout is refused at the door, never shipped =="
D2="$TMP/c1b"; rehearse "$D2"
git -C "$D2/wt" branch -m feat/ship rtc-gate/feat/ship-999
rc=$(ship "$D2" 0.2.0 'test')
is "leftover throwaway checkout refused with exit 2" "2" "$rc"
has "  and names the recovery" "$(cat "$D2/out")" "throwaway gate branch"

summary
[ "$fail" -eq 0 ]
