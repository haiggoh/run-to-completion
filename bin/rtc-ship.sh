#!/usr/bin/env bash
# 🚢 rtc-ship.sh — ship one milestone branch of ANY repo: rebase on origin/<default-branch>, the test
# gates, fast-forward merge into that branch, an annotated tag built from the CHANGELOG entry, push,
# a GitHub release with the repo's distributables, then refresh the installed plugin.
#
# "main" IN PROSE MEANS THE DEFAULT BRANCH, whatever it is called — `main` in most repos, `master`
# in some. A request to "merge to main" is resolved to this repo's actual default branch — never to
# a branch literally named main, and certainly never by CREATING one, which would be a second
# default and the worst kind of confusion.
#
# WHY THIS EXISTS. A ship loop run by hand fails most often not by a wrong step but by a SKIPPED
# one: the version bump usually lands after the test suite has run, so the version surfaces can
# drift apart between "tests green" and the merge, and only a re-check at that point catches it.
# So the gates live here, in one place, and a repo cannot skip them by forgetting to run them.
#
# Usage:
#   rtc-ship.sh <worktree-dir> <version> "<release title summary>"   <worktree-dir> must be a LINKED
#               worktree: the canonical checkout (or any non-work-tree directory) is refused, exit 2
#   rtc-ship.sh <worktree-dir> <version> "<title>" --no-reap   keep worktree and branches, this ship only
#               (only when the user asked; it ends by listing what it kept and the prune line)
#   rtc-ship.sh --test-only <worktree-dir>    run the gates and stamp the tree, ship nothing
#   rtc-ship.sh --versions-only <worktree-dir>  the version gate alone (fast, pre-commit)
#   rtc-ship.sh --check-versions <worktree-dir>  alias of --versions-only (check-only, writes nothing)
#   rtc-ship.sh --bump-versions <worktree-dir> <version> [title]  rewrite the declared version
#                   surfaces; with a title it becomes the new CHANGELOG heading's subtitle (never
#                   the previous entry's, 2026-11-29) and the section body keeps the placeholder
#                   the door refuses to publish until real notes are written (2026-11-16)
#   rtc-ship.sh --which-config                print the config this repo would use and exit
#   rtc-ship.sh --policy-missing               print the ship-policy keys the repo's rtc-ship.json
#                   has not set (template values do not count) and exit — ship-config onboarding
#                   asks exactly these, once
#   Pre-launch tag-collision checks belong here, not in hand-rolled guards: probe existence
#               with OUTPUT EMPTINESS - [ -n "$(git ls-remote origin refs/tags/<tag>)" ] - never
#               with --exit-code placed AFTER the repository argument: git silently ignores the
#               flag there and returns 0 for a missing ref too (git 2.56.1, measured 2026-12-21:
#               two ship runs falsely aborted on it). Flags BEFORE the repo arg work - this
#               script's own ls-remote calls (lines 2008/2046) use that form deliberately.
#   rtc-ship.sh --mode <m> <worktree-dir> [version "<title>"]   override the configured
#                   release_mode for THIS run (any position): branch-backup / dev-push take only
#                   the worktree (no version/title args); pre-release / full-ship take today's
#                   three — pre-release passes --prerelease --latest=false to gh release create.
#                   Every mode pushes the branch to origin FIRST, unforced, before any gate.
#   rtc-ship.sh --set-hold <worktree-dir> "<reason>"        commit .rtc/HOLD and push the branch
#                   (refused on the default branch, exit 2)
#   rtc-ship.sh --record-dogfood <worktree-dir> <evidence>  write the dogfood receipt into the git
#                   dir (never committed); runs .rtc/pre-package.sh when present
#   rtc-ship.sh --lift-hold <worktree-dir>                  lift only with a receipt for the CURRENT
#                   HEAD; the lift commit carries the Rtc-Dogfood-Receipt trailer
#   rtc-ship.sh --tag-gate <worktree-dir> <ref> <version>   assert the COMMITTED tree at <ref>
#                   carries <version> on every declared surface — the ship runs this after the
#                   rebase and again right before tagging (2026-11-28 broken-tag lesson)
#   rtc-ship.sh --help
#
# Preflight the cwd: run the ship from OUTSIDE <worktree-dir> (e.g. the canonical checkout).
# The reap deletes <worktree-dir> at the end, and the ship refuses up front (exit 2) while any
# shell's cwd — including the session's own — is inside it. A `cd` inside a run_in_background
# command does NOT move the session cwd: make the `cd` its own foreground call first, and after
# arming a background ship, `cd ~` immediately.
#
# Exit codes (the same vocabulary on every surface — the ship loop, --test-only, --versions-only):
#   0     success
#   1     a gate, the version check, or a later ship step failed
#   2     usage or config error (unknown flag, bad version argument, invalid rtc-ship.json value),
#         or the door refused the target: the canonical checkout / not inside a git work tree /
#         a shell standing inside the worktree the ship will reap (refuses only when reaping is on)
#   124   a gate STALLED — no output and no CPU for the stall window, or no output for twice
#         the window however busy the CPU (a spin) (the timeout(1) convention).
#         It dominates a mixed run (a stall beats an ordinary failure). Callers may branch on 124
#         (e.g. re-run with RTC_BASELINE=1 for a branch-only vs pre-existing label); any non-zero
#         exit is still a failure, so existing callers keep working.
#
# Per-repo specifics live in TWO places, both inside the repo being shipped:
#   rtc-ship.json   DATA the tool needs: the tag prefix, which version surfaces to check, release
#                   asset globs, the plugin to refresh, test worker count, the stall window
#                   ("stall_seconds"), and "reap": false to permanently keep worktrees and merged
#                   branches (reaping is the default).
#                   "require_default_branch_checkout": true (RECOMMENDED) refuses to ship unless the
#                   canonical checkout is clean on the default branch; unset, the ship goes around it.
#                   "python_floor": "3.9" — the suite must also pass on a Python 3.9: a
#                   "python floor (3.9)" gate runs right after the tests gate, with a shim dir
#                   putting that interpreter first on PATH (RTC_FLOOR_PYTHON=<bin> exported);
#                   "python_floor_test_cmd" defaults to test_cmd. "shell_floor": "3.2" does the same
#                   for /bin/bash ("shell floor (bash 3.2)" gate, shim names bash + sh,
#                   "shell_floor_test_cmd"). Unset = off. A declared floor with no matching
#                   interpreter FAILS with a root-free install hint, never skips quietly.
#                   A repo with lib/door/door-kit.json (a vendored door kit) gets a
#                   "door-kit check" gate after the suite gates: bin/door-kit check . must pass,
#                   so a hand-edit to a vendored copy fails the ship. No door-kit.json = no gate.
#                   PATH: the gates run with the CALLING shell's PATH (a floor gate prepends only
#                   its interpreter shim) — your repo's floor/gate tools must resolve from it; a
#                   bare login shell fails a floor gate with "command not found". Export the
#                   missing bin dir first; --test-only proves the suite before a real ship.
#                   Ship policy (design 2026-12-07), also legal in the user-level defaults template:
#                   "release_mode": branch-backup|dev-push|pre-release|full-ship (default full-ship),
#                   "release_marks": tags-and-releases|tags|none (default tags-and-releases),
#                   "found_lint": umbrella|fix (default umbrella). An invalid value exits 2 naming
#                   the key — never falls through to a default; pre-release + "none" exits 2
#                   (a pre-release needs a tag).
#                   "extra_version_surfaces": [...] — extra files whose version token the gate reads
#                   AND --bump-versions writes through ONE shared resolver (bin/rtc_version_surface.py):
#                   {"path": <rel>, "kind": "json"|"toml-package"|"cargo-lock",
#                    "key": <dotted json path, json only — given: that path, depth-aware; omitted:
#                    the first "version" field in document order>,
#                    "crate": <name, cargo-lock only; a crate duplicated across [[package]] blocks
#                    is refused, never picked>} — e.g. tauri.conf.json, Cargo.toml's [package]
#                    table, a crate's [[package]] block in Cargo.lock.
#   .rtc/*.sh       COMMANDS only that repo has, run at named points if present and executable:
#                     pre-flight.sh     extra gates, before anything else (a second venv's suite)
#                     post-bump.sh      end of --bump-versions, cwd = worktree, RTC_VERSION set:
#                                       regenerate files that embed the version (a generated copy);
#                                       non-zero, or present but not executable, fails the bump
#                     pre-package.sh    build the release assets
#                     post-release.sh   after the release (a Homebrew tap trigger, say)
#                   A repo with none of these is fully supported — hooks are opt-in by presence.
#
# Env:
#   RTC_MAIN            canonical checkout (default: derived from the worktree's git common dir)
#   RTC_SKIP_TESTS=1    skip the suite gates (prefer the tree stamp: a green run of THIS tree self-skips)
#   RTC_TEST_WORKERS    xdist workers for the main suite (beats rtc-ship.json test_workers; default 12)
#   RTC_STALL_SECONDS   seconds of NO output and NO CPU time before a stuck test gate is killed
#                       and failed as STALLED (default 600; rtc-ship.json "stall_seconds" sits
#                       between this env var and the default in precedence)
#   RTC_STALL_POLL      (tests only) seconds between the watchdog's stall samples (default 15)
#   RTC_STALL_RETRIES   whether a STALLED gate is re-run ONCE after a stall (default 1 = retry
#                       once; 0 = never retry, the pre-1.4.0 behaviour; values > 1 still mean one
#                       retry; rtc-ship.json "stall_retries" sits between this env var and the
#                       default). A SET but invalid value exits 2 naming the key, before any gate
#                       launches. A stall that passes on retry is reported loudly (⚠ recovered
#                       line + <log>.attempt1 / <log>.attempt1.stall kept).
#   RTC_FAIL_FAST       fail-fast policy: the first FINAL gate failure (after any stall retry)
#                       cancels the gates still running and ends the run (default 1 = ON;
#                       rtc-ship.json "fail_fast" sits between this env var and the default;
#                       0/false runs every gate). A SET but invalid value exits 2 naming the
#                       key, before any gate launches.
#   RTC_BASELINE=1      after a failed gate, re-run that gate on origin/<default> in a throwaway
#                       worktree and label its failed lines branch-only vs pre-existing
#                       (diagnosis only — the gate still fails)
#   RTC_SKIP_REFRESH=1  do not refresh the installed plugin after a confirmed release
#                       (refresh = get-haiggoh when installed, else `claude plugin update`
#                       against rtc-ship.json's refresh_marketplace, default haiggoh)
#   RTC_TAG_VISIBILITY=0        skip the published-manifest check (default: on, it gates the release)
#   RTC_TAG_VISIBILITY_TRIES    polls before giving up (default 6; the CDN window is ~1 minute)
#   RTC_TAG_VISIBILITY_DELAY    seconds between polls (default 20)
#   RTC_SKIP_CLEANUP=1  keep the shipped worktree and every branch after a confirmed release
#                       (opt-outs for cleanup, reaping being the default: this env var, the
#                       transient --no-reap flag, or "reap": false in rtc-ship.json permanently)
#   RTC_BACKUP_DIR      where uncommitted files are backed up before their worktree is reaped
#                       (default $HOME/.claude/backups/worktrees); a backup that cannot be written
#                       KEEPS the worktree
#   RTC_PYTHON_FLOOR_BIN    interpreter override for the python_floor gate. SET but not executable,
#                           or printing a different major.minor, exits 2 naming the variable.
#   RTC_PYTHON_FLOOR=0      skip the python floor gate this run, printing the SKIPPED line.
#   RTC_FLOOR_SYSTEM_PYTHON test seam: the system-python candidate (default /usr/bin/python3).
#   RTC_SHELL_FLOOR_BIN     same rules as RTC_PYTHON_FLOOR_BIN, for the shell_floor gate.
#   RTC_SHELL_FLOOR=0       skip the shell floor gate this run, printing the SKIPPED line.
#   RTC_SHIP_LOG_DIR    where each phase's full output is kept: rebase, pre-package, the upload
#                       (default ${TMPDIR:-/tmp}/rtc-ship-logs/<repo>-<version>); a failing phase
#                       prints its verdict and the last 15 lines either way
set -euo pipefail

# Print every header comment line up to the first line of real code. NOT a hardcoded line range:
# `sed -n '2,31p'` silently hid every line added past 31, which is how a gate shipped with its own
# env vars documented in the source and invisible in --help (measured on 0.6.11). NR==1 skips the
# shebang: with only `NR>1` the first line printed with its '#' stripped, so --help led with
# '!/usr/bin/env bash' (found 2026-10-28).
usage() { awk 'NR==1 {next} !/^#/ {exit} {sub(/^# ?/, ""); print}' "$0"; }
# The directory this script runs from — the sibling rtc_version_surface.py (the ONE shared
# extra-version-surface resolver) lives here, whether this is a checkout, a worktree or the
# installed plugin cache.
RTC_SHIP_DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# The caller's working directory, captured BEFORE the door's `cd "$WT"`: the ship reaps $WT, and
# a shell standing inside it loses its cwd when the reap runs (3rd recurrence 2026-11-28).
CALLER_PWD=$(pwd -P)
T0=${SECONDS:-0}
BG_RC=""   # set by watch_gate once a watched sibling gate (<bg-pid>) has been reaped; gates() reads it
FF=1       # the fail-fast policy (fail_fast()); gates() resolves it at the door before any fork
PF_PID=""  # the running pre-flight's pid — the only pid fail-fast may cancel
FLOOR_SHIM_DIRS=""  # floor_gate registers each shim dir here; the EXIT trap removes them
trap floor_shim_cleanup EXIT
phase() { printf '[%4ss] %s\n' "$((SECONDS - T0))" "$*"; }
# A phase whose output goes to /dev/null cannot be judged from the log: "ran quietly" and "died
# silently, having done nothing" print the same nothing. fa-ship.sh learned this on 2026-10-26 on its
# packaging step and grew run_logged — one day AFTER this script was ported from it, so the port ran
# pre-package and the upload `>/dev/null` (found by the 2026-10-28 parity sweep). Capture, print a
# verdict, and on failure show the tail of what the step itself said.
run_logged() {  # run_logged <label> <log> <cmd...>
  local label=$1 log=$2 rc; shift 2
  mkdir -p "$(dirname "$log")"
  phase "$label — running"
  if "$@" >"$log" 2>&1; then
    phase "✓ $label — done, $(wc -l <"$log" | tr -d ' ') log lines ($log)"
  else
    rc=$?
    phase "✖ $label — FAILED (exit $rc); last 15 lines of $log:"
    tail -n 15 "$log" | sed 's/^/      /' >&2
    return "$rc"
  fi
}

# ----------------------------------------------------------------------------------------------
# The gate stall watchdog. A gate producing NEITHER output NOR CPU time for stall_seconds is
# stuck, not slow: watch_gate ends it as a named STALLED failure with a <log>.stall diagnosis
# (process tree as comm — never argv, which can carry secrets — plus the log tail) and kills only
# that tree. CPU time is counted in CENTISECONDS, and only a gain of >= STALL_MIN_CPU_PCT of one
# core between samples is progress (1.8.3): a hung test's idle event loop trickles ~2% forever.
# CPU without output is progress for ONE extra window only: 2x stall_seconds of silence is a
# STALL however busy the tree (1.16.1 — a self-exec shim loop spun ~40% for 17 min unseen).
# ----------------------------------------------------------------------------------------------

STALL_MIN_CPU_PCT=10   # watch_gate: tree CPU below this % of one core is not progress

stall_seconds() {  # the stall window in seconds: RTC_STALL_SECONDS > rtc-ship.json "stall_seconds" > 600
  local v src
  if [ -n "${RTC_STALL_SECONDS:-}" ]; then v=$RTC_STALL_SECONDS; src="RTC_STALL_SECONDS"
  else v=$(cfg_get "stall_seconds" "600"); src='rtc-ship.json "stall_seconds"'; fi
  case "$v" in
    ''|*[!0-9]*|0) echo "✖ $src must be a positive integer (seconds), got '$v'" >&2; return 1 ;;
  esac
  printf '%s\n' "$v"
}

stall_retries() {  # how often a STALLED gate is re-run: RTC_STALL_RETRIES > rtc-ship.json
                   # "stall_retries" > 1. Non-negative integer only (0 = never retry, the pre-1.4.0
                   # behaviour); anything else is a config error: return 1, and gates() turns that
                   # into exit 2 at the door, before any gate launches (same rule as stall_seconds).
  local v src
  if [ -n "${RTC_STALL_RETRIES:-}" ]; then v=$RTC_STALL_RETRIES; src="RTC_STALL_RETRIES"
  else v=$(cfg_get "stall_retries" "1"); src='rtc-ship.json "stall_retries"'; fi
  case "$v" in
    ''|*[!0-9]*) echo "✖ $src must be a non-negative integer, got '$v'" >&2; return 1 ;;
  esac
  printf '%s\n' "$v"
}

fail_fast() {  # the fail-fast policy: RTC_FAIL_FAST > rtc-ship.json "fail_fast" > 1 (ON).
               # Prints 1 or 0 (cfg bools arrive as 1/0). A SET but invalid value is a config
               # error: return 1, and gates() turns that into exit 2 at the door, before any
               # gate launches (same rule as stall_seconds / stall_retries).
  local v src
  if [ -n "${RTC_FAIL_FAST:-}" ]; then v=$RTC_FAIL_FAST; src="RTC_FAIL_FAST"
  else v=$(cfg_get "fail_fast" "1"); src='rtc-ship.json "fail_fast"'; fi
  case "$v" in
    1|true)  printf '1\n' ;;
    0|false) printf '0\n' ;;
    *) echo "✖ $src must be 1/0 (env) or true/false (json), got '$v'" >&2; return 1 ;;
  esac
}

timeout_vs_stall_warn() {  # timeout_vs_stall_warn <label> <text> — if <text> carries a per-test
                           # --timeout[= ]<N> with N >= the stall window, print a ⚠ phase line
                           # naming both numbers: the watchdog always kills a stalled gate first,
                           # so a pytest-timeout dump at that N can never print. The LARGEST N
                           # wins; --timeout-method=… is not a timeout. Never changes rc.
  local label=$1 text=$2 tok n best=0 stall
  stall=$(stall_seconds) || return 0
  for tok in $(printf '%s' "$text" | grep -oE -- '--timeout[= ][0-9]+' 2>/dev/null); do
    n=${tok##*[= ]}
    case "$n" in ''|*[!0-9]*) continue ;; esac
    if [ "$n" -gt "$best" ]; then best=$n; fi
  done
  [ "$best" -gt 0 ] || return 0
  if [ "$best" -ge "$stall" ]; then
    phase "⚠ $label: per-test --timeout=${best}s ≥ stall window ${stall}s"
  fi
  return 0
}

tree_pids() {  # tree_pids <pid> — the pid and every descendant pid, one per line (recursive pgrep -P)
  local c
  printf '%s\n' "$1"
  for c in $(pgrep -P "$1" 2>/dev/null); do tree_pids "$c"; done
}

tree_cpu() {  # tree_cpu <pid> — tree_pids' summed cumulative CPU in CENTISECONDS; a vanished pid
              # contributes 0. ps -o time= prints [[dd-]hh:]mm:ss[.cc] (macOS: 0:00.01).
  local total=0 pid t rest frac secs dd hh mm ss
  for pid in $(tree_pids "$1"); do
    t=$(ps -o time= -p "$pid" 2>/dev/null || :)
    t=${t//[[:space:]]/}
    [ -n "$t" ] || continue
    rest=$t; frac=0
    case "$t" in
      *.*)
        frac=${t##*.}; rest=${t%.*}
        case "$frac" in [0-9]) frac="${frac}0" ;; esac     # tenths -> centiseconds
        case "$frac" in ''|*[!0-9]*) continue ;; esac      # a garbled field contributes 0
        frac=${frac%"${frac#??}"}                          # keep at most two digits
        ;;
    esac
    secs=0
    case "$rest" in
      *-*) dd=${rest%%-*}; rest=${rest#*-}
           case "$dd" in ''|*[!0-9]*) continue ;; esac
           secs=$(( 10#$dd * 86400 )) ;;
    esac
    case "$rest" in
      *:*:*) hh=${rest%%:*}; mm=${rest#*:}; mm=${mm%%:*}; ss=${rest##*:} ;;
      *:*)   hh=0; mm=${rest%%:*}; ss=${rest#*:} ;;
      *)     hh=0; mm=0; ss=$rest ;;
    esac
    case "$hh" in ''|*[!0-9]*) continue ;; esac
    case "$mm" in ''|*[!0-9]*) continue ;; esac
    case "$ss" in ''|*[!0-9]*) continue ;; esac
    total=$(( total + (secs + 10#$hh * 3600 + 10#$mm * 60 + 10#$ss) * 100 + 10#$frac ))
  done
  printf '%s\n' "$total"
}

kill_tree() {  # kill_tree <pid> — TERM the gate's tree, then KILL whatever survives the grace;
               # RTC_STALL_KILL_GRACE (tests only, default 5) sets the TERM->KILL seconds.
  local pid=$1 grace p tree waited=0
  grace=${RTC_STALL_KILL_GRACE:-5}
  case "$grace" in ''|*[!0-9]*) grace=5 ;; esac
  tree=$(tree_pids "$pid")     # snapshot while the tree is alive: TERM can reparent children
  for p in $tree; do kill -TERM "$p" 2>/dev/null || :; done
  while [ "$waited" -lt "$grace" ]; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
    waited=$((waited + 1))
  done
  for p in $tree $(tree_pids "$pid" 2>/dev/null); do kill -KILL "$p" 2>/dev/null || :; done
  :
}

stall_dump_block() {  # stall_dump_block <log> — the per-test timeout dump (pytest-timeout's
                      # "++++ Timeout ++++" header line plus the "~~~ Stack of …" frames) copied
                      # from the FIRST header line, bounded at 200 lines. Prints the section
                      # header "-- per-test timeout dump --" first; prints NOTHING when the log
                      # has no dump marker (a plain stall has none). Always returns 0: a missing
                      # or unreadable log simply means "no dump".
  awk '
    !found && substr($0, 1, 1) == "+" && index($0, " Timeout ") > 0 {
      found = 1; print "-- per-test timeout dump --"
    }
    found { print; n++; if (n >= 200) exit }
  ' "$1" 2>/dev/null || :
}

watch_gate() {  # watch_gate <label> <log> <pid> [<bg-pid>] — wait for the gate command; return its
                # exit status, or 124 after a stall (having written <log>.stall and killed the
                # tree), or 125 when <bg-pid>, a sibling gate watched for fail-fast, has exited
                # non-zero first: this tree is kill_treed and the sibling's rc is left in BG_RC
                # for gates() to classify. Stall = the log size unchanged AND the tree CPU gaining
                # < STALL_MIN_CPU_PCT of a core, across samples spanning >= stall_seconds;
                # OR no output at all for 2x stall_seconds however busy the CPU (a spin);
                # samples every ${RTC_STALL_POLL:-15} s.
  local label=$1 log=$2 pid=$3 bg=${4:-}
  local stall poll size cpu last_size=-1 last_cpu=-1 stall_start quiet_start stall_why now rc dt
  local last_now=''
  stall=$(stall_seconds) || return 1
  poll=${RTC_STALL_POLL:-15}
  case "$poll" in ''|*[!0-9]*|0) poll=15 ;; esac
  while :; do
    # A gate that already exited is reaped FIRST, with its true rc — a sibling's failure must
    # never mislabel a gate that already finished (QC 2026-12-03: with the bg check ahead of the
    # reap, a passed gate could be reported 125/cancelled when both exited in one poll window).
    if ! kill -0 "$pid" 2>/dev/null; then
      rc=0; wait "$pid" || rc=$?
      return "$rc"
    fi
    # fail-fast: a sibling that already failed ends this tree NOW, not at the suite's end. The
    # sibling is reaped only once (BG_RC empty = not yet reaped — a second wait would read 127).
    # FF is a global resolved at the door before any fork: with fail-fast OFF the sibling watch
    # is never armed, so 0/false truly runs every gate (QC3 finding 1, 2026-12-03).
    if [ "$FF" = 1 ] && [ -n "$bg" ] && [ -z "$BG_RC" ] && ! kill -0 "$bg" 2>/dev/null; then
      BG_RC=0; wait "$bg" 2>/dev/null || BG_RC=$?
      if [ "$BG_RC" != 0 ]; then
        # A foreground that already exited (zombie or reaped) keeps its true rc — only a
        # still-running foreground is cancelled. kill -0 cannot see "exited but not yet
        # reaped", so ask ps for the state (QC 2026-12-03, second pass).
        st=$(ps -o stat= -p "$pid" 2>/dev/null || :)
        case "$st" in
          ""|Z*) rc=0; wait "$pid" 2>/dev/null || rc=$?; return "$rc" ;;
        esac
        kill_tree "$pid"
        wait "$pid" 2>/dev/null; rc=$?
        # A gate that reaps 0 despite the kill attempt genuinely passed — report its true rc
        # instead of 125 (QC3 finding 2, 2026-12-03: the ps window could otherwise mislabel a pass).
        if [ "$rc" -eq 0 ]; then return 0; fi
        return 125
      fi
    fi
    size=$(wc -c <"$log" 2>/dev/null || printf 0)
    size=${size//[!0-9]/}; [ -n "$size" ] || size=0
    cpu=$(tree_cpu "$pid")
    now=$SECONDS
    dt=$((now - ${last_now:-$now})); [ "$dt" -ge 1 ] || dt=1
    # CPU counts as progress only at >= STALL_MIN_CPU_PCT of one core since the last sample
    # (1% = 1 cs/s): a hung test's idle event loop trickles ~2% (mp 0.8.15: 2 h 52 min unseen),
    # real work runs 50-100%. shortcut: fixed floor; make it configurable if a repo's quiet gate
    # legitimately runs below it.
    # Output alone resets quiet_start: CPU without output buys at most ONE extra window (2x
    # stall), so a spin — a shim exec-ing itself burned ~40% for 17 min, 2026-12-13 — still ends.
    if [ "$size" != "$last_size" ] || [ "$last_cpu" -lt 0 ]; then quiet_start=$now; fi
    stall_why=''
    if [ "$size" != "$last_size" ] || [ "$last_cpu" -lt 0 ] \
       || [ $((cpu - last_cpu)) -ge $((dt * STALL_MIN_CPU_PCT)) ]; then
      stall_start=$now                                   # progress: restart the quiet window
      if [ $((now - quiet_start)) -ge $((2 * stall)) ]; then
        stall_why="no output for $((2 * stall))s while burning CPU (a spin, not progress)"
      fi
    elif [ $((now - stall_start)) -ge "$stall" ]; then
      stall_why="no output and no CPU for ${stall}s"
    fi
    if [ -n "$stall_why" ]; then
      {
        printf 'STALLED %s: %s\n' "$label" "$stall_why"
        ps -o pid=,ppid=,stat=,etime=,time=,comm= \
          -p "$(tree_pids "$pid" | paste -s -d, -)" 2>/dev/null || :
        tail -n 30 "$log" 2>/dev/null || :
        # The per-test timeout dump rides along: when a pytest gate's --timeout fired, this is the
        # stack that names the wedged test (the watchdog's own window usually kills the gate first).
        stall_dump_block "$log"
      } >"$log.stall"
      kill_tree "$pid"
      return 124
    fi
    last_size=$size; last_cpu=$cpu; last_now=$now
    sleep "$poll"
  done
}

rerun_gate() {  # rerun_gate <label> <log> <cmd> [<bg-pid>] — keep the first attempt's artefacts
               # (<log>→<log>.attempt1, <log>.stall→<log>.attempt1.stall), relaunch the gate,
               # return watch_gate's rc for the retry. <bg-pid> is forwarded so a sibling's
               # failure still ends the retry.
  local label=$1 log=$2 cmd=$3 bg=${4:-} pid wrc
  if [ -f "$log" ]; then mv "$log" "$log.attempt1"; fi
  if [ -f "$log.stall" ]; then mv "$log.stall" "$log.attempt1.stall"; fi
  bash -c "$cmd" </dev/null >"$log" 2>&1 &
  pid=$!
  wrc=0; watch_gate "$label" "$log" "$pid" "$bg" || wrc=$?
  return "$wrc"
}

watch_maybe_retry() {  # watch_maybe_retry <label> <log> <cmd> <pid> <retries> — watch a RUNNING
                       # gate; on a stall with retries left, re-run it ONCE via rerun_gate (only
                       # that gate — never the whole set). Sets GATE_RC (0 pass / 124 final stall /
                       # other = ordinary failure) and GATE_RECOVERED=1 when the retry passed.
                       # <retries> is resolved by the CALLER before any fork: a config error must
                       # never leave a launched gate unsupervised (validator minor M3). Always
                       # returns 0: classification is the caller's. Optional <bg-pid> (6th arg)
                       # is forwarded to watch_gate for fail-fast.
  local label=$1 log=$2 cmd=$3 pid=$4 retries=$5 bg=${6:-} wrc
  GATE_RECOVERED=0
  wrc=0; watch_gate "$label" "$log" "$pid" "$bg" || wrc=$?
  if [ "$wrc" = 124 ] && [ "$retries" -gt 0 ]; then
    phase "⚠ $label STALLED — retrying once (first attempt kept as ${log}.attempt1 / ${log}.attempt1.stall)"
    wrc=0; rerun_gate "$label" "$log" "$cmd" "$bg" || wrc=$?
    if [ "$wrc" = 0 ]; then
      GATE_RECOVERED=1
      phase "⚠ $label STALLED once — passed on retry (diagnosis kept in ${log}.attempt1.stall)"
    fi
  fi
  GATE_RC=$wrc
  return 0
}

gate_once() {  # gate_once <label> <log> <cmd> [<bg-pid>] — launch <cmd> and watch it with the
               # stall retry. <bg-pid> (the running pre-flight) is forwarded so its failure can
               # end this gate early (watch_gate rc 125). Resolves stall_retries BEFORE the fork:
               # an invalid value returns 2 with NO gate launched (M3), instead of leaving a
               # running gate unsupervised.
  local label=$1 log=$2 cmd=$3 bg=${4:-} retries
  retries=$(stall_retries) || return 2
  bash -c "$cmd" </dev/null >"$log" 2>&1 &
  watch_maybe_retry "$label" "$log" "$cmd" "$!" "$retries" "$bg"
}

ff_cancel_pf() {  # ff_cancel_pf <failed-label> — fail-fast ON and a gate finally failed: cancel the
                  # still-running pre-flight. kill_tree only the pid gates() launched (never a
                  # name-based kill), reap it, print the phase line, clear PF_PID so the pre-flight
                  # classification block is skipped — the cancel line already says what happened.
  local failed=$1
  [ "$FF" = 1 ] || return 0
  [ -n "$PF_PID" ] || return 0
  kill -0 "$PF_PID" 2>/dev/null || return 0
  kill_tree "$PF_PID"
  wait "$PF_PID" 2>/dev/null || :   # the killed tree's 143/137 must not errexit before the phase line
  phase "✖ fail-fast: cancelled pre-flight gates after $failed failed (RTC_FAIL_FAST=0 runs every gate)"
  PF_PID=""
}

_gate_fail_keys() {  # _gate_fail_keys <log> — the test keys of FAILED/ERROR (pytest) and "  FAIL " lines
  { grep -E '^(FAILED|ERROR) ' "$1" 2>/dev/null || :; } | awk '{print $2}'
  { grep -E '^  FAIL ' "$1" 2>/dev/null || :; } | sed 's/^  FAIL //'
}

baseline_classify() {  # baseline_classify <label> <failed-log> — RTC_BASELINE=1 only: re-run the
                       # failed gate on origin/<default> in a throwaway worktree under watch_gate,
                       # then label the failed lines branch-only vs pre-existing. Diagnosis only —
                       # never changes rc; the worktree is removed (also by trap) when done.
  local label=$1 failed=$2 top def tmp wt bl kf kb old_trap bcmd bpid wrc2
  top=$(git rev-parse --show-toplevel)
  def=$(resolve_default_branch "$top")
  tmp=$(mktemp -d) || return 0
  wt="$tmp/wt"
  if ! git -C "$top" worktree add --detach "$wt" "origin/$def" >/dev/null 2>&1; then
    phase "baseline: cannot create a worktree at origin/$def — labels skipped"
    rm -rf "$tmp"
    return 0
  fi
  old_trap=$(trap -p EXIT)
  trap 'git -C "$top" worktree remove --force "$wt" >/dev/null 2>&1; rm -rf "$tmp"' EXIT
  bl="$tmp/baseline.log"
  phase "baseline: re-running '$label' on origin/$def"
  bcmd=""
  case "$label" in
    "tests (config)") bcmd=$(RTC_REPO_ROOT="$wt" cfg_get "test_cmd" "") ;;
    "pytest main")
      if [ -x "$HOME/.local/bin/pytest" ]; then bcmd="$HOME/.local/bin/pytest -q tests -p no:cacheprovider"
      elif command -v pytest >/dev/null 2>&1; then bcmd="pytest -q tests -p no:cacheprovider"
      else bcmd="python3 -m pytest -q tests -p no:cacheprovider"; fi ;;
    "pre-flight gates") if [ -x "$wt/.rtc/pre-flight.sh" ]; then bcmd="./.rtc/pre-flight.sh"; fi ;;
    "door-kit check") if [ -f "$wt/lib/door/door-kit.json" ]; then bcmd="bin/door-kit check ."; fi ;;
  esac
  if [ -n "$bcmd" ]; then
    ( cd "$wt" && bash -c "$bcmd" </dev/null >"$bl" 2>&1 ) &
    bpid=$!
    wrc2=0; watch_gate "baseline" "$bl" "$bpid" || wrc2=$?
    if [ "$wrc2" = 124 ]; then phase "baseline: also STALLED on origin/$def — diagnosis in $bl.stall"; fi
  fi
  kf="$tmp/branch.keys"; kb="$tmp/base.keys"
  _gate_fail_keys "$failed" | sort -u >"$kf"
  _gate_fail_keys "$bl" 2>/dev/null | sort -u >"$kb"
  echo "branch-only:"
  comm -23 "$kf" "$kb" | sed 's/^/  /'
  echo "pre-existing:"
  comm -12 "$kf" "$kb" | sed 's/^/  /'
  git -C "$top" worktree remove --force "$wt" >/dev/null 2>&1
  rm -rf "$tmp"
  if [ -n "$old_trap" ]; then eval "$old_trap"; else trap - EXIT; fi
  return 0
}

# ----------------------------------------------------------------------------------------------
# Floor gates: the interpreter floor a repo DECLARES (rtc-ship.json "python_floor" / "shell_floor")
# is the floor the suite must actually pass on. The last layer is visible: a declared floor with
# no matching interpreter FAILS with a root-free install hint, never skips quietly (Do-not 2).
# ----------------------------------------------------------------------------------------------

floor_python() {  # floor_python <ver> — print an interpreter whose major.minor is <ver> (rc 0);
                  # rc 1 when none is found; rc 2 when RTC_PYTHON_FLOOR_BIN is SET but invalid —
                  # an explicit override that does not deliver fails loudly, never falls through.
  local ver=$1 bin got tried=""
  if [ -n "${RTC_PYTHON_FLOOR_BIN:-}" ]; then
    bin=$RTC_PYTHON_FLOOR_BIN
    if [ ! -x "$bin" ]; then
      echo "✖ RTC_PYTHON_FLOOR_BIN is set to '$bin' but it is not executable — fix the override or unset it" >&2
      return 2
    fi
    got=$("$bin" -c 'import sys;print("%d.%d"%sys.version_info[:2])' 2>/dev/null) || :
    if [ "$got" != "$ver" ]; then
      echo "✖ RTC_PYTHON_FLOOR_BIN '$bin' is $got, python_floor is $ver — fix the override or unset it" >&2
      return 2
    fi
    printf '%s\n' "$bin"; return 0
  fi
  if command -v uv >/dev/null 2>&1; then
    tried="$tried uv-python-find($ver)"
    bin=$(uv python find "$ver" 2>/dev/null) || :
    if [ -n "$bin" ] && [ -x "$bin" ]; then
      got=$("$bin" -c 'import sys;print("%d.%d"%sys.version_info[:2])' 2>/dev/null) || :
      if [ "$got" = "$ver" ]; then printf '%s\n' "$bin"; return 0; fi
    fi
  fi
  bin=${RTC_FLOOR_SYSTEM_PYTHON:-/usr/bin/python3}
  tried="$tried $bin"
  if [ -x "$bin" ]; then
    got=$("$bin" -c 'import sys;print("%d.%d"%sys.version_info[:2])' 2>/dev/null) || :
    if [ "$got" = "$ver" ]; then printf '%s\n' "$bin"; return 0; fi
  fi
  bin=$(command -v "python$ver" 2>/dev/null) || :
  if [ -n "$bin" ]; then
    tried="$tried python$ver"
    got=$("$bin" -c 'import sys;print("%d.%d"%sys.version_info[:2])' 2>/dev/null) || :
    if [ "$got" = "$ver" ]; then printf '%s\n' "$bin"; return 0; fi
  fi
  echo "no interpreter found (tried:$tried); root-free install: uv python install $ver" >&2
  return 1
}

floor_shell() {  # floor_shell <ver> — /bin/bash (or the RTC_SHELL_FLOOR_BIN override) counts only
                 # when BASH_VERSINFO is <ver>. Same rc vocabulary as floor_python.
  local ver=$1 bin got
  if [ -n "${RTC_SHELL_FLOOR_BIN:-}" ]; then
    bin=$RTC_SHELL_FLOOR_BIN
    if [ ! -x "$bin" ]; then
      echo "✖ RTC_SHELL_FLOOR_BIN is set to '$bin' but it is not executable — fix the override or unset it" >&2
      return 2
    fi
    got=$("$bin" -c 'echo "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"' 2>/dev/null) || :
    if [ "$got" != "$ver" ]; then
      echo "✖ RTC_SHELL_FLOOR_BIN '$bin' is bash $got, shell_floor is $ver — fix the override or unset it" >&2
      return 2
    fi
    printf '%s\n' "$bin"; return 0
  fi
  bin=/bin/bash
  got=$("$bin" -c 'echo "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"' 2>/dev/null) || :
  if [ "$got" = "$ver" ]; then printf '%s\n' "$bin"; return 0; fi
  echo "no interpreter found (tried /bin/bash = bash ${got:-unknown}); shell_floor is $ver — set RTC_SHELL_FLOOR_BIN to a bash $ver" >&2
  return 1
}

floor_kind_cfg() {  # floor_kind_cfg <python|shell> — one floor's config into FK_VER FK_LABEL FK_SKIP
                    # FK_SKIPENV FK_CMD (FK_VER empty = not declared). rc 2 = a CONFIG error, printed.
  local kind=$1
  FK_VER=$(cfg_get "${kind}_floor" ""); FK_SKIP=""; FK_CMD=""; FK_LABEL=""; FK_SKIPENV=""
  [ -n "$FK_VER" ] || return 0
  case $kind in
    python) FK_LABEL="python floor ($FK_VER)"; FK_SKIP=${RTC_PYTHON_FLOOR:-}; FK_SKIPENV=RTC_PYTHON_FLOOR ;;
    shell)  FK_LABEL="shell floor (bash $FK_VER)"; FK_SKIP=${RTC_SHELL_FLOOR:-}; FK_SKIPENV=RTC_SHELL_FLOOR ;;
  esac
  if [ -n "$FK_SKIP" ] && [ "$FK_SKIP" != 0 ]; then
    echo "✖ ${FK_SKIPENV} must be 0 (skip) or unset, got '$FK_SKIP'" >&2; return 2
  fi
  [ "$FK_SKIP" = 0 ] && return 0
  FK_CMD=$(cfg_get "${kind}_floor_test_cmd" "")
  [ -n "$FK_CMD" ] || FK_CMD=$(cfg_get "test_cmd" "")
  if [ -z "$FK_CMD" ]; then
    # a pytest repo has no test_cmd: an empty floor command would pass having run nothing
    echo "✖ ${kind}_floor is set but there is nothing to run on it: declare ${kind}_floor_test_cmd (or test_cmd) in rtc-ship.json" >&2
    return 2
  fi
  return 0
}

floor_config_check() {  # gates()' door: every floor CONFIG error (rc 2) before anything launches —
                        # a late `return 2` would orphan the running pre-flight (final review 2026-12-08)
  local kind frc
  for kind in python shell; do
    floor_kind_cfg "$kind" || return 2
    if [ -z "$FK_VER" ] || [ "$FK_SKIP" = 0 ]; then continue; fi
    # a SET but invalid RTC_*_FLOOR_BIN is a config error; "no interpreter" (rc 1) stays a gate failure
    frc=0
    case $kind in
      python) if [ -n "${RTC_PYTHON_FLOOR_BIN:-}" ]; then floor_python "$FK_VER" >/dev/null || frc=$?; fi ;;
      shell)  if [ -n "${RTC_SHELL_FLOOR_BIN:-}" ]; then floor_shell "$FK_VER" >/dev/null || frc=$?; fi ;;
    esac
    if [ "$frc" = 2 ]; then return 2; fi
  done
  return 0
}

floor_gate() {  # floor_gate <label> <log> <bin> <cmd> <shim-name>... — run <cmd> through gate_once
                # with a fresh mktemp -d dir of <shim-name> → <bin> symlinks FIRST on PATH, so the
                # floor interpreter is what the gate's command resolves (python3/python or bash/sh —
                # this Mac's brew bash 5.3 must never satisfy a bash 3.2 floor, Do-not 8). Exports
                # RTC_FLOOR_PYTHON / RTC_FLOOR_SHELL = <bin>. The shim dir is removed once the gate
                # has been waited on, and by the EXIT trap whatever happens.
  local label=$1 log=$2 bin=$3 cmd=$4; shift 4
  local shim_dir name gcmd grc=0
  # an early failure is a FAILED gate, never the stale GATE_RC of the tests gate before it
  shim_dir=$(mktemp -d) || { GATE_RC=1; GATE_RECOVERED=0; return 1; }
  FLOOR_SHIM_DIRS="$FLOOR_SHIM_DIRS $shim_dir"
  for name in "$@"; do
    if [ "$name" = python ]; then
      # the NAME python must not reach the interpreter as argv[0]: Apple's /usr/bin/python3 is an
      # xcrun trampoline that picks the tool from argv[0] — "unable to find utility python",
      # rc 72, and possibly the CLT install dialog mid-gate. A wrapper keeps argv[0] = <bin>.
      { printf '#!/bin/sh\nexec %s "$@"\n' "$(printf '%q' "$bin")" > "$shim_dir/python" \
          && chmod +x "$shim_dir/python"; } || { rm -rf "$shim_dir"; GATE_RC=1; GATE_RECOVERED=0; return 1; }
    else
      ln -s "$bin" "$shim_dir/$name" || { rm -rf "$shim_dir"; GATE_RC=1; GATE_RECOVERED=0; return 1; }
    fi
  done
  gcmd="export PATH=$(printf '%q' "$shim_dir"):\$PATH"
  case " $* " in *" python3 "*|*" python "*) gcmd="$gcmd; export RTC_FLOOR_PYTHON=$(printf '%q' "$bin")" ;; esac
  case " $* " in
    *" bash "*|*" sh "*)
      # exec through the shim: gate_once's own bash -c is the PATH bash, so without this the
      # command's TOP level would run under brew's 5.x and only its children under the floor
      gcmd="$gcmd; export RTC_FLOOR_SHELL=$(printf '%q' "$bin"); exec bash -c $(printf '%q' "$cmd")" ;;
    *) gcmd="$gcmd; $cmd" ;;
  esac
  gate_once "$label" "$log" "$gcmd" "$PF_PID" || grc=$?
  rm -rf "$shim_dir"
  return "$grc"
}

floor_gates() {  # floor_gates <logdir> — the python_floor and shell_floor gates, serially after the
                 # tests gate. rc: 0 (off or passed), 1 (a gate failure — FLOOR_FAIL_LABEL /
                 # FLOOR_FAIL_LOG name it, the same failed_label/failed_log path as tests (config)),
                 # 2 (config error: a SET but invalid override, or a bad skip value).
  local d=$1 kind ver label bin cmd log errf frc wrc
  FLOOR_FAIL_LABEL=""; FLOOR_FAIL_LOG=""; FLOOR_STALL_SEEN=0; FLOOR_STALLS_RECOVERED=""
  for kind in python shell; do
    floor_kind_cfg "$kind" || return 2   # already checked at the door; kept so this never runs unchecked
    [ -n "$FK_VER" ] || continue
    ver=$FK_VER; label=$FK_LABEL
    if [ "$FK_SKIP" = 0 ]; then
      phase "$kind floor: SKIPPED by $FK_SKIPENV=0"
      FLOOR_SKIPPED=1   # gates() never stamps a tree whose floor was skipped
      continue
    fi
    log="$d/floor-$kind"; errf="$d/floor-$kind.err"
    frc=0; bin=""
    case $kind in
      python) bin=$(floor_python "$ver" 2>"$errf") || frc=$? ;;
      shell)  bin=$(floor_shell "$ver" 2>"$errf") || frc=$? ;;
    esac
    if [ "$frc" = 2 ]; then cat "$errf" >&2; return 2; fi
    if [ "$frc" != 0 ] || [ -z "$bin" ]; then
      # A declared floor with NO interpreter on this machine is a FAILURE, never a quiet skip
      # (Do-not 2): the only skip is <KIND>_FLOOR=0, and it prints.
      cat "$errf" >"$log" 2>/dev/null || :
      phase "✖ $label FAILED — $(head -1 "$errf" 2>/dev/null)"
      FLOOR_FAIL_LABEL=$label; FLOOR_FAIL_LOG=$log
      return 1
    fi
    cmd=$FK_CMD
    timeout_vs_stall_warn "$label" "$cmd"
    case $kind in
      python) floor_gate "$label" "$log" "$bin" "$cmd" python3 python ;;
      shell)  floor_gate "$label" "$log" "$bin" "$cmd" bash sh ;;
    esac
    wrc=$GATE_RC
    if [ "$GATE_RECOVERED" = 1 ]; then
      FLOOR_STALLS_RECOVERED="$FLOOR_STALLS_RECOVERED $label"
      phase "$label: pass (after one recovered stall)"
    elif [ "$wrc" = 125 ]; then
      FLOOR_FAIL_LABEL=$label; FLOOR_FAIL_LOG=$log
      phase "✖ fail-fast: cancelled $label after pre-flight gates failed (RTC_FAIL_FAST=0 runs every gate)"
      return 1
    elif [ "$wrc" = 0 ]; then
      phase "$label: pass"
    elif [ "$wrc" = 124 ]; then
      FLOOR_STALL_SEEN=1; FLOOR_FAIL_LABEL=$label; FLOOR_FAIL_LOG=$log
      phase "✖ $label STALLED — diagnosis in $log.stall"
      return 1
    else
      FLOOR_FAIL_LABEL=$label; FLOOR_FAIL_LOG=$log
      phase "✖ $label FAILED"
      grep -E "FAIL|✖" "$log" | head -10 >&2 || :
      return 1
    fi
  done
  return 0
}

floor_shim_cleanup() {  # the EXIT half of floor_gate's cleanup: a killed run must not leak the
                        # shim dirs the floor gates' PATH pointed at
  local d
  for d in $FLOOR_SHIM_DIRS; do rm -rf "$d" 2>/dev/null || :; done
}

# ----------------------------------------------------------------------------------------------
# Config: DATA comes from rtc-ship.json; COMMANDS come from .rtc/*.sh. Neither is guessed.
# ----------------------------------------------------------------------------------------------

resolve_top() {  # the repo root, or $PWD where there is NO git repo (see below)
  local base=${RTC_REPO_ROOT:-$PWD} t
  t=$(git -C "$base" rev-parse --show-toplevel 2>/dev/null) || :
  printf '%s\n' "${t:-$base}"
}

cfg_get() {  # cfg_get <key> [default] — one scalar out of rtc-ship.json, layered over the
             # user-level defaults template (waypoint rtc-ship-user-level-default)
  local key=$1 def=${2-} top toplevel
  top=$(resolve_top)
  cfg_resolve scalar "$key" "$def"
}

# --- the user-level defaults template (waypoint rtc-ship-user-level-default) -------------------
# One defaults.json under the plugin data dir whose POLICY keys every repo INHERITS: a repo's own
# rtc-ship.json value always wins, and "extends": false opts a repo out entirely. POLICY keys are
# machine/behaviour preferences; a REPO-specific key (paths, names, branches) inside the template
# is a loud config error, exit 2 — the template can never impose one repo's paths on another.
POLICY_KEYS="require_default_branch_checkout reap stall_seconds stall_retries test_workers release_mode release_marks found_lint"
defaults_file() {  # the template path, PURE resolver — the set-but-missing override check lives
                   # in the READ path (cfg_resolve), not here: ensure_defaults_template must be
                   # able to resolve a path whose file does not exist yet (it is about to create it)
  if [ -n "${RTC_DEFAULTS_FILE:-}" ]; then
    printf '%s\n' "$RTC_DEFAULTS_FILE"; return 0
  fi
  if [ -n "${CLAUDE_PLUGIN_DATA:-}" ]; then
    printf '%s\n' "$CLAUDE_PLUGIN_DATA/defaults.json"; return 0
  fi
  printf '%s\n' "$HOME/.claude/plugins/data/run-to-completion/defaults.json"
}
ensure_defaults_template() {  # created on the FIRST ship / ship-config invocation; announced.
  # Never auto-creates at an RTC_DEFAULTS_FILE override path: the override points at a file the
  # operator says EXISTS — silently writing it would mask a typo'd path (the read path's
  # set-but-missing check is what must fire there, not a quiet creation).
  if [ -n "${RTC_DEFAULTS_FILE:-}" ]; then return 0; fi
  local f; f=$(defaults_file)
  if [ ! -f "$f" ]; then
    mkdir -p "$(dirname "$f")" 2>/dev/null || { echo "✖ cannot create the defaults directory for $f" >&2; exit 2; }
    printf '{\n  "require_default_branch_checkout": true\n}\n' > "$f" \
      || { echo "✖ cannot write the defaults template $f" >&2; exit 2; }
    phase "📜 created the user-level defaults template $f — its POLICY keys every repo inherits (\"extends\": false opts a repo out)"
  fi
}
validate_defaults_template() {  # policy keys only; a repo-specific key is a loud config error
  local f; f=$(defaults_file)
  [ -f "$f" ] || return 0
  DEFAULTS_FILE="$f" POLICY_KEYS="$POLICY_KEYS" python3 - <<'PY' || exit 2
import json, os, sys
path = os.environ["DEFAULTS_FILE"]
policy = set(os.environ["POLICY_KEYS"].split())
try:
    d = json.load(open(path))
except Exception as e:
    sys.exit('✖ the defaults template %s is not valid JSON: %s' % (path, e))
if not isinstance(d, dict):
    sys.exit('✖ the defaults template %s must be a JSON object' % path)
bad = sorted(k for k in d if k != "extends" and k not in policy)
if bad:
    sys.exit('✖ the defaults template %s holds repo-specific key(s) %s — the template carries POLICY '
             'keys only (%s)' % (path, ", ".join(bad), ", ".join(sorted(policy))))
PY
}
cfg_resolve() {  # cfg_resolve <scalar|table> [key] [default] — the ONE reader for rtc-ship.json
  # layered with the defaults template: repo value → template policy value → built-in default.
  # scalar mode keeps cfg_get's exact output contract (default when unset, bools as 1/0); table
  # mode prints key<TAB>value<TAB>source rows for --which-config, with the template's FULL PATH —
  # the data dir is the least visible location, so where every value came from must be visible.
  local mode=$1 key=${2-} def=${3-} top dfile
  top=$(resolve_top)
  dfile=$(defaults_file)
  # An override that is SET but missing must fail loudly HERE (the read path) — never fall
  # through to the default location while the operator believes the override is in force.
  if [ -n "${RTC_DEFAULTS_FILE:-}" ] && [ ! -f "$dfile" ]; then
    echo "✖ RTC_DEFAULTS_FILE is set to $dfile but the file is missing — fix the override or unset it" >&2
    exit 2
  fi
  RTC_CFG_FILE="$top/rtc-ship.json" DEFAULTS_FILE="$dfile" POLICY_KEYS="$POLICY_KEYS" \
    python3 - "$mode" "$key" "$def" <<'PY'
import json, os, sys
mode, key, default = sys.argv[1], sys.argv[2], sys.argv[3]
policy = set(os.environ["POLICY_KEYS"].split())
def load(p):
    try:
        return json.load(open(p))
    except Exception:
        return {}
repo = load(os.environ["RTC_CFG_FILE"])
extends = repo.get("extends") is not False
df = os.environ["DEFAULTS_FILE"]
tmpl = load(df) if (extends and os.path.isfile(df)) else {}
def source_of(k):
    if k in repo:
        note = ""
        if k in tmpl:
            note = " (overrides template: %s)" % json.dumps(tmpl[k])
        return repo[k], "repo" + note
    if k in tmpl:
        return tmpl[k], "template"
    return None, "built-in default"
if mode == "table":
    print("defaults template: %s" % (df if os.path.isfile(df) else df + " (absent)"))
    for k in sorted((policy | set(repo)) - {"extends"}):
        v, src = source_of(k)
        print("%s\t%s\t%s" % (k, json.dumps(v) if v is not None else "<unset>", src))
else:
    v, _ = source_of(key)
    if v is None:
        print(default)
    elif isinstance(v, bool):
        print("1" if v else "0")
    else:
        print(v)
PY
}

cfg_get_raw() {  # cfg_get_raw <key> [default] — the RAW json value (arrays/objects stay intact)
  local key=$1 def=${2-} top
  top=$(resolve_top)
  RTC_CFG_FILE="$top/rtc-ship.json" python3 - "$key" "$def" <<'PY'
import json, os, sys
key, default = sys.argv[1], sys.argv[2]
try:
    with open(os.environ["RTC_CFG_FILE"]) as f:
        v = json.load(f).get(key)
except Exception:
    v = None
print(json.dumps(v) if v is not None else default)
PY
}

# --- ship policy keys (design 2026-12-07): release_mode / release_marks / found_lint -----------
# POLICY keys like the ones above: legal in the repo's rtc-ship.json AND in the defaults template,
# repo wins. Unlike the mechanical keys they carry a built-in default, so the ship works on a repo
# that never onboarded — but an invalid value anywhere exits 2, never falls through, and
# --policy-missing tells ship-config which questions the repo still has to answer.
policy_validate() {  # every resolved policy value is legal, and the combination is legal
  local top dfile
  top=$(resolve_top); dfile=$(defaults_file)
  if [ -n "${RTC_DEFAULTS_FILE:-}" ] && [ ! -f "$dfile" ]; then
    echo "✖ RTC_DEFAULTS_FILE is set to $dfile but the file is missing — fix the override or unset it" >&2
    exit 2
  fi
  RTC_CFG_FILE="$top/rtc-ship.json" DEFAULTS_FILE="$dfile" python3 - <<'PY' || exit 2
import json, os, sys
ALLOWED = {
    "release_mode": ["branch-backup", "dev-push", "pre-release", "full-ship"],
    "release_marks": ["tags-and-releases", "tags", "none"],
    "found_lint": ["umbrella", "fix"],
}
def load(p):
    # Every route calls policy_validate at top level, so THIS is where an unparseable config must
    # stop the run: the other readers run inside $(…) and would ship on defaults (waypoint
    # rtc-ship-unparseable-rtc-ship). A MISSING file stays legal.
    if not os.path.exists(p):
        return {}
    try:
        d = json.load(open(p))
    except Exception as e:
        sys.exit("✖ %s is not valid JSON: %s — fix it; a broken config never ships on defaults" % (p, e))
    if not isinstance(d, dict):
        sys.exit("✖ %s must be a JSON object" % p)
    return d
repo = load(os.environ["RTC_CFG_FILE"])
extends = repo.get("extends") is not False
df = os.environ["DEFAULTS_FILE"]
tmpl = load(df) if (extends and os.path.isfile(df)) else {}
import re
for k in ("python_floor", "shell_floor"):
    if k in repo and not (isinstance(repo[k], str) and re.match(r"^[0-9]+\.[0-9]+$", repo[k])):
        sys.exit('✖ rtc-ship.json: "%s": %s is not a "major.minor" string such as "3.9" (a JSON number '
                 '3.10 would read as 3.1)' % (k, json.dumps(repo[k])))
vals = {}
for k, allowed in ALLOWED.items():
    if k in repo:
        v, src = repo[k], "rtc-ship.json"
    elif k in tmpl:
        v, src = tmpl[k], "defaults template %s" % df
    else:
        continue
    if v not in allowed:
        sys.exit("✖ %s: \"%s\": '%s' is not one of %s" % (src, k, v, ", ".join(allowed)))
    vals[k] = v
if vals.get("release_mode") == "pre-release" and vals.get("release_marks") == "none":
    sys.exit('✖ pre-release needs a tag — release_marks "none" is invalid with release_mode "pre-release"')
PY
}

policy_get() {  # policy_get <key> — resolved value, built-in default when neither file sets it
  local key=$1
  policy_validate
  case $key in
    release_mode)   cfg_get "$key" "full-ship" ;;
    release_marks)  cfg_get "$key" "tags-and-releases" ;;
    found_lint)     cfg_get "$key" "umbrella" ;;
    *) echo "✖ policy_get: unknown policy key $key" >&2; exit 2 ;;
  esac
}

policy_missing() {  # policy keys absent from the REPO's rtc-ship.json — template values do not count
  local top
  top=$(resolve_top)
  policy_validate
  RTC_CFG_FILE="$top/rtc-ship.json" python3 - <<'PY'
import json, os
try:
    repo = json.load(open(os.environ["RTC_CFG_FILE"]))
except Exception:
    repo = {}
if not isinstance(repo, dict):
    repo = {}
for k in ("release_mode", "release_marks", "found_lint"):
    if k not in repo:
        print(k)
PY
}

# --- hold operations (design 2026-12-07): set / record-dogfood / lift, all via ship-config ------
hold_op_prelude() {  # hold_op_prelude <wt> — cd, worktree + canonical checks, policy validation; sets WT BR
  WT=$1
  cd "$WT" 2>/dev/null || { echo "✖ no such directory: $WT" >&2; exit 2; }
  WT=$(pwd)
  [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = "true" ] || { echo "✖ $WT is not inside a git work tree" >&2; exit 2; }
  local gd cgd
  gd=$(git rev-parse --absolute-git-dir 2>/dev/null) || { echo "✖ $WT is not inside a git work tree" >&2; exit 2; }
  cgd=$(git rev-parse --git-common-dir 2>/dev/null) || exit 2
  cgd=$(cd "$cgd" 2>/dev/null && pwd -P) || exit 2
  if [ "$gd" = "$cgd" ]; then
    echo "✖ $WT is the canonical checkout — run hold operations from a linked worktree" >&2; exit 2
  fi
  ensure_defaults_template; validate_defaults_template; policy_validate
  BR=$(git branch --show-current)
  [ -n "$BR" ] || { echo "✖ $WT is on a detached HEAD — create a branch first" >&2; exit 2; }
}
dogfood_receipt() {  # dogfood_receipt <branch> — receipt path in the shared git dir (never committed)
  printf '%s/rtc/dogfood/%s.receipt\n' "$(git rev-parse --git-common-dir)" "$(printf '%s' "$1" | sed 's#/#__#g')"
}
cmd_set_hold() {  # --set-hold <wt> "<reason>" — commit .rtc/HOLD, backup-push the branch
  hold_op_prelude "$1"
  local reason=$2 def
  def=$(resolve_default_branch "$WT")
  if [ "$BR" = "$def" ]; then
    echo "✖ a hold belongs to a feature branch, not the default branch ($def)" >&2; exit 2
  fi
  git remote get-url origin >/dev/null 2>&1 \
    || { echo "✖ no remote: choose local-only or add a private remote" >&2; exit 2; }
  [ -z "$(git status --porcelain -uall)" ] || { echo "✖ $WT is dirty — commit or set aside first" >&2; exit 1; }
  mkdir -p .rtc
  printf '%s\nheld-since: %s\nlift: ship-config only, after a release-shaped dogfood\n' "$reason" "$(date +%F)" > .rtc/HOLD
  git add .rtc/HOLD
  git commit -q -m "chore(hold): hold $BR for release approval" || { echo "✖ could not commit .rtc/HOLD" >&2; exit 1; }
  if ! git push -q origin "$BR"; then
    echo "✖ backup push refused (origin/$BR diverged) — the hold IS committed locally; resolve it, never force" >&2
    exit 1
  fi
  phase "held $BR for release approval (.rtc/HOLD committed and pushed) — lift via ship-config after a release-shaped dogfood"
}
cmd_record_dogfood() {  # --record-dogfood <wt> <evidence-file> — receipt naming the CURRENT HEAD
  hold_op_prelude "$1"
  local ev=$2 ev_abs head built rf h
  { [ -f "$ev" ] && [ -s "$ev" ]; } || { echo "✖ evidence file missing or empty: $ev" >&2; exit 1; }
  [ -z "$(git status --porcelain -uall)" ] || { echo "✖ $WT is dirty — the receipt must name a clean tree" >&2; exit 1; }
  ev_abs=$(cd "$(dirname "$ev")" && pwd)/$(basename "$ev")
  built="plain checkout"
  if [ -x .rtc/pre-package.sh ]; then
    ./.rtc/pre-package.sh || { echo "✖ .rtc/pre-package.sh failed — no receipt written" >&2; exit 1; }
    built="pre-package"
  fi
  head=$(git rev-parse HEAD)
  rf=$(dogfood_receipt "$BR")
  mkdir -p "$(dirname "$rf")"
  h=$(shasum -a 256 "$ev_abs" 2>/dev/null || sha256sum "$ev_abs"); h=${h%% *}
  { printf 'commit %s\n' "$head"
    printf 'date %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'built: %s\n' "$built"
    printf 'evidence: %s\n' "$ev_abs"
    printf 'sha256 %s\n' "$h"
  } > "$rf"
  phase "dogfood receipt: $rf (commit $head, built: $built)"
}
cmd_lift_hold() {  # --lift-hold <wt> — remove .rtc/HOLD only with a CURRENT-HEAD receipt
  hold_op_prelude "$1"
  git cat-file -e HEAD:.rtc/HOLD 2>/dev/null \
    || { echo "✖ $BR carries no committed .rtc/HOLD — nothing to lift" >&2; exit 1; }
  [ -z "$(git status --porcelain -uall)" ] || { echo "✖ $WT is dirty — commit or set aside first" >&2; exit 1; }
  git remote get-url origin >/dev/null 2>&1 \
    || { echo "✖ no remote: choose local-only or add a private remote" >&2; exit 2; }
  local rf rcommit head
  rf=$(dogfood_receipt "$BR")
  [ -f "$rf" ] || { echo "✖ no dogfood receipt for $BR — run --record-dogfood <wt> <evidence> after a release-shaped dogfood first" >&2; exit 1; }
  rcommit=$(sed -n 's/^commit //p' "$rf"); rcommit=${rcommit%%$'\n'*}
  head=$(git rev-parse HEAD)
  if [ "$rcommit" != "$head" ]; then
    echo "✖ dogfood receipt is for $rcommit, HEAD is $head — re-run the dogfood" >&2; exit 1
  fi
  git rm -q .rtc/HOLD
  git commit -q -m "chore(hold): lift $BR after a release-shaped dogfood" -m "Rtc-Dogfood-Receipt: $rcommit" \
    || { echo "✖ could not commit the lift" >&2; exit 1; }
  if ! git push -q origin "$BR"; then
    echo "✖ backup push refused (origin/$BR diverged) — the lift IS committed locally; resolve it, never force" >&2
    exit 1
  fi
  phase "hold lifted on $BR (receipt $rcommit) — the next ship merges normally"
}

# ----------------------------------------------------------------------------------------------
# The version gate. The repo's OWN test wins when it has one; otherwise the config's declared
# surfaces are checked here. Both paths print the table and both exit non-zero on a split — the
# point of this script is that the gate cannot be skipped by not running it.
# ----------------------------------------------------------------------------------------------

resolve_default_branch() {  # resolve_default_branch <repo> — config, then origin/HEAD, then main
  # ONE resolver for the ship and for --which-config, so the tests can ask the real script.
  local b
  b=$(cfg_get "default_branch" "")
  [ -n "$b" ] || b=$(git -C "$1" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')
  printf '%s\n' "${b:-main}"
}

roadmap_target() {  # roadmap_target <file> read|write [new-version] — the ONE resolver for gate AND bump
  # The gate and the bump MUST resolve the same target or they drift (waypoint
  # run-to-completion-bump: on free-agents 0.50.2 two separate implementations disagreed and
  # the bump rewrote a historical version in the preamble). Resolution order:
  #   1. a '## Current released version'-style heading: the first version token in its section
  #      (free-agents docs/ROADMAP.md keeps the version in backticks on the line AFTER the
  #      heading; the preamble above cites historical versions that must never be rewritten)
  #   2. else the first VERSIONED heading
  #   3. else the first version-shaped token (legacy plain-prose roadmaps)
  # read prints the current version (empty = no target, which the GATE treats as a failure);
  # write rewrites exactly that occurrence, atomically.
  python3 - "$@" <<'PY'
import os, re, sys
path, mode = sys.argv[1], sys.argv[2]
newv = sys.argv[3] if len(sys.argv) > 3 else None
if mode not in ("read", "write") or (mode == "write" and not newv):
    sys.exit("usage: roadmap_target <file> read|write [new-version]")
text = open(path).read()
lines = text.splitlines(keepends=True)
ver = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")

def write_atomic(data):
    tmp = path + ".bump-tmp"
    with open(tmp, "w") as fh:
        fh.write(data)
    os.replace(tmp, path)

# 1) 'Current released version' section — from the heading line up to the next heading
for i, ln in enumerate(lines):
    if re.match(r"^##+[ \t]+.*current[ \t]+released[ \t]+version.*$", ln, re.I):
        end = len(lines)
        for k in range(i + 1, len(lines)):
            if re.match(r"^##+", lines[k]):
                end = k
                break
        for j in range(i, end):
            m = ver.search(lines[j])
            if m:
                if mode == "read":
                    print(m.group(0))
                else:
                    lines[j] = lines[j][:m.start()] + newv + lines[j][m.end():]
                    write_atomic("".join(lines))
                    print("  current-version line -> %s" % newv)
                sys.exit(0)
        # the heading exists but its section holds no version: EMPTY is the answer (the gate
        # fails on it) — never fall through to a historical token below the section
        if mode == "read":
            sys.exit(0)
        sys.exit('✖ %s: the "current released version" section holds no version' % path)
# 2) first versioned heading
m = re.search(r"^##+[ \t]+\[?[0-9]+\.[0-9]+\.[0-9]+\]?[^\n]*$", text, re.M)
if m:
    if mode == "read":
        print(ver.search(m.group(0)).group(0))
    else:
        head = ver.sub(newv, m.group(0), count=1)
        write_atomic(text[:m.start()] + head + text[m.end():])
        print("  heading -> %s" % head.splitlines()[0])
    sys.exit(0)
# 3) legacy plain prose: the first version token anywhere
m = ver.search(text)
if mode == "read":
    if m:
        print(m.group(0))
    sys.exit(0)
if not m:
    sys.exit("✖ %s holds no version to replace" % path)
write_atomic(text[:m.start()] + newv + text[m.end():])
print("  first version -> %s" % newv)
PY
}

extra_surface() {  # extra_surface <top> <surfaces-json> read|write [new-version]
  # The ONE resolver for extra_version_surfaces, shared by version_gate (read) and bump_versions
  # (write) — the roadmap_target lesson: two implementations drift (waypoint
  # rtc-ship-extra-version-surfaces). 1.4.2 shipped the resolver inline; 1.5.0 moves it into
  # bin/rtc_version_surface.py (a standalone CLI the tests can call directly) and strengthens it:
  # json with an explicit "key" targets that dotted path depth-aware (a nested decoy with the same
  # key is never touched); without a key the FIRST "version" field in document order wins (the
  # 1.4.2 contract, kept); toml-package stays scoped to the [package] table; cargo-lock REFUSES a
  # crate duplicated across [[package]] blocks instead of silently picking one; writes validate
  # every surface BEFORE writing any (a broken third surface cannot leave a half-bump) and
  # re-extract as a post-write check. Same argv contract, same "path<TAB>version" reads, same
  # empty-extraction-is-failure rule. Argument order is translated: the function takes
  # <top> <surfaces> read|write [new], the script takes <mode> <top> <surfaces> [new].
  local top=$1 surfaces=$2 mode=$3
  if [ "$mode" = write ]; then
    python3 "$RTC_SHIP_DIR/rtc_version_surface.py" write "$top" "$surfaces" "$4"
  else
    python3 "$RTC_SHIP_DIR/rtc_version_surface.py" read "$top" "$surfaces"
  fi
}

bump_versions() {  # bump_versions <version> [title] — rewrite EXACTLY the surfaces rtc-ship.json declares
  # Split from the check on 2026-10-31 (waypoint rtc-ship-sh-split-the-version): --versions-only
  # verifies and writes nothing; this action writes. Hand-bumping N surfaces is the drift the gate
  # exists to prevent — the 0.49.3 handoff even assumed --versions-only bumps.
  local v=$1 btitle=${2:-} top manifest changelog vfile roadmap
  top=$(resolve_top)
  published_tag_check "$top" "$(cfg_get "tag_prefix" "")" "$v" || return 1   # before any write
  manifest=$(cfg_get "manifest" ".claude-plugin/plugin.json")
  changelog=$(cfg_get "changelog" "CHANGELOG.md")
  vfile=$(cfg_get "version_file" "")
  roadmap=$(cfg_get "roadmap" "")
  python3 - "$top" "$manifest" "$changelog" "$vfile" "$v" "$btitle" "$RTC_SHIP_DIR" <<'PY' || return 1
import datetime, os, re, sys
top, manifest, changelog, vfile, v, btitle, ship_dir = sys.argv[1:8]
sys.path.insert(0, ship_dir)
from rtc_changelog import mask

def write_atomic(path, data):
    # tmp + os.replace: a crash mid-write must not truncate the surface (council review
    # 2026-10-31 caught the direct open(...,"w") truncating on failure)
    tmp = path + ".bump-tmp"
    with open(tmp, "w") as fh:
        fh.write(data)
    os.replace(tmp, path)

# manifest: first "version" field only, indent preserved — a full json round-trip would reformat
# the whole file and bury the bump in a whitespace diff.
# An explicitly EMPTY manifest ("manifest": "") is the plain-repo path the gate already honours
# (1.6.3): there is no manifest to write. Joining "" used to open the repo DIRECTORY and die with
# IsADirectoryError, so --bump-versions never worked on a plain repo (found 2026-11-28).
if manifest:
    mp = os.path.join(top, manifest)
    lines = open(mp).read().splitlines(keepends=True)
    out, done = [], False
    for ln in lines:
        if not done and '"version"' in ln:
            ln = re.sub(r'("version"\s*:\s*")[^"]*(")', r'\g<1>' + v + r'\g<2>', ln, count=1)
            done = True
        out.append(ln)
    if not done:
        sys.exit('✖ no "version" field in ' + mp)
    write_atomic(mp, "".join(out))
    print("  %s -> %s" % (manifest, v))
else:
    print("  (no manifest declared — plain repo, nothing to write there)")
# changelog: a NEW top entry in the file's own heading style (version, bracket, and date all
# inherited from the current top VERSIONED heading), unless an entry for v already exists
# (idempotent). The style source must be a VERSIONED heading — with `## [Unreleased]` on top
# the old `^##+\s.*$` match copied the word "Unreleased" and produced a versionless entry.
cp = os.path.join(top, changelog) if changelog else ""
if cp and os.path.exists(cp):
    text = open(cp).read()
    # Both searches run over mask(text): fenced lines blanked IN PLACE (same length), so a fenced
    # `## x.y.z` example is neither "an existing entry" (the bump skipped writing one) nor the
    # style source / insertion point (the entry landed inside the fence), while m.start() and
    # m.group(0) stay valid in the real text (2026-11-27).
    unf = mask(text)
    if not re.search(r'^#+\s+\[?' + re.escape(v) + r'\]?(\s|$)', unf, re.M):
        m = re.search(r'^##+\s+\[?[0-9]+\.[0-9]+\.[0-9]+\]?[^\n]*$', unf, re.M)
        if m:
            # Insert directly above the previous release entry — correct whether or
            # not a title/comment block precedes it (the old re.M title search matched
            # ANY '#' line and could insert mid-file).
            newhead = re.sub(r'[0-9]+\.[0-9]+\.[0-9]+', v, m.group(0), count=1)
            newhead = re.sub(r'20\d\d-\d\d-\d\d', datetime.date.today().isoformat(), newhead)
            # C2 (2026-11-29): the subtitle is the TITLE ARGUMENT — never the previous entry's
            # (cost-tracker 0.25.1 shipped "<0.25.0's subtitle>", the title landing as a bullet).
            # Keep the inherited structure (level, brackets, date) and cut everything after the
            # date — or after the version, when the style carries no date — then add the title
            # as the only subtitle. The body keeps the placeholder the door refuses to publish.
            parts = re.split(r'\s+—\s+', newhead)
            newhead = parts[0] + (" — " + parts[1] if len(parts) > 1 and re.fullmatch(r"20\d\d-\d\d-\d\d", parts[1]) else "")
            if btitle:
                newhead += " — " + btitle
            entry = newhead + "\n\n- (release notes go here)\n"
            pos = m.start()
        else:
            # First release: no versioned heading yet — insert after the leading
            # title/comment block (never at an arbitrary mid-file '#' line). The title
            # match must be a REAL H1 — `#[^#]` — so a `## [0.50.1]`-style heading can
            # never be swallowed into the lead block and the entry land AFTER it
            # (waypoint run-to-completion-bump).
            newhead = "## [%s] — %s" % (v, datetime.date.today().isoformat())
            if btitle:
                newhead += " — " + btitle
            entry = newhead + "\n\n- (release notes go here)\n"
            lead = re.match(r'(?:[ \t]*\n|#[^#\n][^\n]*\n|<!--[\s\S]*?-->[^\n]*\n)+', text)
            pos = lead.end() if lead else 0
        write_atomic(cp, text[:pos] + entry + ("\n" if pos else "") + text[pos:])
        print("  %s -> new top entry: %s" % (changelog, newhead))
    else:
        print("  %s already has a %s entry — not duplicated" % (changelog, v))
# version_file: declared -> write (create if absent; the gate fails on declared-but-absent)
if vfile:
    write_atomic(os.path.join(top, vfile), v + "\n")
    print("  %s -> %s" % (vfile, v))
PY
  # roadmap through the ONE shared resolver — the gate reads the very same target, so the
  # two can never disagree again (waypoint run-to-completion-bump).
  if [ -n "$roadmap" ] && [ -e "$top/$roadmap" ]; then
    roadmap_target "$top/$roadmap" write "$v" || return 1
  fi
  # extra_version_surfaces through the ONE shared resolver as well — bump and gate must read and
  # write the same targets (waypoint rtc-ship-extra-version-surfaces).
  local extras
  extras=$(cfg_get_raw "extra_version_surfaces" "")
  if [ -n "$extras" ] && [ "$extras" != '""' ]; then
    extra_surface "$top" "$extras" write "$v" || return 1
  fi
  # 1.10.0: the repo's optional post-bump hook regenerates files that EMBED the version but are not
  # surfaces (free-agents' portable/ failed the gate after 0.70.1, 0.70.2 and 0.72.0's bumps).
  # Every bump passes here, so the regeneration cannot be forgotten; a present hook must run.
  local hook="$top/.rtc/post-bump.sh" hrc
  # -L too: a dangling symlink is a present-but-broken hook (-e follows the link and says "absent")
  if [ -e "$hook" ] || [ -L "$hook" ]; then
    if [ ! -x "$hook" ]; then
      echo "✖ .rtc/post-bump.sh exists but is not executable (or is a broken link) — fix or remove it" >&2
      return 1
    fi
    if ! cd "$top" 2>/dev/null; then
      echo "✖ cannot enter $top to run .rtc/post-bump.sh" >&2
      return 1
    fi
    cd - >/dev/null || true
    echo "  running .rtc/post-bump.sh (RTC_VERSION=$v)"
    # relative after the cd: a relative $top (no-git fallback of resolve_top) must not resolve twice
    ( cd "$top" && RTC_VERSION="$v" ./.rtc/post-bump.sh )
    hrc=$?
    if [ "$hrc" -ne 0 ]; then
      echo "✖ .rtc/post-bump.sh failed (rc=$hrc) — the bump is incomplete" >&2
      return 1
    fi
    echo "  post-bump hook changed:"
    # a listing is information: it must never turn a completed bump into a failure (pipefail)
    { git -C "$top" status --porcelain 2>/dev/null || echo "(git status unavailable)"; } | sed 's/^/    /'
  fi
  return 0
}

version_gate() {
  # THE SAME resolver cfg_get uses, and for the same reason: an installed plugin cache is a plain
  # directory with no .git anywhere above it, and so is an extracted release tarball. Letting `git
  # rev-parse` fail left `top` EMPTY, so every surface was read through "/" and came back "<none>"
  # — a consistent tree reported as disagreeing. Found by dogfooding installed 0.6.6.
  local top; top=$(resolve_top)
  if [ -x "$top/tests/test_version_consistency.sh" ]; then
    if ! bash "$top/tests/test_version_consistency.sh"; then
      echo "✖ version surfaces disagree (the repo's own test) — ship refused" >&2; return 1
    fi
    changelog_shape_gate "$top" "$(cfg_get "changelog" "CHANGELOG.md")" || return 1
    derived_freshness_gate "$top" || return 1
    return 0
  fi
  # No repo test: check what the config declares. A repo that declares fewer surfaces than it has
  # will drift, but a repo that declares NONE gets a manifest+changelog check rather than nothing.
  local manifest changelog vfile roadmap want mv cv vv rv anchor
  manifest=$(cfg_get "manifest" ".claude-plugin/plugin.json")
  changelog=$(cfg_get "changelog" "CHANGELOG.md")
  vfile=$(cfg_get "version_file" "")
  roadmap=$(cfg_get "roadmap" "")
  mv=$(python3 -c "import json,sys;print(json.load(open('$top/$manifest')).get('version',''))" 2>/dev/null || echo "")
  # BOTH heading styles: Keep-a-Changelog permits `## 1.2.3` and `## [1.2.3]`, and this repo's own
  # CHANGELOG uses the unbracketed form while free-agents' uses brackets. Read through the shared
  # fence-aware scanner: a fenced `## x.y.z` example above the top entry read as the version and
  # refused a consistent tree (2026-11-27). No entry / no file = empty, which the gate reports.
  cv=$(python3 "$RTC_SHIP_DIR/rtc_changelog.py" top "$top/$changelog" 2>/dev/null || true)
  vv=""; [ -n "$vfile" ] && [ -f "$top/$vfile" ] && vv=$(tr -d '[:space:]' < "$top/$vfile")
  # The roadmap surface resolves through the SAME helper the bump writes with — 'Current
  # released version' section first, then first versioned heading, then first token — two
  # separate implementations drifted apart on free-agents 0.50.2 (waypoint
  # run-to-completion-bump).
  rv=""; [ -n "$roadmap" ] && [ -f "$top/$roadmap" ] && rv=$(roadmap_target "$top/$roadmap" read)
  if [ -z "$manifest" ]; then
    # 1.6.3 plain-repo path: no manifest is declared, so anchor on the declared version_file
    # (or the changelog when there is none) — previously the empty manifest path read as
    # "<none>" and refused every plain repo without its own tests/test_version_consistency.sh.
    if [ -n "$vfile" ] && [ -f "$top/$vfile" ]; then mv="$vv"; else mv="$cv"; fi
  fi
  # The surface every other one is compared against, NAMED as what it is: on a plain repo it is
  # the version file or the changelog, and calling it "manifest" (with an empty label line) sent
  # readers looking for a plugin.json that does not exist (2026-11-28).
  anchor=$manifest
  if [ -z "$anchor" ]; then
    if [ -n "$vfile" ] && [ -f "$top/$vfile" ]; then anchor=$vfile; else anchor=$changelog; fi
  fi
  [ -n "$manifest" ] && echo "  $manifest : ${mv:-<none>}"
  echo "  $changelog (top entry) : ${cv:-<none>}"
  [ -n "$vfile" ] && echo "  $vfile : ${vv:-<none>}"
  [ -n "$roadmap" ] && echo "  $roadmap : ${rv:-<none>}"
  local bad=0
  # An EMPTY extraction is a FAILURE, never a pass. A gate that cannot find its input and then
  # declares success is worse than no gate — it let a planted split through on the first run of
  # this script, because an unreadable changelog silently skipped its comparison.
  if [ -z "$mv" ]; then echo "✖ no version in ${anchor:-<no anchor declared>}" >&2; bad=1; fi
  if [ -z "$changelog" ]; then
    # A repo may legitimately have no changelog at all (echoprism: package.json, no CHANGELOG.md).
    # Saying so beats failing on a file that was never promised.
    echo "  (no changelog declared — not checked)"
    cv=$mv
  elif [ -z "$cv" ]; then echo "✖ no numbered heading found in $changelog" >&2; bad=1
  elif [ "$cv" != "$mv" ]; then echo "✖ changelog top is $cv, $anchor says $mv" >&2; bad=1; fi
  # A DECLARED surface that yields no version fails like the manifest and changelog do — the same
  # empty-extraction rule, which these two used to skip (2026-10-25 review).
  if [ -n "$vfile" ] && [ ! -f "$top/$vfile" ]; then echo "✖ $vfile is declared in the config but absent" >&2; bad=1
  elif [ -n "$vfile" ] && [ -z "$vv" ]; then echo "✖ $vfile is declared but holds no version" >&2; bad=1
  elif [ -n "$vv" ] && [ "$vv" != "$mv" ]; then echo "✖ $vfile says $vv, $anchor says $mv" >&2; bad=1; fi
  if [ -n "$roadmap" ] && [ -f "$top/$roadmap" ] && [ -z "$rv" ]; then
    echo "✖ $roadmap is declared but holds no version" >&2; bad=1
  elif [ -n "$roadmap" ] && [ -f "$top/$roadmap" ] && [ "$rv" != "$mv" ]; then
    echo "✖ $roadmap says $rv, $anchor says $mv" >&2; bad=1
  fi
  # extra_version_surfaces read through the SAME resolver the bump writes with; a declared
  # surface that is absent or yields no version fails like every other surface.
  local extras ex_out ep ev
  extras=$(cfg_get_raw "extra_version_surfaces" "")
  if [ -n "$extras" ] && [ "$extras" != '""' ]; then
    if ex_out=$(extra_surface "$top" "$extras" read); then
      while IFS=$'\t' read -r ep ev; do
        [ -n "$ep" ] || continue
        echo "  $ep : ${ev:-<none>}"
        if [ -z "$ev" ]; then echo "✖ $ep is declared but holds no version" >&2; bad=1
        elif [ "$ev" != "$mv" ]; then echo "✖ $ep says $ev, $anchor says $mv" >&2; bad=1; fi
      done <<<"$ex_out"
    else
      echo "✖ extra_version_surfaces could not be read (declared surfaces must exist)" >&2; bad=1
    fi
  fi
  changelog_shape_gate "$top" "$changelog" || bad=1
  derived_freshness_gate "$top" || bad=1
  return "$bad"
}

changelog_shape_gate() {  # obs 0208: a populated [Unreleased] above the top versioned entry,
  local top=$1
  local changelog=$2               # or a placeholder-only top body, fails — the release notes
  [ "${RTC_SKIP_SHAPE_GATE:-0}" = 1 ] && return 0   # bump flow: shape is enforced at ship time
  [ -n "$changelog" ] || return 0  # must be where the release-notes reader will read them.
  [ -f "$top/$changelog" ] || return 0
  # --allow-placeholder: right after a bump the top body IS the placeholder and the publish
  # door below refuses it separately; the [Unreleased]-above-top check applies at every gate.
  if ! python3 "$RTC_SHIP_DIR/rtc_changelog.py" check --allow-placeholder "$top/$changelog"; then
    echo "✖ CHANGELOG shape would ship notes in the wrong place — refused (obs 0208)" >&2
    return 1
  fi
  return 0
}

derived_freshness_gate() {  # obs 0190: a derived artefact that must match its source fails at
  local top=$1 bp="$top/scripts/build-portable.py"  # this FAST door, never only in the full
  [ -f "$bp" ] || return 0                          # suite (17 min there, seconds here).
  if ! python3 "$bp" --check >/dev/null 2>&1; then
    echo "✖ derived artefact drifted (portable/ stale) — regenerate, commit, THEN re-ship:" >&2
    echo "    python3 scripts/build-portable.py && git add portable && git commit -m 'chore: rebuild portable'" >&2
    return 1
  fi
  return 0
}

# ----------------------------------------------------------------------------------------------
# tag_gate — the COMMITTED tree the tag will land on must carry $V on every declared surface.
# The door and version_gate read the WORKTREE; tag_gate reads `git show <ref>:<path>`, because the
# tag lands on the COMMIT, never on worktree state. 2026-11-28 (free-agents v0.65.0): the release
# rebase dropped the bump commit, so every surface still AGREED — on the previous version — and
# tag v0.65.0 landed on a commit reading 0.64.2, invisible to version-keyed installers until the tag
# was moved. Same readers as version_gate (rtc_changelog.py, roadmap_target, extra_surface): no
# second implementation to drift. A declared surface ABSENT at the ref, or yielding no version,
# is a FAILURE, never a pass (the empty-extraction rule).
# ----------------------------------------------------------------------------------------------
tag_gate() {  # tag_gate <repo> <ref> — exit 0 iff every declared surface at <ref> equals $V
  local repo=$1 ref=$2 tmp m c vf r extras p bad=0
  m=$(cfg_get "manifest" ".claude-plugin/plugin.json")
  c=$(cfg_get "changelog" "CHANGELOG.md")
  vf=$(cfg_get "version_file" "")
  r=$(cfg_get "roadmap" "")
  extras=$(cfg_get_raw "extra_version_surfaces" "")
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/rtc-tag-gate.XXXXXX")
  # An EXPLICITLY EMPTIED key ("manifest": "") means "this repo has no such surface" (the
  # plain-repo convention) — the same reading version_gate gives. An empty path must never reach
  # the extraction loop: `>"$tmp/"` is "Is a directory" (found by test_ship_any_checkout.sh).
  local paths=()
  [ -n "$m" ] && paths+=("$m")
  [ -n "$c" ] && paths+=("$c")
  [ -n "$vf" ] && paths+=("$vf")
  [ -n "$r" ] && paths+=("$r")
  if [ -n "$extras" ] && [ "$extras" != '""' ]; then
    while IFS= read -r p; do
      case "$p" in ''|'"'*) continue ;; esac
      paths+=("$p")
    done < <(python3 -c 'import json,sys
try: a = json.loads(sys.argv[1])
except Exception: a = []
if not isinstance(a, list): a = []
print("\n".join(e["path"] for e in a if isinstance(e, dict) and e.get("path")))' "$extras" 2>/dev/null)
  fi
  for p in "${paths[@]}"; do
    [ -n "$p" ] || continue
    case "$p" in */*) mkdir -p "$tmp/${p%/*}" ;; esac
    if ! git -C "$repo" show "$ref:$p" >"$tmp/$p" 2>/dev/null; then
      echo "✖ $p is declared but ABSENT at $ref" >&2
      bad=1
    fi
  done
  local mv cv vv rv ex_out ep ev
  mv=""; [ -n "$m" ] && [ -f "$tmp/$m" ] && mv=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('version',''))" "$tmp/$m" 2>/dev/null || echo "")
  cv=""; [ -n "$c" ] && [ -f "$tmp/$c" ] && cv=$(python3 "$RTC_SHIP_DIR/rtc_changelog.py" top "$tmp/$c" 2>/dev/null || true)
  vv=""; [ -n "$vf" ] && [ -f "$tmp/$vf" ] && vv=$(tr -d '[:space:]' < "$tmp/$vf")
  rv=""; [ -n "$r" ] && [ -f "$tmp/$r" ] && rv=$(roadmap_target "$tmp/$r" read)
  echo "  tag_gate @ $ref  (shipping ${PREFIX}${V}):"
  [ -n "$m" ] && echo "    $m : ${mv:-<none>}"
  [ -n "$c" ] && echo "    $c (top entry) : ${cv:-<none>}"
  [ -n "$vf" ] && echo "    $vf : ${vv:-<none>}"
  [ -n "$r" ] && echo "    $r : ${rv:-<none>}"
  if [ -n "$m" ]; then
    if [ -z "$mv" ]; then echo "✖ no version in $m at $ref" >&2; bad=1
    elif [ "$mv" != "$V" ]; then echo "✖ $m says $mv at $ref, shipping ${PREFIX}${V}" >&2; bad=1; fi
  fi
  if [ -n "$c" ]; then
    if [ -z "$cv" ]; then echo "✖ no numbered heading in $c at $ref" >&2; bad=1
    elif [ "$cv" != "$V" ]; then echo "✖ $c top is $cv at $ref, shipping ${PREFIX}${V}" >&2; bad=1; fi
  fi
  if [ -n "$vf" ]; then
    if [ -z "$vv" ]; then echo "✖ $vf holds no version at $ref" >&2; bad=1
    elif [ "$vv" != "$V" ]; then echo "✖ $vf says $vv at $ref, shipping ${PREFIX}${V}" >&2; bad=1; fi
  fi
  if [ -n "$r" ] && [ -f "$tmp/$r" ]; then
    if [ -z "$rv" ]; then echo "✖ $r holds no version at $ref" >&2; bad=1
    elif [ "$rv" != "$V" ]; then echo "✖ $r says $rv at $ref, shipping ${PREFIX}${V}" >&2; bad=1; fi
  fi
  if [ -n "$extras" ] && [ "$extras" != '""' ]; then
    if ex_out=$(extra_surface "$tmp" "$extras" read); then
      while IFS=$'\t' read -r ep ev; do
        [ -n "$ep" ] || continue
        echo "    $ep : ${ev:-<none>}"
        if [ -z "$ev" ]; then echo "✖ $ep declared but holds no version at $ref" >&2; bad=1
        elif [ "$ev" != "$V" ]; then echo "✖ $ep says $ev at $ref, shipping ${PREFIX}${V}" >&2; bad=1; fi
      done <<<"$ex_out"
    else
      echo "✖ extra_version_surfaces could not be read at $ref (declared surfaces must exist)" >&2; bad=1
    fi
  fi
  rm -rf "$tmp"
  return "$bad"
}

# Tags are a SHARED namespace: concurrent sessions ship the same repo. Asked of ORIGIN, never of the
# local tag list (a fetch only follows tags into fetched history), at every point that commits to a
# version: --bump-versions, the door, and again right before `git tag` (another session can publish
# while the gates run). Without it the non-atomic push lands the default branch and THEN rejects the
# tag — merged, never tagged — and a version below the newest one shipped as a confusing older tag
# (free-agents v0.64.3 vs v0.65.0, 2026-11-28; rtc v1.8.3, 2026-12-05).
published_tag_check() {  # published_tag_check <repo> <prefix> <version> — 0 iff free and newest
  local repo=$1 pfx=$2 v=$3 tags
  git -C "$repo" remote get-url origin >/dev/null 2>&1 || return 0   # no origin: no shared namespace
  tags=$(git -C "$repo" ls-remote --tags --refs origin 2>/dev/null) || {
    echo "✖ could not list the tags origin has published — refusing ${pfx}${v} unchecked; fix the remote and re-run" >&2
    return 1
  }
  printf '%s\n' "$tags" | python3 -c '
import re, sys
pfx, v = sys.argv[1], sys.argv[2]
names = [l.split("refs/tags/", 1)[1] for l in sys.stdin.read().splitlines() if "refs/tags/" in l]
def semver(s):
    return tuple(map(int, s.split("."))) if re.fullmatch(r"\d+\.\d+\.\d+", s) else None
def version_of(name):  # compared by VALUE: an empty prefix still sees "v1.2.3", "0.03.0" == "0.3.0"
    if pfx:
        return semver(name[len(pfx):]) if name.startswith(pfx) else None
    return semver(name[1:] if name.startswith("v") else name)
pub = [(version_of(n), n) for n in names if version_of(n)]
dup = [n for n in names if n == pfx + v] + [n for t, n in pub if t == semver(v)]
if dup:
    print("✖ %s%s is already published on origin as %s — another ship owns it; bump to the next version" % (pfx, v, dup[0]), file=sys.stderr)
    sys.exit(1)
if pub and semver(v) and semver(v) < max(pub)[0]:
    print("✖ %s%s is lower than the newest published tag %s — bump above it" % (pfx, v, max(pub)[1]), file=sys.stderr)
    sys.exit(1)
' "$pfx" "$v"
}

# ----------------------------------------------------------------------------------------------
# The suite gates: parallel pytest, plus a tree stamp so a tree that already passed is not re-run.
# A repo's own extra gates go in .rtc/pre-flight.sh (free-agents' litellm/picker venvs, say).
# ----------------------------------------------------------------------------------------------

worktree_tree() {  # the tree id of what the suites will actually read: the WORKING tree
  # Keyed on HEAD^{tree}, uncommitted edits rode on an earlier stamp and --test-only skipped them
  # (measured 2026-10-27). Hash the working tree into a TEMPORARY index (seeded from the real one
  # for git's stat cache) so the real index is never touched. A clean tree hashes to HEAD^{tree},
  # so the ship path's stamp lookup is unchanged; ignored files are, rightly, not part of the key.
  local idx id rc
  idx=$(mktemp) || return 1
  rm -f "$idx"; cp "$(git rev-parse --git-path index)" "$idx" 2>/dev/null || :
  id=$(GIT_INDEX_FILE=$idx git add -A -- ':/' 2>/dev/null && GIT_INDEX_FILE=$idx git write-tree); rc=$?
  rm -f "$idx"
  [ "$rc" = 0 ] && [ -n "$id" ] || return 1
  printf '%s\n' "$id"
}

gates() {
  local tree stamp d rc=0 pids=() names=() out ff
  local stall_seen=0 wrc failed_label="" failed_log="" stalls_recovered=""
  tree=$(worktree_tree) || { echo "✖ could not hash the working tree for the test stamp" >&2; return 1; }
  stamp="$(git rev-parse --git-common-dir)/rtc-tested/$tree"
  if [ -e "$stamp" ]; then
    phase "tests: tree ${tree:0:10} already passed every gate ($(date -r "$stamp" '+%H:%M')) — skipped"
    return 0
  fi
  # The stall window is resolved BEFORE anything launches: a SET but invalid override aborts here
  # (naming its source) as a CONFIG error — exit 2 at every caller, matching the header vocabulary —
  # never after its gate command is already running, which would orphan the command this function
  # is about to supervise.
  stall_seconds >/dev/null || return 2
  # The retry count is resolved at the same door: a SET but invalid value is a CONFIG error —
  # return 2 (exit 2 at every caller) before any gate launches, never a silent default.
  stall_retries >/dev/null || return 2
  # The fail-fast policy is resolved at the same door: a SET but invalid value is a CONFIG
  # error — return 2 (exit 2 at every caller) before any gate launches, never a silent default.
  ff=$(fail_fast) || return 2
  FF=$ff
  BG_RC=""
  # The floor gates' CONFIG is resolved at the same door: a bad skip value, a SET but invalid
  # RTC_*_FLOOR_BIN, or a floor with nothing to run is exit 2 BEFORE the suite or pre-flight start.
  FLOOR_SKIPPED=0
  floor_config_check || return 2
  # Worker count: env, then rtc-ship.json's test_workers, then 12. The config key was documented
  # and never read (2026-10-27) — a SET but invalid value now aborts rather than falling through.
  local workers src
  if [ -n "${RTC_TEST_WORKERS:-}" ]; then workers=$RTC_TEST_WORKERS; src=RTC_TEST_WORKERS
  else workers=$(cfg_get "test_workers" "12"); src="rtc-ship.json test_workers"; fi
  case "$workers" in
    ''|*[!0-9]*|0) echo "✖ $src must be a positive integer, got '$workers'" >&2; return 2 ;;
  esac
  d=$(mktemp -d)
  # Pre-flight runs ALONGSIDE the main suite, not before it: its suites are the ones the main
  # collection skips (a second venv's), so the two are disjoint, and serially every ship waited
  # ~2 minutes for it. Its output goes to a log and is shown when it fails.
  PF_PID=""
  if [ -x .rtc/pre-flight.sh ]; then
    timeout_vs_stall_warn "pre-flight gates" "$(cat .rtc/pre-flight.sh)"
    ./.rtc/pre-flight.sh </dev/null >"$d/pre-flight" 2>&1 &
    PF_PID=$!
  fi
  # How this repo's tests run is the REPO'S business, not the tool's assumption. A pytest suite is
  # the default, but a repo of shell suites would otherwise collect nothing and exit 5 — so the
  # command comes from the config, and an UNCOLLECTED suite is a failure, never a silent pass.
  local test_cmd; test_cmd=$(cfg_get "test_cmd" "")
  if [ -n "$test_cmd" ]; then
    # A test_cmd whose FINAL, unpiped segment quotes an interpreter call inside echo '…' prints
    # the suite command and never runs it — the gate then passes on trees whose suite is red
    # (2026-11-16: brief-agents' rtc-ship.json shipped exactly this shape; v0.2.4's gate
    # stamped a 4-failure tree green). A quoted pytest/python at the unpiped tail of a test_cmd
    # is never intentional: refuse it as a config error, before any gate launches.
    if printf '%s' "$test_cmd" | grep -qE "echo[[:space:]]+['\"].*(pytest|python3?|python).*['\"][[:space:]]*$"; then
      echo "✖ rtc-ship.json test_cmd ends in a quoted echo of an interpreter call — that suite is never run, so the gate would pass vacuous. Unquote it (run it directly, or pipe the echo into parallel):" >&2
      printf '%s\n' "$test_cmd" | grep -oE "echo[[:space:]]+['\"][^'\"]*" >&2
      return 2
    fi
    timeout_vs_stall_warn "tests (config)" "$test_cmd"
    gate_once "tests (config)" "$d/main" "$test_cmd" "$PF_PID" || return 2
    wrc=$GATE_RC
    if [ "$GATE_RECOVERED" = 1 ]; then
      stalls_recovered="$stalls_recovered tests (config)"
      phase "tests (config): pass (after one recovered stall)"
    elif [ "$wrc" = 125 ]; then
      # Ended by a sibling's failure (fail-fast): this gate was cancelled, not failed on its own.
      rc=1; failed_label="tests (config)"; failed_log="$d/main"
      if [ "$FF" = 1 ]; then
        phase "✖ fail-fast: cancelled tests (config) after pre-flight gates failed (RTC_FAIL_FAST=0 runs every gate)"
      fi
    elif [ "$wrc" = 0 ]; then
      # obs 0241: the verdict includes HOW MANY suites it executed — a test_cmd pipe bound to
      # its last segment once ran 1 of 14 suites for weeks with exit 0. Fail on zero result
      # lines, and on exactly 1 when the repo has more than one tests/test_* file.
      # The result-line vocabulary covers pytest/shell summaries AND node --test's own
      # (`ℹ tests/pass/fail`, `# tests/pass/fail`, `not ok`) — 2026-12-14: node --test prints
      # `ℹ tests 2 / ℹ pass 2 / ℹ fail 0`, no "passed/failed", so a GREEN node suite read as
      # "0 recognisable result lines" and failed. Escape hatch: a custom test_cmd whose runner
      # prints none of these must print a recognisable summary line, or the guard reads 0.
      local n_suites n_res
      n_suites=$(find tests -maxdepth 1 -name 'test_*' 2>/dev/null | wc -l | tr -d ' '); n_suites=${n_suites:-0}
      n_res=$(grep -cE 'passed|failed|ALL PASS|FAILED|FAILURES|no tests ran|ℹ (tests|pass|fail) |# (tests|pass|fail) |^not ok ' "$d/main" 2>/dev/null || true)
      n_res=${n_res:-0}
      # One pytest summary ('N passed … in 1.23s') covers EVERY tests/test_*.py it collected, so
      # it accounts for all of them, not one suite (2026-12-12: wys 0.17.1 refused on 549 green).
      local n_cov n_py n_pysum n_js n_nodsum
      n_cov=$n_res
      n_pysum=$(grep -cE '[0-9]+ (passed|failed)[^ ]*.* in [0-9]+(\.[0-9]+)?s' "$d/main" 2>/dev/null || true)
      if [ "${n_pysum:-0}" -gt 0 ]; then
        n_py=$(find tests -maxdepth 1 -name 'test_*.py' 2>/dev/null | wc -l | tr -d ' ')
        n_cov=$(( n_cov - n_pysum + ${n_py:-0} ))
      fi
      # node --test likewise prints ONE summary block covering every test file it ran — account
      # for it like the pytest summary, so `node --test tests/*.test.mjs` over several files is
      # not read as "one suite".
      n_nodsum=$(grep -cE '(ℹ|#) (tests|pass|fail) ' "$d/main" 2>/dev/null || true)
      if [ "${n_nodsum:-0}" -gt 0 ]; then
        n_js=$(find tests -maxdepth 1 \( -name 'test_*.mjs' -o -name 'test_*.js' -o -name 'test_*.cjs' \) 2>/dev/null | wc -l | tr -d ' ')
        n_cov=$(( n_cov - n_nodsum + ${n_js:-0} ))
      fi
      # The count guard is about tests/test_* fan-out: a repo with no test files and a custom
      # test_cmd (harness repos, scratch fixtures) has nothing to count against.
      if [ "$n_suites" -gt 0 ] && { [ "$n_res" = 0 ] || { [ "$n_suites" -gt 1 ] && [ "$n_cov" -le 1 ]; }; }; then
        rc=1; failed_label="tests (config)"; failed_log="$d/main"
        phase "✖ tests (config) FAILED — only $n_res recognisable result line(s) for $n_suites suite file(s) (obs 0241: a fan-out that ran one suite is not a pass)"
        grep -E "FAIL|✖" "$d/main" | head -10 >&2 || :
      else
        phase "tests (config): pass ($n_res result line(s), $n_suites suite file(s))"
      fi
    elif [ "$wrc" = 124 ]; then
      rc=1; stall_seen=1; failed_label="tests (config)"; failed_log="$d/main"
      phase "✖ tests (config) STALLED — diagnosis in $d/main.stall"
    else
      rc=1; failed_label="tests (config)"; failed_log="$d/main"
      phase "✖ tests (config) FAILED"; grep -E "FAIL|✖" "$d/main" | head -10 >&2 || :   # a quiet log has no FAIL lines; grep's 1 must not errexit before the cancel/tail
    fi
    # fail-fast: a FINAL failure (not 125, where the sibling already ended this gate) cancels the
    # still-running pre-flight; the pytest loop below skips its remaining gates the same way.
    if [ "$rc" != 0 ] && [ "$wrc" != 125 ]; then ff_cancel_pf "$failed_label"; fi
  else
    # pytest where it is installed: the pipx location first (where this machine's lives), then PATH,
    # then the active interpreter's module. Never a single hardcoded path (2026-10-25 review).
    local pyt=() pcmd
    if [ -x "$HOME/.local/bin/pytest" ]; then pyt=("$HOME/.local/bin/pytest")
    elif command -v pytest >/dev/null 2>&1; then pyt=(pytest)
    else pyt=(python3 -m pytest); fi
    pcmd=$(printf '%q ' "${pyt[@]}")"-q tests -p no:cacheprovider -n $workers"
    names+=(main); pids+=(launch)
  fi
  local i
  for i in "${!pids[@]}"; do
    # watch_gate waits FIRST, so the log is complete before it is classified; a stall is named
    # here and resolved to rc 124 at gates()' exit, an ordinary failure classifies as before.
    # gate_once adds the single automatic retry of a STALLED gate (stall_retries).
    gate_once "pytest ${names[$i]}" "$d/${names[$i]}" "$pcmd" "$PF_PID" || return 2
    wrc=$GATE_RC
    if [ "$GATE_RECOVERED" = 1 ]; then
      stalls_recovered="$stalls_recovered pytest ${names[$i]}"
      phase "pytest ${names[$i]}: pass (after one recovered stall)"
    elif [ "$wrc" = 125 ]; then
      rc=1; failed_label="pytest ${names[$i]}"; failed_log="$d/${names[$i]}"
      if [ "$FF" = 1 ]; then
        phase "✖ fail-fast: cancelled pytest ${names[$i]} after pre-flight gates failed (RTC_FAIL_FAST=0 runs every gate)"
      fi
    elif [ "$wrc" = 124 ]; then
      rc=1; stall_seen=1; failed_label="pytest ${names[$i]}"; failed_log="$d/${names[$i]}"
      phase "✖ pytest ${names[$i]} STALLED — diagnosis in $d/${names[$i]}.stall"
    elif [ "$wrc" != 0 ]; then
      rc=1; failed_label="pytest ${names[$i]}"; failed_log="$d/${names[$i]}"
      phase "✖ pytest ${names[$i]} FAILED: $(grep -E 'passed|failed|error' "$d/${names[$i]}" | tail -1)"
      grep -E '^(FAILED|ERROR) ' "$d/${names[$i]}" | head -10 >&2 || :   # same errexit guard as the config branch
    elif grep -q "no tests ran" "$d/${names[$i]}"; then
      # fail-fast needs the label here too: the cancel line and the baseline read failed_label /
      # failed_log, and this branch is a failure (QC 2026-12-03: an empty label printed
      # "after  failed" and the baseline diagnosed an empty log).
      rc=1; failed_label="pytest ${names[$i]}"; failed_log="$d/${names[$i]}"
      phase "✖ pytest ${names[$i]} collected NO tests — declare a test_cmd in rtc-ship.json"
    else
      phase "pytest ${names[$i]}: $(grep -E 'passed|failed' "$d/${names[$i]}" | tail -1)"
    fi
    if [ "$rc" != 0 ] && [ "$wrc" != 125 ]; then ff_cancel_pf "$failed_label"; fi
    if [ "$FF" = 1 ] && [ "$rc" != 0 ]; then break; fi   # fail-fast: skip the remaining gates
  done
  # The floor gates (rtc-ship.json "python_floor" / "shell_floor"): the suite must also pass on
  # the declared interpreter floor, run UNDER that interpreter. Serial, after the tests
  # gate (config or pytest) PASSED, through the same gate_once / failed_label / fail-fast path as tests (config) — a floor
  # failure is an ordinary gate failure; a declared floor with no interpreter on the machine
  # FAILS with a root-free install hint, never skips quietly (Do-not 2).
  if [ "$rc" = 0 ] && ! { [ "$FF" = 1 ] && [ -n "$BG_RC" ] && [ "$BG_RC" != 0 ]; }; then
    # Vendored door-kit drift gate (floor rollout 2026-12-09, Task 5): a repo that vendored
    # lib/door/ carries door-kit.json with the source checksums; the ship re-checks them so a
    # hand-edit to a vendored copy fails here. No door-kit.json = no gate (opt-in per repo).
    if [ -f lib/door/door-kit.json ]; then
      local dkcmd="bin/door-kit check ."
      timeout_vs_stall_warn "door-kit check" "$dkcmd"
      gate_once "door-kit check" "$d/door-kit" "$dkcmd" "$PF_PID" || return 2
      wrc=$GATE_RC
      if [ "$GATE_RECOVERED" = 1 ]; then
        stalls_recovered="$stalls_recovered door-kit check"
        phase "door-kit check: pass (after one recovered stall)"
      elif [ "$wrc" = 125 ]; then
        rc=1; failed_label="door-kit check"; failed_log="$d/door-kit"
      elif [ "$wrc" = 124 ]; then
        rc=1; stall_seen=1; failed_label="door-kit check"; failed_log="$d/door-kit"
        phase "✖ door-kit check STALLED — diagnosis in $d/door-kit.stall"
      elif [ "$wrc" = 0 ]; then
        phase "door-kit check: pass"
      else
        rc=1; failed_label="door-kit check"; failed_log="$d/door-kit"
        phase "✖ door-kit check FAILED — the vendored lib/door/ drifted from door-kit.json"
      fi
      if [ "$rc" != 0 ] && [ "$wrc" != 125 ]; then ff_cancel_pf "$failed_label"; fi
    fi
    local frc=0
    if [ "$rc" = 0 ]; then floor_gates "$d" || frc=$?; fi
    if [ "$frc" = 2 ]; then return 2; fi
    if [ "$frc" != 0 ]; then
      rc=1; failed_label="$FLOOR_FAIL_LABEL"; failed_log="$FLOOR_FAIL_LOG"
      if [ "$FLOOR_STALL_SEEN" = 1 ]; then stall_seen=1; fi
      if [ -n "$FLOOR_STALLS_RECOVERED" ]; then stalls_recovered="$stalls_recovered$FLOOR_STALLS_RECOVERED"; fi
      ff_cancel_pf "$failed_label"
    fi
  fi
  if [ -n "$PF_PID" ]; then
    local retries
    retries=$(stall_retries) || return 2
    if [ -n "$BG_RC" ]; then GATE_RC=$BG_RC; GATE_RECOVERED=0   # watch_gate already reaped it (125 path)
    else watch_maybe_retry "pre-flight gates" "$d/pre-flight" "./.rtc/pre-flight.sh" "$PF_PID" "$retries"; fi
    wrc=$GATE_RC
    if [ "$GATE_RECOVERED" = 1 ]; then
      stalls_recovered="$stalls_recovered pre-flight gates"
      phase "pre-flight gates: pass (after one recovered stall)"
    elif [ "$wrc" = 124 ]; then
      rc=1; stall_seen=1; failed_label="pre-flight gates"; failed_log="$d/pre-flight"
      phase "✖ pre-flight gates STALLED — diagnosis in $d/pre-flight.stall"
    elif [ "$wrc" = 0 ]; then phase "pre-flight gates: pass"
    else rc=1; failed_label="pre-flight gates"; failed_log="$d/pre-flight"
         phase "✖ pre-flight gates FAILED"; tail -30 "$d/pre-flight" >&2; fi
  fi
  # A recovered stall is recorded LOUDLY at the end of the run too — never let a retry hide a
  # real deadlock: the .attempt1.stall reports stay next to the gate logs.
  if [ -n "$stalls_recovered" ]; then
    phase "⚠ recovered stalls this run:$stalls_recovered — read the .attempt1.stall reports"
  fi
  # RTC_BASELINE=1: diagnosis only — re-run the failed gate on origin/<default> and label its
  # failed lines branch-only vs pre-existing. Never changes rc.
  if [ "$rc" != 0 ] && [ "${RTC_BASELINE:-0}" = 1 ] && [ -n "$failed_label" ]; then
    baseline_classify "$failed_label" "$failed_log"
  fi
  # Stamp only the tree that was tested: an edit DURING the run means neither the tree the suites
  # started on nor the one now on disk is proven green.
  if [ "$rc" = 0 ] && [ "$(worktree_tree)" != "$tree" ]; then
    phase "tests passed, but the working tree changed during the run — NOT stamped; rerun to cache it"
    if [ -n "$stalls_recovered" ]; then
      # Same dangling-promise rule as the recovered-green branch below: the run's own output named
      # <log>.attempt1.stall, so keep $d even though the tree is not stamped.
      phase "⚠ recovered-stall artefacts kept in $d (tree changed mid-run; not stamped)"
    else
      rm -rf "$d"
    fi
  elif [ "$rc" = 0 ] && [ "$FLOOR_SKIPPED" = 1 ]; then
    # A skipped floor never stamps: the stamp would serve the NEXT run — without the skip — as
    # green, and the declared floor would never run again for this tree (final review 2026-12-08).
    phase "tests passed, but a floor gate was SKIPPED — NOT stamped, so the next run checks the floor"
    if [ -n "$stalls_recovered" ]; then phase "⚠ recovered-stall artefacts kept in $d"; else rm -rf "$d"; fi
  elif [ "$rc" = 0 ] && [ -n "$stalls_recovered" ]; then
    # Green WITH a recovered stall: the tree IS stamped, but the first attempt's artefacts stay
    # on disk — the recovered line promised a diagnosis in <log>.attempt1.stall, and cleaning $d
    # here would turn that promise into a dangling path.
    mkdir -p "$(dirname "$stamp")"; touch "$stamp"
    phase "⚠ recovered-stall artefacts kept in $d (not cleaned up: the run was green)"
  elif [ "$rc" = 0 ]; then mkdir -p "$(dirname "$stamp")"; touch "$stamp"; rm -rf "$d"
  else echo "✖ tests failed — full logs kept in $d" >&2; fi
  # A stall is the more urgent failure: 124 (the timeout(1) convention) whenever ANY gate stalled,
  # over an ordinary 1 — resolved at this single exit so no later failure site can clobber it.
  if [ "$rc" != 0 ] && [ "$stall_seen" = 1 ]; then rc=124; fi
  return "$rc"
}

hook() {  # hook <name> — run a repo hook if it is present and executable
  local name=$1
  if [ -x ".rtc/$name" ]; then
    if "./.rtc/$name"; then phase "hook $name: pass"; return 0
    else phase "✖ hook $name FAILED"; return 1; fi
  fi
  return 0
}

# --- what a worktree may be reaped without losing anything -----------------------------------
# Harmonised with watch-your-step's worktree-remove guard (bin/watch-your-step.py on branch
# fix/block-worktree-remove-ignored: CACHE_DIRS, _is_cache_path, _dir_is_all_cache). The general
# rules are deliberately DUPLICATED rather than shared: these two repos have no dependency on each
# other, and this routine is the AUTOMATIC one. A reaper that leans on a guard written for manual
# commands has its safety installed by luck — it would be safe only while watch-your-step happens
# to be installed. So this decides on its own, and the shared rules are pinned by the tests below.
#   - .DS_Store and *.pyc are noise anywhere;
#   - a path is excused by a DIRECTORY component: `venv/x` is cache, `myvenv/plan.md` is NOT — a
#     substring match would excuse `myvenv/` too, which is exactly the second half of the trap;
#   - git COLLAPSES a wholly-ignored directory to `sub/`, so the name alone cannot separate a
#     Finder-junk directory from a ledger holding the only copy of something. A collapsed dir is
#     therefore INSPECTED, never judged by its name (unless its name is itself a cache dir).
#   - an ignored file byte-identical to the same path in the canonical checkout is not information
#     this worktree alone holds. This generalises fa-ship.sh's config.local.sh special case, which
#     had to be dropped on porting: hardcoding one repo's path would have left every other repo
#     looking protected while protecting nothing.
CACHE_DIRS="__pycache__ .pytest_cache .ruff_cache .mypy_cache .venv venv node_modules dist build"

cleanup_is_cache() {  # cleanup_is_cache <relpath> — noise a reaper may drop without a backup?
  local p=$1 base rest part
  base=${p##*/}
  case "$base" in .DS_Store|*.pyc) return 0 ;; esac
  rest=${p%/*}
  [ "$rest" = "$p" ] && return 1   # a bare filename: no directory component can excuse it
  while [ -n "$rest" ]; do
    part=${rest%%/*}
    case " $CACHE_DIRS " in *" $part "*) return 0 ;; esac
    [ "$part" = "$rest" ] && break
    rest=${rest#*/}
  done
  return 1
}

cleanup_identical_to_main() {  # does $MAIN already hold this exact file, byte for byte?
  [ -f "$1" ] && [ -f "$MAIN/${1#"$WT"/}" ] && cmp -s "$1" "$MAIN/${1#"$WT"/}"
}

cleanup_collapsed() {  # print the PRECIOUS files inside a git-collapsed ignored directory
  local p=$1 prefix=${1%/} d rel
  d="$WT/$prefix"
  [ -d "$d" ] || return 0
  # Files and symlinks only: an empty directory and one holding nothing but subdirectories of
  # noise both lose nothing, and `find -type d` would name them as if they did.
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    cleanup_is_cache "$prefix/$rel" && continue
    cleanup_identical_to_main "$d/$rel" && continue
    printf '%s\n' "$prefix/$rel"
  done < <(cd "$d" 2>/dev/null && find . -mindepth 1 \( -type f -o -type l \) 2>/dev/null | sed 's|^\./||')
}

cleanup_extra() {  # print one RELATIVE path per line for everything a reaper would destroy that is
                   # NOT noise. EMPTY output = reap without a backup. A non-zero EXIT = "cannot
                   # tell", which the caller must refuse to read as "safe".
  local p
  # pipefail is load-bearing here: a `git status` that fails makes this whole function fail, so the
  # caller keeps the worktree instead of guessing that nothing precious was in it.
  # NOT --untracked-files=all: with it git names ignored files individually and the COLLAPSED
  # '!! sub/' form never appears — which made cleanup_collapsed dead code and let both halves of the
  # trap pass without the inspection ever running (measured: mutating cleanup_collapsed into an
  # immediate `return 0` left every test green). Without -uall git collapses a wholly-ignored
  # directory, that is the form inspection actually judges, and the ship's own dirty check has
  # already refused a worktree holding untracked files, so nothing untracked can reach here anyway.
  # quotePath=false: with the default git C-quotes a non-ASCII name ('!! "caf\303\251.local.md"'),
  # the backup loop's -e test then fails on the quoted literal, and a mere skip would let
  # `worktree remove --force` destroy the only copy (measured 2026-10-28). Bytes <0x20 and '"'/'\\'
  # stay quoted even with quotePath=false — those hit the cannot-tell rule in cleanup() below.
  git -C "$WT" -c core.quotePath=false status --porcelain --ignored 2>/dev/null \
    | sed -n -e 's/^!! //p' -e 's/^?? //p' \
    | while IFS= read -r p; do
        [ -n "$p" ] || continue
        case "$p" in
          */) cleanup_collapsed "$p" ;;
          *)  if cleanup_is_cache "$p"; then continue; fi
              if cleanup_identical_to_main "$WT/$p"; then continue; fi
              printf '%s\n' "$p" ;;
        esac
      done
}

# --- proving a shipped branch's content is on the default branch -------------------------------
# The rebase rewrites every branch commit (same patch-ids, new shas), so after the fast-forward
# merge origin/<branch>'s tip is usually NOT an ancestor of origin/<default>, and watch-your-step's
# git-level branch-delete guard (a pre-push hook installed in the global git config) rightly
# refuses the cleanup's `git push --delete` — the branch's commits would be reachable from no
# other ref. That refusal is why shipped branches piled up on origin (free-agents 0.66.1/0.67.0,
# cost-tracker; found 2026-11-29). Deleting is still safe once the CONTENT is provably on the
# default branch, three ways:
#   ancestor: origin/<branch> is already contained — the no-op-rebase shape;
#   tree:     its tip's tree equals a commit's tree in the range this ship added to the default
#             branch — the content is there verbatim;
#   patch-id: every commit it carries that the default branch does not already contain has its
#             `git patch-id --stable` in that range — a rebase preserves patch-ids, so the
#             rebased copies match.
# The range is bounded by PRE_SHIP_DEFAULT (the default tip captured before the rebase): a match
# there is one THIS ship put on the default branch, never some old commit a later revert undid.
# An empty or merge diff carries no patch-id — unprovable, so the branch is kept. Only on a proof
# is the deletion made through the guard's SANCTIONED override (WYS_ALLOW_BRANCH_DELETE=1: the
# guard exempts deletions only, so its force-push refusal stays armed). Without a proof the branch
# is KEPT and announced — never deleted blind, never force-pushed.
branch_proofs_on_default() {  # branch_proofs_on_default <branch> — print the proof and return 0, or return 1
  local b=$1 upstream="origin/$DEFAULT_BRANCH" bt c commits patch pid range_pids
  if git merge-base --is-ancestor "origin/$b" "$upstream" 2>/dev/null; then
    echo "its tip is already an ancestor of $upstream"
    return 0
  fi
  bt=$(git rev-parse --verify --quiet "origin/$b^{tree}") || return 1
  # The tagged release commit is ON the default branch (pushed with it): a tree match means the
  # branch content is verbatim there — the squash-merged shape, whose changes never appear in any
  # single commit of this ship's own range.
  if [ -n "${PREFIX:-}${V:-}" ] \
     && [ "$(git rev-parse --verify --quiet "${PREFIX}${V}^{commit}^{tree}" 2>/dev/null)" = "$bt" ]; then
    echo "its tip's tree matches the tagged release ${PREFIX}${V}"
    return 0
  fi
  [ -n "$PRE_SHIP_DEFAULT" ] || return 1
  for c in $(git rev-list "$upstream" "^$PRE_SHIP_DEFAULT"); do
    if [ "$(git rev-parse --verify --quiet "$c^{tree}")" = "$bt" ]; then
      echo "its tip's tree matches $upstream's new history"
      return 0
    fi
  done
  # -r --root: -p already implies -r, but the intent is spelled out — a top-level truncation would
  # hash a partial diff. A diff with no @@ hunks (empty, mode-only, rename-only) hashes to a
  # filename-shaped id that can collide across different changes: unprovable, keep the branch.
  range_pids=$(git rev-list "$upstream" "^$PRE_SHIP_DEFAULT" | while IFS= read -r c; do
      git diff-tree -p -r --root "$c" | git patch-id --stable | awk '{print $1}'
    done)
  # A FAILED enumeration must never read as an EMPTY one: a rev-list failure here would otherwise
  # skip the loop and vacuously "prove" the branch (review, 2026-11-29).
  commits=$(git rev-list "origin/$b" --not "$upstream") || return 1
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    patch=$(git diff-tree -p -r --root "$c") || return 1
    printf '%s\n' "$patch" | grep -q '^@@' || return 1
    pid=$(printf '%s\n' "$patch" | git patch-id --stable | awk '{print $1}')
    [ -n "$pid" ] || return 1
    printf '%s\n' "$range_pids" | grep -qx "$pid" || return 1
  done <<< "$commits"
  echo "every commit it carries is on $upstream by patch-id"
  return 0
}

cleanup_delete_origin_branch() {  # delete origin/$BR only when its content is provably on $DEFAULT_BRANCH
  local proof
  if proof=$(branch_proofs_on_default "$BR"); then
    # The override is the guard's own sanctioned remedy for a deliberate deletion, and the push is
    # a pure --delete, so nothing else in it could ride the exemption.
    if WYS_ALLOW_BRANCH_DELETE=1 git push -q origin --delete "$BR"; then
      phase "cleanup: deleted origin/$BR (content proven: $proof)"
    fi
  else
    echo "⚠ cleanup: KEPT origin/$BR — no proof its content is on $DEFAULT_BRANCH (not an ancestor, no tree or patch-id match in this ship's range; a concurrent push may have landed there). Delete it by hand once verified." >&2
  fi
}

cleanup() {  # after a CONFIRMED release: reap the shipped worktree, its branch, and every branch
             # whose content is already on the default branch. Ported from fa-ship.sh, whose
             # routine has run in production since 2026-10-23; the CHANGELOG has advertised this
             # step since 0.7.0 and the generalization silently dropped it.
  local upstream="origin/$DEFAULT_BRANCH" in_wt b r extra bk list rel bk_ok n=0
  # Never the canonical checkout: a ship must not delete the tree every other worktree is measured
  # against. (Shipping $MAIN itself is a caller error; refusing is cheaper than recovering.)
  if [ "$WT" = "$MAIN" ]; then
    echo "⚠ cleanup: $WT is the canonical checkout — not touched" >&2
    return 0
  fi
  git fetch -q --prune origin
  in_wt=$(git worktree list --porcelain | sed -n 's#^branch refs/heads/##p')
  # The shipped worktree itself, only when its branch is fully merged AND the tree is clean. A
  # dirty or unmerged worktree is kept, and says so — never removed silently.
  if ! extra=$(cleanup_extra); then
    echo "⚠ cleanup: kept $WT (could not tell what it would lose)" >&2
  elif ! git merge-base --is-ancestor "$BR" "$upstream"; then
    echo "⚠ cleanup: kept $WT ($BR is not merged into $upstream)" >&2
  elif [ -n "$(git -C "$WT" status --porcelain)" ]; then
    echo "⚠ cleanup: kept $WT (the tree is dirty)" >&2
  elif [ -z "$extra" ]; then
    git worktree remove --force "$WT" \
      && phase "⚠ worktree $WT no longer exists — any shell or session whose cwd is inside it is orphaned; cd elsewhere (e.g. cd ~) before the next command" \
      && git branch -q -D "$BR" \
      && phase "cleanup: removed worktree $WT and branch $BR"
    REAPED_WT="$WT"   # obs 0212: the finale must announce the reap, not only the log
    if git ls-remote --exit-code --heads origin "$BR" >/dev/null 2>&1; then
      cleanup_delete_origin_branch
    fi
  else
    # Deletion is allowed ONLY after a timestamped backup of every uncommitted file that would be
    # lost. Measured 2026-10-24: a removed worktree once took an uncommitted handover with it, so
    # the routine must not lose data even where a human might have run --force.
    # EVERY step of the backup is checked by hand: this function runs as `cleanup || …`, and bash
    # switches set -e OFF for the whole body of a function called on the left of `||`. Unchecked, a
    # failed mkdir/cp printed "backed up" and went on to `worktree remove --force` — measured
    # 2026-10-28 (rehearsal p7): the only copy of an ignored file was destroyed.
    bk="${RTC_BACKUP_DIR:-$HOME/.claude/backups/worktrees}/$(basename "$WT")-$(date +%Y%m%d-%H%M%S)"
    list=$extra
    bk_ok=1
    mkdir -p "$bk" 2>/dev/null || bk_ok=0
    if [ "$bk_ok" = 1 ]; then
      while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        # A LISTED path that does not exist is "cannot tell", never "skip": a name git still
        # C-quotes (control chars survive quotePath=false) fails this -e test on the quoted
        # literal, and a skip would let the remove below destroy the only copy (measured
        # 2026-10-28, rehearsal p7). Keep the worktree instead.
        [ -e "$WT/$rel" ] || [ -L "$WT/$rel" ] || { bk_ok=0; break; }
        { mkdir -p "$bk/$(dirname "$rel")" && cp -R "$WT/$rel" "$bk/$rel"; } 2>/dev/null \
          || { bk_ok=0; break; }
        n=$((n + 1))
      done <<< "$list"
    fi
    if [ "$bk_ok" = 0 ]; then
      echo "⚠ cleanup: kept $WT (backup failed, or a listed file was missing — cannot tell what removal would lose); nothing was removed" >&2
    else
      # Count COPIED files, not listed lines: the log once reported the listed count after a
      # skipped copy, so "backed up N" could name files the backup never held.
      phase "cleanup: backed up $n file(s) to $bk"
      git worktree remove --force "$WT" \
        && phase "⚠ worktree $WT no longer exists — any shell or session whose cwd is inside it is orphaned; cd elsewhere (e.g. cd ~) before the next command" \
        && git branch -q -D "$BR" \
        && phase "cleanup: removed worktree $WT (backed up first)"
      if git ls-remote --exit-code --heads origin "$BR" >/dev/null 2>&1; then
        cleanup_delete_origin_branch
      fi
    fi
  fi
  # Every OTHER local branch already on the default branch, except one a worktree still has
  # checked out — a concurrent session may be standing in it.
  # MERGEDNESS IS DECIDED HERE, against origin, never by `git branch -d`: -d judges against the
  # branch's upstream, else the CURRENT HEAD of the canonical checkout, and since 1.0.0 that checkout
  # may be on any branch (the AROUND route). -d then refused the just-shipped branch and left it
  # behind (found 2026-10-31). So: --merged "$upstream" plus an explicit ancestry check, then -D.
  # On the AROUND route the default branch is checked out nowhere, so the $DEFAULT_BRANCH skips in
  # both loops below are LOAD-BEARING and pinned (tests/test_ship_any_checkout.sh, case a): without
  # them this sweep deletes the local default branch and pushes --delete of origin's.
  for b in $(git for-each-ref --merged "$upstream" --format='%(refname:short)' refs/heads); do
    [ "$b" = "$DEFAULT_BRANCH" ] && continue
    printf '%s\n' "$in_wt" | grep -qx "$b" && continue
    git merge-base --is-ancestor "$b" "$upstream" || continue
    git branch -q -D "$b" && phase "cleanup: deleted merged branch $b"
  done
  # And the same for the remote-tracking refs: a merged topic branch left on origin is clutter that
  # `git fetch --prune` will not clean, because it was never deleted there. Here the in_wt test IS
  # load-bearing and IS tested (u3): `git push --delete` knows nothing about local worktrees. The
  # $DEFAULT_BRANCH test is load-bearing too (see above) and pinned.
  for r in $(git for-each-ref --merged "$upstream" --format='%(refname:lstrip=3)' refs/remotes/origin); do
    case "$r" in "$DEFAULT_BRANCH"|HEAD) continue ;; esac
    printf '%s\n' "$in_wt" | grep -qx "$r" && continue
    git push -q origin --delete "$r" && phase "cleanup: deleted merged origin/$r"
  done
  # Report-only sweep for what the merged sweep cannot touch: a remote branch whose TREE is
  # identical to the shipped upstream but whose commits are not its ancestors — a hand-flattened
  # duplicate of the shipped branch (2026-12-01: the get-haiggoh 0.13.6 ship left
  # feat/shipped-tree-smoke-ci behind because its merge-shaped commits are no ancestor of main).
  # Tree-equality is NOT a disposable criterion — another machine's worktree may sit on the ref —
  # so this only reports; the operator deletes by hand. Pinned by tests/test_cleanup_leftover_report.sh.
  local utree
  utree=$(git rev-parse "$upstream^{tree}" 2>/dev/null) || return 0
  for r in $(git for-each-ref --format='%(refname:lstrip=3)' refs/remotes/origin); do
    case "$r" in "$DEFAULT_BRANCH"|HEAD|"$BR") continue ;; esac
    printf '%s\n' "$in_wt" | grep -qx "$r" && continue
    git merge-base --is-ancestor "origin/$r" "$upstream" && continue
    [ "$(git rev-parse "origin/$r^{tree}" 2>/dev/null)" = "$utree" ] || continue
    phase "⚠ cleanup: origin/$r is tree-identical to $upstream but not merged — left in place (manual delete: git push origin --delete $r)"
  done
  return 0
}

# --no-reap may appear in ANY position: pull it out before the dispatch so the flag composes
# with every invocation shape. Transient only — it skips cleanup for THIS ship; the permanent
# opt-out is rtc-ship.json's "reap": false, and the environment's RTC_SKIP_CLEANUP=1 (which
# predates the flag and which scripts already set) still applies on its own.
no_reap_seen=0
mode_seen=""
args=()
while [ $# -gt 0 ]; do
  case $1 in
    --no-reap) no_reap_seen=1 ;;
    --mode) [ $# -ge 2 ] || { echo "rtc-ship.sh: --mode needs a value" >&2; usage >&2; exit 2; }
            mode_seen=$2; shift ;;
    --mode=*) mode_seen=${1#--mode=} ;;
    *) args+=("$1") ;;
  esac
  shift
done
set -- ${args[@]+"${args[@]}"}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") usage >&2; exit 2 ;;
  --test-only) ;;
  --versions-only) ;;
  --check-versions) ;;
  --bump-versions) ;;
  --tag-gate) ;;
  --set-hold) ;;
  --record-dogfood) ;;
  --lift-hold) ;;
  --policy-missing)
    ensure_defaults_template
    validate_defaults_template
    policy_missing
    exit 0 ;;
  --which-config)
    ensure_defaults_template
    validate_defaults_template
    policy_validate
    git rev-parse --show-toplevel
    cfg_get "tag_prefix" "(none)"
    echo "default_branch: $(resolve_default_branch "$(git rev-parse --show-toplevel)")"
    extras=$(cfg_get_raw "extra_version_surfaces" "")
    if [ -n "$extras" ] && [ "$extras" != '""' ]; then
      echo "extra_version_surfaces: $extras"
    fi
    echo "policy keys (repo value wins; template: user-level defaults):"
    cfg_resolve table
    exit 0 ;;
  -*) echo "rtc-ship.sh: unrecognised option $1" >&2; usage >&2; exit 2 ;;
esac

if [ "$1" = --set-hold ]; then
  [ $# -eq 3 ] || { usage >&2; exit 2; }
  cmd_set_hold "$2" "$3"; exit $?
fi
if [ "$1" = --record-dogfood ]; then
  [ $# -eq 3 ] || { usage >&2; exit 2; }
  # Resolve a caller-relative evidence path BEFORE the prelude cd's into the worktree (M2 F6).
  ev=$3
  if [ -f "$ev" ]; then ev=$(cd "$(dirname "$ev")" && pwd)/$(basename "$ev"); fi
  cmd_record_dogfood "$2" "$ev"; exit $?
fi
if [ "$1" = --lift-hold ]; then
  [ $# -eq 2 ] || { usage >&2; exit 2; }
  cmd_lift_hold "$2"; exit $?
fi
if [ "$1" = --test-only ]; then
  [ $# -eq 2 ] || { usage >&2; exit 2; }
  cd "$2"
  policy_validate
  # FAIL, do not warn. A gate that reports a mismatch and exits 0 trains the operator to believe
  # the ground is covered — that is exactly how a decorative check survives.
  if ! version_gate; then echo "✖ version surfaces disagree — see above. Ship will refuse." >&2; exit 1; fi
  gates; exit $?
fi
if [ "$1" = --bump-versions ]; then
  { [ $# -eq 3 ] || [ $# -eq 4 ]; } || { usage >&2; exit 2; }
  cd "$2"
  policy_validate
  V=$3
  BTITLE=${4:-}
  if ! printf '%s' "$V" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "✖ version '$V' is not a plain X.Y.Z — nothing written" >&2; usage >&2; exit 2
  fi
  bump_versions "$V" "$BTITLE" || { echo "✖ bump failed — fix the surface above and re-run" >&2; exit 1; }
  # obs 0208: the SHAPE gate (populated [Unreleased] above top) applies at ship time, not here —
  # the pinned bump behavior inserts below [Unreleased] and this post-bump check must stay green.
  if ! RTC_SKIP_SHAPE_GATE=1 version_gate; then echo "✖ version surfaces still disagree after the bump" >&2; exit 1; fi
  phase "bumped to $V — all declared surfaces agree"; exit 0
fi
if [ "$1" = --versions-only ] || [ "$1" = --check-versions ]; then
  [ $# -eq 2 ] || { usage >&2; exit 2; }
  cd "$2"
  policy_validate
  # The version gate ALONE — fast enough to run before every commit, and the only part a
  # hand-rolled ship reliably skips. CHECK-ONLY: writes nothing (pinned by test_rtc_ship.sh).
  if ! version_gate; then echo "✖ version surfaces disagree" >&2; exit 1; fi
  phase "version surfaces agree"; exit 0
fi
if [ "$1" = --tag-gate ]; then
  # --tag-gate <dir> <ref> <version> — assert the COMMITTED tree at <ref> carries <version> on
  # every declared surface. The ship calls tag_gate after the rebase and again right before
  # tagging; the standalone mode exists so the guard can be tested without a full ship, and so a
  # hand-rolled ship can run the same check at its own tag step.
  [ $# -eq 4 ] || { usage >&2; exit 2; }
  cd "$2" 2>/dev/null || { echo "✖ --tag-gate: no such directory: $2" >&2; exit 2; }
  policy_validate
  V=$4
  if ! printf '%s' "$V" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "✖ --tag-gate: version '$V' is not a plain X.Y.Z — nothing checked" >&2
    usage >&2; exit 2
  fi
  PREFIX=$(cfg_get "tag_prefix" "v")
  if tag_gate "$(pwd)" "$3"; then
    phase "tag gate passed: $3 carries ${PREFIX}${V} on every declared surface"; exit 0
  fi
  echo "✖ tag gate failed: $3 does not carry ${PREFIX}${V} on every declared surface" >&2
  exit 1
fi
{ [ $# -eq 1 ] || [ $# -eq 3 ]; } || { usage >&2; exit 2; }

WT=$1 V=${2:-} TITLE=${3:-}
# --- the door: the ship target must be a LINKED worktree ---------------------------------------
# Shipping a canonical checkout fails its git steps and dies mid-loop (or, in the shape this
# guards against originally, exited 0 having shipped nothing — summon-skills, 2026-11-11, caught
# only by ls-remote): the rebase has already run in the target by the time the first git step
# fails. The check is repo IDENTITY, not path spelling — --git-dir equals --git-common-dir exactly
# when this checkout IS the repo's primary checkout — so a symlink or a trailing slash to the
# canonical checkout is refused the same way. The read-only modes (--test-only, --versions-only,
# --bump-versions) return above and never reach this.
door_refuse() { echo "✖ $WT is not inside a git work tree" >&2; exit 2; }
cd "$WT" 2>/dev/null || door_refuse
WT=$(pwd)
[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = "true" ] || door_refuse
gd=$(git rev-parse --absolute-git-dir 2>/dev/null) || door_refuse
cgd=$(git rev-parse --git-common-dir 2>/dev/null) || door_refuse
cgd=$(cd "$cgd" 2>/dev/null && pwd -P) || door_refuse
if [ "$gd" = "$cgd" ]; then
  echo "✖ $WT is the canonical checkout — run the ship from a linked worktree:" \
       "git worktree add -b <branch> <dir> origin/<default>" >&2
  exit 2
fi
# The user-level defaults template is ensured (created + announced on first use) and validated
# HERE — after the door, before the first cfg_get consults it: a template carrying repo-specific
# keys must fail the ship at the door, not surface as a mystery value mid-loop.
ensure_defaults_template
validate_defaults_template
policy_validate
# The release mode for THIS run: --mode overrides, else the repo's configured release_mode.
MODE=${mode_seen:-$(policy_get release_mode)}
case "$MODE" in
  branch-backup|dev-push|pre-release|full-ship) : ;;
  *) echo "✖ invalid release mode '$MODE' — not one of branch-backup, dev-push, pre-release, full-ship" >&2
     exit 2 ;;
esac
# The release marks decide what a release leaves behind when the run gets that far.
MARKS=$(policy_get release_marks)
# The combination check in policy_validate sees only the CONFIGURED mode; a --mode override must
# be checked against the marks too (M1 QC finding: --mode pre-release + release_marks none was
# not rejected).
if [ "$MODE" = pre-release ] && [ "$MARKS" = none ]; then
  echo "✖ pre-release needs a tag — release_marks \"none\" is invalid with release_mode \"pre-release\"" >&2
  exit 2
fi
# Only the COMMITTED .rtc/HOLD holds a release (design 2026-12-07): an uncommitted one warns so the
# user is not misled, and it alone does not dirty the tree — every other change still refuses below.
if [ -n "$(git status --porcelain -- .rtc/HOLD)" ]; then
  phase "⚠ uncommitted .rtc/HOLD — only the committed file holds; commit it or remove it"
fi
# -z, not -n: `[ -n "$out" ] || { dirty }` declares a CLEAN tree dirty and refuses every valid ship.
# Lines for the uncommitted .rtc/HOLD are filtered first (see the warning above); || true keeps
# grep -v's rc=1-on-empty from mattering — the test below reads the string, not the exit code.
# branch-backup is the exception: it backs up COMMITTED work, so uncommitted files are counted
# for the message, not refused.
if [ "$MODE" = branch-backup ]; then
  # || true: grep -vc exits 1 when the count is 0; under set -e that would kill the ship silently.
  n_uncommitted=$(git status --porcelain -uall | grep -vc ' .rtc/HOLD$' || true)
else
  dirty=$(git status --porcelain -uall | grep -v ' \.rtc/HOLD$' || true)
  [ -z "$dirty" ] || { echo "✖ $WT is dirty" >&2; exit 1; }
fi
BR=$(git branch --show-current)
# 1.4.2: a worktree left on a DETACHED HEAD (what a finished `git rebase` leaves behind when the
# branch was not checked out) made BR empty, and the merge then died mid-loop with git's
# locale-dependent "nothing to merge" — no diagnosis, and a piped caller read the pipeline's rc.
# The ship merges a BRANCH, so refuse at the door with the remedy.
[ -n "$BR" ] || { echo "✖ $WT is on a detached HEAD — the ship merges a branch, so create one first:" >&2
                  echo "     git -C $WT switch -c <branch-name>" >&2; exit 1; }
# 1.7.8 (C1): a THROWAWAY gate branch checked out here means an earlier ship died inside the gated
# rebase window — measured: the pre-fix loop shipped such a checkout end to end (merged, tagged,
# released). Refuse at the door and name the recovery.
case "$BR" in
  rtc-gate/*) echo "✖ $WT is on '$BR' — a throwaway gate branch from an interrupted ship." >&2
              echo "  recover the real branch first: git -C $WT switch <branch> (then branch -D this one)" >&2
              exit 2 ;;
esac
TOP=$(git rev-parse --show-toplevel)
MAIN=${RTC_MAIN:-$(git rev-parse --git-common-dir | sed 's#/.git$##')}
PREFIX=$(cfg_get "tag_prefix" "")
# Argument count follows the mode: the backup/dev modes ship the branch as it is (no version or
# title), the release modes take today's <wt> <version> "<title>".
case "$MODE" in
  branch-backup|dev-push) [ $# -eq 1 ] || { usage >&2; exit 2; } ;;
  *) [ $# -eq 3 ] || { usage >&2; exit 2; } ;;
esac
# Every mode of this script publishes to a remote (local-only is the skill's never-remembered
# choice, not an rtc-ship mode): no origin is a config error, named with the remedy.
git remote get-url origin >/dev/null 2>&1 \
  || { echo "✖ no remote: choose local-only or add a private remote" >&2; exit 2; }
# --- branch-backup: the floor of every mode — push the branch, unforced, and stop ---------------
if [ "$MODE" = branch-backup ]; then
  if ! git push -q origin "$BR"; then
    echo "✖ backup push refused (origin/$BR diverged) — resolve it; never force" >&2
    exit 1
  fi
  phase "branch backup: $BR pushed ($n_uncommitted uncommitted file(s) NOT included)"
  exit 0
fi
# The invocation moment (plan amendment, user 2026-10-30): the ship mark appears when the loop
# STARTS, at the tag-push/release confirmations, and at the finale — nowhere else. Routine phases
# (tests, rebase, refresh, cleanup) stay clean: "testing is too early for the ship."
phase "🚢 starting the shipping loop — $(basename "$MAIN") ${PREFIX}${V}"
# The reaping opt-out is validated HERE, before anything irreversible runs: a typo'd value
# ("flase") must abort the ship at the door — after the tag is pushed is far too late to learn
# the config was never read. Reaping is the default; the routes are --no-reap (transient),
# "reap": false in rtc-ship.json (permanent), RTC_SKIP_CLEANUP=1 (environment).
REAP=$(cfg_get "reap" 1)
case "$REAP" in
  1|0) : ;;
  *) echo "✖ rtc-ship.json: \"reap\": '$REAP' is not a boolean (use true or false) — fix the config" >&2
     exit 2 ;;
esac
# --- the caller-cwd guard: the ship reaps $WT, so no shell may stand inside it ---------------------
# 2026-11-27/28 (recurred 3×, latest 1.7.4): the session cwd stayed in the worktree and died with
# the reap. The check is $CALLER_PWD PLUS every ancestor process's cwd, because the ship often
# runs as `cd <canonical> && rtc-ship.sh <wt>` in a BACKGROUND Bash — a backgrounded cd does not
# move the session shell, whose cwd is then visible only on an ancestor, never in this $PWD.
# (Without lsof the walk degrades to the $CALLER_PWD check alone — the foreground route still caught.)
WT_REAL=$(pwd -P)
pid_cwd() { lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'; }
inside_wt() {  # inside_wt <dir> — <dir> equals or lies under the worktree (all real paths)
  local d=${1%/}
  [ -n "$d" ] || return 1
  [ "$d" = "$WT_REAL" ] && return 0
  case "$d" in "$WT_REAL"/*) return 0 ;; esac
  return 1
}
caller_inside_wt() {  # prints the offending cwd and returns 0 when one lies inside the worktree
  local pid=$PPID depth=0 d
  if inside_wt "$CALLER_PWD"; then printf '%s\n' "$CALLER_PWD"; return 0; fi
  while [ -n "$pid" ] && [ "$depth" -lt 20 ]; do
    case "$pid" in ''|*[!0-9]*) break ;; esac
    [ "$pid" -gt 1 ] || break
    d=$(pid_cwd "$pid")
    if inside_wt "$d"; then printf '%s\n' "$d"; return 0; fi
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d '[:space:]')
    depth=$((depth + 1))
  done
  return 1
}
if [ "$REAP" = 1 ] && [ "$no_reap_seen" = 0 ] && [ "${RTC_SKIP_CLEANUP:-0}" != 1 ]; then
  if offender=$(caller_inside_wt); then
    echo "✖ this ship reaps $WT, and a shell is standing inside it: $offender" >&2
    # One remedy only: offering --no-reap here traded a transient cwd problem for PERMANENT
    # leftovers (2026-12-10: four ships kept their worktrees and branches that way).
    echo "   run  cd $MAIN  as its own command first (the reap deletes this directory), then run the ship again" >&2
    exit 2
  fi
fi
# The canonical-checkout rule, validated at the door for the same reason. Absent = no choice made
# yet: ship around whatever state the checkout is in, and recommend the strict rule. true = refuse
# unless the checkout is clean on the default branch. false = a deliberate choice, never nagged.
STRICT=$(cfg_get "require_default_branch_checkout" "")
case "$STRICT" in
  ""|1|0) : ;;
  *) echo "✖ rtc-ship.json: \"require_default_branch_checkout\": '$STRICT' is not a boolean (use true or false) — fix the config" >&2
     exit 2 ;;
esac
# The default branch is NOT assumed. Config first (echoprism uses `master`), then the remote's own
# HEAD, and only then `main` — a hardcoded `main` would mis-ship a whole repo.
DEFAULT_BRANCH=$(resolve_default_branch "$MAIN")
SHIP_LOG_DIR=${RTC_SHIP_LOG_DIR:-${TMPDIR:-/tmp}/rtc-ship-logs/$(basename "$MAIN")-$V}

# --- the door check: the version ARGUMENT is the version the tree carries ----------------------
# The version gate below compares the surfaces with EACH OTHER; nothing compared them with $V, so a
# typo'd argument merged main locally and then died inside the notes extraction with no message
# (fa-ship.sh checked VERSION and the CHANGELOG heading against $V first; the port dropped it).
door_manifest=$(cfg_get "manifest" ".claude-plugin/plugin.json")
tree_v=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("version",""))' \
         "$TOP/$door_manifest" 2>/dev/null || true)
door_changelog=""
# dev-push ships no new version: confirm-live and refresh compare against the TREE's own version.
EXPECT_V=$V
if [ "$MODE" = dev-push ]; then EXPECT_V=$tree_v; fi
if [ "$MODE" != dev-push ]; then   # dev-push skips the version/changelog door checks
if [ -n "$tree_v" ] && [ "$tree_v" != "$V" ]; then
  echo "✖ you asked to ship $V, but $door_manifest says $tree_v — fix the argument or bump the tree" >&2
  exit 1
fi
published_tag_check "$MAIN" "$PREFIX" "$V" || exit 1   # before any gate: seconds, not minutes
door_changelog=$(cfg_get "changelog" "CHANGELOG.md")
# Both door checks read the entry through bin/rtc_changelog.py, the ONE fence-aware scanner: a
# `## x.y.z` inside a ``` / ~~~ fence is an example, and a grep counted it as the entry (false PASS,
# 2026-11-27). Exit 3 = no entry; any other failure is the helper itself breaking — never a pass.
if [ -n "$door_changelog" ] && [ -f "$TOP/$door_changelog" ]; then
  door_rc=0
  door_body=$(python3 "$RTC_SHIP_DIR/rtc_changelog.py" section "$TOP/$door_changelog" "$V") || door_rc=$?
  if [ "$door_rc" -eq 3 ]; then
    echo "✖ $door_changelog has no entry for $V — the release notes would be empty" >&2
    exit 1
  elif [ "$door_rc" -ne 0 ]; then
    echo "✖ reading $door_changelog failed (rtc_changelog.py exit $door_rc) — ship refused" >&2
    exit 1
  fi
  # 2026-11-16: a placeholder section PASSED the entry check and was published verbatim as the
  # release body (brief-agents v0.2.4/v0.2.5, cost-tracker v0.20.13), so a placeholder-only section
  # stops the ship here. The body starts on the line AFTER the heading: read from mid-line, a dated
  # `## [x] — date` heading (the form --bump-versions writes) leaked its date into the body and the
  # placeholder slipped past the door until tag time, after a full gate run (2026-11-27).
  if [ "$(printf '%s' "$door_body" | tr -d '[:space:]')" = "-(releasenotesgohere)" ]; then
    echo "✖ $door_changelog's $V section is still the placeholder — write the release notes first (the release body is taken verbatim from this section)" >&2
    exit 1
  fi
fi
fi   # end of the version/changelog door checks (skipped for dev-push)

# --- the push floor: every mode pushes the branch FIRST, unforced, before any gate ------------
# A red gate then leaves the work pushed on its branch, never local (design 2026-12-07). Refused
# (origin/<br> diverged): warn and continue — the merge push below is the real publish.
if ! git push -q origin "$BR" 2>/dev/null; then
  echo "⚠ backup push refused (origin/$BR diverged) — continuing; the merge push is the real publish" >&2
fi

# --- the rebase: onto the default branch as it is NOW, before any gate ------------------------
# The header has always promised it and fa-ship.sh did it; the port had no `git rebase` call, so a
# branch behind the default branch passed every gate and then died at `merge --ff-only`. A conflict
# is aborted (never left half-rebased) and stops the ship before anything is tested or published.
# 1.7.8 (C1): the rebase AND every gate run on a THROWAWAY branch. The in-place rebase rewrote the
# real branch BEFORE the gates, so a failed gate left it rebased — patch-ids identical, shas new —
# and the next push of the SAME work was non-fast-forward (seen 3x, 2026-11-28/29). The real branch
# moves only after every gate passes; on any failure gate_fail restores it and deletes the
# throwaway (the INT/TERM trap gives signals the same treatment).
mkdir -p "$SHIP_LOG_DIR"
git fetch -q origin
# The default tip BEFORE the ship: the boundary of the range this ship adds to the default branch,
# which cleanup's origin/<branch> delete-proof is measured against (branch_proofs_on_default below).
PRE_SHIP_DEFAULT=$(git rev-parse --verify --quiet "origin/$DEFAULT_BRANCH^{commit}") || PRE_SHIP_DEFAULT=""
GATE_BR="rtc-gate/${BR}-$(date +%s)"
gate_restore() {  # undo the throwaway checkout; idempotent, every step optional
  git rebase --abort >/dev/null 2>&1 || true
  git checkout -q "$BR" >/dev/null 2>&1 || true
  git branch -qD "$GATE_BR" >/dev/null 2>&1 || true
}
gate_fail() {  # gate_fail <rc> — restore the real branch, drop the throwaway, exit
  local rc=$1
  gate_restore
  exit "$rc"
}
hold_check() {  # hold_check <ref> — refuse a held branch; also refuse a hand-removed HOLD
  local ref=$1 reason del trailer rcommit parent
  if git cat-file -e "$ref:.rtc/HOLD" 2>/dev/null; then
    reason=$(git show "$ref:.rtc/HOLD" 2>/dev/null)
    reason=${reason%%$'\n'*}   # first line only — the reason, not the held-since/lift lines
    echo "✖ $BR is HELD for release approval: $reason — lift it with ship-config (needs a release-shaped dogfood)" >&2
    return 1
  fi
  # A commit in origin/<default>..<ref> that DELETED .rtc/HOLD must be the receipted lift commit
  # (Rtc-Dogfood-Receipt trailer present, receipt commit as its parent); anything else is a hand
  # removal and refuses the merge.
  for del in $(git log --diff-filter=D --format=%H "origin/$DEFAULT_BRANCH..$ref" -- .rtc/HOLD); do
    trailer=$(git log -1 --format=%B "$del" | grep -F 'Rtc-Dogfood-Receipt:' || true)
    if [ -z "$trailer" ]; then
      echo "✖ .rtc/HOLD was removed by hand — lift holds with ship-config (--lift-hold)" >&2
      return 1
    fi
    rcommit=${trailer#*Rtc-Dogfood-Receipt: }; rcommit=${rcommit%%$'\n'*}
    rcommit=$(printf '%s' "$rcommit" | tr -d '[:space:]')
    parent=$(git rev-parse "$del^" 2>/dev/null || true)
    if [ "$parent" != "$rcommit" ]; then
      echo "✖ .rtc/HOLD was removed by hand — lift holds with ship-config (--lift-hold)" >&2
      return 1
    fi
  done
  return 0
}
trap 'gate_restore; exit 130' INT TERM
git checkout -q -B "$GATE_BR" 2>/dev/null || { echo "✖ could not create the throwaway gate branch $GATE_BR" >&2; exit 2; }
# 1.7.13: a branch that already CONTAINS the default branch (it took main in by a MERGE, the rule
# for a pushed branch) needs no rebase, and a rebase would flatten it: the merge is dropped, every
# commit replays, and a conflict the merge already resolved comes back (motion-pipeline 0.8.16).
# The merge step below only needs ancestry, which this branch already has. The throwaway still
# carries the gates, so the C1 restore path is identical in both cases.
if git merge-base --is-ancestor "origin/$DEFAULT_BRANCH" HEAD; then
  msg="already contains origin/$DEFAULT_BRANCH — no rebase (a merge-based catch-up stays intact)"
  echo "$msg" >"$SHIP_LOG_DIR/rebase.log"; phase "$msg"
elif ! git rebase -q "origin/$DEFAULT_BRANCH" >"$SHIP_LOG_DIR/rebase.log" 2>&1; then
  echo "✖ rebase onto origin/$DEFAULT_BRANCH failed — resolve it in $WT, then re-run:" >&2
  sed 's/^/      /' "$SHIP_LOG_DIR/rebase.log" | tail -n 15 >&2
  gate_fail 1
fi
# A HELD branch must never reach the merge: check the COMMITTED tree on the throwaway gate branch —
# exactly the tree every merging mode would merge — ONCE, here, before the first gate.
if ! hold_check "$GATE_BR"; then
  gate_fail 1
fi
# --- the committed branch must still carry $V after the rebase ----------------------------------
# The door compared the WORKTREE to $V before the rebase; version_gate compares the surfaces with
# EACH OTHER after it. Nothing compared the COMMITTED branch to $V: a rebase that dropped or
# altered the bump commit sailed through both and the tag landed on the old version (free-agents
# v0.65.0 shipped on a 0.64.2 tree, 2026-11-28; the tag had to be moved). tag_gate reads the
# committed tree — refuse here, before any gate runs, and name the remedy.
if [ "$MODE" != dev-push ] && ! tag_gate "$WT" "$GATE_BR"; then
  echo "✖ the committed tree at the gate ref lacks ${PREFIX}${V} on a declared surface — the bump commit" >&2
  echo "  was dropped or altered: re-run 'rtc-ship.sh --bump-versions $WT $V', commit, re-run the ship" >&2
  gate_fail 1
fi

# --- the CHANGELOG keeps every released entry, once ------------------------------------------
# A bump can rename the TOP entry in place: the entry of the release just published vanishes while
# "top heading == manifest" stays green (motion-pipeline v0.7.1 renamed 0.7.0's entry, 2026-11-22;
# waypoints carried two [0.20.1] and two [0.20.0] headings, 2026-11-25). Checked against the tags as
# they are AFTER the fetch above. HARD: $V and the newest published tag below it each have exactly
# one entry. WARN only: older tags without an entry and other duplicates — legacy history must not
# block every future release (user decision 2026-11-25).
if [ -n "$door_changelog" ] && [ -f "$TOP/$door_changelog" ]; then
  cl_prefix=$(cfg_get "tag_prefix" "v")
  # Tags travel in the ENV, not a pipe: the heredoc IS python's stdin, so a piped tag list would
  # be silently replaced by the script text and every check would pass on zero tags.
  if ! RTC_CL_TAGS=$(git tag -l "${cl_prefix}*") \
       python3 - "$TOP/$door_changelog" "$V" "$cl_prefix" "$door_changelog" "$RTC_SHIP_DIR" <<'PYEOF'
import os, re, sys
path, v, prefix, name, ship_dir = sys.argv[1:6]
# Headings inside fenced code blocks are EXAMPLES, not entries (a CHANGELOG documenting its own
# heading format false-WARNed, or false-HARDed when the fence showed $V or the previous version):
# counted through the shared fence-aware scanner, like every other CHANGELOG scan.
sys.path.insert(0, ship_dir)
from rtc_changelog import versions
def key(s):
    return tuple(int(x) for x in s.split("."))
heads = versions(open(path, encoding="utf-8", errors="replace").read())
count = {}
for h in heads:
    count[h] = count.get(h, 0) + 1
tags = sorted({t.strip()[len(prefix):] for t in os.environ.get("RTC_CL_TAGS", "").splitlines()
               if re.fullmatch(re.escape(prefix) + r"\d+\.\d+\.\d+", t.strip())}, key=key)
older = [t for t in tags if key(t) < key(v)]
prev = older[-1] if older else None
bad = []
if count.get(v, 0) > 1:
    bad.append("%s has %d entries for %s — a bump duplicated or renamed an entry" % (name, count[v], v))
if prev is not None:
    if count.get(prev, 0) == 0:
        bad.append("%s has no entry for the published release %s%s — was its entry renamed in place "
                   "to %s? Restore it from the tag: git show %s%s:%s" % (name, prefix, prev, v, prefix, prev, name))
    elif count[prev] > 1:
        bad.append("%s has %d entries for %s — the published entry must appear exactly once"
                   % (name, count[prev], prev))
for b in bad:
    print("✖ " + b, file=sys.stderr)
missing = [prefix + t for t in older[:-1] if count.get(t, 0) == 0]
if missing:
    print("⚠ %s has no entry for older published tag(s): %s (not blocking)" % (name, ", ".join(missing)))
dups = [h for h, n in count.items() if n > 1 and h not in (v, prev)]
if dups:
    print("⚠ %s repeats heading(s) %s (not blocking)" % (name, ", ".join(sorted(dups, key=key))))
sys.exit(1 if bad else 0)
PYEOF
  then
    echo "✖ $door_changelog lost or duplicated a released entry — ship refused before any gate" >&2
    gate_fail 1
  fi
fi

# --- the version gate, where a hand-rolled ship skips it --------------------------------
# It runs AFTER the rebase and BEFORE the merge, because the bump lands between "suite green"
# and "PR opened". This is the gate whose absence let 0.43.2 ship split.
if ! version_gate; then echo "✖ version surfaces disagree — see above. Ship refused." >&2; gate_fail 1; fi
# Pre-flight runs exactly ONCE: inside gates() (concurrently with the main suite), or on its own when
# the suite gates are skipped. The standalone call used to be `hook pre-flight` — no `.sh`, so it
# looked for a file that never exists and RTC_SKIP_TESTS=1 ships ran no pre-flight at all.
# gates() already resolves its own vocabulary (124 when any gate STALLED, 1 otherwise) at its
# single exit — propagate it instead of flattening every failure to 1, so callers can branch on
# the stall code. `|| exit $?` reads gates' rc: in `a || b`, $? inside b is a's status.
if [ "${RTC_SKIP_TESTS:-0}" != 1 ]; then gates || gate_fail $?
else hook pre-flight.sh || gate_fail $?; fi
# Every gate passed on the throwaway checkout — only NOW does the real branch move onto the gated
# tip (C1). From here the rebased branch IS the shipping state.
git checkout -q -B "$BR" 2>/dev/null || { echo "✖ could not move $BR onto the gated tip" >&2; gate_fail 1; }
trap - INT TERM
git branch -qD "$GATE_BR" >/dev/null 2>&1 || true

cd "$MAIN"
# Two routes to the same published result. CLASSIC: the canonical checkout is clean on the default
# branch, so it is fast-forwarded in place. AROUND: it is on another branch or mid-edit — someone's
# work — so the shipped tip goes to origin by ref and the checkout is never touched. Strict repos
# refuse the second route instead.
canon_ready=0
[ "$(git branch --show-current)" = "$DEFAULT_BRANCH" ] \
  && [ -z "$(git status --porcelain --untracked-files=no)" ] && canon_ready=1
if [ "$canon_ready" = 0 ] && [ "$STRICT" = 1 ]; then
  echo "✖ $MAIN is not clean on $DEFAULT_BRANCH, and rtc-ship.json sets \"require_default_branch_checkout\": true" >&2
  echo "  switch it back to $DEFAULT_BRANCH and commit or set aside its edits, or set the key to false" >&2
  exit 1
fi
# 1.6.0: no more per-ship nudge for an absent require_default_branch_checkout — the user-level
# defaults template (created + announced once at first use) now carries the policy default, so
# an absent repo key INHERITS it; the template's creation announcement replaces the repeated nudge.
git fetch -q origin
if [ "$canon_ready" = 1 ]; then
  git pull -q --ff-only origin "$DEFAULT_BRANCH"
  git merge -q --ff-only "$BR"
  SHIP_REF=$DEFAULT_BRANCH
else
  # Fast-forward only, never forced: origin may have moved since the rebase (a concurrent ship).
  git merge-base --is-ancestor "origin/$DEFAULT_BRANCH" "$BR" || {
    echo "✖ origin/$DEFAULT_BRANCH has moved since the rebase — re-run the ship (it rebases first)" >&2
    exit 1; }
  SHIP_REF=$BR
  phase "the canonical checkout is on $(git branch --show-current || echo '?') — shipping around it, untouched"
fi

# Extracted with python, not an awk program assembled from quoted fragments: the bracket-optional
# heading form plus an interpolated version made a regex too fragile to trust in shell quoting.
# Both heading styles are accepted (## 1.2.3 and ## [1.2.3]), the body starts AFTER the heading
# line (a date/title there is not release notes), and it ends at the next SAME-LEVEL heading only
# (`###` sub-headings stay inside). Read through bin/rtc_changelog.py, the shared fence-aware
# scanner: a fenced `## x.y.z` example above the entry was published as the release body, and one
# inside the entry truncated it (2026-11-27). No entry exits 3, which set -e turns into a stop.
# Notes come from the SHIPPED tree ($TOP), never the canonical checkout, which on the AROUND route
# holds someone else's branch and edits.
# The CONFIGURED changelog ($door_changelog, the same key the gate reads) — a hardcoded CHANGELOG.md
# gave a CHANGES.md repo no notes (2026-10-25 review). An empty key = no changelog = generated notes.
notes=""
if [ "$MODE" != dev-push ]; then
notes=$(if [ -n "$door_changelog" ] && [ -f "$TOP/$door_changelog" ]; then
  python3 "$RTC_SHIP_DIR/rtc_changelog.py" section "$TOP/$door_changelog" "$V"
else echo ""; fi)
# The release choke point: the body published to GitHub is this section verbatim — refuse to
# publish the placeholder (2026-11-16: three releases shipped "(release notes go here)" bodies
# because the door check only verified the heading EXISTED, not its content).
if [ -n "$door_changelog" ] && [ "$(printf '%s' "$notes" | tr -d '[:space:]')" = "-(releasenotesgohere)" ]; then
  echo "✖ release notes for $V are the placeholder — refusing to tag/publish; fill the $door_changelog section first" >&2
  exit 1
fi
fi
# --- the tag lands on $SHIP_REF: assert the COMMIT carries $V, never worktree state -------------
# Same check as after the rebase, on the exact ref about to be tagged: on the CLASSIC route main
# has just fast-forwarded, on the AROUND route the branch is pushed as the default branch. A tag
# on a mismatched commit is invisible to version-keyed installers (free-agents v0.65.0, 2026-11-28).
if [ "$MODE" = dev-push ]; then
  # dev-push: merge and push the default branch only — no tag, no release (design 2026-12-07).
  if [ "$SHIP_REF" = "$DEFAULT_BRANCH" ]; then
    git push -q origin "$DEFAULT_BRANCH" || { echo "✖ push refused" >&2; exit 1; }
  else
    # A plain (unforced) push: git itself refuses anything but a fast-forward of the default branch.
    git push -q origin "$BR:refs/heads/$DEFAULT_BRANCH" || { echo "✖ push refused" >&2; exit 1; }
    # Keep the local default-branch ref current when no checkout holds it (fetch refuses if one does).
    git fetch -q origin "$DEFAULT_BRANCH:$DEFAULT_BRANCH" 2>/dev/null || true
  fi
  phase "merged, pushed — no tag (release_mode: dev-push)"
else
if [ "$MARKS" = none ]; then
  # release_marks none: no tag at all — skip tag_gate, published_tag_check and git tag; push the
  # default branch only. Confirm-live below still runs: published_surface reads the DEFAULT
  # BRANCH's manifest, so it needs no tag.
  if [ "$SHIP_REF" = "$DEFAULT_BRANCH" ]; then
    git push -q origin "$DEFAULT_BRANCH" || { echo "✖ push refused" >&2; exit 1; }
  else
    git push -q origin "$BR:refs/heads/$DEFAULT_BRANCH" || { echo "✖ push refused" >&2; exit 1; }
    git fetch -q origin "$DEFAULT_BRANCH:$DEFAULT_BRANCH" 2>/dev/null || true
  fi
  phase "merged, pushed — no tag (release_marks: none)"
else
if ! tag_gate "$MAIN" "$SHIP_REF"; then
  echo "✖ refusing to tag ${PREFIX}${V}: $SHIP_REF does not carry $V on every declared surface" >&2
  exit 1
fi
# Again, at the last moment before the tag: another session may have published while the gates ran.
published_tag_check "$MAIN" "$PREFIX" "$V" || exit 1
git tag -a "${PREFIX}${V}" -m "$(basename "$MAIN") $V — $TITLE

$notes" "$SHIP_REF"
if [ "$SHIP_REF" = "$DEFAULT_BRANCH" ]; then
  git push -q origin "$DEFAULT_BRANCH" "${PREFIX}${V}"
else
  # A plain (unforced) push: git itself refuses anything but a fast-forward of the default branch.
  git push -q origin "$BR:refs/heads/$DEFAULT_BRANCH" "${PREFIX}${V}" || { echo "✖ push refused" >&2; exit 1; }
  # Keep the local default-branch ref current when no checkout holds it (fetch refuses if one does).
  git fetch -q origin "$DEFAULT_BRANCH:$DEFAULT_BRANCH" 2>/dev/null || true
fi
phase "🚢 merged, tagged ${PREFIX}${V}, pushed"
fi   # end of release_marks none / tagging
fi   # end of the dev-push / release-mode tag block

# --- the tag must be VISIBLE, not merely pushed ------------------------------------------------
# A push returns BEFORE the host serves the new state, and the window is real (measured 2026-10-14:
# raw + ls-remote served the pre-push state for about a minute). The refresh step resolves the
# published MANIFEST from that CDN, so a ship that moves on immediately can print "done — v1.2.3 is
# live" while every installer still resolves the previous version. Measured on 0.6.7: exactly that
# — get-haiggoh read the stale manifest, reported "0.6.6 (current)" and copied nothing, and only a
# manual retry landed it. The fifth silent-failure class in this loop.
github_slug() {  # print <owner>/<repo> when origin is a GitHub remote, in ANY of its forms; else nothing
  # The CONFIGURED url, not `git remote get-url`: get-url applies url.*.insteadOf rewriting, so a user
  # whose config rewrites https://github.com/ to SSH (common) got the SSH form here — which this
  # parser used to mangle into `github/<owner>/<repo>` and 404 on every poll (found 2026-10-31; the
  # rehearsal never noticed because its stub CDN ignored the URL it was asked for).
  local url
  url=$(git -C "$MAIN" config --get remote.origin.url 2>/dev/null) || return 0
  printf '%s\n' "$url" | sed -n -E \
    -e 's#^(https?://([^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\3#p' \
    | sed -e 's#\.git$##' -e 's#/$##'
}
published_surface() {  # the file on the default branch installers resolve for the version:
                      # the manifest for a plugin repo, the declared version_file for a plain
                      # repo ("manifest": "" — 1.6.3; such a repo has no plugin.json on the CDN,
                      # the old code fetched the empty path, got a 404, and read <nothing> forever)
  # A plain repo with NO version file anchors on its CHANGELOG — the same anchor version_gate uses,
  # so the gate and the probe cannot disagree. The old unconditional "VERSION" default polled a
  # file the key-switch helper never had (2026-11-28); VERSION stays the last resort only when no
  # changelog is declared either.
  local manifest vfile changelog
  manifest=$(cfg_get "manifest" ".claude-plugin/plugin.json")
  if [ -n "$manifest" ]; then printf '%s\n' "$manifest"; return 0; fi
  vfile=$(cfg_get "version_file" "")
  if [ -n "$vfile" ]; then printf '%s\n' "$vfile"; return 0; fi
  changelog=$(cfg_get "changelog" "CHANGELOG.md")
  if [ -n "$changelog" ]; then printf '%s\n' "$changelog"; return 0; fi
  printf '%s\n' "VERSION"
}
rtc_repo_private=""  # internal cache, filled in the MAIN shell before the poll loop (the probe
                    # itself runs in $(...) subshells, where an assignment would not persist)
repo_is_private() {  # 0 when GitHub says the origin repo is private.
  # Any failure to ask (no gh, no auth, offline) reads as public: the raw CDN read below then
  # behaves exactly as before this check existed.
  if [ -z "$rtc_repo_private" ]; then
    rtc_repo_private=$(gh api "repos/$(github_slug)" --jq .private 2>/dev/null || true)
    [ "$rtc_repo_private" = true ] || rtc_repo_private=false
  fi
  [ "$rtc_repo_private" = true ]
}
published_version() {  # the version the PUBLISHED surface declares, or "" if it cannot be read
  local body owner_repo surface manifest vfile tmp
  owner_repo=$(github_slug)
  [ -n "$owner_repo" ] || return 0
  surface=$(published_surface)
  manifest=$(cfg_get "manifest" ".claude-plugin/plugin.json")
  if repo_is_private; then
    # A PRIVATE repo has no public CDN copy: raw.githubusercontent.com 404s it unauthenticated,
    # which failed every ship 6x after the tag was pushed (the key-switch helper, 2026-11-28). Its
    # consumers read it authenticated, so the probe does too — still proving the default branch
    # carries the new version.
    body=$(gh api -H "Accept: application/vnd.github.raw" \
      "repos/$owner_repo/contents/$surface?ref=$DEFAULT_BRANCH" 2>/dev/null) || body=""
  else
    body=$(curl -fsS --max-time 20 \
      "https://raw.githubusercontent.com/$owner_repo/$DEFAULT_BRANCH/$surface" 2>/dev/null) || body=""
  fi
  if [ -n "$manifest" ]; then
    printf '%s' "$body" | sed -n -E 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -1
    return 0
  fi
  vfile=$(cfg_get "version_file" "")
  if [ -z "$vfile" ] && [ "$surface" != "VERSION" ]; then
    # Plain repo anchored on its CHANGELOG: the top entry, through the ONE fence-aware scanner.
    tmp=$(mktemp "${TMPDIR:-/tmp}/rtc-published-changelog.XXXXXX")
    printf '%s' "$body" > "$tmp"
    python3 "$RTC_SHIP_DIR/rtc_changelog.py" top "$tmp" 2>/dev/null || true
    rm -f "$tmp"
    return 0
  fi
  # Plain repo with a version file: its whole (trimmed) content is the version.
  printf '%s\n' "$(printf '%s' "$body" | tr -d '[:space:]')"
  return 0
}

vis_seen=0
if [ "${RTC_TAG_VISIBILITY:-1}" = 1 ] && [ -z "$(github_slug)" ]; then
  # Not a GitHub remote (another host, a local path): installers do not resolve it through
  # raw.githubusercontent.com, so this check cannot see what they see. Skip it OUT LOUD.
  phase "visibility check skipped: origin ($(git -C "$MAIN" config --get remote.origin.url)) is not a GitHub remote"
elif [ "${RTC_TAG_VISIBILITY:-1}" = 1 ]; then
  repo_is_private || true   # resolve once here, so every poll reuses the answer
  vis_tries=0
  while :; do
    got=$(published_version)
    if [ "$got" = "$EXPECT_V" ]; then
      if [ "$MODE" = dev-push ] || [ "$MARKS" = none ]; then
        phase "published surface declares $EXPECT_V — VISIBLE to installers"
      else
        phase "🚢 tag ${PREFIX}${V} is VISIBLE to installers"
      fi
      vis_seen=1; break
    fi
    vis_tries=$((vis_tries + 1))
    if [ "$vis_tries" -ge "${RTC_TAG_VISIBILITY_TRIES:-6}" ]; then
      echo "✖ the published surface ($(published_surface)) declares ${got:-<nothing>}, not $EXPECT_V — installers still resolve the old version" >&2
      echo "  the tag and the branch are pushed, but nothing is released yet. Re-check, then re-run:" >&2
      if repo_is_private; then
        echo "    gh api -H 'Accept: application/vnd.github.raw' repos/$(github_slug)/contents/$(published_surface)?ref=$DEFAULT_BRANCH" >&2
      else
        echo "    curl -s https://raw.githubusercontent.com/<owner>/<repo>/$DEFAULT_BRANCH/$(published_surface)" >&2
      fi
      echo "    rtc-ship.sh $WT $V \"$TITLE\"" >&2
      exit 1
    fi
    phase "tag not visible yet (${got:-<nothing>}) — waiting ${RTC_TAG_VISIBILITY_DELAY:-20}s (try $vis_tries/${RTC_TAG_VISIBILITY_TRIES:-6})"
    sleep "${RTC_TAG_VISIBILITY_DELAY:-20}"
  done
fi

# --- release blocked by the session (free-agents "Always block Github releases in blind-trust mode")
# The blind-trust deny entry matches `gh release create` typed into the Bash tool, never the same
# command run in THIS script — so the loop honours the launcher's LA_GH_RELEASE_DENIED=1 itself
# (user 2026-12-01): merge, tag and push stand; assets, the release and post-release are skipped.
RELEASE_DENIED=0
GH_RELEASE_FLAGS=()
if [ "$MODE" = pre-release ]; then GH_RELEASE_FLAGS=(--prerelease --latest=false); fi
if [ "$MODE" = dev-push ]; then
  RELEASE_DENIED=1
  phase "⛔ release skipped — release_mode: dev-push (merged and pushed; no tag, no release)"
fi
if [ "$MODE" != dev-push ] && [ "$MARKS" != tags-and-releases ]; then
  # release_marks tags/none take the SAME skip path LA_GH_RELEASE_DENIED takes, announced with the cause.
  RELEASE_DENIED=1
  phase "⛔ release skipped — release_marks: $MARKS"
fi
if [ "${LA_GH_RELEASE_DENIED:-0}" = 1 ]; then
  RELEASE_DENIED=1
  phase "⛔ release skipped — LA_GH_RELEASE_DENIED=1 (\"Always block Github releases in blind-trust mode\"); ${PREFIX}${V} is tagged and pushed, publish it later with: gh release create ${PREFIX}${V}"
fi
if [ "$RELEASE_DENIED" != 1 ]; then  # (closes after the published-asset check below; not re-indented)

# --- assets: built by the repo's own hook, so the tool never hardcodes a filename ----------
if [ -x "$TOP/.rtc/pre-package.sh" ]; then
  ( cd "$TOP" && run_logged "pre-package" "$SHIP_LOG_DIR/pre-package.log" ./.rtc/pre-package.sh ) \
    || { echo "✖ pre-package failed" >&2; exit 1; }
fi
# Resolve the globs in the MAIN shell, not a process substitution: an `exit` inside `< <(...)`
# only leaves that subshell, so a glob matching nothing would be dropped, the pipe would carry on
# with the globs that DID match, and the ship would publish a release missing an asset while
# reporting success — indistinguishable from a working release until someone tries to install it.
ASSETS=(); MISSING=()
# `set -f` around the split: each pattern arrives as ONE word from the config, and an unquoted
# for-word PATHNAME-EXPANDS against the CURRENT directory — which is $MAIN here, after the merge
# (measured 2026-10-26, free-agents 0.46.2: MAIN held the previous release's leftover
# dist/free-agents-0.46.1.tar.gz, the pattern expanded into literal filenames THERE, and compgen
# in the worktree then matched nothing — aborting the ship AFTER the tag was pushed). The shell
# must split the value but never glob it; compgen -G below is the only globber, and it runs in $TOP.
set -f
for g in $(cfg_get "assets" ""); do
  [ -n "$g" ] || continue
  # `|| true` inside the substitution: a non-matching glob makes compgen exit non-zero, and that
  # status becomes the assignment's own — under `set -e` it aborts the ship before the message
  # below can say WHICH glob failed. Exit code 1 with no reason is the failure this loop prevents.
  m=$(cd "$TOP" && compgen -G "$g" || true)
  if [ -z "$m" ]; then MISSING+=("$g"); else
    # Absolute, worktree-anchored paths: gh runs with cwd=$MAIN, so a relative asset name would
    # hand it MAIN's file — the stale build this loop exists to avoid. A match that is already
    # absolute (the config declared an absolute pattern) is passed through untouched.
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case $f in /*) ASSETS+=("$f") ;; *) ASSETS+=("$TOP/$f") ;; esac
    done <<< "$m"
  fi
done
set +f
if [ "${#MISSING[@]}" -gt 0 ]; then
  echo "✖ asset glob(s) matched nothing in $TOP: ${MISSING[*]}" >&2
  echo "  the release would ship without them — fix the packaging hook or the glob" >&2
  exit 1
fi
# obs 0057 — a version-bearing asset that does not carry THIS release's version is a stale
# build: pre-package's output was never asserted, so a previous release's tarball left in dist/
# satisfied the glob and free-agents 0.45.2/0.45.3 shipped against dist/free-agents-0.44.1.tar.gz
# (packaging had built nothing current). The rehearsal replays exactly that. Version-free assets
# (an install script keeps its name across releases) cannot carry a version and pass. FAIL, do
# not warn — a gate that reports a mismatch and exits 0 trains the operator to believe the green.
ver_re='-([0-9]+)(\.[0-9]+)+'
if [ "${#ASSETS[@]}" -gt 0 ]; then
  for a in "${ASSETS[@]}"; do
    [ -f "$a" ] || continue
    b=$(basename "$a")
    if [[ $b =~ $ver_re ]]; then
      tok=${BASH_REMATCH[0]#-}
      if [ "$tok" != "$V" ]; then
        echo "✖ asset $b carries version $tok, not the release version $V — the build in $TOP is stale" >&2
        echo "  re-run (or fix) .rtc/pre-package.sh so dist/ holds THIS release's assets" >&2
        exit 1
      fi
    fi
  done
fi
if [ -n "$notes" ]; then
  nf=$(mktemp); printf '%s\n' "$notes" > "$nf"
  run_logged "gh release create" "$SHIP_LOG_DIR/gh-release.log" \
    gh release create "${PREFIX}${V}" --title "$(basename "$MAIN") $V — $TITLE" \
    --notes-file "$nf" ${GH_RELEASE_FLAGS[@]+"${GH_RELEASE_FLAGS[@]}"} ${ASSETS[@]+"${ASSETS[@]}"} || { rm -f "$nf"; exit 1; }
  rm -f "$nf"
else
  # No changelog to draw notes from (a repo may legitimately have none). Let gh derive them from
  # the commits rather than shipping an EMPTY body — which is what the first version of this script
  # did, and an empty release is a release nobody reads.
  run_logged "gh release create" "$SHIP_LOG_DIR/gh-release.log" \
    gh release create "${PREFIX}${V}" --title "$(basename "$MAIN") $V — $TITLE" \
    --generate-notes ${GH_RELEASE_FLAGS[@]+"${GH_RELEASE_FLAGS[@]}"} ${ASSETS[@]+"${ASSETS[@]}"} || exit 1
fi
phase "🚢 release published${ASSETS:+ with ${#ASSETS[@]} asset(s)}"
# ASK the release what it holds (fa-ship.sh listed it; the port dropped it). An upload that exited 0
# is a claim; the asset list GitHub serves back is the outcome. A declared asset it does not hold
# fails the ship — "published" over a missing tarball is the silent failure this loop exists to stop.
if [ "${#ASSETS[@]}" -gt 0 ]; then
  held=$(gh release view "${PREFIX}${V}" --json assets -q '.assets[].name' 2>/dev/null || true)
  printf '%s\n' "$held" | sed '/^$/d; s/^/  asset: /'
  lost=()
  for a in "${ASSETS[@]}"; do
    printf '%s\n' "$held" | grep -qxF "$(basename "$a")" || lost+=("$(basename "$a")")
  done
  if [ "${#lost[@]}" -gt 0 ]; then
    echo "✖ the published release does not hold: ${lost[*]} — re-upload with: gh release upload ${PREFIX}${V} <file>" >&2
    exit 1
  fi
fi

fi  # end of the RELEASE_DENIED != 1 block (assets + release + published-asset check)

installed_version() {  # installed_version <plugin> — the version the INSTALLED cache holds, or ""
  local plugin=$1 base best v
  # Overridable so a test can point at a scratch cache: the real one is tool-owned state, and a
  # ship must never read (let alone write) it except through the tool that owns it.
  base=${RTC_PLUGIN_CACHE:-$HOME/.claude/plugins/cache}
  for d in "$base"/*/"$plugin"; do
    [ -d "$d" ] || continue
    # Versionless numeric sort: the cache dirs are named by version and there is no index to read.
    best=$(find "$d" -maxdepth 1 -mindepth 1 -type d | sort -V | tail -1)
    [ -n "$best" ] || continue
    v=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("version",""))' \
        "$best/.claude-plugin/plugin.json" 2>/dev/null) || v=""
    [ -n "$v" ] && { printf '%s\n' "$v"; return 0; }
  done
  return 0
}

PLUGIN=$(cfg_get "refresh_plugin" "")
MARKETPLACE=$(cfg_get "refresh_marketplace" "haiggoh")
# The refresh — get-haiggoh when it is installed, otherwise Claude Code's own plugin CLI, silently:
# which tool refreshes is not the user's concern, whether the copy MOVED is, and the read-back
# decides that either way. Only having neither tool is an error.
# When get-haiggoh is present but does NOT land (it exits 0 having copied nothing when the manifest
# it reads is stale — a raw.githubusercontent.com window, or a TLS-inspecting network where its
# Python fetch fails SSL and it reports "current" anyway; observation 0060, three misses in one
# day), the loop falls back to the native CLI and reads back AGAIN. Only when BOTH leave the old
# version in place does the ship fail — and then the message must not blame the CDN if the
# tag-visibility probe already saw the new version ($vis_seen): what installers see is fine, the
# local refresh is what failed. The CDN advice stays correct when the probe never ran
# (RTC_TAG_VISIBILITY=0, or a non-GitHub origin where it cannot run).
native_refresh() {
  claude plugin marketplace update "$MARKETPLACE" 2>&1 | sed 's/^/  /'
  claude plugin update "$PLUGIN@$MARKETPLACE" 2>&1 | sed 's/^/  /'
}
if [ -n "$PLUGIN" ] && [ "${RTC_SKIP_REFRESH:-0}" != 1 ]; then
  refresh_ran=""
  if command -v get-haiggoh >/dev/null 2>&1; then
    get-haiggoh apply --only "$PLUGIN" 2>&1 | sed 's/^/  /'
    refresh_ran="get-haiggoh"
    gh_got=$(installed_version "$PLUGIN")
    got=$gh_got
    if [ "$gh_got" != "$EXPECT_V" ] && command -v claude >/dev/null 2>&1; then
      native_refresh
      refresh_ran="both"
      got=$(installed_version "$PLUGIN")
    fi
    if [ "$got" = "$EXPECT_V" ]; then
      if [ "$refresh_ran" = both ]; then
        phase "refreshed by claude plugin update (get-haiggoh left ${gh_got:-<none>})"
      else
        phase "refreshed by get-haiggoh"
      fi
    fi
  elif command -v claude >/dev/null 2>&1; then
    native_refresh
    refresh_ran="claude"
    got=$(installed_version "$PLUGIN")
  else
    echo "✖ cannot refresh the installed $PLUGIN: neither get-haiggoh nor claude is on PATH" >&2
    echo "  the release is published but NOT confirmed live; set RTC_SKIP_REFRESH=1 to ship without a refresh" >&2
    exit 1
  fi
  # VERIFY it moved — invoking is not the same as landing (the reason the fallback above exists).
  # Measured 2026-10-25 on 0.6.7: the loop printed "done — v0.6.7 is live" and exited 0 while the
  # installed copy was still 0.6.6, and only a manual retry landed it. fa-ship.sh checked this;
  # the generalization dropped it.
  if [ "${got:-}" != "$EXPECT_V" ]; then
    echo "✖ the installed $PLUGIN is at ${got:-<none>}, not $EXPECT_V — the refresh did not land" >&2
    if [ "$vis_seen" = 1 ]; then
      if [ "$refresh_ran" = both ]; then
        echo "  both refreshers ran; installed is ${got:-<none>}. Re-check: claude plugin update $PLUGIN@$MARKETPLACE" >&2
      else
        echo "  the tag-visibility probe already saw $V — re-run the refresh: claude plugin update $PLUGIN@$MARKETPLACE (or get-haiggoh apply --only $PLUGIN)" >&2
      fi
    else
      echo "  re-run the refresh once after a short delay (the manifest is served by a CDN)" >&2
    fi
    exit 1
  fi
  phase "installed $PLUGIN is $EXPECT_V"
fi
if [ -x "$TOP/.rtc/post-release.sh" ] && [ "$RELEASE_DENIED" != 1 ]; then  # needs the release
  # FAIL, do not warn. post-release is where a repo verifies the refresh it just performed (the
  # installed copy is at $V, the tap formula points at this release). A warning here lets a release
  # whose refresh silently did nothing print "done — v1.2.3 is live", which is the exact failure
  # this loop exists to prevent: a success message over an unverified outcome.
  if ! ( cd "$TOP" && ./.rtc/post-release.sh >/dev/null ); then
    echo "✖ post-release hook failed — the release is published but NOT confirmed live" >&2
    exit 1
  fi
fi
# The release is confirmed live. What happens to the branch that carried it is now safe to decide —
# and deciding it HERE is the point: the step every hand-rolled ship forgot is the one that lives
# inside the loop. A cleanup failure never fails a confirmed release; the release outranks the tidy.
# Three opt-out routes, reaping being the default. A skip is ANNOUNCED, never silent — a tool
# that quietly stops tidying looks broken from its own output (no-hidden-changes: the tool's
# own output must show the state it is in).
skip_reasons=""
if [ "$no_reap_seen" = 1 ]; then skip_reasons="--no-reap"; fi
if [ "$REAP" = 0 ]; then
  skip_reasons="${skip_reasons:+$skip_reasons, }reap:false in rtc-ship.json"
fi
if [ "${RTC_SKIP_CLEANUP:-0}" = 1 ]; then
  skip_reasons="${skip_reasons:+$skip_reasons, }RTC_SKIP_CLEANUP=1"
fi
if [ "$skip_reasons" = "reap:false in rtc-ship.json" ]; then
  # A policy is a deliberate choice: one quiet line, never a nag.
  phase "cleanup: skipped ($skip_reasons) — kept by policy"
elif [ -n "$skip_reasons" ]; then
  # A one-ship skip is permanent in effect — nothing reaps later — so name what stays and how to
  # prune it (2026-12-10: four --no-reap ships left 4 worktrees + 8 branches nobody tracked).
  phase "cleanup: skipped ($skip_reasons) — PERMANENT: nothing reaps these later"
  phase "  kept: worktree $WT (branch $BR)"
  # 2026-12-11 (peer review, user decision d77af606): the PRINTED prune line is pasted as-is,
  # so quote the interpolated paths — an unquoted path with a space errors on paste.
  prune="cd '$MAIN' && git worktree remove '$WT' && git branch -d '$BR'"
  if git rev-parse -q --verify "refs/remotes/origin/$BR" >/dev/null; then
    phase "  kept: origin/$BR"
    prune="$prune && git push origin --delete '$BR'"
  fi
  phase "  prune when done: $prune"
else
  cleanup || echo "⚠ cleanup failed; the release itself is done" >&2
fi
finale="${PREFIX}${V} is live"
if [ -n "${REAPED_WT:-}" ]; then
  finale="$finale — worktree $REAPED_WT was reaped: any shell or session with cwd inside it is orphaned; cd out first (obs 0212)"
fi
if [ "$MODE" = dev-push ]; then
  finale="merged and pushed to $DEFAULT_BRANCH — no tag, no release (release_mode: dev-push)"
elif [ "$RELEASE_DENIED" = 1 ]; then
  if [ "${LA_GH_RELEASE_DENIED:-0}" = 1 ]; then
    finale="${PREFIX}${V} merged, tagged and pushed; GitHub release skipped (LA_GH_RELEASE_DENIED=1)"
  elif [ "$MARKS" = none ]; then
    finale="${PREFIX}${V} merged and pushed; no tag, no release (release_marks: none)"
  else
    finale="${PREFIX}${V} merged, tagged and pushed; GitHub release skipped (release_marks: $MARKS)"
  fi
fi
phase "🏃🚢 done — $finale"
