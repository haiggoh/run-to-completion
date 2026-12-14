#!/usr/bin/env bash
# tests/test_gate_suite_count_and_derived_0241_0190.sh — obs 0241: the test gate prints how many
# suites it executed and FAILS on zero result lines, or on exactly 1 when the repo has >1
# tests/test_* file (a pipe bound to its last segment once ran 1 of 14 for weeks, exit 0).
# obs 0190: a stale derived artefact (scripts/build-portable.py --check) fails the FAST version
# door, not only the full suite.
# Usage: bash tests/test_gate_suite_count_and_derived_0241_0190.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_gate_suite_count_and_derived_0241_0190.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }
verdict() { if [ "$2" -ne 0 ]; then echo fail; else echo pass; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

mkrepo() {  # mkrepo <dir> <test_cmd or ''> <n-test-files> <portable-check-rc|skip>
  local d=$1 cmd=$2 n=$3 prc=$4 i
  mkdir -p "$d/.claude-plugin" "$d/tests" "$d/scripts" "$d/home" "$d/log"
  printf '{"name":"g","version":"0.1.0"}\n' > "$d/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## 0.1.0\n\nx\n' > "$d/CHANGELOG.md"
  printf 'log/\n' > "$d/.gitignore"
  if [ -n "$cmd" ]; then
    printf '{"tag_prefix":"v","test_cmd":%s}\n' \
      "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$cmd")" > "$d/rtc-ship.json"
  else
    printf '{"tag_prefix":"v"}\n' > "$d/rtc-ship.json"
  fi
  for i in $(seq 1 "$n"); do : > "$d/tests/test_$i.py"; done
  if [ "$prc" != skip ]; then
    printf '#!/usr/bin/env python3\nimport sys\nsys.exit(%s if "--check" in sys.argv else 0)\n' "$prc" \
      > "$d/scripts/build-portable.py"
    chmod +x "$d/scripts/build-portable.py"
  fi
  ( cd "$d" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
}
gate()  { local d=$1; ( cd "$d" && env HOME="$d/home" bash "$ROOT/bin/rtc-ship.sh" --test-only "$d" >"$d/log/out" 2>&1; echo $? ); }
vgate() { local d=$1; ( cd "$d" && env HOME="$d/home" bash "$ROOT/bin/rtc-ship.sh" --versions-only "$d" >"$d/log/vout" 2>&1; echo $? ); }

echo "== obs 0241: executed-suite count is part of the gate verdict =="
mkrepo "$TMP/g-zero" '{ echo job1; echo job2; echo job3; } | cat' 3 0
rc=$(gate "$TMP/g-zero")
is "zero result lines for 3 suite files FAILS" "fail" "$(verdict "$rc" "$rc")"
has "  and the failure names the count" "$(cat "$TMP/g-zero/log/out")" "only 0 recognisable result line(s) for 3 suite file(s)"

mkrepo "$TMP/g-one" 'printf "ALL PASS\n"' 3 0
rc=$(gate "$TMP/g-one")
is "exactly 1 result line for 3 suite files FAILS" "fail" "$(verdict "$rc" "$rc")"
has "  and the failure names 1-of-3" "$(cat "$TMP/g-one/log/out")" "only 1 recognisable result line(s) for 3 suite file(s)"

mkrepo "$TMP/g-good" 'printf "ALL PASS\nALL PASS\nALL PASS\n"' 3 0
rc=$(gate "$TMP/g-good")
is "3 result lines for 3 suite files passes" "pass" "$(verdict "$rc" "$rc")"
has "  and the pass line prints the count" "$(cat "$TMP/g-good/log/out")" "3 result line(s), 3 suite file(s)"

mkrepo "$TMP/g-single" 'printf "ALL PASS\n"' 1 0
rc=$(gate "$TMP/g-single")
is "1 result line for 1 suite file passes" "pass" "$(verdict "$rc" "$rc")"

# 2026-12-12 (watch-your-step 0.17.1, joyia-keyswitch 0.4.2): ONE pytest run over many
# tests/test_*.py files prints ONE summary — it accounts for every .py file, not one suite.
mkrepo "$TMP/g-pytest" 'printf "....\n549 passed in 79.21s (0:01:19)\n"' 3 0
rc=$(gate "$TMP/g-pytest")
is "one pytest summary for 3 .py suite files passes" "pass" "$(verdict "$rc" "$rc")"

mkrepo "$TMP/g-mixed" 'printf "versions agree\n12 passed, 1 skipped in 2.01s\n"' 3 0
: > "$TMP/g-mixed/tests/test_version.sh"
( cd "$TMP/g-mixed" && git add -A && git -c user.email=t@t -c user.name=t commit -qm sh )
rc=$(gate "$TMP/g-mixed")
is "pytest summary + a .sh suite with no result line passes (wys shape)" "pass" "$(verdict "$rc" "$rc")"

mkrepo "$TMP/g-pyfail" 'printf "1 failed, 548 passed in 80.00s\n"; exit 1' 3 0
rc=$(gate "$TMP/g-pyfail")
is "a failing pytest summary still fails" "fail" "$(verdict "$rc" "$rc")"

# 2026-12-14 (obs 0241 follow-up): node --test prints its OWN summary vocabulary
# (`ℹ tests/pass/fail`, never "passed/failed") — a GREEN node suite must not read as
# "0 recognisable result lines" and fail the gate.
mkrepo "$TMP/g-node" 'printf "✔ a\n✔ b\nℹ tests 2\nℹ pass 2\nℹ fail 0\n"' 2 0
for i in 1 2; do : > "$TMP/g-node/tests/test_$i.mjs"; done
( cd "$TMP/g-node" && git add -A && git -c user.email=t@t -c user.name=t commit -qm mjs )
rc=$(gate "$TMP/g-node")
is "node --test summary over 4 suite files (2 .mjs) passes" "pass" "$(verdict "$rc" "$rc")"

mkrepo "$TMP/g-node0" 'printf "✔ a\n✔ b\n"' 2 0
for i in 1 2; do : > "$TMP/g-node0/tests/test_$i.mjs"; done
( cd "$TMP/g-node0" && git add -A && git -c user.email=t@t -c user.name=t commit -qm mjs )
rc=$(gate "$TMP/g-node0")
is "node output with NO summary vocabulary still FAILS (the guard can fire)" "fail" "$(verdict "$rc" "$rc")"
has "  and the failure names 0 result lines" "$(cat "$TMP/g-node0/log/out")" "only 0 recognisable result line(s)"

echo "== obs 0190: stale derived artefact fails the FAST version door =="
mkrepo "$TMP/d-stale" '' 1 1
rc=$(vgate "$TMP/d-stale")
is "portable --check failing => --versions-only FAILS" "fail" "$(verdict "$rc" "$rc")"
has "  and the refusal names the regen command" "$(cat "$TMP/d-stale/log/vout")" "python3 scripts/build-portable.py"

mkrepo "$TMP/d-fresh" '' 1 0
rc=$(vgate "$TMP/d-fresh")
is "fresh portable => --versions-only passes" "pass" "$(verdict "$rc" "$rc")"

mkrepo "$TMP/d-none" '' 1 skip
rc=$(vgate "$TMP/d-none")
is "no build-portable.py => door unchanged" "pass" "$(verdict "$rc" "$rc")"

echo "== obs 0208 wired into the real version gate: populated [Unreleased] fails --versions-only =="
mkrepo "$TMP/v-unrel" '' 1 0
printf '# Changelog\n\n## [Unreleased]\n\n- real notes written here\n\n## 0.1.0\n\nx\n' > "$TMP/v-unrel/CHANGELOG.md"
( cd "$TMP/v-unrel" && git add -A && git -c user.email=t@t -c user.name=t commit -qm unrel )
rc=$(vgate "$TMP/v-unrel")
is "populated [Unreleased] above top => --versions-only FAILS" "fail" "$(verdict "$rc" "$rc")"
has "  and the refusal names the Unreleased section" "$(cat "$TMP/v-unrel/log/vout")" "Unreleased"

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
