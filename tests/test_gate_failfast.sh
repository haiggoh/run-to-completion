#!/usr/bin/env bash
# tests/test_gate_failfast.sh — fail-fast (1.8.0): the first FINAL gate failure cancels the gates
# still running and ends the run, in BOTH directions — a failing foreground suite cancels the
# background pre-flight, and a pre-flight that fails while the suite runs ends the suite. A stall
# keeps its one retry; RTC_FAIL_FAST=0 / rtc-ship.json "fail_fast": false run every gate; a SET but
# invalid value exits 2 before any gate launches.
#
# Cases: config_fail_cancels_preflight, preflight_fail_ends_foreground, optout_runs_every_gate,
#   config_key_optout, invalid_value_refused, stall_keeps_its_retry, stall_and_failure_together,
#   baseline_still_runs.
# Rig: tests/lib/stall_rig.sh (sourced; each gate runs --test-only under an owned guard).
#
# Usage: bash tests/test_gate_failfast.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_gate_failfast.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/stall_rig.sh"

TMP=$(mktemp -d)
stall_rig_init "$TMP"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset RTC_STALL_SECONDS RTC_STALL_POLL RTC_STALL_KILL_GRACE RTC_BASELINE RTC_FAIL_FAST
export STALL_RIG_GUARD_SECONDS=${STALL_RIG_GUARD_SECONDS:-90}
CANCEL="✖ fail-fast: cancelled"

preflight() {  # preflight <dir> <body> — write an executable .rtc/pre-flight.sh and commit it
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$1/.rtc/pre-flight.sh"
  chmod +x "$1/.rtc/pre-flight.sh"
  ( cd "$1" && git add -A && git -c user.email=t@t -c user.name=t commit -qm pf )
}
gone() {  # gone <label> <pidfile> — the pid the stub recorded must no longer be alive (no orphan)
  local p; p=$(cat "$2" 2>/dev/null || :)
  if [ -z "$p" ]; then bad "$1" "a pid in $2" "no pidfile (the stub never ran)"
  elif kill -0 "$p" 2>/dev/null; then bad "$1" "pid $p gone" "still alive"; kill -KILL "$p" 2>/dev/null
  else ok "$1"; fi
}
timed_gate() {  # timed_gate <dir> [env…] — stall_gate plus ELAPSED (whole seconds)
  local t0=$SECONDS; stall_gate "$@"; ELAPSED=$((SECONDS - t0))
}

mkbaserepo() {  # mkbaserepo <dir> — a scratch repo with a bare origin: origin/master's test_cmd
                # fails t::b, the topic branch fails t::a and carries a sleeping pre-flight
                # (shape copied from tests/test_gate_baseline.sh so this suite is self-contained)
  local d=$1 bare="$1/bare.git"
  git init -q --bare "$bare"
  mkdir -p "$d/w/.claude-plugin" "$d/w/tests" "$d/w/.rtc" "$d/w/home/.local/bin"
  printf '{"name":"g","version":"0.1.0"}\n' > "$d/w/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## 0.1.0\n\nx\n' > "$d/w/CHANGELOG.md"
  printf 'log/\n' > "$d/w/.gitignore"
  printf '{"tag_prefix":"v","test_cmd":"echo FAILED t::b; exit 1"}\n' > "$d/w/rtc-ship.json"
  ( cd "$d/w" && git init -q && git add -A \
      && git -c user.email=t@t -c user.name=t commit -qm base \
      && git remote add origin "$bare" && git push -q origin HEAD:master \
      && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master \
      && git checkout -qb topic \
      && printf '%s\n' '{"tag_prefix":"v","test_cmd":"for i in $(seq 1 250); do [ -f \"$GATES_LOG/pf.pid\" ] && break; sleep 0.2; done; echo FAILED t::a; exit 1"}' > rtc-ship.json \
      && printf '#!/usr/bin/env bash\necho $$ > "$GATES_LOG/pf.pid"; exec sleep 300\n' > .rtc/pre-flight.sh \
      && chmod +x .rtc/pre-flight.sh \
      && git add -A && git -c user.email=t@t -c user.name=t commit -qm topic )
}

stub_pytest() {  # stub_pytest <dir> <body> — the default pytest gate runs $HOME/.local/bin/pytest
                # under the scratch HOME (same shape as tests/test_gate_supervision.sh)
  cat > "$1/home/.local/bin/pytest" <<STUB
#!/usr/bin/env bash
$2
STUB
  chmod +x "$1/home/.local/bin/pytest"
}

echo "== config_fail_cancels_preflight: a failing suite cancels the running pre-flight =="
# The tests gate waits for the pre-flight's pidfile before failing, so the cancel always
# lands on a STARTED stub. A bare `exit 1` races the stub's scheduling under load: the
# cancel arrives before the stub ran, and `gone` then reads "no pidfile" — a scheduler
# race, not an orphan (flaked the 1.8.5 ship gate 2026-12-05 at load ~26; deterministic RED
# with a delayed stub and the old test_cmd).
mkrepo "$TMP/a" '{"tag_prefix":"v","test_cmd":"for i in $(seq 1 250); do [ -f \"$GATES_LOG/pf.pid\" ] && break; sleep 0.2; done; exit 1"}'
preflight "$TMP/a" 'echo $$ > "$GATES_LOG/pf.pid"; exec sleep 300'
timed_gate "$TMP/a" RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/a/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run fails (rc $RIG_RC)"; else bad "the run fails" "rc != 0" "$RIG_RC"; fi
if [ "$ELAPSED" -lt 60 ]; then ok "it ends fast (${ELAPSED}s < 60s)"; else bad "it ends fast" "< 60s" "${ELAPSED}s"; fi
# 60 s, not 20/30: the bound times the WHOLE stall_gate run (version gate + door included); under
# the ship's own 12-way parallel gate that overhead alone measured 17-40 s (2026-12-03; the same
# load flaked test_gate_supervision.sh's 30 s bound — its 1.4.2 lesson). Without fail-fast the run
# hangs to the 90 s rig guard, so 60 s still goes RED on the old code and on every mutation.
has "the cancel line names both gates" "$out" "$CANCEL pre-flight gates after tests (config) failed"
gone "the pre-flight process is gone" "$TMP/a/log/pf.pid"

echo "== preflight_fail_ends_foreground: a pre-flight failure ends the long suite =="
mkrepo "$TMP/b" '{"tag_prefix":"v","test_cmd":"echo $$ > \"$GATES_LOG/t.pid\"; exec sleep 300"}'
preflight "$TMP/b" 'exit 3'
timed_gate "$TMP/b" RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/b/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run fails (rc $RIG_RC)"; else bad "the run fails" "rc != 0" "$RIG_RC"; fi
if [ "$ELAPSED" -lt 60 ]; then ok "it ends fast (${ELAPSED}s < 60s)"; else bad "it ends fast" "< 60s" "${ELAPSED}s"; fi
# 60 s, not 20/30: the bound times the WHOLE stall_gate run (version gate + door included); under
# the ship's own 12-way parallel gate that overhead alone measured 17-40 s (2026-12-03; the same
# load flaked test_gate_supervision.sh's 30 s bound — its 1.4.2 lesson). Without fail-fast the run
# hangs to the 90 s rig guard, so 60 s still goes RED on the old code and on every mutation.
has "the cancel line names the suite" "$out" "$CANCEL tests (config) after pre-flight gates failed"
has "the pre-flight failure is reported" "$out" "✖ pre-flight gates FAILED"
gone "the suite process is gone" "$TMP/b/log/t.pid"

echo "== optout_runs_every_gate: RTC_FAIL_FAST=0 lets the pre-flight finish =="
mkrepo "$TMP/c" '{"tag_prefix":"v","test_cmd":"exit 1"}'
preflight "$TMP/c" 'sleep 3; echo pf-done'
timed_gate "$TMP/c" RTC_FAIL_FAST=0 RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/c/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run still fails on the config gate (rc $RIG_RC)"; else bad "the run still fails on the config gate" "rc != 0" "$RIG_RC"; fi
has "the pre-flight ran to completion" "$out" "pre-flight gates: pass"
lacks "no fail-fast cancel line" "$out" "$CANCEL"

echo "== config_key_optout: rtc-ship.json \"fail_fast\": false runs every gate =="
mkrepo "$TMP/d" '{"tag_prefix":"v","test_cmd":"exit 1","fail_fast":false}'
preflight "$TMP/d" 'sleep 3; echo pf-done'
timed_gate "$TMP/d" RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/d/log/out")
has "the pre-flight ran to completion" "$out" "pre-flight gates: pass"
lacks "no fail-fast cancel line" "$out" "$CANCEL"

echo "== invalid_value_refused: RTC_FAIL_FAST=maybe is a config error before any gate =="
mkrepo "$TMP/e" '{"tag_prefix":"v","test_cmd":"echo should-not-run; exit 1"}'
timed_gate "$TMP/e" RTC_FAIL_FAST=maybe
out=$(cat "$TMP/e/log/out")
is "rc is the config-error 2" "2" "$RIG_RC"
has "the error names RTC_FAIL_FAST" "$out" "RTC_FAIL_FAST"
lacks "no gate launched" "$out" "tests (config)"

echo "== stall_keeps_its_retry: fail-fast does not pre-empt the stall retry =="
mkrepo "$TMP/f" '{"tag_prefix":"v","test_cmd":"exit 0"}'
preflight "$TMP/f" 'if [ ! -f "$GATES_LOG/pf.marker" ]; then touch "$GATES_LOG/pf.marker"; exec sleep 300; fi; exit 0'
timed_gate "$TMP/f" RTC_STALL_SECONDS=3 RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/f/log/out")
is "the run passes" "0" "$RIG_RC"
has "the stall was retried once" "$out" "STALLED — retrying once"
has "the retry passed" "$out" "pre-flight gates: pass (after one recovered stall)"
lacks "no fail-fast cancel line" "$out" "$CANCEL"

echo "== stall_and_failure_together: the failure ends the run; no half-written .stall =="
mkrepo "$TMP/g" '{"tag_prefix":"v","test_cmd":"exit 1"}'
preflight "$TMP/g" 'exec sleep 300'
timed_gate "$TMP/g" RTC_STALL_SECONDS=3 RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/g/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run fails (rc $RIG_RC)"; else bad "the run fails" "rc != 0" "$RIG_RC"; fi
has "the cancel line is printed" "$out" "$CANCEL pre-flight gates after tests (config) failed"
n=0
for f in "$TMP/g/log/"*.stall; do
  [ -f "$f" ] || continue
  n=$((n + 1))
  if awk 'END{exit !(NR>0)}' "$f"; then ok "$f is a complete diagnosis"; else bad "$f is a complete diagnosis" "non-empty file" "empty"; fi
done
ok "checked $n stall diagnosis file(s) under log/"

echo "== baseline_still_runs: RTC_BASELINE=1 still diagnoses after a fail-fast cancel =="
mkbaserepo "$TMP/h"
stall_gate "$TMP/h/w" RTC_BASELINE=1 RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/h/w/log/out")
is "the gate still fails (baseline is diagnosis only)" "1" "$RIG_RC"
has "the cancel line is printed" "$out" "$CANCEL pre-flight gates after tests (config) failed"
has "the baseline diagnosis still runs" "$out" "branch-only:"
gone "the pre-flight process is gone" "$TMP/h/w/log/pf.pid"

echo "== no_tests_ran_names_the_failed_gate: the cancel line and baseline get a real label (QC 1) =="
mkrepo "$TMP/i" '{"tag_prefix":"v"}'
stub_pytest "$TMP/i" 'echo "no tests ran in 0.01s"'
preflight "$TMP/i" 'echo $$ > "$GATES_LOG/pf.pid"; exec sleep 300'
timed_gate "$TMP/i" RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/i/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run fails (rc $RIG_RC)"; else bad "the run fails" "rc != 0" "$RIG_RC"; fi
has "the cancel line names the failed gate" "$out" "$CANCEL pre-flight gates after pytest main failed"
gone "the pre-flight process is gone" "$TMP/i/log/pf.pid"

echo "== finished_gate_not_mislabeled: a gate that already passed is never called cancelled (QC 2) =="
# the suite exits instantly, the pre-flight fails at t>=10s wall: while the suite was watched the
# sibling was always still alive, so no cancel line may name it. (Equal short sleeps flaked under
# the ship's 12-way parallel load — the foreground could still be alive at the sibling's death,
# which is a CORRECT cancel; the same-poll zombie race is closed by the ps state check in
# watch_gate and cannot be driven deterministically from here.)
mkrepo "$TMP/j" '{"tag_prefix":"v","test_cmd":"exit 0"}'
preflight "$TMP/j" 'sleep 10; exit 3'
timed_gate "$TMP/j" RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/j/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run fails on the pre-flight (rc $RIG_RC)"; else bad "the run fails on the pre-flight" "rc != 0" "$RIG_RC"; fi
has "the pre-flight failure is reported" "$out" "✖ pre-flight gates FAILED"
lacks "the passed suite is NOT called cancelled" "$out" "cancelled tests (config) after pre-flight gates failed"

echo "== optout_preflight_fail_runs_suite_to_end: RTC_FAIL_FAST=0 never cancels a running suite (QC3-1) =="
# long suite + instantly-failing pre-flight + fail-fast OFF: the suite must run to completion.
# With the sibling armed regardless of FF the suite is kill_treed at the first poll (~2s) and
# never prints "pass" — this case went RED against that bug.
mkrepo "$TMP/k" '{"tag_prefix":"v","test_cmd":"echo $$ > \"$GATES_LOG/t.pid\"; sleep 20; exit 0"}'
preflight "$TMP/k" 'exit 3'
timed_gate "$TMP/k" RTC_FAIL_FAST=0 RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1
out=$(cat "$TMP/k/log/out")
if [ "$RIG_RC" != 0 ]; then ok "the run still fails on the pre-flight (rc $RIG_RC)"; else bad "the run still fails on the pre-flight" "rc != 0" "$RIG_RC"; fi
has "the suite ran to completion (not cancelled)" "$out" "tests (config): pass"
has "the pre-flight failure is reported" "$out" "✖ pre-flight gates FAILED"
lacks "no cancel line with fail-fast OFF" "$out" "$CANCEL"
if [ "$ELAPSED" -ge 15 ]; then ok "the suite was not killed early (${ELAPSED}s >= 15s)"; else bad "the suite was not killed early" ">= 15s" "${ELAPSED}s"; fi

rig_summary
