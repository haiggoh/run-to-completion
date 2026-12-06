#!/usr/bin/env bash
# tests/test_post_bump_hook.sh — 1.10.0: --bump-versions runs the repo's optional .rtc/post-bump.sh
# AFTER every declared surface is written (cwd = the worktree, RTC_VERSION = the new version), a
# non-zero hook fails the bump, and a missing hook changes nothing. Motivation: free-agents'
# generated portable/ copy embeds the version and failed the ship gate after the bump in 0.70.1,
# 0.70.2 and 0.72.0 — the bump is the one step every release passes, so the regeneration hangs there.
#
# Everything runs on the rehearsal rig's scratch repo ($D/wt) — never on this repo's own files.
#
# Usage: bash tests/test_post_bump_hook.sh
set -uo pipefail
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

echo "== post-bump hook: runs after the surfaces, sees the version, can fail the bump =="

# 1. a hook that records what it saw: the version, its cwd, and the manifest it found already bumped
D="$TMP/pb-ok"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
cat > "$D/wt/.rtc/post-bump.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$RTC_VERSION" > "$PWD/hook-version.txt"
grep -o '"version"[^,}]*' .claude-plugin/plugin.json > "$PWD/hook-manifest.txt"
EOF
chmod +x "$D/wt/.rtc/post-bump.sh"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 >"$D/bump.out" 2>&1
is "bump with a passing hook exits 0" "0" "$?"
is "the hook ran in the worktree and saw RTC_VERSION" "0.3.0" "$(cat "$D/wt/hook-version.txt" 2>/dev/null)"
has "the hook ran AFTER the manifest was bumped" "$(cat "$D/wt/hook-manifest.txt" 2>/dev/null)" "0.3.0"
has "the bump lists what the hook changed" "$(cat "$D/bump.out")" "hook-version.txt"

# 2. a failing hook fails the bump, loudly
D="$TMP/pb-fail"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
printf '#!/usr/bin/env bash\nexit 3\n' > "$D/wt/.rtc/post-bump.sh"
chmod +x "$D/wt/.rtc/post-bump.sh"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 >"$D/bump.out" 2>&1
rc=$?
is "a failing hook fails the bump (non-zero)" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
has "the failure names the hook and its rc" "$(cat "$D/bump.out")" "✖ .rtc/post-bump.sh failed (rc=3)"

# 3. no hook: the bump behaves exactly as before
D="$TMP/pb-none"; rehearse "$D"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 >"$D/bump.out" 2>&1
is "bump without a hook exits 0" "0" "$?"
is "no hook line is printed without a hook" "0" "$(grep -c 'post-bump' "$D/bump.out")"

# 4. a hook file that is NOT executable is refused loudly, never silently skipped
D="$TMP/pb-noexec"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/wt/.rtc/post-bump.sh"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 >"$D/bump.out" 2>&1
rc=$?
is "a non-executable hook fails the bump" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
has "it says why" "$(cat "$D/bump.out")" "not executable"

# 5. (QC 2026-12-06) the listing must never turn a successful bump into a failure: a hook that
#    leaves the worktree without git (here it hides .git) made `git status | sed` the function's
#    failing last pipeline under pipefail
D="$TMP/pb-nogit"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
printf '#!/usr/bin/env bash\nmv .git .git-hidden\n' > "$D/wt/.rtc/post-bump.sh"
chmod +x "$D/wt/.rtc/post-bump.sh"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 >"$D/bump.out" 2>&1
is "a passing hook + failing git listing still exits 0" "0" "$?"

# 6. (QC) a dangling symlink is a PRESENT but broken hook: refused loudly, never skipped
D="$TMP/pb-dangling"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
ln -s "$D/wt/.rtc/nowhere.sh" "$D/wt/.rtc/post-bump.sh"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 >"$D/bump.out" 2>&1
rc=$?
is "a dangling hook symlink fails the bump" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"

# 7. (QC) relative <dir>: the hook runs from inside the worktree (regression guard — with git
#    present resolve_top is absolute, so this was already green; the fix invokes ./.rtc/... after cd)
D="$TMP/pb-rel"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
printf '#!/usr/bin/env bash\npwd > hook-pwd.txt\n' > "$D/wt/.rtc/post-bump.sh"
chmod +x "$D/wt/.rtc/post-bump.sh"
( cd "$D" && "$ROOT/bin/rtc-ship.sh" --bump-versions wt 0.3.0 >"$D/bump.out" 2>&1 )
is "relative <dir> bump exits 0" "0" "$?"
is "the hook ran with cwd = the worktree" "$(cd -P "$D/wt" && pwd)" "$(cd -P "$(cat "$D/wt/hook-pwd.txt" 2>/dev/null || echo /nonexistent)" 2>/dev/null && pwd)"

summary
[ "$fail" -eq 0 ]
