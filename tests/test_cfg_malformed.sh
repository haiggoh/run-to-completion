#!/usr/bin/env bash
# tests/test_cfg_malformed.sh — a MALFORMED rtc-ship.json is a config error, never "no config".
#
# Waypoint rtc-ship-unparseable-rtc-ship (M1 QC of 1.11.0): every reader swallowed a parse error
# as {} so a typo'd rtc-ship.json shipped on built-in defaults (release_mode full-ship …). A
# MISSING file stays legal ({}); unparseable JSON or a non-object exits 2 naming the file, on
# every route that reads the config (--test-only, --which-config, --policy-missing).
#
# Usage: bash tests/test_cfg_malformed.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_cfg_malformed.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

mkrepo() {  # mkrepo <dir> <rtc-ship.json content | ABSENT>
  local d=$1 cfg=$2
  mkdir -p "$d/.claude-plugin" "$d/log"
  printf '{"name":"g","version":"0.1.0"}\n' > "$d/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## 0.1.0\n\nx\n' > "$d/CHANGELOG.md"
  printf 'log/\n' > "$d/.gitignore"
  [ "$cfg" = ABSENT ] || printf '%s\n' "$cfg" > "$d/rtc-ship.json"
  ( cd "$d" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
}
run() {  # run <dir> <args...> — rtc-ship.sh from inside <dir> under the scratch HOME; prints rc
  local d=$1; shift
  ( cd "$d" && env HOME="$d" GATES_LOG="$d/log" bash "$ROOT/bin/rtc-ship.sh" "$@" >"$d/log/out" 2>&1; echo $? )
}
out() { cat "$1/log/out" 2>/dev/null; }

for shape in 'broken:{"tag_prefix":"v", "test_cmd":"true"' 'array:["tag_prefix"]'; do
  name=${shape%%:*}; cfg=${shape#*:}
  echo "== $name rtc-ship.json =="
  mkrepo "$TMP/$name" "$cfg"
  is "--test-only: rc 2" "2" "$(run "$TMP/$name" --test-only "$TMP/$name")"
  has "  names the file" "$(out "$TMP/$name")" "rtc-ship.json"
  is "--which-config: rc 2" "2" "$(run "$TMP/$name" --which-config)"
  has "  names the file" "$(out "$TMP/$name")" "rtc-ship.json"
  is "--policy-missing: rc 2" "2" "$(run "$TMP/$name" --policy-missing)"
  has "  names the file" "$(out "$TMP/$name")" "rtc-ship.json"
done

echo "== missing rtc-ship.json stays legal =="
mkrepo "$TMP/absent" ABSENT
is "--policy-missing: rc 0" "0" "$(run "$TMP/absent" --policy-missing)"
has "  lists release_mode" "$(out "$TMP/absent")" "release_mode"

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
