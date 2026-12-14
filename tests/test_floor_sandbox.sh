#!/bin/bash
# requires: bash>=4 (door: bin/rtc-ship.sh)
# tests/test_floor_sandbox.sh — bin/floor-sandbox.sh, the portable floor-lab harness: runs a
# step list (or ONE --probe command) at the base floor (fresh HOME, curated PATH, stdin=/dev/null,
# DEVELOPER_DIR=/nonexistent on macOS / inside the floor VM on linux) and prints one verdict line
# for --probe: WORKS|REASON|SILENT|CRASH <exit> <first stderr line>.
#
# No VM, no network: limactl, dseditgroup and the sandbox runner are stubbed via overrides.
#
# Cases: help_clean, unknown_flag, bad_profile, missing_steps, invalid_overrides_named,
# admin_refused_exit2, steps_exit0_and_exit1, linux_vm_missing_exit2, linux_vm_present_stub,
# lab_copy_wipe_vm_home_relative (exact logged lines), steps_dir_repoint_exact +
# adhoc_steps_keep_host, runner_override_used, probe_verdicts, assoc_control_red_under_bash32.
#
# Usage: bash tests/test_floor_sandbox.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_floor_sandbox.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
SB="$ROOT/bin/floor-sandbox.sh"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }
has_line() { if grep -qxF "$3" "$2"; then ok "$1"; else bad "$1" "exact line: $3" "$(cat "$2")"; fi; }

mkdir -p "$TMP/bin"
printf '#!/bin/sh\necho "NOT a member of admin"\nexit 1\n' > "$TMP/bin/dseditgroup-ok"
printf '#!/bin/sh\nexit 0\n'                              > "$TMP/bin/dseditgroup-admin"
printf '#!/bin/sh\nexit 1\n'                              > "$TMP/bin/limactl-missing"
cat > "$TMP/bin/limactl-present" <<'EOF'
#!/bin/sh
if [ "$1" = "copy" ]; then printf '%s\n' "$*" >> "${STUB_COPY_LOG:-/dev/null}"; exit 0; fi
if [ "$1" = "shell" ]; then shift 2; [ "${1:-}" = "--" ] && shift
  printf '%s\n' "$*" >> "${STUB_SHELL_LOG:-/dev/null}"
  if [ "${1:-}" = "id" ]; then printf '%s\n' "${STUB_VM_USER:-floor}"; exit 0; fi
  # never exec a real rm from the stub; only the exact lab wipe is accepted
  if [ "${1:-}" = "rm" ]; then
    case " $* " in *" rm -rf ${STUB_VM_HOME:-/home/floor}/lab "*) exit 0 ;; *) echo "stub: refusing rm:$*" >&2; exit 9 ;; esac
  fi
  case "${1:-}" in env|bash|sh|true) exec "$@" ;; *) echo "stub: refusing to exec: $*" >&2; exit 9 ;; esac
fi
exit 0
EOF
cat > "$TMP/bin/runner-stub" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" > "$SANDBOX_MARKER"
exec env -i HOME="$SANDBOX_HOME" PATH="$SANDBOX_PATH" STEPS_DIR="$SANDBOX_STEPS_DIR" \
  bash -o pipefail -c "$1"
EOF
chmod +x "$TMP/bin/"*
printf '# steps\n# a comment\necho step-one-ok\n' > "$TMP/steps-ok.txt"
mkdir -p "$TMP/lab/steps"
# shellcheck disable=SC2016  # single quotes intentional: %%s must stay literal for the fixture
printf '# steps\nprintf "STEPS_DIR=%%s\\n" "$STEPS_DIR"\n' > "$TMP/lab/steps/steps.txt"
printf '# steps\ntrue\nexit 3\n'                  > "$TMP/steps-fail.txt"
printf '#!/bin/bash\nprintf "Traceback (most recent call last):\\n  File \\"x\\", line 1\\nModuleNotFoundError: No module named foo\\n" >&2\nexit 1\n' > "$TMP/crash-traceback.sh"
chmod +x "$TMP/crash-traceback.sh"

# test-safe defaults: scratch workdir + a dseditgroup stub that says "not an admin"
export FLOOR_SANDBOX_WORKDIR="$TMP/wd"
export FLOOR_SANDBOX_DSEDITGROUP="$TMP/bin/dseditgroup-ok"
sb() { "$SB" "$@"; }   # pre-function VAR=val prefixes are restored after the call (bash default mode)

echo "== argument surface =="
out=$("$SB" --help 2>"$TMP/e"); rc=$?
is "--help exits 0" 0 "$rc"
has "--help documents --probe" "$out" "--probe"
has "--help documents the env overrides" "$out" "FLOOR_SANDBOX_VM_NAME"
if [ ! -e "$TMP/wd" ]; then ok "--help has no side effects (no workdir created)"; else bad "--help has no side effects" "no $TMP/wd" "created"; fi
"$SB" --bogus >/dev/null 2>"$TMP/e"; rc=$?
is "unknown flag exits 2" 2 "$rc"
has "unknown flag prints usage on stderr" "$(cat "$TMP/e")" "unknown option"
"$SB" zzz "$TMP/steps-ok.txt" >/dev/null 2>&1; is "bad profile exits 2" 2 "$?"
"$SB" macos "$TMP/no-such-steps.txt" >/dev/null 2>"$TMP/e"; is "missing step list exits 2" 2 "$?"

echo "== SET-but-invalid overrides exit 2 naming the variable =="
FLOOR_SANDBOX_LAB_DIR="$TMP/no-such-dir" sb macos "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "invalid FLOOR_SANDBOX_LAB_DIR exits 2" 2 "$?"; has "names FLOOR_SANDBOX_LAB_DIR" "$(cat "$TMP/e")" "FLOOR_SANDBOX_LAB_DIR"
FLOOR_SANDBOX_RUNNER="$TMP/no-such-runner" sb macos "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "invalid FLOOR_SANDBOX_RUNNER exits 2" 2 "$?"; has "names FLOOR_SANDBOX_RUNNER" "$(cat "$TMP/e")" "FLOOR_SANDBOX_RUNNER"
FLOOR_SANDBOX_DSEDITGROUP="$TMP/no-such" sb macos "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "invalid FLOOR_SANDBOX_DSEDITGROUP exits 2" 2 "$?"; has "names FLOOR_SANDBOX_DSEDITGROUP" "$(cat "$TMP/e")" "FLOOR_SANDBOX_DSEDITGROUP"
FLOOR_SANDBOX_LIMACTL="$TMP/no-such" sb linux "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "invalid FLOOR_SANDBOX_LIMACTL exits 2" 2 "$?"; has "names FLOOR_SANDBOX_LIMACTL" "$(cat "$TMP/e")" "FLOOR_SANDBOX_LIMACTL"
FLOOR_SANDBOX_FLOOR_BIN="$TMP/steps-ok.txt" sb linux "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "FLOOR_SANDBOX_FLOOR_BIN set to a file exits 2" 2 "$?"; has "names FLOOR_SANDBOX_FLOOR_BIN" "$(cat "$TMP/e")" "FLOOR_SANDBOX_FLOOR_BIN"
FLOOR_SANDBOX_VM_NAME="" sb linux "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "empty FLOOR_SANDBOX_VM_NAME exits 2" 2 "$?"; has "names FLOOR_SANDBOX_VM_NAME" "$(cat "$TMP/e")" "FLOOR_SANDBOX_VM_NAME"
echo "== macOS profile: admin refusal, step exit codes =="
FLOOR_SANDBOX_DSEDITGROUP="$TMP/bin/dseditgroup-admin" sb macos "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "admin member refused with exit 2" 2 "$?"; has "refusal names admin" "$(cat "$TMP/e")" "admin"
rm -rf "$TMP/wd"
out=$(sb macos "$TMP/steps-ok.txt" 2>"$TMP/e"); rc=$?
is "all-green step list exits 0" 0 "$rc"
has "summary records the step exit" "$(cat "$TMP/wd/summary.txt")" "EXIT: 0"
rm -rf "$TMP/wd"
out=$(sb macos "$TMP/steps-fail.txt" 2>"$TMP/e"); rc=$?
is "a failed step exits 1" 1 "$rc"
has "summary records the failing exit" "$(cat "$TMP/wd/summary.txt")" "EXIT: 3"

echo "== linux profile: VM check via stubbed limactl =="
rm -rf "$TMP/wd"
FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-missing" sb linux "$TMP/steps-ok.txt" >/dev/null 2>"$TMP/e"
is "missing VM exits 2" 2 "$?"
has "missing VM names the create route" "$(cat "$TMP/e")" "limactl create"
mkdir -p "$TMP/floor-bin" "$TMP/vmhome"
export STUB_VM_HOME="$TMP/vmhome"   # the stub allows only the exact wipe of $STUB_VM_HOME/lab
for t in bash echo cat env; do
  if [ -x "/bin/$t" ]; then ln -sf "/bin/$t" "$TMP/floor-bin/$t"
  else ln -sf "/usr/bin/$t" "$TMP/floor-bin/$t"; fi
done
rm -rf "$TMP/wd"
out=$(FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-present" FLOOR_SANDBOX_FLOOR_BIN="$TMP/floor-bin" \
  FLOOR_SANDBOX_VM_HOME="$TMP/vmhome" sb linux "$TMP/steps-ok.txt" 2>"$TMP/e"); rc=$?
is "linux steps green through stubbed limactl exit 0" 0 "$rc"
has "step output captured in the run dir" "$(cat "$TMP/wd"/step-01.out 2>/dev/null)" "step-one-ok"

rm -rf "$TMP/wd"
out=$(STUB_VM_USER=bra0002h FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-present" FLOOR_SANDBOX_FLOOR_BIN="$TMP/floor-bin" \
  FLOOR_SANDBOX_VM_HOME="$TMP/vmhome" sb linux "$TMP/steps-ok.txt" 2>"$TMP/e"); rc=$?
is "VM shell user mismatch exits 2" 2 "$rc"
has "mismatch names the actual user" "$(cat "$TMP/e")" "shells as 'bra0002h'"
has "mismatch names the override" "$(cat "$TMP/e")" "FLOOR_SANDBOX_VM_USER"
rm -rf "$TMP/wd"
out=$(STUB_VM_USER=floor FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-present" FLOOR_SANDBOX_FLOOR_BIN="$TMP/floor-bin" \
  FLOOR_SANDBOX_VM_HOME="$TMP/vmhome" sb linux "$TMP/steps-ok.txt" 2>"$TMP/e"); rc=$?
is "matching VM user passes the gate" 0 "$rc"
has "floor.yaml pins the VM ssh user" "$(cat "$(dirname "$SB")/../lab/floor.yaml")" "name: floor"
rm -rf "$TMP/wd"; : > "$TMP/copy.log"; : > "$TMP/shell.log"
out=$(STUB_VM_USER=floor STUB_VM_HOME="$TMP/vmhome" STUB_COPY_LOG="$TMP/copy.log" STUB_SHELL_LOG="$TMP/shell.log" FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-present" FLOOR_SANDBOX_FLOOR_BIN="$TMP/floor-bin" \
  FLOOR_SANDBOX_LAB_DIR="$TMP/lab" FLOOR_SANDBOX_VM_HOME="$TMP/vmhome" sb linux "$TMP/lab/steps/steps.txt" 2>"$TMP/e"); rc=$?
is "linux run green with the lab copied in" 0 "$rc"
is "copy destination is the VM home PARENT — exact line (limactl copy nests lab inside an existing dest)" "copy $TMP/lab floor:$TMP/vmhome/" "$(cat "$TMP/copy.log")"
has_line "old lab wiped before the copy — exact wipe line (no lab/lab nesting on reruns)" "$TMP/shell.log" "rm -rf $TMP/vmhome/lab"
is "STEPS_DIR repointed to the exact in-VM steps dir (not a prefix)" "STEPS_DIR=$TMP/vmhome/lab/steps" "$(cat "$TMP/wd"/step-01.out 2>/dev/null)"

rm -rf "$TMP/wd"; : > "$TMP/copy.log"; : > "$TMP/shell.log"
# shellcheck disable=SC2016  # single quotes intentional: %%s must stay literal for the fixture
printf '# steps\nprintf "STEPS_DIR=%%s\\n" "$STEPS_DIR"\n' > "$TMP/adhoc-steps.txt"
out=$(STUB_VM_USER=floor STUB_COPY_LOG="$TMP/copy.log" STUB_SHELL_LOG="$TMP/shell.log" FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-present" FLOOR_SANDBOX_FLOOR_BIN="$TMP/floor-bin" \
  FLOOR_SANDBOX_LAB_DIR="$TMP/lab" FLOOR_SANDBOX_VM_HOME="$TMP/vmhome" sb linux "$TMP/adhoc-steps.txt" 2>"$TMP/e"); rc=$?
is "ad-hoc steps file outside the lab dir still exits 0" 0 "$rc"
is "ad-hoc steps file keeps its HOST STEPS_DIR (no repoint)" "STEPS_DIR=$(cd "$TMP" && pwd)" "$(cat "$TMP/wd"/step-01.out 2>/dev/null)"

rm -rf "$TMP/wd"; : > "$TMP/copy.log"; : > "$TMP/shell.log"
out=$(STUB_VM_USER=floor STUB_VM_HOME=/home/other STUB_COPY_LOG="$TMP/copy.log" STUB_SHELL_LOG="$TMP/shell.log" FLOOR_SANDBOX_LIMACTL="$TMP/bin/limactl-present" FLOOR_SANDBOX_FLOOR_BIN="$TMP/floor-bin" \
  sb linux --vm-home /home/other "$TMP/steps-ok.txt" 2>"$TMP/e"); rc=$?
is "linux run green with --vm-home /home/other" 0 "$rc"
is "copy targets the override home parent — exact line" "copy $ROOT/bin/../lab floor:/home/other/" "$(cat "$TMP/copy.log")"
has_line "wipe follows VM_HOME, not a hardcoded /home/floor — exact line" "$TMP/shell.log" "rm -rf /home/other/lab"
STUB_VM_HOME=/home/other "$TMP/bin/limactl-present" shell floor -- rm -rf /home/other 2>"$TMP/e"; rc=$?
is "stub refuses an rm that is not the exact lab wipe" 9 "$rc"
has "refusal names the refused command" "$(cat "$TMP/e")" "refusing rm"

echo "== runner override replaces the built-in executor =="
rm -rf "$TMP/wd"; export SANDBOX_MARKER="$TMP/marker"
out=$(FLOOR_SANDBOX_RUNNER="$TMP/bin/runner-stub" sb macos "$TMP/steps-ok.txt" 2>"$TMP/e"); rc=$?
is "runner-driven step list exits 0" 0 "$rc"
is "the runner was actually invoked with the step line" "echo step-one-ok" "$(cat "$TMP/marker" 2>/dev/null)"

echo "== --probe verdict classification (planted cases) =="
probe() { out=$(sb macos "$TMP/steps-ok.txt" --probe "$1" 2>"$TMP/e"); prc=$?; }
pfields() { word=$(printf '%s\n' "$out" | awk '{print $1}'); vrc=$(printf '%s\n' "$out" | awk '{print $2}'); verr=$(printf '%s\n' "$out" | cut -d' ' -f3-); }
probe 'echo hello-floor'; pfields
is "exit 0 + stdout -> WORKS" WORKS "$word"; is "probe WORKS exits 0" 0 "$prc"
probe 'echo "needs uv: curl -LsSf https://astral.sh/uv/install.sh | sh" >&2; exit 1'; pfields
is "stderr naming dep + install cmd -> REASON" REASON "$word"; is "probe REASON exits 1" 1 "$prc"
has "REASON line carries the first stderr line" "$verr" "needs uv: curl -LsSf"
probe 'exit 0'; pfields
is "exit 0 + empty stdout -> SILENT" SILENT "$word"; is "probe SILENT exits 1" 1 "$prc"
probe 'exit 7'; pfields
is "non-zero + no message -> SILENT" SILENT "$word"; is "verdict line carries exit 7" 7 "$vrc"
probe 'bash '"$TMP"'/crash-traceback.sh'; pfields
is "python-style traceback -> CRASH" CRASH "$word"
probe 'declare -A m'; pfields
is "bash 3.2 declare -A (catch-all) -> CRASH" CRASH "$word"; has "CRASH line carries bash's error" "$verr" "invalid option"
probe 'bash '"$TMP"'/no-such-internal.sh'; pfields
is "command/file not found for an internal file -> CRASH" CRASH "$word"

echo "== controls: assoc.sh RED under /bin/bash 3.2 (skip visibly otherwise) =="
if /bin/bash -c 'declare -A m' 2>/dev/null; then
  echo "  skip /bin/bash is bash 4+ here ($(/bin/bash --version | head -1))"
else
  probe 'bash '"$ROOT"'/lab/controls/assoc.sh'; pfields
  is "assoc.sh under floor bash -> CRASH" CRASH "$word"; has "assoc error line" "$verr" "invalid option"
  probe 'bash '"$ROOT"'/lab/controls/plain.sh'; pfields
  is "plain.sh under floor bash -> WORKS" WORKS "$word"
fi

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
