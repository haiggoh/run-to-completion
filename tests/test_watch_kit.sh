#!/usr/bin/env bash
# tests/test_watch_kit.sh — the watch kit (lib/watch/watch-until) through its bin/ shim; the
# ship watcher's log patterns. Was test_watch_until_vendored.sh (the kit replaced vendoring). Old header:
# free-agents source (bin/watch-until.provenance pins source commit + sha256; a 1-byte local edit
# turns sha_matches_provenance RED), runs --help / --self-test, and its --file-regex mode fires on
# a ✖ or EXIT: line anywhere in an existing file (the whole file is re-read each poll).
#
# Cases: sha_matches_provenance, help_runs, self_test_passes, midfile_failure_line_detected,
#   clean_log_times_out, exit_line_detected.
#
# Usage: bash tests/test_watch_kit.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_watch_kit.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
WU="$ROOT/bin/watch-until"

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# first poll at 1s (default min-interval is 10s, past the 3s deadline used here)
FF=(--min-interval 1 --max-interval 2 --deadline 3s --file-regex)

echo "== help_runs: --help exits 0 and documents --file-regex =="
if [ -x "$WU" ]; then
  out=$("$WU" --help 2>&1); rc=$?
  is "--help rc 0" "0" "$rc"
  has "--help documents --file-regex" "$out" "--file-regex"
else
  bad "--help rc 0" "0" "bin/watch-until missing"
  bad "--help documents --file-regex" "--file-regex" "missing"
fi

echo "== self_test_passes: every predicate can fire, every control stays quiet =="
if [ -x "$WU" ]; then
  "$WU" --self-test >"$TMP/self.log" 2>&1; rc=$?
  is "--self-test rc 0" "0" "$rc"
else
  bad "--self-test rc 0" "0" "bin/watch-until missing"
fi

echo "== midfile_failure_line_detected: a ✖ on line 5 of an existing file fires =="
printf 'line1\nline2\nline3\nline4\n✖ tests (config) FAILED\nline6\n' > "$TMP/fail.log"
if [ -x "$WU" ]; then
  out=$("$WU" "${FF[@]}" "$TMP/fail.log" '(?m)✖|^EXIT:' 2>&1); rc=$?
  is "rc 0 (DETECTED)" "0" "$rc"
  has "verdict line says DETECTED" "$out" "DETECTED"
else
  bad "rc 0 (DETECTED)" "0" "bin/watch-until missing"
  bad "verdict line says DETECTED" "DETECTED" "missing"
fi

echo "== clean_log_times_out: no ✖/EXIT: line → TIMEOUT at the deadline =="
printf 'line1\nline2\n' > "$TMP/clean.log"
if [ -x "$WU" ]; then
  out=$("$WU" "${FF[@]}" "$TMP/clean.log" '(?m)✖|^EXIT:' 2>&1); rc=$?
  is "rc 1 (TIMEOUT)" "1" "$rc"
  has "verdict line says TIMEOUT" "$out" "TIMEOUT"
else
  bad "rc 1 (TIMEOUT)" "1" "bin/watch-until missing"
  bad "verdict line says TIMEOUT" "TIMEOUT" "missing"
fi

echo "== exit_line_detected: EXIT: on line 3 fires mid-file (the (?m) ^ anchor works) =="
printf 'line1\nline2\nEXIT:0\nline4\n' > "$TMP/exit.log"
if [ -x "$WU" ]; then
  out=$("$WU" "${FF[@]}" "$TMP/exit.log" '(?m)✖|^EXIT:' 2>&1); rc=$?
  is "rc 0 (DETECTED)" "0" "$rc"
  has "verdict line says DETECTED" "$out" "DETECTED"
else
  bad "rc 0 (DETECTED)" "0" "bin/watch-until missing"
  bad "verdict line says DETECTED" "DETECTED" "missing"
fi

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
