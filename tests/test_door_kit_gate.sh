#!/usr/bin/env bash
# tests/test_door_kit_gate.sh — the vendored door-kit drift gate: when a repo carries
# lib/door/door-kit.json, rtc-ship runs `bin/door-kit check .` as a gate (--test-only and ship),
# after the suite gates pass; a repo without door-kit.json gets NO gate (opt-in per repo).
# A failed check is an ordinary gate failure: non-zero exit, "✖ door-kit check FAILED".
#
# Cases: gate runs when door-kit.json exists (pass + fail), gate skipped without it.
#
# Usage: bash tests/test_door_kit_gate.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_door_kit_gate.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }
lacks() { case "$2" in *"$3"*) bad "$1" "must NOT contain: $3" "found" ;; *) ok "$1" ;; esac; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

mkrepo() {  # mkrepo <dir> <with-door-kit.json: yes|no>
  local d=$1 dk=$2
  mkdir -p "$d/.claude-plugin" "$d/tests" "$d/bin" "$d/home/.local/bin" "$d/log"
  printf '{"name":"g","version":"0.1.0"}\n' > "$d/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## 0.1.0\n\nx\n' > "$d/CHANGELOG.md"
  printf 'log/\n' > "$d/.gitignore"
  printf '{"tag_prefix":"v"}\n' > "$d/rtc-ship.json"
  cat > "$d/home/.local/bin/pytest" <<'STUB'
#!/usr/bin/env bash
echo "1 passed in 0.01s"
STUB
  chmod +x "$d/home/.local/bin/pytest"
  cat > "$d/bin/door-kit" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GATES_LOG/door-kit.argv"
exit "${DOOR_KIT_RC:-0}"
STUB
  chmod +x "$d/bin/door-kit"
  if [ "$dk" = yes ]; then mkdir -p "$d/lib/door"; printf '{"source":"run-to-completion","sha256":{}}\n' > "$d/lib/door/door-kit.json"; fi
  ( cd "$d" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
}
gate() {  # gate <dir> [DOOR_KIT_RC] — run --test-only under the scratch HOME; prints rc
  local d=$1 drc=${2:-0}
  ( cd "$d" && env HOME="$d/home" GATES_LOG="$d/log" DOOR_KIT_RC="$drc" \
      bash "$ROOT/bin/rtc-ship.sh" --test-only "$d" >"$d/log/out" 2>&1; echo $? )
}

echo "== door-kit.json present, check passes: the gate runs =="
mkrepo "$TMP/dk-pass" yes
is "rc 0" "0" "$(gate "$TMP/dk-pass" 0)"
has "phase line printed" "$(cat "$TMP/dk-pass/log/out")" "door-kit check: pass"
is "door-kit was invoked with 'check .'" "check ." "$(cat "$TMP/dk-pass/log/door-kit.argv" 2>/dev/null || echo MISSING)"

echo "== door-kit.json present, check FAILS: ordinary gate failure =="
mkrepo "$TMP/dk-fail" yes
rc=$(gate "$TMP/dk-fail" 1)
if [ "$rc" != 0 ]; then ok "non-zero rc on failed check (got $rc)"; else bad "non-zero rc on failed check" "!=0" "$rc"; fi
has "failure phase line" "$(cat "$TMP/dk-fail/log/out")" "door-kit check FAILED"

echo "== no door-kit.json: no gate (control) =="
mkrepo "$TMP/dk-absent" no
is "rc 0" "0" "$(gate "$TMP/dk-absent" 0)"
lacks "no door-kit phase line" "$(cat "$TMP/dk-absent/log/out")" "door-kit check"
if [ ! -f "$TMP/dk-absent/log/door-kit.argv" ]; then ok "door-kit never invoked"; else bad "door-kit never invoked" "no argv file" "present"; fi

echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
