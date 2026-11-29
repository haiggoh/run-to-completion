#!/usr/bin/env bash
# tests/test_ship_cleanup_origin_branch.sh — cleanup's `git push --delete origin/<branch>` must
# first PROVE the branch's content is on the default branch, then delete through watch-your-step's
# sanctioned override; without a proof the branch is kept and announced.
#
# Why this exists: the ship REBASES the branch before the fast-forward merge, so the branch's
# pushed commits are rewritten (same patch-ids, new shas) and reachable from nothing but
# origin/<branch>. watch-your-step's git-level branch-delete guard (a pre-push hook installed in
# the GLOBAL git config) rightly refuses the blind delete — and shipped branches piled up on
# origin (free-agents 0.66.1/0.67.0, cost-tracker; found 2026-11-29). The real guard cannot fire
# in this rig (rehearsal.sh blanks GIT_CONFIG_GLOBAL), so a faithful STUB stands in: it refuses a
# deletion whose tip is reachable from no other ref, unless WYS_ALLOW_BRANCH_DELETE=1 — the
# guard's own sanctioned override, printed in its refusal.
#
# Usage: bash tests/test_ship_cleanup_origin_branch.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/rehearsal.sh"

install_wys_stub() {  # install_wys_stub <repo> — stand in for watch-your-step's pre-push guard
  mkdir -p "$1/.git/hooks"
  cat > "$1/.git/hooks/pre-push" <<'HOOK'
#!/usr/bin/env bash
# stub of watch-your-step's git-level branch-delete guard. Deletions only: the non-fast-forward
# refusal is not reproduced here (these tests never push a non-ff update).
zero=0000000000000000000000000000000000000000
while read -r _ local_oid remote_ref remote_oid; do
  [ "$remote_ref" = "${remote_ref#refs/heads/}" ] && continue
  [ "$local_oid" = "$zero" ] || continue
  [ "${WYS_ALLOW_BRANCH_DELETE:-}" = 1 ] && continue
  name=${remote_ref#refs/heads/}
  held=0
  for ref in $(git for-each-ref --format='%(refname)'); do
    [ "$ref" = "refs/remotes/origin/$name" ] && continue
    if git merge-base --is-ancestor "$remote_oid" "$ref" 2>/dev/null; then held=1; break; fi
  done
  if [ "$held" = 0 ]; then
    echo "stub wys: refusing to delete origin/$name — its commits are reachable from no other ref" >&2
    exit 1
  fi
done
exit 0
HOOK
  chmod +x "$1/.git/hooks/pre-push"
}

# (1) main moved since the branch forked: the rebase rewrites every branch commit, the guard
# refuses an unproven delete, and the proof (patch-ids of the rebased copies) must unlock the
# deletion through the override. One branch commit touches ONLY a subdirectory — a `git diff-tree
# -p` without -r stops at the top level and yields no patch for it, so this also pins the recursion.
D="$TMP/p1"; rehearse "$D"
( cd "$D/wt" && mkdir -p src && echo deep > src/deep.txt && git add src \
    && git -c user.email=t@t -c user.name=t commit -qm "subdir change" )
( cd "$D/wt" && git push -q origin feat/ship )
( cd "$D/main" && echo moved > moved.txt && git add moved.txt \
    && git -c user.email=t@t -c user.name=t commit -qm "main moved on" && git push -q origin main )
install_wys_stub "$D/main"
is "a ship whose rebase rewrote the branch deletes origin/<branch>" "0" "$(ship_c "$D")"
is "  the remote branch is gone" "" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x feat/ship || echo '')"
has "  and the deletion names its proof" "$(cat "$D/out")" \
    "content proven: every commit it carries is on origin/main by patch-id"

# (2) a concurrent push landed on origin/<branch> while the ship ran: a commit the local branch
# never had and the default branch never gets. No proof can hold, so the branch is KEPT — loudly —
# and the release itself still succeeds (a cleanup failure never fails a confirmed release).
D="$TMP/p2"; rehearse "$D"
( cd "$D/wt" && git push -q origin feat/ship )
git clone -q "$D/origin.git" "$D/plantclone"
( cd "$D/plantclone" && git config user.email t@t && git config user.name t \
    && git checkout -q -b feat/ship origin/feat/ship && echo planted > PLANTED.md \
    && git add PLANTED.md && git commit -qm planted && git push -q origin feat/ship )
install_wys_stub "$D/main"
is "a ship still exits 0 when origin/<branch> carries an unshipped commit" "0" "$(ship_c "$D")"
is "  the branch is KEPT on the remote" "feat/ship" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x feat/ship || echo '')"
has "  and the keep is announced loudly" "$(cat "$D/out")" "KEPT origin/feat/ship"

# (3) the shape that already worked must keep working: origin/<branch> IS an ancestor of
# origin/<default> (someone merged the branch before the ship ran, so the rebase is a no-op).
# The ancestor proof names itself and the deletion goes through as before.
D="$TMP/p3"; rehearse "$D"
( cd "$D/wt" && git push -q origin feat/ship )
( cd "$D/wt" && git push -q origin feat/ship:main )   # the branch was merged elsewhere first
install_wys_stub "$D/main"
is "the no-op-rebase ship still deletes origin/<branch>" "0" "$(ship_c "$D")"
is "  the remote branch is gone" "" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x feat/ship || echo '')"
has "  and the ancestor proof is named" "$(cat "$D/out")" "content proven: its tip is already an ancestor"

# (4) the TREE proof against the TAGGED release commit, which neither the ancestor nor the
# patch-id proof covers: the branch was SQUASH-merged onto the default branch elsewhere — one
# commit with the branch's exact tree, no shared shas — so this ship's default range is empty and
# only a tree match against what was shipped can prove the content.
D="$TMP/p4"; rehearse "$D"
( cd "$D/wt" && git push -q origin feat/ship )
( cd "$D/main" && git merge --squash feat/ship >/dev/null \
    && git -c user.email=t@t -c user.name=t commit -qm "squash 0.2.0" && git push -q origin main )
install_wys_stub "$D/main"
is "a ship of a branch already squash-merged onto the default branch deletes origin/<branch>" "0" "$(ship_c "$D")"
is "  the remote branch is gone" "" \
   "$(git -C "$D/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -x feat/ship || echo '')"
has "  and the tree proof is named" "$(cat "$D/out")" "content proven: its tip's tree matches the tagged release v0.2.0"

summary
