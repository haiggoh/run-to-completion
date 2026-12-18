#!/usr/bin/env bash
# tests/test_ship_skill_watcher.sh — the ship skill launches every background ship TOGETHER with
# the vendored log watcher in the same response: watch-until --file-regex on a fresh per-run log
# with the pinned regex '(?m)✖|^EXIT:', plus a SILENCE watcher (--file-regex '^EXIT:' --stall 10,
# behaviourally exercised below against quiet/STALL/DETECTED logs), plus the TaskStop rule for
# a detected ✖. The portable copy must reference scripts/watch-until, never bin/watch-until.
#
# Cases: host_skill_has_watcher_launch, portable_skill_uses_scripts_path,
# launch_line_propagates_real_exit (literal asserts + a behavioural run with a stub rtc-ship.sh).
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
SK="$ROOT/skills/ship-it/SKILL.md"
PSK="$ROOT/portable/skills/ship-it/SKILL.md"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "not found" ;; esac; }
lacks() { case "$2" in *"$3"*) bad "$1" "must NOT contain: $3" "found" ;; *) ok "$1" ;; esac; }

echo "== the ship skill arms the watcher with every background ship =="
sk=$(cat "$SK")
has "the ship is launched with run_in_background" "$sk" "run_in_background"
has "the watcher uses the vendored watch-until with --file-regex" "$sk" '${CLAUDE_PLUGIN_ROOT}/bin/watch-until --file-regex'
has "the pinned regex is literal" "$sk" "'(?m)✖|^EXIT:'"
has "the watcher launches in the same response as the ship" "$sk" "same response"
has "a detected ✖ has a TaskStop rule" "$sk" "TaskStop"
has 'the ship log gets an EXIT:$rc line for the watcher to match' "$sk" 'echo "EXIT:$rc" >> "$L"'

# clause-level pins inside step 4 only (a phrase anywhere else in the file proves nothing)
step4=$(sed -n '/^4\. \*\*Run it/,/^5\. /p' "$SK")
has "step 4 keeps the cd-first as its own foreground call" "$step4" "own foreground call"
# shellcheck disable=SC2154  # $rc/$L here are a literal pattern matched inside SKILL.md, not uses
has 'step 4 captures rc, appends EXIT:$rc, then exits with it' "$step4" 'rc=$?; echo "EXIT:$rc" >> "$L"; exit $rc'
has "step 4 watcher line pins the 90m deadline" "$step4" "--deadline 90m"
has "step 4 confirms nothing was published via git ls-remote" "$step4" "git ls-remote"
has "step 4 TaskStops the ship only if it is still running" "$step4" 'TaskStop` the ship only if it is still running'
has "step 4 keeps the do-not-retry-blindy rule" "$step4" "do not retry blindly"
has "step 4 relaunches ship AND watcher together" "$step4" "relaunch ship AND watcher"
has "step 4 arms a SILENCE watcher too (a hang prints no ✖)" "$step4" "SILENCE watcher"
has "the silence watcher watches the log with --stall 10" "$step4" "'^EXIT:' --stall 10"
lacks "step 4 no longer uses the --cmd find -mmin stopgap" "$step4" '-mmin'

echo "== the documented silence watcher: quiet on a fresh log, STALL on a silent one, DETECTED on EXIT: =="
# (the engine clock is monotonic, so --stall measures watcher uptime with the file unchanged;
#  0.02m = 1.2s makes the STALL verdict observable in a fast test)
WU="$ROOT/lib/watch/watch-until"
L="$TMP/silence.log"
echo running > "$L"
python3 "$WU" --file-regex "$L" '^EXIT:' --stall 10 --deadline 1 --min-interval 0.1 >/dev/null 2>&1
is "a fresh log without EXIT: times out quiet (exit 1)" 1 "$?"
python3 "$WU" --file-regex "$L" '^EXIT:' --stall 0.02 --deadline 3 --min-interval 0.1 >/dev/null 2>&1
is "a log silent for the stall window fires STALL (exit 4)" 4 "$?"
echo "EXIT:0" >> "$L"
python3 "$WU" --file-regex "$L" '^EXIT:' --stall 10 --deadline 2 >/dev/null 2>&1
is "a log with EXIT: fires DETECTED (exit 0)" 0 "$?"

echo "== the documented launch line propagates the ship's real exit (stub rtc-ship.sh exits 3) =="
line=$(printf '%s\n' "$step4" | grep 'rtc-ship\.sh' | grep '> "\$L"' | head -1 | sed 's/^[[:space:]]*//; s/^`//; s/`$//')
has "step 4's launch line is extractable" "$line" 'rtc-ship.sh'
rig="$TMP/rig"; mkdir -p "$rig/bin"
printf '#!/bin/bash\nexit 3\n' > "$rig/bin/rtc-ship.sh"; chmod +x "$rig/bin/rtc-ship.sh"
line=$(printf '%s\n' "$line" | sed -e "s|<worktree-dir>|$rig|g" -e 's|<version>|0.0.0|g' -e 's|"<title>"|"stub title"|g')
( cd "$rig" && L="$rig/ship.log" /bin/bash -c "$line" )
is "the launch line's own exit is the stub ship's 3" 3 "$?"
is "the log ends EXIT:3" "EXIT:3" "$(tail -n 1 "$rig/ship.log" 2>/dev/null)"

echo "== the portable copy rewrites the watcher path to scripts/ =="
psk=$(cat "$PSK" 2>/dev/null || :)
has "portable skill references scripts/watch-until" "$psk" 'scripts/watch-until'
lacks "portable skill has no bin/watch-until left" "$psk" 'bin/watch-until'

echo "== no machine-specific paths in shipped files =="
# CHANGELOG.md is excluded on purpose: historical entries document old defaults.
hits=$(grep -r -l --exclude-dir=__pycache__ -e 'ClaudeWorkspace' -e 'plugins/cache' "$ROOT/skills" "$ROOT/portable/skills" "$ROOT/lib/watch" "$ROOT/README.md" 2>/dev/null)
if [ -z "$hits" ]; then ok "no ~/ClaudeWorkspace or plugin-cache path in shipped files"; else bad "no machine-specific paths in shipped files" "none" "$hits"; fi

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
