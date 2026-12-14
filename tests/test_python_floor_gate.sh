#!/usr/bin/env bash
# requires: bash>=4 (door: bin/rtc-ship.sh)
# tests/test_python_floor_gate.sh — the python_floor / shell_floor gates in rtc-ship.sh.
# (The bash>=4 marker covers the PLANTED floor-negative controls below: the `declare -A`
# strings the gate must run under real bash 3.2 and turn RED. The file's own top level is
# 3.2-safe — the constructs live inside probe fixtures.)
#
# A repo declares the interpreter floor its suite must also pass on in rtc-ship.json
# ("python_floor": "3.9" / "shell_floor": "3.2", each with an optional <key>_test_cmd that
# defaults to test_cmd). The gate runs serially right after the tests gate, through gate_once,
# with a shim dir putting the floor interpreter first on PATH (python3/python or bash/sh).
# A declared floor with NO matching interpreter FAILS with a root-free install hint, never
# skips quietly; only RTC_PYTHON_FLOOR=0 / RTC_SHELL_FLOOR=0 skip, visibly. A SET but invalid
# RTC_PYTHON_FLOOR_BIN / RTC_SHELL_FLOOR_BIN (not executable, or a different major.minor)
# exits 2 naming the variable.
#
# Usage: bash tests/test_python_floor_gate.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_python_floor_gate.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }
lacks() { case "$2" in *"$3"*) bad "$1" "must NOT contain: $3" "$2" ;; *) ok "$1" ;; esac; }
neq0() { case "$2" in 0) bad "$1" "non-zero" "$2" ;; *) ok "$1 (rc $2)" ;; esac; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

mkrepo() {  # mkrepo <dir> [rtc-ship.json-content] — a stub repo whose tests (config) gate is "true"
  local d=$1 cfg=${2:-'{"tag_prefix":"v","test_cmd":"true"}'}
  mkdir -p "$d/.claude-plugin" "$d/tests" "$d/log"
  printf '{"name":"g","version":"0.1.0"}\n' > "$d/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## 0.1.0\n\nx\n' > "$d/CHANGELOG.md"
  printf 'log/\n' > "$d/.gitignore"
  printf '%s\n' "$cfg" > "$d/rtc-ship.json"
  ( cd "$d" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
}
gate() {  # gate <dir> [env...] — run --test-only under the scratch HOME; prints rc
  local d=$1; shift
  mkdir -p "$d/log"
  ( cd "$d" && env HOME="$d" GATES_LOG="$d/log" "$@" \
      bash "$ROOT/bin/rtc-ship.sh" --test-only "$d" >"$d/log/out" 2>&1; echo $? )
}
mkpystub() {  # mkpystub <path> <ver> — answers the version probe with <ver> and --rtc-stub-id
              # with a marker; hands every other call to the real python3
  local p=$1 v=$2 real
  real=$(command -v python3)
  cat > "$p" <<STUB
#!/bin/bash
# like Apple's /usr/bin/python3 trampoline: xcrun picks the tool from argv[0], so the NAME python fails
case "\$(basename "\$0")" in python) echo 'xcrun: error: unable to find utility "python"' >&2; exit 72 ;; esac
case "\${1:-}" in
  --rtc-stub-id) echo "STUB-$v"; exit 0 ;;
  -c) case "\$2" in *version_info*) echo "$v"; exit 0 ;; esac ;;
esac
exec "$real" "\$@"
STUB
  chmod +x "$p"
}
out() { cat "$1/log/out" 2>/dev/null; }

AMBIENT_PY3=$(command -v python3)
AMBIENT_BASH=$(command -v bash)
STUB39="$TMP/py39"; STUB312="$TMP/py312"
mkpystub "$STUB39" 3.9
mkpystub "$STUB312" 3.12

echo "== python floor gate =="
mkrepo "$TMP/off"
is "off when python_floor/shell_floor unset: rc 0" "0" "$(gate "$TMP/off")"
lacks "  no python floor line" "$(out "$TMP/off")" "python floor"
lacks "  no shell floor line" "$(out "$TMP/off")" "shell floor"

mkrepo "$TMP/pass" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9","python_floor_test_cmd":"exit 0"}'
is "floor cmd green: rc 0" "0" "$(gate "$TMP/pass" RTC_PYTHON_FLOOR_BIN="$STUB39")"
has "  phase line" "$(out "$TMP/pass")" "python floor (3.9): pass"

mkrepo "$TMP/fail" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9","python_floor_test_cmd":"exit 1"}'
neq0 "floor cmd red: rc != 0" "$(gate "$TMP/fail" RTC_PYTHON_FLOOR_BIN="$STUB39")"
has "  FAILED line" "$(out "$TMP/fail")" "✖ python floor (3.9) FAILED"

mkrepo "$TMP/miss" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9","python_floor_test_cmd":"exit 0"}'
# PATH stripped of uv and python3.9 (both live in the brew dir); the system-python seam points
# at a 3.12 stub — so no candidate can match 3.9 and the gate must FAIL, not skip.
neq0 "no floor interpreter: rc != 0" "$(gate "$TMP/miss" PATH=/usr/bin:/bin RTC_FLOOR_SYSTEM_PYTHON="$STUB312")"
has "  names the missing interpreter" "$(out "$TMP/miss")" "no interpreter found"
has "  root-free install hint" "$(out "$TMP/miss")" "uv python install 3.9"

mkrepo "$TMP/badovr" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9"}'
is "RTC_PYTHON_FLOOR_BIN nonexistent: exit 2" "2" "$(gate "$TMP/badovr" RTC_PYTHON_FLOOR_BIN=/nonexistent)"
has "  names the variable" "$(out "$TMP/badovr")" "RTC_PYTHON_FLOOR_BIN"

mkrepo "$TMP/wrongvr" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9"}'
is "BIN is a 3.12 stub: exit 2" "2" "$(gate "$TMP/wrongvr" RTC_PYTHON_FLOOR_BIN="$STUB312")"
has "  version mismatch message" "$(out "$TMP/wrongvr")" "is 3.12, python_floor is 3.9"

mkrepo "$TMP/shim" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9","python_floor_test_cmd":"bash tests/probe.sh"}'
cat > "$TMP/shim/tests/probe.sh" <<'PROBE'
#!/bin/bash
# readlink runs HERE, while the shim dir still exists (the gate removes it when it returns)
p=$(command -v python3)
{
  printf '%s\n' "$p"
  readlink "$p"
  printf '%s\n' "${RTC_FLOOR_PYTHON:-}"
  python3 --rtc-stub-id 2>&1
  python --rtc-stub-id 2>&1
} > "$GATES_LOG/probe.out"
exit 0
PROBE
is "path shim run: rc 0" "0" "$(gate "$TMP/shim" RTC_PYTHON_FLOOR_BIN="$STUB39")"
l1=$(sed -n 1p "$TMP/shim/log/probe.out" 2>/dev/null)
l2=$(sed -n 2p "$TMP/shim/log/probe.out" 2>/dev/null)
l3=$(sed -n 3p "$TMP/shim/log/probe.out" 2>/dev/null)
l4=$(sed -n 4p "$TMP/shim/log/probe.out" 2>/dev/null)
is "  RTC_FLOOR_PYTHON is the stub" "$STUB39" "$l3"
is "  python3 resolves to the stub through the shim" "$STUB39" "$l2"
if [ "$l1" != "$AMBIENT_PY3" ]; then ok "  command -v python3 left the ambient PATH ($l1)"; else bad "  command -v python3 left the ambient PATH" "different from $AMBIENT_PY3" "$l1"; fi
case ":$PATH:" in *":$(dirname "$l1" 2>/dev/null):"*) bad "  shim dir is not on the outer PATH" "not on PATH" "$(dirname "$l1" 2>/dev/null)" ;; *) ok "  shim dir is not on the outer PATH" ;; esac
is "  stub marker printed through the shim" "STUB-3.9" "$l4"
l5=$(sed -n 5p "$TMP/shim/log/probe.out" 2>/dev/null)
is "  the python NAME reaches the interpreter too (Apple xcrun trampoline)" "STUB-3.9" "$l5"

mkrepo "$TMP/skip" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9"}'
is "RTC_PYTHON_FLOOR=0: rc 0" "0" "$(gate "$TMP/skip" RTC_PYTHON_FLOOR=0)"
has "  SKIPPED line" "$(out "$TMP/skip")" "python floor: SKIPPED by RTC_PYTHON_FLOOR=0"

echo "== shell floor gate =="
mkrepo "$TMP/spass" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"exit 0"}'
is "shell floor cmd green: rc 0" "0" "$(gate "$TMP/spass")"
has "  phase line" "$(out "$TMP/spass")" "shell floor (bash 3.2): pass"

mkrepo "$TMP/sfail" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"exit 1"}'
neq0 "shell floor cmd red: rc != 0" "$(gate "$TMP/sfail")"
has "  FAILED line" "$(out "$TMP/sfail")" "✖ shell floor (bash 3.2) FAILED"

mkrepo "$TMP/sshims" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"bash tests/probe.sh"}'
cat > "$TMP/sshims/tests/probe.sh" <<'PROBE'
#!/bin/bash
# readlink runs HERE, while the shim dir still exists (the gate removes it when it returns)
p=$(command -v bash)
{
  printf '%s\n' "$p"
  readlink "$p"
  printf '%s\n' "${RTC_FLOOR_SHELL:-}"
} > "$GATES_LOG/probe.out"
exit 0
PROBE
is "shell path shim run: rc 0" "0" "$(gate "$TMP/sshims")"
s1=$(sed -n 1p "$TMP/sshims/log/probe.out" 2>/dev/null)
s2=$(sed -n 2p "$TMP/sshims/log/probe.out" 2>/dev/null)
s3=$(sed -n 3p "$TMP/sshims/log/probe.out" 2>/dev/null)
is "  RTC_FLOOR_SHELL is /bin/bash" "/bin/bash" "$s3"
is "  bash resolves to /bin/bash through the shim" "/bin/bash" "$s2"
if [ "$s1" != "$AMBIENT_BASH" ]; then ok "  command -v bash left the ambient PATH ($s1)"; else bad "  command -v bash left the ambient PATH" "different from $AMBIENT_BASH" "$s1"; fi
case ":$PATH:" in *":$(dirname "$s1" 2>/dev/null):"*) bad "  shim dir is not on the outer PATH" "not on PATH" "$(dirname "$s1" 2>/dev/null)" ;; *) ok "  shim dir is not on the outer PATH" ;; esac

# The gate must really run under /bin/bash 3.2, not the PATH bash (brew 5.3 here): declare -A
# is bash 4+ only, so it is RED under the floor and GREEN when the shim is broken (mutation).
b32=$(/bin/bash -c 'echo "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"' 2>/dev/null)
if [ "$b32" = "3.2" ]; then
  mkrepo "$TMP/real" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"bash -c \"declare -A x\""}'
  neq0 "declare -A under the REAL /bin/bash 3.2: gate RED" "$(gate "$TMP/real")"
  mkrepo "$TMP/realok" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"bash -c \"echo ok\""}'
  is "plain echo under the REAL /bin/bash 3.2: rc 0" "0" "$(gate "$TMP/realok")"
else
  echo "  skip shell_floor_gate_real_bash32: /bin/bash is '$b32', not 3.2 on this machine"
fi

mkrepo "$TMP/sskip" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2"}'
is "RTC_SHELL_FLOOR=0: rc 0" "0" "$(gate "$TMP/sskip" RTC_SHELL_FLOOR=0)"
has "  SKIPPED line" "$(out "$TMP/sskip")" "shell floor: SKIPPED by RTC_SHELL_FLOOR=0"

echo "== pytest repos + skip values (M2 QC 2026-12-08) =="
mkfakepytest() {  # mkfakepytest <repo> <rc> — the gate prefers $HOME/.local/bin/pytest; HOME=<repo>
  mkdir -p "$1/.local/bin"
  printf '#!/bin/sh\necho "pytest-main-ran"\n[ %s = 0 ] && echo "1 passed" || echo "1 failed"\nexit %s\n' "$2" "$2" > "$1/.local/bin/pytest"
  chmod +x "$1/.local/bin/pytest"
}
# A pytest repo (no test_cmd) has nothing to run on the floor unless it says what: an empty
# floor command is a config error naming the key, never a vacuous pass.
mkrepo "$TMP/pyempty" '{"tag_prefix":"v","python_floor":"3.9"}'
mkfakepytest "$TMP/pyempty" 0
is "pytest repo, no floor command: rc 2" "2" "$(gate "$TMP/pyempty" RTC_PYTHON_FLOOR_BIN="$STUB39")"
has "  names python_floor_test_cmd" "$(out "$TMP/pyempty")" "python_floor_test_cmd"
# The floor runs only after the main tests gate passed — for a pytest repo too.
mkrepo "$TMP/pyred" '{"tag_prefix":"v","python_floor":"3.9","python_floor_test_cmd":"exit 0"}'
mkfakepytest "$TMP/pyred" 1
neq0 "pytest repo, red main suite: rc != 0" "$(gate "$TMP/pyred" RTC_PYTHON_FLOOR_BIN="$STUB39")"
has "  the main pytest gate ran" "$(out "$TMP/pyred")" "pytest main FAILED"
lacks "  no floor gate after a red tests gate" "$(out "$TMP/pyred")" "python floor (3.9)"
mkrepo "$TMP/pygreen" '{"tag_prefix":"v","python_floor":"3.9","python_floor_test_cmd":"exit 0"}'
mkfakepytest "$TMP/pygreen" 0
is "pytest repo, green main suite: rc 0" "0" "$(gate "$TMP/pygreen" RTC_PYTHON_FLOOR_BIN="$STUB39")"
has "  floor gate ran after it" "$(out "$TMP/pygreen")" "python floor (3.9): pass"
# A SET but invalid skip value aborts naming the variable (Global Constraint 7).
mkrepo "$TMP/badskip" '{"tag_prefix":"v","test_cmd":"true","python_floor":"3.9"}'
is "RTC_PYTHON_FLOOR=maybe: rc 2" "2" "$(gate "$TMP/badskip" RTC_PYTHON_FLOOR=maybe)"
has "  names RTC_PYTHON_FLOOR" "$(out "$TMP/badskip")" "RTC_PYTHON_FLOOR must be 0"

echo "== final review (2026-12-08) =="
# 1: a skipped floor must never stamp the tree, or the skip outlives the run
mkrepo "$TMP/skipstamp" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"exit 1"}'
is "skipped red floor: rc 0" "0" "$(gate "$TMP/skipstamp" RTC_SHELL_FLOOR=0)"
has "  says it is not stamped" "$(out "$TMP/skipstamp")" "NOT stamped"
neq0 "next run without the skip: the red floor runs" "$(gate "$TMP/skipstamp")"
lacks "  not served from a stamp" "$(out "$TMP/skipstamp")" "already passed every gate"
# 2: floor CONFIG errors resolve at the door — before the suite or pre-flight launch
mkrepo "$TMP/door" '{"tag_prefix":"v","test_cmd":"touch \"$GATES_LOG/tc-ran\"","python_floor":"3.9"}'
mkdir -p "$TMP/door/.rtc"; printf '#!/bin/bash\nsleep 3; touch "$GATES_LOG/pf-ran"\n' > "$TMP/door/.rtc/pre-flight.sh"; chmod +x "$TMP/door/.rtc/pre-flight.sh"
is "RTC_PYTHON_FLOOR=maybe: rc 2" "2" "$(gate "$TMP/door" RTC_PYTHON_FLOOR=maybe)"
sleep 4
if [ -e "$TMP/door/log/tc-ran" ]; then bad "  the tests gate did not run" "no tc-ran" "tc-ran exists"; else ok "  the tests gate did not run"; fi
if [ -e "$TMP/door/log/pf-ran" ]; then bad "  no orphaned pre-flight" "no pf-ran" "pf-ran exists"; else ok "  no orphaned pre-flight"; fi
lacks "  pytest repo, no floor command: pytest never ran" "$(out "$TMP/pyempty")" "pytest main"
# 5: the shell floor command's OWN top level runs under the floor bash
if [ "$b32" = "3.2" ]; then
  mkrepo "$TMP/toplvl" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.2","shell_floor_test_cmd":"declare -A x"}'
  # declare -A ALONE: in a list the LAST statement's status wins, so "declare -A x; x[a]=1" exits 0 even on 3.2
  neq0 "top-level declare -A under the floor: gate RED" "$(gate "$TMP/toplvl")"
else
  echo "  skip shell_floor top-level check: /bin/bash is '$b32', not 3.2"
fi
# 6: a floor value is a "major.minor" STRING — a JSON number 3.10 would read as 3.1
mkrepo "$TMP/numfloor" '{"tag_prefix":"v","test_cmd":"true","python_floor":3.10}'
is "python_floor as a number: rc 2" "2" "$(gate "$TMP/numfloor")"
has "  names the key" "$(out "$TMP/numfloor")" "python_floor"
mkrepo "$TMP/badfloor" '{"tag_prefix":"v","test_cmd":"true","shell_floor":"3.x"}'
is "shell_floor '3.x': rc 2" "2" "$(gate "$TMP/badfloor")"

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
