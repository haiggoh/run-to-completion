#!/usr/bin/env bash
# tests/test_spawn_kit.sh — framework-free tests for lib/spawn/spawn.sh + lib/spawn/labels.json
# (plan Task K2, contract lib/spawn/CONTRACT.md §1/§3). POSIX-clean body so the suite also runs
# under /bin/sh and /bin/bash (3.2):
#   bash tests/test_spawn_kit.sh && /bin/sh tests/test_spawn_kit.sh && /bin/bash tests/test_spawn_kit.sh
# and SPAWN_SHELL=<sh> runs the spawn.sh UNDER that shell instead of its #!/bin/sh shebang.
#
# Nothing real is ever opened: every case passes SPAWN_SINK=<file> (the test fence — spawn.sh
# acts on nothing and appends one JSON line), stub `launchctl` (managername) and `hc` sit first
# on PATH, and pre-trust runs against a temp CLAUDE_CONFIG_DIR — never the real ~/.claude.json.
# The no-python3 cases use PATH=<stubs>:/bin (no python3, no /usr/bin) to prove the documented
# sh fallbacks actually run.
#
# Usage: bash tests/test_spawn_kit.sh [--help]
set -u
case "${1:-}" in
  -h|--help) sed -n '2,15{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_spawn_kit.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "$0")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
SPAWN="$ROOT/lib/spawn/spawn.sh"
LABELS="$ROOT/lib/spawn/labels.json"

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "contains: $3" "$2" ;; esac; }
lacks() { case "$2" in *"$3"*) bad "$1" "must NOT contain: $3" "$2" ;; *) ok "$1" ;; esac; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

FB="$TMP/fakebin"; mkdir -p "$FB"
# launchctl stub: `managername` prints $FAKE_MANAGER (default Aqua, i.e. a GUI session)
cat > "$FB/launchctl" <<'EOF'
#!/bin/sh
[ "${1:-}" = managername ] && printf '%s\n' "${FAKE_MANAGER:-Aqua}"
exit 0
EOF
# hc stub: `get <id> --json` answers live JSON only for $FAKE_HC_ID (default tab1), and
# `run ...` prints a tab id — the exact shapes fa_capture.herdr_space() relies on.
cat > "$FB/hc" <<'EOF'
#!/bin/sh
if [ "${1:-}" = get ]; then
  if [ "${2:-}" = "${FAKE_HC_ID:-tab1}" ]; then
    printf '{"state":"live","labels":{"herdr.space":"sp1"},"pid":1}\n'; exit 0
  fi
  printf '{"state":"gone"}\n'; exit 1
fi
if [ "${1:-}" = run ]; then [ "${FAKE_HC_RUN_EMPTY:-0}" = 1 ] || echo "tb-new-1"; exit 0; fi
if [ "${1:-}" = server ]; then exit "${FAKE_HC_SERVER_RC:-0}"; fi   # `hc server status`: 0 = Herdr's server answers
exit 1
EOF
chmod +x "$FB/launchctl" "$FB/hc"

CFG="$TMP/cfg"; mkdir -p "$CFG"     # the temp config pretrust writes into
BASEPATH="$FB:/usr/bin:/bin"        # python3 present (the exact path)
NOPY="$TMP/nopy"; mkdir -p "$NOPY"  # python3 ABSENT: only the stubs, /bin has no python3
cp "$FB/launchctl" "$FB/hc" "$NOPY/"
# the planted positive for the no-python rig itself: PATH=$NOPY:/bin must really lack python3
( PATH="$NOPY:/bin" command -v python3 >/dev/null 2>&1 ) && { echo "FATAL: /bin/python3 exists — the no-python3 rig is void"; exit 1; }

W="$TMP/w"; mkdir -p "$W"           # the default spawn cwd (non-tty: stdout/stdin are redirected)

# run_env <case> "VAR=val ..." -- <spawn args...> — env -i + fixed prefix + $2 extras
run_env() {
  _c=$1; _e=$2; shift 2; [ "${1:-}" = -- ] && shift
  SPAWN_SINK="$TMP/$_c.sink"; : > "$SPAWN_SINK"
  # shellcheck disable=SC2086  # $_e is the case's VAR=val list, deliberately word-split
  if [ -n "${SPAWN_SHELL:-}" ]; then
    env -i LC_ALL=C PATH="$BASEPATH" HOME="$TMP/home" SPAWN_SINK="$SPAWN_SINK" \
      CLAUDE_CONFIG_DIR="$CFG" SPAWN_NOTIFY=0 $_e "$SPAWN_SHELL" "$SPAWN" "$@" \
      </dev/null >"$TMP/$_c.out" 2>"$TMP/$_c.err"
  else
    env -i LC_ALL=C PATH="$BASEPATH" HOME="$TMP/home" SPAWN_SINK="$SPAWN_SINK" \
      CLAUDE_CONFIG_DIR="$CFG" SPAWN_NOTIFY=0 $_e "$SPAWN" "$@" \
      </dev/null >"$TMP/$_c.out" 2>"$TMP/$_c.err"
  fi
  echo $? > "$TMP/$_c.rc"
}
# run_nopy <case> -- args... — the python3-less PATH (documented sh fallbacks)
run_nopy() {
  _c=$1; shift; [ "${1:-}" = -- ] && shift
  SPAWN_SINK="$TMP/$_c.sink"; : > "$SPAWN_SINK"
  env -i LC_ALL=C PATH="$NOPY:/bin" HOME="$TMP/home" SPAWN_SINK="$SPAWN_SINK" \
    CLAUDE_CONFIG_DIR="$CFG" SPAWN_NOTIFY=0 "$SPAWN" "$@" \
    </dev/null >"$TMP/$_c.out" 2>"$TMP/$_c.err"
  echo $? > "$TMP/$_c.rc"
}
# run_nohc <case> "VAR=val ..." -- args... — Herdr NOT installed: no hc on PATH, none in $HOME/.local/bin
NOHC="$TMP/nohc"; mkdir -p "$NOHC"; cp "$FB/launchctl" "$NOHC/"
run_nohc() {
  _c=$1; _e=$2; shift 2; [ "${1:-}" = -- ] && shift
  SPAWN_SINK="$TMP/$_c.sink"; : > "$SPAWN_SINK"
  # shellcheck disable=SC2086
  env -i LC_ALL=C PATH="$NOHC:/usr/bin:/bin" HOME="$TMP/home" SPAWN_SINK="$SPAWN_SINK" \
    CLAUDE_CONFIG_DIR="$CFG" SPAWN_NOTIFY=0 $_e "$SPAWN" "$@" \
    </dev/null >"$TMP/$_c.out" 2>"$TMP/$_c.err"
  echo $? > "$TMP/$_c.rc"
}
rc()   { cat "$TMP/$1.rc"; }
line1() { awk 'NR==1{print; exit}' "$TMP/$1.out"; }
lastline() { awk 'END{print}' "$TMP/$1.out"; }
nlines() { awk 'END{print NR}' "$1"; }
# sink_field <case> <key> — the LAST sink record's field (python parses the JSON line)
sink_field() {
  python3 - "$TMP/$1.sink" "$2" <<'PY'
import json, sys
recs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
print(recs[-1].get(sys.argv[2], "") if recs else "")
PY
}

echo "== detect matrix (stub hc on PATH) =="
run_env d1 "CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p" -- detect
is "detect: entrypoint claude-desktop* -> desktop" "desktop" "$(cat "$TMP/d1.out")"
is "  exit 0" "0" "$(rc d1)"
run_env d2 "HC_TERMINAL_ID=tab1" -- detect
is "detect: HC_TERMINAL_ID confirmed by hc get -> herdr" "herdr" "$(cat "$TMP/d2.out")"
run_env d3 "HC_TERMINAL_ID=stale9 TERM_PROGRAM=Apple_Terminal" -- detect
is "detect: stale HC_TERMINAL_ID is not herdr (falls through)" "terminal" "$(cat "$TMP/d3.out")"
run_env d4 "" -- detect
is "detect: no signals, no tty -> none" "none" "$(cat "$TMP/d4.out")"

echo "== open --surface auto from each detected surface =="
run_env o1 "CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p" -- open --surface auto --cwd "$W" --title t1 -- echo hi
is "desktop env: final line is the draft" "SPAWNED desktop draft sink" "$(lastline o1)"
is "  exit 0" "0" "$(rc o1)"
is "  sink has exactly 1 line" "1" "$(nlines "$TMP/o1.sink")"
is "  sink surface=desktop" "desktop" "$(sink_field o1 surface)"
has "  sink command is the claude:// draft URL" "$(sink_field o1 command)" "claude://code/new?folder="
run_env o2 "HC_TERMINAL_ID=tab1" -- open --surface auto --cwd "$W" --title t1 -- claude -p
is "herdr env: SPAWNED herdr sink" "SPAWNED herdr sink" "$(lastline o2)"
is "  sink surface=herdr" "herdr" "$(sink_field o2 surface)"
has "  sink command is the hc run argv line" "$(sink_field o2 command)" "run --bg --keep --no-parent"
run_nohc o3 "TERM_PROGRAM=Apple_Terminal" -- open --surface auto --cwd "$W" --title t1 -- claude -p
is "terminal env, Herdr not installed: SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline o3)"
is "  sink surface=terminal" "terminal" "$(sink_field o3 surface)"
has "  sink command is the AppleScript handed to osascript" "$(sink_field o3 command)" 'do script "'
run_nohc o4 "" -- open --surface auto --cwd "$W" --title t1 -- echo hi
is "none env, Herdr not installed: auto behaves as terminal" "SPAWNED terminal sink" "$(lastline o4)"

echo "== 2026-12-14: spawn in the parent's OWN terminal app (TERM_PROGRAM mapping) =="
run_nohc t1 "TERM_PROGRAM=iTerm.app" -- open --surface auto --cwd "$W" --title t -- claude -p
is "iTerm.app: SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline t1)"
is "  sink surface=terminal" "terminal" "$(sink_field t1 surface)"
has "  iTerm2 AppleScript" "$(sink_field t1 command)" 'tell application "iTerm2"'
has "  write text carries the inner command" "$(sink_field t1 command)" 'write text "'
run_env t2 "TERM_PROGRAM=WezTerm" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "WezTerm: SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline t2)"
has "  wezterm cli spawn with --cwd" "$(sink_field t2 command)" 'wezterm cli spawn --cwd'
run_env t3 "TERM_PROGRAM=Ghostty" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "unknown TERM_PROGRAM: FELL_BACK first" "FELL_BACK terminal Terminal.app TERM_PROGRAM-Ghostty-not-scriptable" "$(line1 t3)"
is "  final: SPAWNED terminal sink (Terminal.app fallback)" "SPAWNED terminal sink" "$(lastline t3)"
has "  fallback uses Terminal.app" "$(sink_field t3 command)" 'tell application "Terminal"'
run_env t4 "TERM_PROGRAM=Apple_Terminal" -- open --surface terminal --cwd "$W" --title t -- echo hi
has "Apple_Terminal path unchanged (Terminal.app do script)" "$(sink_field t4 command)" 'tell application "Terminal"'
has "  do script" "$(sink_field t4 command)" 'do script "'

echo "== cwd with space/quote/unicode: realpath + command round-trip (RF 1) =="
WEIRD="/tmp/a b'c/ü"; mkdir -p "$WEIRD"
is "fixture: /tmp realpath is /private/tmp" "/private/tmp/a b'c/ü" "$(cd -P "$WEIRD" && pwd)"
run_env w1 "" -- open --surface terminal --cwd "$WEIRD" --title w -- echo hi
is "terminal sink cwd is the realpath" "/private/tmp/a b'c/ü" "$(sink_field w1 cwd)"
rt1=$(python3 - "$TMP/w1.sink" <<'PY'
import json, re, shlex, sys
rec = json.loads(open(sys.argv[1]).read().strip().splitlines()[-1])
m = re.search(r'do script "((?:[^"\\]|\\.)*)"', rec["command"])
inner = re.sub(r'\\(.)', r'\1', m.group(1))
argv = shlex.split(inner)
ok = (rec["cwd"] == "/private/tmp/a b'c/ü" and argv[0] == "cd"
      and argv[1] == "/private/tmp/a b'c/ü" and argv[2] == "&&" and argv[-2:] == ["echo", "hi"])
print("yes" if ok else "no: " + repr(argv))
PY
)
is "terminal command round-trips the weird cwd through the AppleScript literal" "yes" "$rt1"
run_env w2 "HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$WEIRD" --title w -- echo hi
rt2=$(python3 - "$TMP/w2.sink" <<'PY'
import json, shlex, sys
rec = json.loads(open(sys.argv[1]).read().strip().splitlines()[-1])
argv = shlex.split(rec["command"])
inner = shlex.split(argv[-1])
ok = (rec["cwd"] == "/private/tmp/a b'c/ü" and argv[argv.index("--cwd") + 1] == "/private/tmp/a b'c/ü"
      and inner[0] == "cd" and inner[1] == "/private/tmp/a b'c/ü")
print("yes" if ok else "no: " + repr(argv))
PY
)
is "herdr command round-trips the weird cwd (--cwd and the zsh -lic script)" "yes" "$rt2"
printf 'hello "quoted" prompt\n' > "$TMP/pf"
run_env w3 "" -- open --surface desktop --cwd "$WEIRD" --title w --prompt-file "$TMP/pf" -- echo hi
rt3=$(python3 - "$TMP/w3.sink" "$TMP/pf" <<'PY'
import json, sys, urllib.parse
rec = json.loads(open(sys.argv[1]).read().strip().splitlines()[-1])
u = rec["command"]
params = urllib.parse.parse_qs(urllib.parse.urlparse(u).query)
prompt = open(sys.argv[2], encoding="utf-8").read()
ok = (u.startswith("claude://code/new?") and params.get("folder") == ["/private/tmp/a b'c/ü"]
      and params.get("q") == [prompt])
print("yes" if ok else "no: " + repr((u, params)))
PY
)
is "desktop command round-trips: URL-decoded folder= realpath, q = prompt bytes" "yes" "$rt3"

echo "== herdr needs no parent terminal id: a stale id still opens a tab (probe P-H, 2026-12-20) =="
run_env s1 "HC_TERMINAL_ID=stale9" -- open --surface herdr --cwd "$W" --title t -- echo hi
is "final line: SPAWNED herdr sink (no FELL_BACK)" "SPAWNED herdr sink" "$(lastline s1)"
is "  line 1 is that same line" "SPAWNED herdr sink" "$(line1 s1)"
is "  exit 0" "0" "$(rc s1)"
has "  stale id: the tab goes to the default space" "$(sink_field s1 command)" "herdr.space='default'"

echo "== Herdr whenever it is installed (user 2026-12-19; plan 2026-12-19 task B1) =="
run_env h1 "TERM_PROGRAM=Apple_Terminal" -- open --surface auto --cwd "$W" --title t -- claude -p
is "terminal parent, no HC_TERMINAL_ID, Herdr usable: SPAWNED herdr sink" "SPAWNED herdr sink" "$(lastline h1)"
is "  and it is line 1: the preferred rung prints no FELL_BACK" "SPAWNED herdr sink" "$(line1 h1)"
is "  sink surface=herdr" "herdr" "$(sink_field h1 surface)"
has "  default space (no live parent id)" "$(sink_field h1 command)" "herdr.space='default'"
run_env h2 "" -- open --surface auto --cwd "$W" --title t -- claude -p
is "unknown parent (none), Herdr usable: herdr" "SPAWNED herdr sink" "$(lastline h2)"
run_env h3 "TERM_PROGRAM=Apple_Terminal FAKE_HC_SERVER_RC=1" -- open --surface auto --cwd "$W" --title t -- claude -p
is "Herdr installed but its server is down: FELL_BACK first" "FELL_BACK herdr terminal unreachable" "$(line1 h3)"
is "  final: SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline h3)"
run_nohc h4 "TERM_PROGRAM=Apple_Terminal" -- open --surface auto --cwd "$W" --title t -- claude -p
is "Herdr not installed: terminal, and NO FELL_BACK line (today's right behaviour elsewhere)" "SPAWNED terminal sink" "$(line1 h4)"
mkdir -p "$TMP/home2/.local/bin"; cp "$FB/hc" "$TMP/home2/.local/bin/hc"
SPAWN_SINK="$TMP/h5.sink"; : > "$SPAWN_SINK"
env -i LC_ALL=C PATH="$NOHC:/usr/bin:/bin" HOME="$TMP/home2" SPAWN_SINK="$SPAWN_SINK" CLAUDE_CONFIG_DIR="$CFG" \
  SPAWN_NOTIFY=0 TERM_PROGRAM=Apple_Terminal "$SPAWN" open --surface auto --cwd "$W" --title t -- claude -p \
  </dev/null >"$TMP/h5.out" 2>"$TMP/h5.err"; echo $? > "$TMP/h5.rc"
is "hc only in \$HOME/.local/bin (a launchd PATH): herdr" "SPAWNED herdr sink" "$(lastline h5)"
run_env h6 "HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$W" --title t -- claude -p
has "live parent id lends its space" "$(sink_field h6 command)" "herdr.space='sp1'"
run_env h7 "HC_TERMINAL_ID=tab1" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "explicit --surface terminal from a Herdr env stays terminal" "SPAWNED terminal sink" "$(lastline h7)"
run_nohc h8 "" -- open --surface herdr --cwd "$W" --title t -- echo hi
is "explicit herdr, hc not installed: FELL_BACK herdr terminal hc-not-installed" "FELL_BACK herdr terminal hc-not-installed" "$(line1 h8)"

echo "== no GUI login session (RF 3) =="
run_env g1 "FAKE_MANAGER=Background" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "final line: FAILED no GUI session" "FAILED no GUI session" "$(lastline g1)"
is "  exit 1" "1" "$(rc g1)"
is "  sink has 0 lines (nothing opened, no second attempt)" "0" "$(nlines "$TMP/g1.sink")"

echo "== desktop from a shell: draft URL, pick=, dropped= =="
run_env d5 "" -- open --surface desktop --cwd "$W" --title t --model m1 --prompt-file "$TMP/pf" -- claude --verbose --permission-mode bypass
is "final line carries pick= and dropped= (ARGV flags named)" "SPAWNED desktop draft sink pick=m1 dropped=--verbose,--permission-mode" "$(lastline d5)"
is "  exit 0" "0" "$(rc d5)"
has "  URL has q=" "$(sink_field d5 command)" "q="
has "  URL has folder=" "$(sink_field d5 command)" "folder="
is "  sink surface=desktop" "desktop" "$(sink_field d5 surface)"
run_env d6 "" -- open --surface desktop --cwd "$W" --title t -- echo hi
is "no --model, no ARGV flags: bare SPAWNED desktop draft sink" "SPAWNED desktop draft sink" "$(lastline d6)"
head -c 300000 /dev/zero | tr '\0' x > "$TMP/bigpf"
run_env d7 "" -- open --surface desktop --cwd "$W" --title t --prompt-file "$TMP/bigpf" -- echo hi
is "oversized prompt: FAILED prompt too long for desktop link" "FAILED prompt too long for desktop link" "$(lastline d7)"
is "  exit 1, sink 0 lines" "1:0" "$(rc d7):$(nlines "$TMP/d7.sink")"

echo "== --desktop-action (caller is an agent turn inside Desktop) =="
run_env a1 "CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p" -- open --surface desktop --desktop-action start_session --cwd "$W" --title t --prompt-file "$TMP/pf" -- claude
has "  DESKTOP_ACTION names the tool" "$(lastline a1)" 'DESKTOP_ACTION {"tool":"start_session"'
is "  exit 0" "0" "$(rc a1)"
is "  nothing in the sink" "0" "$(nlines "$TMP/a1.sink")"
run_env a2 "CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p" -- open --surface desktop --desktop-action set_session_model --cwd "$W" --title t --model m2 -- claude
has "  set_session_model action" "$(lastline a2)" '"tool":"set_session_model"'
run_env a3 "" -- open --surface desktop --desktop-action start_session --cwd "$W" --title t -- echo hi
is "shell caller: --desktop-action does not fire, the draft opens" "SPAWNED desktop draft sink" "$(lastline a3)"

echo "== pre-trust step =="
run_nopy p1 -- open --unattended --surface terminal --cwd "$W" --title t -- echo hi
is "unattended + no python3: FAILED pretrust python-unavailable" "FAILED pretrust python-unavailable" "$(lastline p1)"
is "  exit 1, sink 0 lines" "1:0" "$(rc p1):$(nlines "$TMP/p1.sink")"
run_nopy p2 -- open --surface terminal --cwd "$W" --title t -- echo hi
is "attended + no python3: FELL_BACK pretrust none python-unavailable" "FELL_BACK pretrust none python-unavailable" "$(line1 p2)"
is "  then SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline p2)"
is "  exit 0" "0" "$(rc p2)"
mkdir -p "$TMP/home"
run_env p3 "" -- open --unattended --surface terminal --cwd "$TMP/home" --title t -- echo hi
is "unattended + home cwd (pretrust exit 3): FAILED pretrust not-possible" "FAILED pretrust not-possible" "$(lastline p3)"
run_env p4 "" -- open --surface terminal --cwd "$TMP/home" --title t -- echo hi
is "attended + pretrust exit 3: FELL_BACK pretrust none not-possible" "FELL_BACK pretrust none not-possible" "$(line1 p4)"
is "  then SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline p4)"
P2="$TMP/py2"; mkdir -p "$P2"
printf '#!/bin/sh\nexit 2\n' > "$P2/python3"; chmod +x "$P2/python3"
cp "$FB/launchctl" "$FB/hc" "$P2/"
run_py2() {
  _c=$1; shift; [ "${1:-}" = -- ] && shift
  SPAWN_SINK="$TMP/$_c.sink"; : > "$SPAWN_SINK"
  env -i LC_ALL=C PATH="$P2:/bin" HOME="$TMP/home" SPAWN_SINK="$SPAWN_SINK" \
    CLAUDE_CONFIG_DIR="$CFG" SPAWN_NOTIFY=0 "$SPAWN" "$@" \
    </dev/null >"$TMP/$_c.out" 2>"$TMP/$_c.err"
  echo $? > "$TMP/$_c.rc"
}
run_py2 p5 -- open --surface terminal --cwd "$W" --title t -- echo hi
is "pretrust exit 2 is a kit bug: FAILED pretrust usage, never continue" "FAILED pretrust usage" "$(lastline p5)"
is "  exit 1, sink 0 lines" "1:0" "$(rc p5):$(nlines "$TMP/p5.sink")"

echo "== --model on terminal appends to argv unless already present =="
argv_of() { python3 -c 'import json,sys; print(" ".join(json.loads(open(sys.argv[1]).read().strip().splitlines()[-1])["argv"]))' "$TMP/$1.sink"; }
run_env m1 "" -- open --surface terminal --cwd "$W" --title t --model m9 -- claude -p
is "argv gains --model m9 after ARGV" "claude -p --model m9" "$(argv_of m1)"
run_env m2 "" -- open --surface terminal --cwd "$W" --title t --model m9 -- claude --model other
is "ARGV already has --model: not duplicated" "claude --model other" "$(argv_of m2)"
run_env pr1 "" -- open --surface terminal --cwd "$W" --title t --prompt-file "$TMP/pf" -- claude -p
pfa=$(python3 - "$TMP/pr1.sink" "$TMP/pf" <<'PY'
import json, sys
rec = json.loads(open(sys.argv[1]).read().strip().splitlines()[-1])
prompt = open(sys.argv[2], encoding="utf-8").read()
print("yes" if rec["argv"][:-1] == ["claude", "-p"] and rec["argv"][-1] == prompt else "no: " + repr(rec["argv"]))
PY
)
is "prompt file content is the first positional after ARGV" "yes" "$pfa"

echo "== usage errors =="
run_env u1 "" -- open --bogus
is "unknown flag: exit 2" "2" "$(rc u1)"
has "  stderr names the flag" "$(cat "$TMP/u1.err")" "--bogus"
has "  usage on stderr" "$(cat "$TMP/u1.err")" "Usage:"
is "  sink untouched" "0" "$(nlines "$TMP/u1.sink")"
run_env u2 "" -- --help
is "--help: exit 0" "0" "$(rc u2)"
has "  prints usage on stdout" "$(cat "$TMP/u2.out")" "spawn.sh"
run_env u3 "" -- open --surface terminal --title t -- echo hi
is "missing --cwd: exit 2" "2" "$(rc u3)"
run_env u4 "" -- open --surface bogus --cwd "$W" --title t -- echo hi
is "bad --surface value: exit 2" "2" "$(rc u4)"
touch "$TMP/not-exec"   # exists but NOT executable
run_env u5 "SPAWN_HC_BIN=$TMP/not-exec" -- detect
is "SPAWN_HC_BIN set but not executable: exit 2" "2" "$(rc u5)"
has "  stderr names the path" "$(cat "$TMP/u5.err")" "$TMP/not-exec"
run_env c1 "" -- open --surface terminal --cwd "$TMP/no-such-dir" --title t -- echo hi
has "missing cwd: FAILED cwd-missing naming the dir" "$(lastline c1)" "FAILED cwd-missing $TMP/no-such-dir"
is "  exit 1" "1" "$(rc c1)"

echo "== labels.json shared wording (CONTRACT §3 verbatim + model_names_toggle) =="
lbl=$(python3 - "$LABELS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
want = {
 "surface_line": "Opens in: {current}",
 "surface_toggle": "Opens in: {current}  ·  {key} = switch Claude Code (this terminal) ⇄ Claude Desktop",
 "needs_broker": "Claude Desktop needs the free-agents broker entry (plan v2 Increment 2) — not set up yet",
 "model_names_toggle": "Model names: {current}  ·  {key} = switch real ⇄ spoofed (Claude-compatible)",
}
print("yes" if all(d.get(k) == v for k, v in want.items()) else "no: " + repr(d))
PY
)
is "labels.json carries the four exact strings" "yes" "$lbl"

echo "== NON-sink verification: what SPAWNED / FELL_BACK / FAILED mean (M1 QC rows 5-10) =="
# stubs first on PATH: a real osascript / open must never run. FAKE_WID is the window id osascript prints.
cat > "$FB/osascript" <<'EOF'
#!/bin/sh
if [ -n "${FAKE_OSA_DENY:-}" ]; then
  echo "0:12: execution error: Not authorized to send Apple events to Terminal. (-1743)" >&2; exit 1
fi
printf '%s\n' "${FAKE_WID-42}"
EOF
cat > "$FB/open" <<'EOF'
#!/bin/sh
[ -n "${FAKE_OPEN_LOG:-}" ] && printf '%s\n' "$*" >> "$FAKE_OPEN_LOG"
exit "${FAKE_OPEN_RC:-0}"
EOF
chmod +x "$FB/osascript" "$FB/open"
is "planted: the stub open shadows the real one" "$FB/open" "$(PATH="$BASEPATH" command -v open)"
is "planted: the stub osascript shadows the real one" "$FB/osascript" "$(PATH="$BASEPATH" command -v osascript)"
run_env n1 "SPAWN_SINK= FAKE_WID=42" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "terminal: osascript printed an id -> SPAWNED terminal 42" "SPAWNED terminal 42" "$(lastline n1)"
run_env n2 "SPAWN_SINK= FAKE_WID=" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "terminal: osascript printed NO id -> FAILED terminal osascript-failed" "FAILED terminal osascript-failed" "$(lastline n2)"
is "  exit 1" "1" "$(rc n2)"
run_env n2d "SPAWN_SINK= FAKE_OSA_DENY=1" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "terminal: a -1743 Automation denial -> FAILED terminal automation-denied" "FAILED terminal automation-denied" "$(lastline n2d)"
is "  exit 1" "1" "$(rc n2d)"
is "  stderr names -1743 and the System Settings fix" "yes" "$(grep -q -- '-1743' "$TMP/n2d.err" && grep -q 'Privacy & Security' "$TMP/n2d.err" && echo yes || echo no)"
run_env n3 "SPAWN_SINK= HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$W" --title t -- echo hi
is "herdr: hc run printed a tab id -> SPAWNED herdr tb-new-1" "SPAWNED herdr tb-new-1" "$(lastline n3)"
run_env n4 "SPAWN_SINK= HC_TERMINAL_ID=tab1 FAKE_HC_RUN_EMPTY=1 FAKE_WID=42" -- open --surface herdr --cwd "$W" --title t -- echo hi
is "herdr: hc run exit 0 but NO tab id -> FELL_BACK herdr terminal hc-run-failed first" "FELL_BACK herdr terminal hc-run-failed" "$(line1 n4)"
is "  then SPAWNED terminal 42" "SPAWNED terminal 42" "$(lastline n4)"
run_env n5 "SPAWN_SINK= FAKE_OPEN_RC=1 FAKE_OPEN_LOG=$TMP/n5.open" -- open --surface desktop --cwd "$W" --title t -- claude
is "desktop: open exits 1 -> FAILED desktop open-failed" "FAILED desktop open-failed" "$(lastline n5)"
is "  exit 1" "1" "$(rc n5)"
run_env n6 "SPAWN_SINK= FAKE_OPEN_LOG=$TMP/n6.open" -- open --surface desktop --cwd "$W" --title t -- claude
has "desktop: open exit 0 -> SPAWNED desktop draft" "$(lastline n6)" "SPAWNED desktop draft"
has "  the stub open received the claude:// link" "$(cat "$TMP/n6.open" 2>/dev/null)" "claude://code/new?"
run_env n7 "SPAWN_NOTIFY= FAKE_HC_SERVER_RC=1" -- open --surface herdr --cwd "$W" --title t -- echo hi
has "SPAWN_NOTIFY at its default: the unreachable-Herdr notice reaches stderr" "$(cat "$TMP/n7.err")" "spawn notice:"
run_env n8 "SPAWN_NOTIFY=0 FAKE_HC_SERVER_RC=1" -- open --surface herdr --cwd "$W" --title t -- echo hi
lacks "SPAWN_NOTIFY=0: stderr carries no notice" "$(cat "$TMP/n8.err")" "spawn notice:"
run_env n9 "" -- open --surface herdr --cwd "$W" --title t -- echo hi
is "herdr requested with HC_TERMINAL_ID unset: opens herdr, no FELL_BACK (the id was never needed)" "SPAWNED herdr sink" "$(line1 n9)"
run_env n10 "CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p HC_TERMINAL_ID=tab1" -- detect
is "detect order: desktop wins even with a live HC_TERMINAL_ID" "desktop" "$(cat "$TMP/n10.out")"
# pretrust exit 4 (unparseable config) reaches the caller as write-failed, in both modes
printf '{not json' > "$CFG/.claude.json"
run_env n11 "" -- open --unattended --surface terminal --cwd "$W" --title t -- echo hi
is "unattended + unparseable config (pretrust exit 4): FAILED pretrust write-failed" "FAILED pretrust write-failed" "$(lastline n11)"
run_env n12 "" -- open --surface terminal --cwd "$W" --title t -- echo hi
is "attended + unparseable config: FELL_BACK pretrust none write-failed first" "FELL_BACK pretrust none write-failed" "$(line1 n12)"
is "  then SPAWNED terminal sink" "SPAWNED terminal sink" "$(lastline n12)"
printf '{"projects":{}}' > "$CFG/.claude.json"

echo "== 2026-12-16: a command longer than the tty line buffer (1024 B) runs through a private script =="
# The takeover launcher typed a 1061-byte line; the tty cut it at byte 1024 mid-quote and the window hung
# forever (takeover 135bfb18, NOT_STARTED). Only `. <script>` may be typed once the command is long.
LONGARG=$(awk 'BEGIN{for(i=0;i<150;i++) printf "word%03d-", i}')       # 1500 bytes, no quote/backslash
TD="$TMP/tramp"; mkdir -p "$TD"
typed() {  # the text inside do script "…" / write text "…" of the sink's AppleScript
  sink_field "$1" command | sed -n -e 's/.*do script "\(.*\)".*/\1/p' -e 's/.*write text "\(.*\)".*/\1/p' | awk 'NR==1'
}
run_env lg1 "TERM_PROGRAM=Apple_Terminal SPAWN_TRAMPOLINE_DIR=$TD" -- open --surface terminal --cwd "$W" --title t -- printf %s "$LONGARG"
is "long argv (Terminal): still SPAWNED" "SPAWNED terminal sink" "$(lastline lg1)"
LT=$(typed lg1)
lt_bytes=$(printf '%s' "$LT" | wc -c | tr -d ' ')
[ "$lt_bytes" -lt 400 ] && ok "  typed line is short ($lt_bytes B < 400)" || bad "  typed line is short" "< 400 bytes" "$lt_bytes B: $LT"
lacks "  typed line carries no part of the long argument" "$LT" "word010-"
has "  typed line sources the private script" "$LT" ". '$TD/spawn-cmd."
SCRIPT=$(ls "$TD"/spawn-cmd.* 2>/dev/null | awk 'NR==1')
has "  the script holds the FULL command" "$(cat "$SCRIPT" 2>/dev/null)" "word149-"
is "  the script is private (mode 600)" "600" "$(stat -f %Lp "$SCRIPT" 2>/dev/null || stat -c %a "$SCRIPT" 2>/dev/null)"
OUT=$(cd "$TMP" && sh -c "$LT" 2>&1)
is "  running the typed line reproduces the long argument byte-for-byte" "$LONGARG" "$OUT"
is "  and removes the script afterwards" "0" "$(ls "$TD"/spawn-cmd.* 2>/dev/null | wc -l | tr -d ' ')"
rm -rf "$TD"; mkdir -p "$TD"
run_env lg5 "TERM_PROGRAM=Apple_Terminal SPAWN_TRAMPOLINE_DIR=$TD" -- open --surface terminal --cwd "$W" --title t -- printf %s "$LONGARG"
PWD_AFTER=$(cd "$TMP" && sh -c "{ $(typed lg5); } >/dev/null 2>&1; pwd" 2>&1)
is "  the cd inside the script sticks (sourced, not a subshell): the shell ends in the spawn cwd" "$(cd "$W" && pwd -P)" "$(cd "$PWD_AFTER" 2>/dev/null && pwd -P)"
rm -rf "$TD"; mkdir -p "$TD"
run_env lg2 "TERM_PROGRAM=iTerm.app SPAWN_TRAMPOLINE_DIR=$TD" -- open --surface terminal --cwd "$W" --title t -- printf %s "$LONGARG"
has "long argv (iTerm2): typed line sources the private script" "$(typed lg2)" ". '$TD/spawn-cmd."
rm -rf "$TD"; mkdir -p "$TD"
run_env lg3 "TERM_PROGRAM=Apple_Terminal SPAWN_TRAMPOLINE_DIR=$TD" -- open --surface terminal --cwd "$W" --title t -- echo short
has "short command: typed as before, inline" "$(typed lg3)" "&& 'echo' 'short'"
is "  and no script is written" "0" "$(ls "$TD" | wc -l | tr -d ' ')"
run_env lg4 "TERM_PROGRAM=Apple_Terminal SPAWN_TRAMPOLINE_DIR=$TMP/no/such/dir" -- open --surface terminal --cwd "$W" --title t -- printf %s "$LONGARG"
is "long argv but the script cannot be written: FAILED, never the truncating long line" "FAILED terminal trampoline-unwritable" "$(lastline lg4)"
is "  exit 1" "1" "$(rc lg4)"

echo "== --space NAME: the caller picks the Herdr space (user 2026-12-21: free takeovers in 'free') =="
run_env sp1 "HC_TERMINAL_ID=stale9" -- open --surface herdr --cwd "$W" --title t --space free -- echo hi
is "--space free: SPAWNED herdr sink" "SPAWNED herdr sink" "$(lastline sp1)"
has "  the tab goes to the named space" "$(sink_field sp1 command)" "herdr.space='free'"
run_env sp2 "HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$W" --title t --space free -- echo hi
has "  explicit --space beats the live parent's space (sp1)" "$(sink_field sp2 command)" "herdr.space='free'"
run_env sp3 "HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$W" --title t -- echo hi
has "  control: without --space the parent's space is still inherited" "$(sink_field sp3 command)" "herdr.space='sp1'"
run_env sp4 "HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$W" --title t --space "" -- echo hi
is "--space with an empty value is refused (exit 2)" "2" "$(rc sp4)"
run_env sp5 "HC_TERMINAL_ID=tab1" -- open --surface herdr --cwd "$W" --title t --space -- echo hi
is "--space with no value at all is refused (exit 2)" "2" "$(rc sp5)"

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
