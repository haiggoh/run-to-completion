#!/usr/bin/env bash
# tests/test_door_kit_shim.sh — the consumer shim install/door-kit-shim.sh never execs itself or
# another plugin's shim (2026-12-13: four plugins' `exec door-kit` shims sat first on PATH and
# the rtc-ship door-kit gate re-exec'd one forever). Two shims (a new one and an old-style
# `exec door-kit` one) go first on PATH: the shim must reach the real tool; with ONLY shims on
# PATH it must exit non-zero within seconds, naming the cause.
#
# Usage: bash tests/test_door_kit_shim.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_door_kit_shim.sh: unknown argument $1" >&2; exit 2 ;;
esac
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
SHIM="$ROOT/install/door-kit-shim.sh"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/a" "$TMP/b" "$TMP/real" "$TMP/repo/bin"
cp "$SHIM" "$TMP/a/door-kit"; cp "$SHIM" "$TMP/repo/bin/door-kit"
# the pre-fix shim shape, verbatim in its last line: it re-execs the first door-kit on PATH
printf '%s\n' '#!/bin/sh' '# bin/door-kit — shim to the door-kit tool (old)' 'exec door-kit "$@"' > "$TMP/b/door-kit"
printf '%s\n' '#!/bin/sh' 'echo "REAL $*"' > "$TMP/real/door-kit"
chmod +x "$TMP"/a/door-kit "$TMP"/b/door-kit "$TMP"/real/door-kit "$TMP"/repo/bin/door-kit

# run <path> <args...> — the repo's bin/door-kit under PATH=<path>, capped at 10 s (a loop = 124)
run() {
  local p=$1; shift
  OUT=$(cd "$TMP/repo" && PATH="$p" timeout 10 bin/door-kit "$@" 2>&1); RC=$?
}
SYS=/usr/bin:/bin

echo "== two shims first on PATH: the shim reaches the real tool =="
run "$TMP/a:$TMP/b:$TMP/real:$SYS" check .
is "exit 0" "0" "$RC"
is "the real tool ran with the arguments" "REAL check ." "$OUT"

echo "== its own bin/ first on PATH is skipped too =="
run "$TMP/repo/bin:$TMP/b:$TMP/real:$SYS" --help
is "exit 0" "0" "$RC"
is "--help is forwarded to the real tool" "REAL --help" "$OUT"

echo "== only shims on PATH: fail loudly, fast, never loop =="
s=$(date +%s)
run "$TMP/repo/bin:$TMP/a:$TMP/b:$SYS" check .
e=$(date +%s)
is "exit 127 (not 124 = looped until the cap)" "127" "$RC"
has "the message says why" "$OUT" "no real door-kit on PATH"
if [ $((e - s)) -lt 5 ]; then ok "it failed in $((e - s)) s"; else bad "it failed fast" "< 5 s" "$((e - s)) s"; fi

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
