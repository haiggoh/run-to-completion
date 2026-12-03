#!/usr/bin/env bash
# tests/test_ship_skill_watcher.sh — the ship skill launches every background ship TOGETHER with
# the vendored log watcher in the same response: watch-until --file-regex on a fresh per-run log
# with the pinned regex '(?m)✖|^EXIT:', plus the TaskStop rule for a detected ✖. The portable
# copy must reference scripts/watch-until, never bin/watch-until.
#
# Cases: host_skill_has_watcher_launch, portable_skill_uses_scripts_path.
#
# Usage: bash tests/test_ship_skill_watcher.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_skill_watcher.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
SK="$ROOT/skills/ship/SKILL.md"
PSK="$ROOT/portable/skills/ship/SKILL.md"

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "not found" ;; esac; }
lacks() { case "$2" in *"$3"*) bad "$1" "must NOT contain: $3" "found" ;; *) ok "$1" ;; esac; }

echo "== the ship skill arms the watcher with every background ship =="
sk=$(cat "$SK")
has "the ship is launched with run_in_background" "$sk" "run_in_background"
has "the watcher uses the vendored watch-until with --file-regex" "$sk" '${CLAUDE_PLUGIN_ROOT}/bin/watch-until --file-regex'
has "the pinned regex is literal" "$sk" "'(?m)✖|^EXIT:'"
has "the watcher launches in the same response as the ship" "$sk" "same response"
has "a detected ✖ has a TaskStop rule" "$sk" "TaskStop"
has "the ship log gets an EXIT: line for the watcher to match" "$sk" 'EXIT:$?'

echo "== the portable copy rewrites the watcher path to scripts/ =="
psk=$(cat "$PSK" 2>/dev/null || :)
has "portable skill references scripts/watch-until" "$psk" 'scripts/watch-until'
lacks "portable skill has no bin/watch-until left" "$psk" 'bin/watch-until'

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
