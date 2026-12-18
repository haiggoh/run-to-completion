#!/usr/bin/env bash
# Skill-text pins for obs 0208/0241: the ship skill shows the CHANGELOG diff after
# --bump-versions; ship-config carries the whole-job-list fan-out recipe + planted-failure check.
# Usage: bash tests/test_ship_skill_rules_0208_0241.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "unknown argument $1" >&2; exit 2 ;;
esac
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; }
chk() { if grep -qF "$2" "$1"; then ok "$3"; else bad "$3"; fi; }

SHIP="$ROOT/skills/ship-it/SKILL.md"
CFG="$ROOT/skills/ship-config/SKILL.md"

chk "$SHIP" "git diff CHANGELOG.md" "0208: ship skill shows the CHANGELOG diff after --bump-versions"
chk "$SHIP" "populated" "0208: ship skill names the populated-[Unreleased] failure"
chk "$CFG" "{ echo 'pytest tests/test_a.py'; echo 'pytest tests/test_b.py'; } | parallel" "0241: whole-job-list grouping recipe"
chk "$CFG" "planted-failure check" "0241: planted-failure check on test_cmd changes"
chk "$CFG" "exactly 1 when the repo has more than one" "0241: gate fails on 1-of-N result lines"

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
