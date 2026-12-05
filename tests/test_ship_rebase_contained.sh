#!/usr/bin/env bash
# tests/test_ship_rebase_contained.sh — shipping a branch that already contains origin/main (took it in by a MERGE) must skip the rebase.
#
# Part of the ship-loop rehearsal (the rig and its rationale: tests/lib/rehearsal.sh).
# Usage: bash tests/test_ship_rebase_contained.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/rehearsal.sh"

# CASE A — the bug. feat/ship took origin/main in with a MERGE commit that resolved an add/add
# conflict on notes.txt. `git rebase origin/main` linearises: it drops the merge and replays the
# conflicting add, so the conflict comes back and the ship dies at the rebase gate. When
# origin/main is already an ancestor of HEAD the rebase must be skipped (and announced), and the
# merge commit must reach origin/main intact.
D="$TMP/a"; rehearse "$D"
( cd "$D/main" && printf 'main\n' > notes.txt && git add notes.txt && git commit -qm 'main notes' \
    && git push -q origin main )
( cd "$D/wt" && printf 'branch\n' > notes.txt && git add notes.txt && git commit -qm 'branch notes' \
    && git fetch -q origin && { git merge origin/main >/dev/null 2>&1 || true; } \
    && printf 'merged\n' > notes.txt && git add notes.txt && git commit -q --no-edit )
WT_HEAD=$(git -C "$D/wt" rev-parse HEAD)    # cleanup reaps $D/wt — capture the merge sha BEFORE the ship
is "A: a merge-contained branch ships clean" "0" "$(ship_c "$D")"
has "A: the ship announces the skipped rebase" "$(cat "$D/out")" "already contains origin/main — no rebase"
git -C "$D/main" fetch -q origin
is "A: the merge commit survives into origin/main" "0" \
   "$(git -C "$D/main" merge-base --is-ancestor "$WT_HEAD" origin/main && echo 0 || echo 1)"
is "A: the tag v0.2.0 exists in origin.git" "v0.2.0" "$(git -C "$D/origin.git" tag -l v0.2.0)"
# Exact shas, not only ancestry (QC 2026-12-03, GPT-OSS 120B): a rebase that still ran, or a
# non-fast-forward merge, rewrites or wraps the head while every ancestry check above still passes.
is "A: the tag is EXACTLY the branch head (nothing rewritten)" "$WT_HEAD" \
   "$(git -C "$D/origin.git" rev-parse 'v0.2.0^{commit}')"
is "A: main is fast-forwarded EXACTLY to it" "$WT_HEAD" "$(git -C "$D/origin.git" rev-parse main)"

# CASE B — regression. A branch that is merely BEHIND main (linear, nothing merged in) must
# still be rebased onto it; the skip is only for a branch that already contains origin/main.
D="$TMP/b"; rehearse "$D"
( cd "$D/main" && printf 'other\n' > other.txt && git add other.txt && git commit -qm 'other file' \
    && git push -q origin main )
is "B: a linear branch behind main still ships" "0" "$(ship_c "$D")"
is "B: no skip announcement — the rebase ran" "0" "$(grep -c 'no rebase' "$D/out")"
is "B: the tag v0.2.0 exists in origin.git" "v0.2.0" "$(git -C "$D/origin.git" tag -l v0.2.0)"

# CASE C — a branch simply AHEAD of main (linear, no merge, the everyday ship) also contains it:
# the rebase is skipped there too and the tagged commit is the branch head itself.
D="$TMP/c"; rehearse "$D"
C_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "C: a branch ahead of main ships" "0" "$(ship_c "$D")"
has "C: the skip is announced" "$(cat "$D/out")" "already contains origin/main — no rebase"
is "C: the tag is exactly the branch head" "$C_HEAD" "$(git -C "$D/origin.git" rev-parse 'v0.2.0^{commit}')"

# CASE E — main merged in WITHOUT a conflict. Here a rebase would SUCCEED and silently flatten the
# branch (merge dropped, every sha rewritten): the exact-sha check is the only thing that sees it
# (mutation "rebase anyway after the skip" survived cases A-D, QC 2026-12-03).
D="$TMP/e"; rehearse "$D"
( cd "$D/main" && printf 'main\n' > main-only.txt && git add main-only.txt && git commit -qm 'main only' \
    && git push -q origin main )
( cd "$D/wt" && git fetch -q origin && git merge -q --no-edit origin/main )
E_HEAD=$(git -C "$D/wt" rev-parse HEAD)
is "E: precondition — the branch head is a merge commit" "2" \
   "$(git -C "$D/wt" log -1 --format=%P | wc -w | tr -d ' ')"
is "E: a cleanly merged branch ships" "0" "$(ship_c "$D")"
is "E: the merge commit itself is tagged (not flattened)" "$E_HEAD" \
   "$(git -C "$D/origin.git" rev-parse 'v0.2.0^{commit}')"

# CASE D — main moved from ANOTHER clone, so this repo's origin/main is stale until fetched. The
# containment check must run after the fetch: on the stale ref the branch "contains" main, the skip
# fires, and the ship then dies at the fast-forward ("origin has moved"). In cases A-C the pushes
# came from this repository, which updates origin/main locally, so they cannot see this.
D="$TMP/d"; rehearse "$D"
git clone -q -b main "$D/origin.git" "$D/other"    # -b: the bare HEAD names no existing branch
( cd "$D/other" && git config user.email t@t && git config user.name t \
    && printf 'elsewhere\n' > elsewhere.txt && git add elsewhere.txt && git commit -qm 'from another clone' \
    && git push -q origin main )
# precondition: without it a failed setup leaves main unmoved and case D proves nothing
is "D: precondition — origin main moved from the other clone" "from another clone" \
   "$(git -C "$D/origin.git" log -1 --format=%s main)"
is "D: precondition — this repo's origin/main is still stale" "first" \
   "$(git -C "$D/main" log -1 --format=%s origin/main)"
is "D: a branch behind a main pushed elsewhere still ships" "0" "$(ship_c "$D")"
is "D: no skip — the fetched ref shows the branch behind, so it rebased" "0" "$(grep -c 'no rebase' "$D/out")"
is "D: the shipped main contains the other clone's commit" "0" \
   "$(git -C "$D/origin.git" log --format=%s main | grep -qx 'from another clone' && echo 0 || echo 1)"

summary
