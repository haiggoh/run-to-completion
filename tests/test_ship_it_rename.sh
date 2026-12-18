#!/usr/bin/env bash
# tests/test_ship_it_rename.sh — the ship skill is ship-it (1.18.0): Claude Code's built-in /ship
# took the old name, so every live reference, the brand line, the trigger phrases and the
# SessionStart nudge must say ship-it, and no skills/ship/ may survive.
#
# Cases: A dirs, B name, C trigger phrases, D brand, E no live old name (+ planted positive), F nudge.
#
# Usage: bash tests/test_ship_it_rename.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_it_rename.sh: unknown argument $1" >&2; exit 2 ;;
esac
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
check() { if [ "$1" -eq 0 ]; then echo "  PASS: $2"; pass=$((pass+1)); else echo "  FAIL: $2"; fail=$((fail+1)); fi; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
SKS="$ROOT/skills/ship-it/SKILL.md $ROOT/portable/skills/ship-it/SKILL.md"

echo "== Case A: ship-it exists, ship is gone (source and portable) =="
for f in $SKS; do r=0; [ -f "$f" ] || r=1; check $r "exists: ${f#"$ROOT"/}"; done
for d in "$ROOT/skills/ship" "$ROOT/portable/skills/ship"; do r=0; [ ! -e "$d" ] || r=1; check $r "absent: ${d#"$ROOT"/}"; done

desc() {  # desc <SKILL.md> — the frontmatter description, or empty
  python3 - "$1" <<'PY' 2>/dev/null
import re, sys, yaml
t = open(sys.argv[1], encoding="utf-8").read()
m = re.match(r"^---\n(.*?)\n---\n", t, re.S)
meta = yaml.safe_load(m.group(1)) if m else {}
print(meta.get("name", ""), "\t", meta.get("description", ""), sep="")
PY
}

echo "== Case B: frontmatter name is ship-it =="
for f in $SKS; do r=0; [ "$(desc "$f" | cut -f1)" = "ship-it" ] || r=1; check $r "name: ship-it in ${f#"$ROOT"/}"; done

echo "== Case C: the description casts the plain-language net and names the built-in =="
D="$(desc "$ROOT/skills/ship-it/SKILL.md" | cut -f2-)"
for p in "ship it" "ship this release" "ship this branch" "ship loop" "shipping loop" "/ship-it" "built-in /ship"; do
  case "$D" in *"$p"*) r=0;; *) r=1;; esac; check $r "description has '$p'"
done

echo "== Case D: brand line =="
for f in $SKS; do r=0; grep -qF '"🏃🚢 ship-it:"' "$f" 2>/dev/null || r=1; check $r "brand line in ${f#"$ROOT"/}"; done

echo "== Case E: no live reference to the old name =="
PAT='(run-to-completion:ship([^-]|$)|(^|[^-a-zA-Z0-9_])/ship([^-a-z_]|$)|skills/ship/)'
printf 'run /ship now\n' > "$TMP/planted"
r=0; [ "$(grep -cE "$PAT" "$TMP/planted")" = "1" ] || r=1; check $r "planted positive: the pattern catches '/ship'"
# A line that names Claude Code's built-in /ship is the migration notice itself, not a stale reference.
hits="$(git -C "$ROOT" grep -nE "$PAT" -- . ':!CHANGELOG.md' ':!docs/superpowers' ':!docs/handoffs' ':!tests/test_ship_it_rename.sh' 2>&1 | grep -v 'built-in')"
r=0; [ -z "$hits" ] || { r=1; printf '%s\n' "$hits" | sed 's/^/      /' | head -20; }; check $r "no live /ship, run-to-completion:ship or skills/ship/"

echo "== Case F: the nudge tells users about the rename =="
N="$(bash "$ROOT/hooks/nudge.sh" | jq -r '.hookSpecificOutput.additionalContext')"
for p in "/ship-it" "built-in"; do case "$N" in *"$p"*) r=0;; *) r=1;; esac; check $r "nudge has '$p'"; done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
