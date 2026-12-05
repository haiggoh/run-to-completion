#!/usr/bin/env bash
# tests/test_cleanup_leftover_report.sh — a remote branch whose TREE is identical to the shipped
# default branch's tree but whose commits are NOT its ancestors (a hand-flattened duplicate of
# the shipped branch; the 2026-12-01 get-haiggoh 0.13.6 ship left feat/shipped-tree-smoke-ci
# behind for exactly this reason) must be REPORTED, never deleted. Tree-equality is not a
# disposable criterion: another machine's worktree may sit on the ref.
#
# Usage: bash tests/test_cleanup_leftover_report.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/rehearsal.sh"

# (a) dup: same tree as the shipped tip, different (non-ancestor) commit -> reported, kept
D="$TMP/a"; rehearse "$D"
( cd "$D/wt" && git checkout -q -b dup \
    && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m dup \
    && git push -q origin dup && git checkout -q feat/ship )
is "ship succeeds" "0" "$(ship_c "$D")"
is "setup: dup's tree equals the shipped main tree" \
   "$(git -C "$D/origin.git" rev-parse 'main^{tree}')" "$(git -C "$D/origin.git" rev-parse 'dup^{tree}')"
is "setup: dup is still not an ancestor of main" "1" \
   "$(git -C "$D/origin.git" merge-base --is-ancestor dup main 2>/dev/null; echo $?)"
has "the leftover tree-identical branch is reported" "$(cat "$D/out")" "origin/dup"
has "the notice says tree-identical but not merged" "$(cat "$D/out")" "tree-identical"
has "and that it was left in place (report-only)" "$(cat "$D/out")" "left in place"
is "and the branch is NOT deleted on origin" "dup" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x dup || echo gone)"

# (b) control: a merged remote branch is swept as before and gets NO leftover notice
D="$TMP/b"; rehearse "$D"
( cd "$D/main" && git branch -q oldmain && git push -q origin oldmain )
is "ship succeeds (control)" "0" "$(ship_c "$D")"
is "a merged remote branch is still swept" "" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x oldmain || echo '')"
is "and gets no leftover notice" "0" "$(grep 'origin/oldmain' "$D/out" | grep -c 'tree-identical')"

# (c) control: a non-ancestor branch with a DIFFERENT tree is neither reported nor deleted
D="$TMP/c"; rehearse "$D"
( cd "$D/main" && git checkout -q -b other main && echo x > other.txt && git add other.txt \
    && git -c user.email=t@t -c user.name=t commit -qm other && git push -q origin other && git checkout -q main )
is "ship succeeds (control 2)" "0" "$(ship_c "$D")"
is "a non-ancestor, non-identical branch is not reported" "0" "$(grep -c 'origin/other' "$D/out")"
is "and not deleted" "other" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x other || echo gone)"

summary
