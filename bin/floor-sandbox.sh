#!/bin/bash
# floor-sandbox.sh — run an installer step-list (or ONE --probe command) inside a restricted
# "floor" environment: fresh HOME, curated PATH, stdin=/dev/null, DEVELOPER_DIR=/nonexistent
# (macOS profile) or inside the floor VM (linux profile). Lab harness for the dependency-floor
# rollout — see README "Floor lab". Portable: no checkout paths; VM name, lab dir and tool
# binaries come from flags/env (a SET-but-invalid override exits 2 naming the variable).
# bash 3.2 compatible on purpose: no declare -A, no ${var,,}, no mapfile, no coproc.
set -u

VERSION="1.1.0"   # ported from the 2026-12-07 floor lab's 1.0.0: portable overrides, --probe, exit 0/1/2

usage() {
  cat <<'EOF'
floor-sandbox.sh — run an installer step-list inside a restricted "floor" environment.

Each non-empty, non-comment line of the step list runs as one command with
  HOME=<fresh temp home> PATH=<curated bin>[:installer bin dirs] [DEVELOPER_DIR=/nonexistent]
  stdin=/dev/null   (a password prompt therefore shows up as a failure, and its text is recorded)
Per step the harness records in summary.txt: the command, its EXIT, new files under HOME, and
any password/sudo/permission mentions in its output. $STEPS_DIR in a step points at the
directory holding the step list (fixtures live next to it).

Usage:
  floor-sandbox.sh [options] <macos|linux> <step-list-file> [--probe <cmd>]

Arguments:
  macos|linux     environment profile (below)
  step-list-file  one shell command per line; '#' comments
  --probe <cmd>   run ONE command at the base floor instead of the step list, print one
                  verdict line: WORKS|REASON|SILENT|CRASH <exit> <first stderr line>
                    exit 0 + non-empty stdout                                  -> WORKS
                    non-zero + stderr naming a dependency or an install command -> REASON
                    exit 0 + empty stdout, or non-zero with no stderr           -> SILENT
                    anything else (traceback, command not found for an internal file,
                    bash 3.2's "declare: -A: invalid option")                   -> CRASH
                  — the classifier has no fifth bucket, so nothing unclassified reads as WORKS.
                  Probe exit: 0 on WORKS, 1 on any other verdict.

Profiles:
  macos  curated PATH dir = symlinks to base tools resolved from /bin and /usr/bin; every step
         also gets DEVELOPER_DIR=/nonexistent (simulates "no CLT"). REFUSES (exit 2) while the
         account is a member of the admin group.
  linux  steps run inside the floor VM via `limactl shell <vm>`; the VM's curated bin dir is
         --floor-bin (default /opt/floor-bin, pre-made by lab/floor.yaml provisioning).
         VM missing/not running -> exit 2 with the create hint.

Options:
  -h, --help          show this help and exit (no side effects)
  --vm-name NAME      floor VM name (env FLOOR_SANDBOX_VM_NAME, default: floor)
  --lab-dir DIR       lab dir holding floor.yaml + steps/ (env FLOOR_SANDBOX_LAB_DIR,
                      default: <this script's dir>/../lab)
  --workdir DIR       where run artifacts go (env FLOOR_SANDBOX_WORKDIR,
                      default: $HOME/.local/floor-lab/runs/<timestamp>)
  --limactl PATH      limactl binary (env FLOOR_SANDBOX_LIMACTL, default: limactl on PATH)
  --dseditgroup PATH  dseditgroup binary for the macOS admin check
                      (env FLOOR_SANDBOX_DSEDITGROUP, default: /usr/sbin/dseditgroup)
  --floor-bin DIR     curated PATH dir inside the VM (env FLOOR_SANDBOX_FLOOR_BIN,
                      default: /opt/floor-bin)
  --vm-home DIR       floor user's HOME inside the VM (env FLOOR_SANDBOX_VM_HOME, default: /home/floor)
  --vm-user NAME      the user `limactl shell` must run as inside the VM (env
                      FLOOR_SANDBOX_VM_USER; default: floor) — checked loudly at startup;
                      lab/floor.yaml sets `user: floor` so this holds
  --runner PATH       replace the built-in per-line sandbox executor with this script (env
                      FLOOR_SANDBOX_RUNNER); called as `RUNNER <line>` with SANDBOX_KIND,
                      SANDBOX_HOME, SANDBOX_PATH, SANDBOX_STEPS_DIR exported, stdin=/dev/null;
                      its exit code is the step's. Intended contract: when set, the linux VM
                      user check AND the lab-dir copy are skipped — a custom runner owns its
                      whole environment, so STEPS_DIR keeps the host path.

An env override that is SET but invalid (missing dir/file, not executable, empty name) exits 2
naming the variable. An unknown option prints usage on stderr and exits 2.

Exit status:
  0  all steps green (probe: WORKS)
  1  a step failed (probe: REASON/SILENT/CRASH)
  2  usage error, invalid override, or refusal (admin account on macOS, VM missing on Linux)
EOF
}

die2() { echo "floor-sandbox.sh: $1" >&2; exit 2; }

SCRIPT_DIR=$(cd -P "$(dirname "$0")" && pwd)

# ---- arguments (parsed before any side effect) --------------------------------
PROBE=""; O_VM=""; O_LAB=""; O_WD=""; O_LIMA=""; O_DS=""; O_FB=""; O_VH=""; O_VU=""; O_RUN=""
KIND=""; STEPS_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --probe)      [ $# -ge 2 ] || die2 "--probe needs a command argument"; PROBE=$2; shift ;;
    --vm-name)    [ $# -ge 2 ] || die2 "--vm-name needs a value"; O_VM=$2; shift ;;
    --lab-dir)    [ $# -ge 2 ] || die2 "--lab-dir needs a value"; O_LAB=$2; shift ;;
    --workdir)    [ $# -ge 2 ] || die2 "--workdir needs a value"; O_WD=$2; shift ;;
    --limactl)    [ $# -ge 2 ] || die2 "--limactl needs a value"; O_LIMA=$2; shift ;;
    --dseditgroup) [ $# -ge 2 ] || die2 "--dseditgroup needs a value"; O_DS=$2; shift ;;
    --floor-bin)  [ $# -ge 2 ] || die2 "--floor-bin needs a value"; O_FB=$2; shift ;;
    --vm-home)    [ $# -ge 2 ] || die2 "--vm-home needs a value"; O_VH=$2; shift ;;
    --vm-user)    [ $# -ge 2 ] || die2 "--vm-user needs a value"; O_VU=$2; shift ;;
    --runner)     [ $# -ge 2 ] || die2 "--runner needs a value"; O_RUN=$2; shift ;;
    --) shift; break ;;
    -*) die2 "unknown option: $1 (try --help)" ;;
    *) if [ -z "$KIND" ]; then KIND=$1
       elif [ -z "$STEPS_FILE" ]; then STEPS_FILE=$1
       else die2 "unexpected extra argument: $1"; fi ;;
  esac
  shift
done
[ -n "$KIND" ] && [ -n "$STEPS_FILE" ] || { usage >&2; exit 2; }
case "$KIND" in macos|linux) ;; *) die2 "profile must be 'macos' or 'linux', got '$KIND'" ;; esac
[ -f "$STEPS_FILE" ] || die2 "step list not found: $STEPS_FILE"

# ---- flag > env > default; an env var SET but empty is fatal and named --------
PICKED=""
pick() {  # pick <flag-value> <ENVVAR> <default> -> $PICKED
  local f=$1 ev=$2 def=$3
  if [ -n "$f" ]; then PICKED=$f; return; fi
  if [ -n "${!ev+x}" ]; then
    if [ -z "${!ev}" ]; then die2 "$ev is set but empty"; fi
    PICKED=${!ev}; return
  fi
  PICKED=$def
}
pick "$O_VM"   FLOOR_SANDBOX_VM_NAME     floor;               VM_NAME=$PICKED
pick "$O_LAB"  FLOOR_SANDBOX_LAB_DIR     "$SCRIPT_DIR/../lab"; LAB_DIR=$PICKED
pick "$O_WD"   FLOOR_SANDBOX_WORKDIR    "";                   WORKDIR=$PICKED
pick "$O_LIMA" FLOOR_SANDBOX_LIMACTL    "";                   LIMACTL=$PICKED
pick "$O_DS"   FLOOR_SANDBOX_DSEDITGROUP "";                  DSEDITGROUP=$PICKED
pick "$O_FB"   FLOOR_SANDBOX_FLOOR_BIN   "";                   FLOOR_BIN=$PICKED
pick "$O_VH"   FLOOR_SANDBOX_VM_HOME     "";                   VM_HOME=$PICKED
pick "$O_VU"   FLOOR_SANDBOX_VM_USER     floor;                VM_USER=$PICKED
pick "$O_RUN"  FLOOR_SANDBOX_RUNNER      "";                   RUNNER=$PICKED
[ -n "$WORKDIR" ] || WORKDIR="$HOME/.local/floor-lab/runs/$(date +%Y%m%d-%H%M%S)"
[ -z "$VM_HOME" ] && VM_HOME=/home/floor
[ -z "$FLOOR_BIN" ] && FLOOR_BIN=/opt/floor-bin

# ---- validate SET overrides loudly (exit 2 naming the variable) ---------------
[ -d "$LAB_DIR" ] || die2 "FLOOR_SANDBOX_LAB_DIR/--lab-dir is not a directory: $LAB_DIR"
[ ! -f "$WORKDIR" ] || die2 "FLOOR_SANDBOX_WORKDIR/--workdir points at a file: $WORKDIR"
[ -z "$LIMACTL" ] || [ -x "$LIMACTL" ] || die2 "FLOOR_SANDBOX_LIMACTL/--limactl is not executable: $LIMACTL"
[ -z "$RUNNER" ] || [ -x "$RUNNER" ] || die2 "FLOOR_SANDBOX_RUNNER/--runner is not executable: $RUNNER"
if [ -n "$DSEDITGROUP" ]; then [ -x "$DSEDITGROUP" ] || die2 "FLOOR_SANDBOX_DSEDITGROUP/--dseditgroup is not executable: $DSEDITGROUP"
else [ -x /usr/sbin/dseditgroup ] && DSEDITGROUP=/usr/sbin/dseditgroup; fi
# /opt/floor-bin exists only inside the floor VM, so the DEFAULT is not validated — only a SET override is
if [ -n "$O_FB" ] || [ -n "${FLOOR_SANDBOX_FLOOR_BIN+x}" ]; then
  [ -d "$FLOOR_BIN" ] || die2 "FLOOR_SANDBOX_FLOOR_BIN/--floor-bin is not a directory: $FLOOR_BIN"
fi

# ---- profile gates --------------------------------------------------------------
macos_admin_member() {
  # dseditgroup is live; `id -Gn` is cached at login and can be stale after a mid-session
  # Privileges activation. rc=0 means member; a clean "NOT a member" answer means not;
  # only a genuine error falls back to the cached group list.
  if [ -n "$DSEDITGROUP" ]; then
    out=$("$DSEDITGROUP" -o checkmember -m "$(id -un)" admin 2>/dev/null); rc=$?
    [ "$rc" -eq 0 ] && return 0
    case "$out" in *"NOT a member"*|*"not a member"*) return 1 ;; esac
  fi
  id -Gn 2>/dev/null | tr ' ' '\n' | grep -qx admin
}
if [ "$KIND" = macos ] && macos_admin_member; then
  echo "floor-sandbox.sh: REFUSED — account '$(id -un)' is a member of the admin group" >&2
  echo "  The macOS floor run needs a standard account; deactivate Privileges and re-run." >&2
  exit 2
fi
if [ -z "$LIMACTL" ]; then c=$(command -v limactl 2>/dev/null) || c=""; [ -n "$c" ] && LIMACTL=$c; fi
if [ "$KIND" = linux ] && [ -z "$RUNNER" ]; then
  [ -n "$LIMACTL" ] || die2 "FLOOR_SANDBOX_LIMACTL/--limactl: no limactl binary found (not on PATH, override empty)"
  "$LIMACTL" shell "$VM_NAME" -- true >/dev/null 2>&1 || \
    die2 "floor VM '$VM_NAME' missing or not running — create/start: limactl create --name $VM_NAME $LAB_DIR/floor.yaml && limactl start $VM_NAME"
  # limactl shell connects as the instance's ssh `user` — without `user: floor` in floor.yaml
  # that is the HOST-matching guest user, and HOME=$VM_HOME is then not writable (every install
  # step fails "Permission denied"). Check loudly instead of letting steps fail obscurely.
  vm_user=$("$LIMACTL" shell "$VM_NAME" -- id -un 2>/dev/null) || \
    die2 "cannot read the VM shell user: $LIMACTL shell $VM_NAME -- id -un failed"
  [ "$vm_user" = "$VM_USER" ] || \
    die2 "floor VM '$VM_NAME' shells as '$vm_user', expected '$VM_USER' (FLOOR_SANDBOX_VM_USER/--vm-user) — set the instance user to '$VM_USER' (user: name: in $LAB_DIR/floor.yaml) and recreate the VM (limactl delete $VM_NAME && limactl create --name $VM_NAME $LAB_DIR/floor.yaml)"
fi

# ---- sandbox setup --------------------------------------------------------------
STEPS_DIR=$(cd "$(dirname "$STEPS_FILE")" && pwd)
if [ "$KIND" = linux ] && [ -z "$RUNNER" ]; then
  # The lab dir lives on the host and the VM has no mounts: copy it in and repoint STEPS_DIR,
  # so steps referencing "$STEPS_DIR/..." resolve inside the VM (measured 2026-12-09 on a real
  # VM: the host path passed through made the control steps fail 127, "No such file or dir").
  VM_LAB="$VM_HOME/lab"
  # limactl copy places the source INSIDE the dest (measured: copy lab -> vm:<home>/lab
  # yields <home>/lab/lab), so copy to the PARENT and wipe first for idempotent reruns.
  "$LIMACTL" shell "$VM_NAME" -- rm -rf "$VM_LAB" >/dev/null 2>&1
  "$LIMACTL" copy "$LAB_DIR" "$VM_NAME:$VM_HOME/" >/dev/null 2>&1 || \
    die2 "cannot copy lab dir $LAB_DIR into VM $VM_NAME:$VM_HOME/ (limactl copy failed)"
  # only repoint when the steps file really lives under the lab dir; an ad-hoc steps file
  # outside LAB_DIR keeps its host path (the custom runner contract handles that case)
  case "$STEPS_FILE" in
    "$LAB_DIR"/*) STEPS_DIR="$VM_LAB/${STEPS_FILE#"$LAB_DIR"/}"; STEPS_DIR="${STEPS_DIR%/*}" ;;
  esac
fi
mkdir -p "$WORKDIR" || die2 "cannot create workdir: $WORKDIR (FLOOR_SANDBOX_WORKDIR/--workdir)"
RUN_HOME=$(mktemp -d "$WORKDIR/home-XXXXXX") || die2 "mktemp failed in $WORKDIR"
SUMMARY="$WORKDIR/summary.txt"
EXTRA=""; CURATED=""
if [ "$KIND" = macos ]; then
  EXTRA="DEVELOPER_DIR=/nonexistent"
  CURATED="$WORKDIR/path-bin"; mkdir -p "$CURATED"
  for t in bash zsh sh curl tar unzip perl jq shasum ls cat cp mv rm mkdir rmdir touch ln echo printf env id uname date wc head tail tr sort uniq cut xargs chmod basename dirname sleep tee mktemp find diff comm sed grep awk; do
    for base in /bin /usr/bin; do
      if [ -x "$base/$t" ]; then ln -sf "$base/$t" "$CURATED/$t"; break; fi
    done
  done
fi
VM_PATH="$FLOOR_BIN:$VM_HOME/.local/bin:$VM_HOME/.pixi/bin:$VM_HOME/.local/share/mise/shims:$VM_HOME/.cargo/bin:$VM_HOME/.bun/bin"

path_suffixes() {  # $1 = step HOME; print installer bin dirs that exist, colon-terminated
  local d
  for d in "$1/.local/bin" "$1/.pixi/bin" "$1/.local/share/mise/shims" "$1/.cargo/bin" "$1/.bun/bin"; do
    [ -d "$d" ] && printf '%s:' "$d"
  done
}

# run_line <line> <outfile> [errfile] — run one command at the base floor; sets RUN_RC.
# stdout+stderr both go to <outfile> unless an errfile is given.
run_line() {
  local line=$1 out=$2 err=$3
  if [ -n "$RUNNER" ]; then
    if [ -n "$err" ]; then
      SANDBOX_KIND=$KIND SANDBOX_HOME=$RUN_HOME SANDBOX_PATH=$SPATH SANDBOX_STEPS_DIR=$STEPS_DIR SANDBOX_EXTRA=$EXTRA \
        "$RUNNER" "$line" >"$out" 2>"$err" </dev/null
    else
      SANDBOX_KIND=$KIND SANDBOX_HOME=$RUN_HOME SANDBOX_PATH=$SPATH SANDBOX_STEPS_DIR=$STEPS_DIR SANDBOX_EXTRA=$EXTRA \
        "$RUNNER" "$line" >"$out" 2>&1 </dev/null
    fi
    RUN_RC=$?; return
  fi
  if [ "$KIND" = macos ]; then
    set -- env -i HOME="$RUN_HOME" PATH="$SPATH" STEPS_DIR="$STEPS_DIR"
    [ -n "$EXTRA" ] && set -- "$@" "$EXTRA"
    set -- "$@" bash -o pipefail -c "$line"
  else
    set -- "$LIMACTL" shell "$VM_NAME" -- env -i HOME="$VM_HOME" PATH="$VM_PATH" STEPS_DIR="$STEPS_DIR" bash -o pipefail -c "$line"
  fi
  if [ -n "$err" ]; then "$@" >"$out" 2>"$err" </dev/null; else "$@" >"$out" 2>&1 </dev/null; fi
  RUN_RC=$?
}

# classify <rc> <stdout-file> <stderr-file> -> WORKS|REASON|SILENT|CRASH (no fifth bucket)
REASON_RE='(needs? [A-Za-z0-9_.+-]+:)|(curl|wget)[^|]*\| *(ba|z|da)?sh([^a-z]|$)|brew install |xcode-select --install|uv (python |tool )?install|pixi global install|mise (use|install)|pkgx |apt-get install|dnf install|pacman -S|apk add'
classify() {
  if [ "$1" -eq 0 ] && [ -s "$2" ]; then echo WORKS; return; fi
  if [ "$1" -ne 0 ] && [ -s "$3" ] && grep -qE "$REASON_RE" "$3"; then echo REASON; return; fi
  if [ "$1" -eq 0 ] || [ ! -s "$3" ]; then echo SILENT; return; fi
  echo CRASH
}

# ---- main -----------------------------------------------------------------------
{
  echo "floor-sandbox.sh $VERSION"
  echo "kind=$KIND workdir=$WORKDIR run_home=$RUN_HOME"
  echo "host=$(uname -s -r) arch=$(uname -m) user=$(id -un) date=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "curated_path=$CURATED vm=$VM_NAME floor_bin=$FLOOR_BIN lab_dir=$LAB_DIR"
  echo "steps=$STEPS_FILE"
} > "$SUMMARY"

if [ -n "$PROBE" ]; then
  if [ "$KIND" = macos ]; then SUF=$(path_suffixes "$RUN_HOME"); SPATH="$CURATED:${SUF%:}"; else SPATH="$VM_PATH"; fi
  OUT="$WORKDIR/probe.out"; ERR="$WORKDIR/probe.err"
  run_line "$PROBE" "$OUT" "$ERR"
  rc=$RUN_RC
  V=$(classify "$rc" "$OUT" "$ERR")
  FIRSTERR=$(head -n 1 "$ERR" 2>/dev/null)
  printf '%s %s %s\n' "$V" "$rc" "$FIRSTERR"
  echo "probe: $PROBE -> $V (exit $rc); out=$OUT err=$ERR" >> "$SUMMARY"
  if [ "$V" = WORKS ]; then exit 0; else exit 1; fi
fi

STEP_NO=0; FAILED=0
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  STEP_NO=$((STEP_NO + 1))
  N=$(printf '%02d' "$STEP_NO")
  OUT="$WORKDIR/step-$N.out"; BEF="$WORKDIR/step-$N.before"; AFT="$WORKDIR/step-$N.after"
  NEW=""; NNEW=0
  if [ "$KIND" = macos ]; then
    SUF=$(path_suffixes "$RUN_HOME"); SPATH="$CURATED:${SUF%:}"
    (cd "$RUN_HOME" && find . \( -type f -o -type l \) 2>/dev/null | sort) > "$BEF"
  else
    SPATH="$VM_PATH"
  fi
  if [ "$KIND" = macos ]; then RH=$RUN_HOME; else RH=$VM_HOME; fi
  { echo "== step $N: $line"; echo "   env: HOME=$RH PATH=$SPATH $EXTRA"; } >> "$SUMMARY"
  run_line "$line" "$OUT" ""
  RC=$RUN_RC
  [ "$RC" -eq 0 ] || FAILED=$((FAILED + 1))
  if [ "$KIND" = macos ]; then
    (cd "$RUN_HOME" && find . \( -type f -o -type l \) 2>/dev/null | sort) > "$AFT"
    NEW=$(comm -13 "$BEF" "$AFT")
    NNEW=$(printf '%s\n' "$NEW" | grep -c . || true)
  fi
  PW=$(grep -ainE 'password|passphrase|\[sudo\]|sudo:' "$OUT" | head -3)
  DENY=$(grep -ainE 'permission denied|EACCES|not permitted|read-only' "$OUT" | head -3)
  {
    echo "step: $line"
    echo "EXIT: $RC"
    if [ "$KIND" = macos ]; then
      echo "new-under-HOME: $NNEW"
      [ -n "$NEW" ] && printf '%s\n' "$NEW" | head -12 | sed 's/^/  + /'
    else
      echo "new-under-HOME: n/a (linux VM)"
    fi
    [ -n "$PW" ] && { echo "password/sudo mentions:"; printf '%s\n' "$PW" | sed 's/^/  ! /'; }
    [ -n "$DENY" ] && { echo "permission errors:"; printf '%s\n' "$DENY" | sed 's/^/  ! /'; }
    echo
  } >> "$SUMMARY"
done < "$STEPS_FILE"

echo "done: $STEP_NO step(s), $FAILED failed — summary: $SUMMARY" | tee -a "$SUMMARY"
if [ "$FAILED" -eq 0 ]; then exit 0; else exit 1; fi
