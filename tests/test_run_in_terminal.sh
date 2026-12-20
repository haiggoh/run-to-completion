#!/usr/bin/env bash
# Framework-free tests for bin/run-in-terminal. Terminal.app is never driven: a fake
# `osascript` and `uname` sit first on PATH (tests/lib/fake_osascript.sh).
# RIT_BIN (test-only) points the suite at another copy, for known-bad mutation runs.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="${RIT_BIN:-$HERE/../bin/run-in-terminal}"

pass=0; fail=0
check() { if [ "$1" -eq 0 ]; then echo "  PASS: $2"; pass=$((pass+1)); else echo "  FAIL: $2"; fail=$((fail+1)); fi; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
FAKEBIN="$TMP/fakebin"; mkdir -p "$FAKEBIN"
cp "$HERE/lib/fake_osascript.sh" "$FAKEBIN/osascript"; chmod +x "$FAKEBIN/osascript"
printf '#!/bin/sh\necho "${FAKE_UNAME:-Darwin}"\n' > "$FAKEBIN/uname"; chmod +x "$FAKEBIN/uname"
export PATH="$FAKEBIN:$PATH"
# hermetic: --surface auto reads the CALLER's surface, so a suite run from a Herdr tab or a Claude
# Desktop session must not leak it into the cases that expect the Terminal path
unset HC_TERMINAL_ID CLAUDE_CODE_ENTRYPOINT

# run <case> <args...>: fresh fake state per case; stdout -> $TMP/<case>.out, stderr -> .err, rc -> .rc
run() {
	local c=$1; shift
	export FAKE_OSA_LOG="$TMP/$c.osa" FAKE_OSA_BUSY="$TMP/$c.busy" FAKE_OSA_HISTORY="$TMP/$c.hist"
	"$BIN" "$@" > "$TMP/$c.out" 2> "$TMP/$c.err"; echo $? > "$TMP/$c.rc"
}
rc() { cat "$TMP/$1.rc"; }

echo "== help-runs-nothing =="
run help --help
r=0; [ "$(rc help)" = 0 ] && grep -q 'run-in-terminal' "$TMP/help.out" && [ ! -e "$TMP/help.osa" ] || r=1
check $r "--help exits 0, prints usage, opens no window"

echo "== unknown-arg / missing-value =="
run unk --bogus
r=0; [ "$(rc unk)" = 2 ] && grep -q -- '--bogus' "$TMP/unk.err" || r=1; check $r "unknown flag exits 2 naming it"
( "$BIN" --label > /dev/null 2>&1 & p=$!; sleep 5; kill $p 2>/dev/null && exit 9; wait $p ); got=$?
r=0; [ "$got" = 2 ] || r=1; check $r "a value flag with no value exits 2 (no hang)"

echo "== already-satisfied =="
run sat --command 'echo hi' --verify true
r=0; [ "$(rc sat)" = 0 ] && grep -q '^ALREADY_SATISFIED' "$TMP/sat.out" && [ ! -e "$TMP/sat.osa" ] || r=1
check $r "verify already passing => ALREADY_SATISFIED, no window"

echo "== verified =="
export FAKE_OSA_TOUCH="$TMP/flag"
run ver --command 'echo hi' --verify "[ -f '$TMP/flag' ]" --timeout 20 --label demo
unset FAKE_OSA_TOUCH
r=0; [ "$(rc ver)" = 0 ] && grep -q '^VERIFIED after' "$TMP/ver.out" && grep -q '^WINDOW_ID=42' "$TMP/ver.out" || r=1
check $r "verify flips while the window runs => VERIFIED, WINDOW_ID printed"

echo "== generic-banner / label-apostrophe =="
grep -q '=== Claude opened this window to demo ===' "$TMP/ver.osa"; check $? "banner is generic and carries the label"
r=0; grep -qi 'password' "$TMP/ver.osa" && r=1; check $r "banner does not mention a password"
run apos --command 'echo hi' --verify false --timeout 2 --label "this session's"
# two quoting layers: shlex ('"'"') inside an AppleScript string literal (\" escaped)
grep -qF "this session'\\\"'\\\"'s ===" "$TMP/apos.osa"; check $? "a label with an apostrophe is shell-quoted"

echo "== exited-early-masked =="
printf 'false\nfalse\n' > "$TMP/early.busy"
printf 'starting\ntoken sk-abcdef1234567890XYZ leaked\nbye\n' > "$TMP/early.hist"
export FAKE_OSA_BUSY="$TMP/early.busy" FAKE_OSA_HISTORY="$TMP/early.hist"
"$BIN" --command 'echo hi' --watch 8 > "$TMP/early.out" 2> "$TMP/early.err"; erc=$?
r=0; [ "$erc" = 1 ] && grep -q '^EXITED_EARLY' "$TMP/early.err" || r=1; check $r "window command ended => EXITED_EARLY, exit 1"
r=0; grep -q 'sk-<masked>' "$TMP/early.err" && ! grep -q 'sk-abcdef1234567890XYZ' "$TMP/early.err" || r=1
check $r "the window tail masks token-shaped strings"

echo "== review fixes: env hygiene, timeout, window identity for --verify =="
WATCH=abc run wenv --command 'echo hi' --verify true
r=0; [ "$(rc wenv)" = 0 ] && grep -q ALREADY_SATISFIED "$TMP/wenv.out" || r=1; check $r "an exported WATCH does not change behaviour"
run tmo --command 'echo hi' --timeout ''
r=0; [ "$(rc tmo)" = 2 ] && [ ! -e "$TMP/tmo.osa" ] || r=1; check $r "--timeout '' exits 2 before opening a window"
run tty --command 'echo hi' --verify '[ "$RIT_WINDOW_ID" = 42 ] && [ "$RIT_WINDOW_TTY" = /dev/ttys0FAKE ]' --timeout 6
r=0; [ "$(rc tty)" = 0 ] && grep -q '^VERIFIED' "$TMP/tty.out" && grep -q '^WINDOW_TTY=/dev/ttys0FAKE' "$TMP/tty.out" || r=1
check $r "--verify sees RIT_WINDOW_ID/RIT_WINDOW_TTY; WINDOW_TTY is printed"
run ttypre --command 'echo hi' --verify '[ -n "$RIT_WINDOW_TTY" ]' --timeout 6
r=0; grep -q ALREADY_SATISFIED "$TMP/ttypre.out" && r=1; check $r "the no-window pre-check sees no window tty (cannot ALREADY_SATISFY a window test)"

run nl --command 'echo hi' --verify false --timeout 2 --label "$(printf 'two\nlines\tand tab')"
r=0; grep -qF '=== Claude opened this window to two lines and tab ===' "$TMP/nl.osa" || r=1
check $r "control characters in --label become spaces (cannot break the AppleScript literal)"

echo "== a session's identity never reaches Terminal (1.7.11) =="
# 2026-12-01: a Terminal.app cold-started by a session's osascript kept that session's env and
# gave it to every later window (transcripts off: "inherited CLAUDE_CODE_CHILD_SESSION marker").
IDV="CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ID CLAUDE_PID CLAUDECODE CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_PROJECT_DIR"
( for v in $IDV; do export "$v=planted"; done
  export FAKE_OSA_ENV="$TMP/idv.env"
  run idv --command 'echo hi' --verify false --timeout 2 )
r=0; [ -s "$TMP/idv.env" ] || r=1
for v in $IDV; do grep -qx "$v" "$TMP/idv.env" 2>/dev/null && r=1; done
grep -qx HOME "$TMP/idv.env" 2>/dev/null && grep -qx PATH "$TMP/idv.env" 2>/dev/null || r=1
check $r "osascript runs without the launching session's identity (a cold-started Terminal.app keeps it)"
r=0; for v in $IDV; do grep -qE "unset ([A-Z_]+ )*${v}[ ;]" "$TMP/idv.osa" 2>/dev/null || r=1; done
check $r "the window command unsets every identity var first (a poisoned Terminal still starts it clean)"
# QC 2026-12-01: EXECUTE the captured window command in a shell that already carries the identity
# (a poisoned Terminal) and assert on what the command itself sees — not on the string.
( for v in $IDV; do export "$v=planted"; done
  export FAKE_OSA_ENV=""
  run idx --command "env | cut -d= -f1 | sort > '$TMP/idx.seen'" --verify false --timeout 2 )
python3 - "$TMP/idx.osa" > "$TMP/idx.cmd" <<'PYEOF'
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r'do script "((?:[^"\\]|\\.)*)"', text)
print(re.sub(r'\\(.)', r'\1', m.group(1)) if m else "")
PYEOF
( for v in $IDV; do export "$v=planted"; done; TERM=dumb bash -c "$(cat "$TMP/idx.cmd")" >/dev/null 2>&1 )
r=0; [ -s "$TMP/idx.seen" ] || r=1
for v in $IDV; do grep -qx "$v" "$TMP/idx.seen" 2>/dev/null && r=1; done
check $r "run in a poisoned shell, the window command itself starts with none of the identity"

echo "== non-darwin =="
FAKE_UNAME=Linux run lin --command 'echo hi'
r=0; [ "$(rc lin)" = 2 ] && grep -q 'needs macOS Terminal.app' "$TMP/lin.err" && [ ! -e "$TMP/lin.osa" ] || r=1
check $r "non-macOS exits 2 before opening anything"

echo "== --surface (native-surface spawning) =="
# Fenced: SPAWN_SINK (the kit acts on nothing), stub hc + launchctl on PATH, fake osascript for Terminal.
unset HC_TERMINAL_ID CLAUDE_CODE_ENTRYPOINT
printf '#!/bin/sh\n[ "${1:-}" = managername ] && printf "%%s\\n" "${FAKE_MANAGER:-Aqua}"\nexit 0\n' > "$FAKEBIN/launchctl"
printf '#!/bin/sh\nif [ "${1:-}" = get ]; then [ "${2:-}" = tab1 ] && { printf "{\\"state\\":\\"live\\",\\"labels\\":{\\"herdr.space\\":\\"sp1\\"}}\\n"; exit 0; }; exit 1; fi\n[ "${1:-}" = run ] && { echo tb-1; exit 0; }\n[ "${1:-}" = server ] && exit 0\nexit 1\n' > "$FAKEBIN/hc"
chmod +x "$FAKEBIN/launchctl" "$FAKEBIN/hc"
export SPAWN_HC_BIN="$FAKEBIN/hc" SPAWN_NOTIFY=0
sinkrun() { local c=$1; shift; : > "$TMP/$c.sink"; SPAWN_SINK="$TMP/$c.sink" run "$c" "$@"; }
flip() { echo "$TMP/$1.flip"; }   # verify that fails on the pre-check and passes on the next poll
VF() { printf '[ -e %s ] || { : > %s; false; }' "$(flip "$1")" "$(flip "$1")"; }

sinkrun sfa --surface bogus --command 'echo hi'
r=0; [ "$(rc sfa)" = 2 ] && grep -q 'bogus' "$TMP/sfa.err" || r=1; check $r "unknown --surface exits 2 naming it"
sinkrun sfb --surface desktop --command 'echo hi'
r=0; [ "$(rc sfb)" = 2 ] && grep -qi 'desktop' "$TMP/sfb.err" && [ ! -e "$TMP/sfb.osa" ] || r=1
check $r "--surface desktop exits 2 (no terminal for a password prompt) and opens nothing"
HC_TERMINAL_ID=tab1 sinkrun sfc --surface herdr --command 'sudo true' --label "it's a test" --verify "$(VF sfc)"
r=0; [ "$(rc sfc)" = 0 ] && grep -q '^SPAWNED herdr sink' "$TMP/sfc.out" && grep -q '^VERIFIED' "$TMP/sfc.out" || r=1
check $r "--surface herdr opens a Herdr tab through the kit, then polls --verify (SPAWNED herdr, VERIFIED)"
r=0; [ ! -e "$TMP/sfc.osa" ] || r=1; check $r "--surface herdr drives no Terminal window"
r=0; grep -q 'sudo true' "$TMP/sfc.sink" && grep -q "Claude opened this window to it" "$TMP/sfc.sink" && grep -q 'unset CLAUDE_CODE_CHILD_SESSION' "$TMP/sfc.sink" && ! grep -q 'tell application' "$TMP/sfc.sink" || r=1
check $r "the Herdr command carries the command, the banner and the session-identity scrub"
HC_TERMINAL_ID=tab1 sinkrun sfd --surface herdr --command 'echo hi'
r=0; [ "$(rc sfd)" = 0 ] && grep -q '^SPAWNED herdr' "$TMP/sfd.out" && grep -q '^OPENED' "$TMP/sfd.out" || r=1; check $r "herdr without --verify reports OPENED, cannot confirm"
sinkrun sfh --surface herdr --command 'echo hi' --verify "$(VF sfh)"
r=0; grep -q '^SPAWNED herdr' "$TMP/sfh.out" && ! grep -q '^FELL_BACK' "$TMP/sfh.out" || r=1; check $r "explicit herdr needs no parent terminal id (probe P-H, 1.19.0): opens a tab, no FELL_BACK"
HC_TERMINAL_ID=tab1 sinkrun sfe --command 'sudo true' --verify "$(VF sfe)"
r=0; [ "$(rc sfe)" = 0 ] && grep -q '^SPAWNED herdr' "$TMP/sfe.out" && [ ! -e "$TMP/sfe.osa" ] || r=1
check $r "auto inside a verified Herdr terminal opens a Herdr tab"
CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p sinkrun sff --command 'sudo true' --verify "$(VF sff)" --timeout 4
r=0; grep -qi 'desktop' "$TMP/sff.out" && grep -q 'do script' "$TMP/sff.osa" 2>/dev/null && [ "$(wc -l < "$TMP/sff.sink" | tr -d ' ')" = 0 ] || r=1
check $r "auto from a Desktop session opens a real Terminal window and says why"
HC_TERMINAL_ID=tab1 FAKE_MANAGER=Background sinkrun sfg --surface herdr --command 'echo hi' --verify "$(VF sfg)"
r=0; [ "$(rc sfg)" = 1 ] && grep -q '^FAILED' "$TMP/sfg.out" || r=1; check $r "a kit FAILED is relayed with exit 1"

echo
echo "== automation-denied: -1743 is named with its fix, never a guess =="
export FAKE_OSA_DENY=1; run deny --command 'echo hi' --verify false --timeout 2; unset FAKE_OSA_DENY
r=0; [ "$(rc deny)" = 1 ] && grep -q -- '-1743' "$TMP/deny.err" && grep -q 'Privacy & Security' "$TMP/deny.err" \
  && grep -q 'Automation' "$TMP/deny.err" && ! grep -q 'Automation permission?' "$TMP/deny.err" || r=1
check $r "a -1743 denial exits 1, names -1743 and the System Settings fix, no guess"
export FAKE_OSA_FAIL=1; run osafail --command 'echo hi' --verify false --timeout 2; unset FAKE_OSA_FAIL
r=0; [ "$(rc osafail)" = 1 ] && grep -q "Application isn't running" "$TMP/osafail.err" && ! grep -q 'Privacy & Security' "$TMP/osafail.err" || r=1
check $r "another osascript error shows osascript's own message, not the -1743 advice"

echo "run-in-terminal: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
