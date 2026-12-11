#!/usr/bin/env bash
# tests/test_ship_caller_cwd.sh — the ship refuses (exit 2) when the CALLER's shell stands inside
# the worktree it will reap. Measured 3× (latest 2026-11-28, rtc 1.7.4): the session cwd stayed in
# the shipped worktree and died with the reap — "Working directory no longer exists". The guard
# checks $CALLER_PWD AND every ancestor process's cwd, because the ship often runs as
# `cd <canonical> && rtc-ship.sh <wt>` in a BACKGROUND Bash, whose cd does not move the session
# shell: that shell's cwd is visible only on an ancestor, never in the script's own $PWD. With
# reaping off (--no-reap) there is no refusal. And after a real reap, a loud line names the
# removed worktree and the cd remedy, so the background route — which never trips the door —
# still tells the caller whose cwd died.
#
# Cases: own_cwd_inside_refused, ancestor_cwd_inside_refused, clean_caller_ships_and_reaps_with_loud_line,
#        no_reap_caller_inside_ships_and_keeps.
# Rig: tests/lib/rehearsal.sh (sourced; the same is/has/summary idiom as the sibling suites).
#
# Usage: bash tests/test_ship_caller_cwd.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_caller_cwd.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

run_ship() {  # run_ship <dir> <caller-cwd> [extra rtc-ship args...] — ship with the rig's stubs
  local d=$1 cwd=$2; shift 2
  mkdir -p "$d/logs"
  ( cd "$cwd" && CALLS="$d/calls" PATH="$d/bin:$PATH" RTC_SKIP_TESTS=1 \
      RTC_PLUGIN_CACHE="$d/cache" RTC_BACKUP_DIR="$TMP/bk" RTC_TAG_VISIBILITY_DELAY=0 \
      PUBLISHED_VERSION=0.2.0 RTC_SHIP_LOG_DIR="$d/logs" \
      bash "$ROOT/bin/rtc-ship.sh" "$d/wt" 0.2.0 'second' "$@" ) >"$d/out" 2>&1
  echo $?
}

echo "== a shell standing in the worktree is refused at the door: exit 2, nothing shipped =="
D="$TMP/c1"; rehearse "$D"
before_main=$(git -C "$D/origin.git" rev-parse refs/heads/main)
rc=$(run_ship "$D" "$D/wt")
is "own cwd inside the worktree exits 2" "2" "$rc"
has "  stderr names the worktree being reaped" "$(cat "$D/out")" "reaps $D/wt"
has "  stderr names the standing shell's cwd" "$(cat "$D/out")" "standing inside"
# tail match: $MAIN comes from git, which resolves macOS /var -> /private/var
has "  stderr gives the cd remedy with the canonical path" "$(cat "$D/out")" "/c1/main  as its own command"
# The refusal's only remedy is cd: suggesting --no-reap here made callers take a PERMANENT opt-out
# to dodge a transient cwd problem (2026-12-10: 4 worktrees + 8 branches survived their releases).
is "  stderr no longer suggests --no-reap" "0" "$(grep -c -- '--no-reap' "$D/out")"
is "  nor the env route to the same opt-out" "0" "$(grep -c 'RTC_SKIP_CLEANUP' "$D/out")"
has "  and says to run the ship again after the cd" "$(cat "$D/out")" "then run the ship again"
is "  origin got NO tag (nothing shipped)" "" "$(git -C "$D/origin.git" tag -l)"
is "  origin main is untouched" "$before_main" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"
is "  the worktree was NOT reaped" "yes" "$([ -d "$D/wt" ] && echo yes)"

echo "== the background route: own cwd clean, an ANCESTOR shell stands in the worktree =="
D="$TMP/c2"; rehearse "$D"; mkdir -p "$D/logs"
( cd "$D/wt" && ( cd "$D/main" && CALLS="$D/calls" PATH="$D/bin:$PATH" RTC_SKIP_TESTS=1 \
    RTC_PLUGIN_CACHE="$D/cache" RTC_BACKUP_DIR="$TMP/bk" RTC_TAG_VISIBILITY_DELAY=0 \
    PUBLISHED_VERSION=0.2.0 RTC_SHIP_LOG_DIR="$D/logs" \
    bash "$ROOT/bin/rtc-ship.sh" "$D/wt" 0.2.0 'second' ) ) >"$D/out" 2>&1
rc=$?
is "ancestor cwd inside the worktree (background route) exits 2" "2" "$rc"
has "  stderr names the ancestor's cwd" "$(cat "$D/out")" "standing inside"
is "  origin got NO tag" "" "$(git -C "$D/origin.git" tag -l)"

echo "== a caller outside the worktree ships: no false refusal, reap happens, loud line names it =="
D="$TMP/c3"; rehearse "$D"
rc=$(run_ship "$D" "$D/main")
is "a caller outside the worktree ships (exit 0)" "0" "$rc"
is "  the tag really exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"
is "  the worktree was reaped" "no" "$([ -d "$D/wt" ] && echo yes || echo no)"
has "  the output names the removed worktree" "$(cat "$D/out")" "$D/wt no longer exists"
# the post-reap orphan warning (v1.7.8's phase line, kept verbatim after the merge fold) names the
# orphaned cwd and the remedy
has "  with the orphan warning and cd remedy" "$(cat "$D/out")" "orphaned; cd elsewhere"

echo "== with --no-reap a caller inside the worktree is NOT refused, and the worktree is kept =="
D="$TMP/c4"; rehearse "$D"
rc=$(run_ship "$D" "$D/wt" --no-reap)
is "--no-reap disables the caller-cwd refusal (ship exits 0)" "0" "$rc"
is "  the tag really exists" "v0.2.0" "$(git -C "$D/origin.git" tag -l)"
is "  and the worktree is kept" "yes" "$([ -d "$D/wt" ] && echo yes)"

summary
