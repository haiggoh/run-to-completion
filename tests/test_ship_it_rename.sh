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

# fm <SKILL.md> <key> — a single-line frontmatter value, YAML single quotes undone. Plain sed, no
# PyYAML: a python3 without it (e.g. /usr/bin/python3) once made an EMPTY read look like wrong content.
fm() { sed -n '2,/^---$/p' "$1" | sed -n "s/^$2: //p" | head -1 | sed "s/^'\(.*\)'\$/\1/; s/''/'/g"; }

echo "== Case B: frontmatter name is ship-it =="
for f in $SKS; do r=0; [ "$(fm "$f" name)" = "ship-it" ] || r=1; check $r "name: ship-it in ${f#"$ROOT"/}"; done

echo "== Case C: the description casts the plain-language net and names the built-in =="
D="$(fm "$ROOT/skills/ship-it/SKILL.md" description)"
r=0; [ "${#D}" -ge 80 ] || r=1; check $r "description was read (${#D} chars; an empty read is a failure, never a pass)"
for p in "/ship-it" "ship it" "ship this" "ship this release" "ship this branch" "ship this worktree" "run the ship loop" \
         "shipping loop" "cut a release" "push the branch to dev" "back up this branch" "built-in /ship" "rtc-ship.json"; do
  case "$D" in *"$p"*) r=0;; *) r=1;; esac; check $r "description has '$p'"
done

echo "== Case D: brand line =="
for f in $SKS; do r=0; grep -qF '"🏃🚢 ship-it:"' "$f" 2>/dev/null || r=1; check $r "brand line in ${f#"$ROOT"/}"; done

echo "== Case E: no live reference to the old name =="
PAT='(run-to-completion:ship([^-]|$)|(^|[^-a-zA-Z0-9_])/ship([^-a-z_]|$)|skills/ship/)'
printf 'run /ship now\n' > "$TMP/planted"
r=0; [ "$(grep -cE "$PAT" "$TMP/planted")" = "1" ] || r=1; check $r "planted positive: the pattern catches '/ship'"
# The migration notice must name /ship; only the four exact notice wordings are exempt (final
# review 2026-12-18: a line-level 'built-in /ship' filter hid a stale ref sharing the notice's
# line, so the exact substrings are stripped and the pattern re-matched instead).
# shellcheck disable=SC2016  # the backticks in the exemptions are literal
hits="$(git -C "$ROOT" grep -nE "$PAT" -- . ':!CHANGELOG.md' ':!docs/superpowers' ':!docs/handoffs' ':!tests/test_ship_it_rename.sh' 2>&1 \
  | sed -e 's#`/ship` is now `/ship-it`##g' \
         -e 's#a built-in `/ship` (push a PR, review it, watch it)##g' \
         -e 's#/ship is now Claude Code.s built-in PR command##g' \
         -e 's#built-in /ship (that one pushes a PR, reviews it and watches it)##g' \
  | grep -E "$PAT" || true)"
r=0; [ -z "$hits" ] || { r=1; printf '%s\n' "$hits" | sed 's/^/      /' | head -20; }; check $r "no live /ship, run-to-completion:ship or skills/ship/"
# The skill named bare in backticks, no slash (final review 2026-12-18: README's ship-config row said
# "use `ship`" and slipped past the slash pattern above).
# shellcheck disable=SC2016  # literal backticks
bare="$(git -C "$ROOT" grep -nF '`ship`' -- . ':!CHANGELOG.md' ':!docs/superpowers' ':!docs/handoffs' ':!tests/test_ship_it_rename.sh' 2>&1)"
r=0; [ -z "$bare" ] || { r=1; printf '%s\n' "$bare" | cut -c1-160 | sed 's/^/      /' | head -20; }; check $r "no live \`ship\` (bare, in backticks)"

echo "== Case F: the nudge tells users about the rename =="
N="$(bash "$ROOT/hooks/nudge.sh" | jq -r '.hookSpecificOutput.additionalContext')"
for p in "ship loop is /ship-it" "/ship is now Claude Code's built-in PR command"; do case "$N" in *"$p"*) r=0;; *) r=1;; esac; check $r "nudge has '$p'"; done

echo "== Case G: the README carries the rename notice =="
RM="$(cat "$ROOT/README.md")"
for p in "Renamed in 1.18.0: \`/ship\` is now \`/ship-it\`." "\`/ship-config\` is unchanged"; do
  case "$RM" in *"$p"*) r=0;; *) r=1;; esac; check $r "README has '$p'"
done

echo "== Case H: the 1.18.0 CHANGELOG entry leads with the migration notice =="
E="$(awk '/^## \[1\.18\.0\]/{on=1;next} /^## \[/{if(on)exit} on' "$ROOT/CHANGELOG.md")"
for p in "\`/ship\` is now \`/ship-it\`" "\`/ship-config\` is unchanged"; do
  case "$E" in *"$p"*) r=0;; *) r=1;; esac; check $r "CHANGELOG 1.18.0 has '$p'"
done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
