#!/usr/bin/env bash
# tests/test_ship_mode_timing.sh — the ship skill's release-mode question is asked when the ship
# JOINS THE PLAN, not when its loop is about to run: during any wait before the launch (a peer
# session, CI, a review), batched with the other known human questions while the user is still
# there, and the cheap pre-flight gates run during that wait and again right before the real run.
# Measured 2026-12-08 (obs 0232): the question was asked at launch, after the user had left, and
# a ~6 h idle followed; overnight the hyperframes pin also drifted and attempt 1 died at pre-flight.
#
# Cases: host step 3 + portable step 3 each carry the timing clause, the wait clause and the
# pre-flight-during-the-wait clause.
#
# Usage: bash tests/test_ship_mode_timing.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_mode_timing.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "not found" ;; esac; }

for sk in "$ROOT/skills/ship-it/SKILL.md" "$ROOT/portable/skills/ship-it/SKILL.md"; do
  label=${sk#"$ROOT/"}
  echo "== $label: step 3 says WHEN the release-mode question is asked =="
  [ -f "$sk" ] || { bad "$label exists" "a file" "missing"; continue; }
  # clause-level pins inside step 3 only (a phrase anywhere else in the file proves nothing)
  step3=$(sed -n '/^3\. \*\*Which release mode/,/^4\. /p' "$sk")
  [ -n "$step3" ] || { bad "$label step 3 found" "a step 3 block" "empty extraction"; continue; }
  has "$label: asked when the ship joins the plan" "$step3" "when the ship joins the plan"
  has "$label: not when the loop is about to run" "$step3" "not when its loop is about to run"
  has "$label: asked during any wait, while the user is there" "$step3" "during that wait"
  has "$label: batched with the other known human questions" "$step3" "batched"
  has "$label: pre-flight gates run during the wait" "$step3" "--test-only"
  has "$label: and again right before the real run" "$step3" "right before the real run"
  has "$label: a changed target is asked again" "$step3" "ask again before the launch"
done

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
