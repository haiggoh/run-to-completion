#!/usr/bin/env bash
# Framework-free tests for bin/launch-claude-session. No real window, no real claude:
# the process tree, the clean login probe and the window driver are replaced through the
# documented test-only seams LCS_TEST_ANCESTRY_JSON / LCS_TEST_LOGIN_CLEAN / LCS_TEST_DRIVER,
# and CLAUDE_CONFIG_DIR points at a temp dir. LCS_BIN (test-only) selects another copy for
# known-bad mutation runs. The fake wrapper is "gw" on purpose (structural detection).
set -uo pipefail
# Hermetic by ALLOWLIST: re-exec once under `env -i` so nothing of the caller's session (wrapper route
# variables, CLAUDE_CODE_*, FA_*, gateway keys...) can reach the "auto inherits" probes. A blocklist of
# prefixes missed variables and failed 10 checks inside a gateway session (measured 2026-12-19; 64/0 here).
# LCS_* (the test seams, LCS_BIN for mutation runs) pass through. bash 3.2: empty-array-safe expansion.
if [ -z "${LCS_HERMETIC:-}" ]; then
	keep=(); for v in $(env | cut -d= -f1 | grep -E '^LCS_'); do keep+=("$v=${!v}"); done
	exec env -i LCS_HERMETIC=1 HOME="$HOME" PATH="$PATH" TERM="${TERM:-dumb}" TMPDIR="${TMPDIR:-/tmp}" \
		LANG="${LANG:-en_US.UTF-8}" ${keep[@]+"${keep[@]}"} bash "$0" "$@"
fi
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="${LCS_BIN:-$HERE/../bin/launch-claude-session}"
pass=0; fail=0
check() { if [ "$1" -eq 0 ]; then echo "  PASS: $2"; pass=$((pass+1)); else echo "  FAIL: $2"; fail=$((fail+1)); fi; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export CLAUDE_CONFIG_DIR="$TMP/conf"; mkdir -p "$CLAUDE_CONFIG_DIR/sessions" "$TMP/work"
# a temp Claude config: pre-trust writes HERE, never to the real ~/.claude.json
CFG="$CLAUDE_CONFIG_DIR/.claude.json"; echo '{"projects":{}}' > "$CFG"
trusted() { python3 -c 'import json,os,sys; d=json.load(open(sys.argv[1])); print((d.get("projects",{}).get(os.path.realpath(sys.argv[2])) or {}).get("hasTrustDialogAccepted"))' "$CFG" "$1"; }
LEARNED="$CLAUDE_CONFIG_DIR/launch-claude-session/launch-route.json"
SECRET='sk-planted-0123456789abcdef'

SH='{"pid":10,"comm":"/bin/zsh","args":["/bin/zsh"]}'
CL='{"pid":20,"comm":"claude","args":["claude"]}'
GW='{"pid":30,"comm":"gw","args":["gw","agent","claude","--select-key"]}'
LOGIN='{"pid":40,"comm":"-zsh","args":["-zsh"]}'
printf '[%s,%s,%s,%s]\n' "$SH" "$CL" "$GW" "$LOGIN" > "$TMP/anc-wrap.json"
printf '[%s,%s,%s]\n' "$SH" "$CL" "$LOGIN" > "$TMP/anc-direct.json"
printf '[%s]\n' "$LOGIN" > "$TMP/anc-outside.json"

# lcs <case> <ancestry> <login_clean> <creds:yes|no|url> <args...>
lcs() {
	local c=$1 anc=$2 li=$3 cr=$4; shift 4
	# hermetic: drop the CALLER's route variables (the suite may run inside a real session).
	# grep -E, not sed '\|' — BSD sed has no alternation in basic regex, which once left these set.
	( for v in $(env | cut -d= -f1 | grep -E '^(ANTHROPIC_|CLAUDE_CODE_USE_|CLOUD_ML_REGION$|VERTEX_REGION_|OPENAI_|AWS_)'); do unset "$v"; done
	  if [ "$cr" = yes ]; then export ANTHROPIC_AUTH_TOKEN="$SECRET" ANTHROPIC_BASE_URL=https://gw.example.test/v1; fi
	  if [ "$cr" = url ]; then export ANTHROPIC_BASE_URL=http://localhost:4141; fi
	  if [ "$cr" = remoteurl ]; then export ANTHROPIC_BASE_URL=https://llmgw.example.test; fi
	  if [ "$cr" = labels ]; then export ANTHROPIC_CUSTOM_MODEL_OPTION=x ANTHROPIC_CUSTOM_MODEL_OPTION_NAME=y; fi
	  LCS_TEST_ANCESTRY_JSON="$TMP/anc-$anc.json" LCS_TEST_LOGIN_CLEAN="$li" "$BIN" --cwd "$TMP/work" "$@" ) \
		> "$TMP/$c.out" 2> "$TMP/$c.err"; echo $? > "$TMP/$c.rc"
}
rc()  { cat "$TMP/$1.rc"; }
out() { cat "$TMP/$1.out" "$TMP/$1.err"; }

echo "== cli hygiene =="
"$BIN" --help > "$TMP/h.out" 2>&1; r=$?; rr=0; [ "$r" = 0 ] && grep -q 'launch-claude-session' "$TMP/h.out" || rr=1
check $rr "--help exits 0 with usage"
r=0; [ -e "$LEARNED" ] && r=1; check $r "--help learns/writes nothing"
lcs unk direct false yes --bogus
r=0; [ "$(rc unk)" = 2 ] && grep -q -- '--bogus' "$TMP/unk.err" || r=1; check $r "unknown flag exits 2 naming it"
lcs rbad direct false yes --route sideways
r=0; [ "$(rc rbad)" = 2 ] && grep -q 'sideways' "$TMP/rbad.err" || r=1; check $r "unknown --route exits 2 naming it"

echo "== a remote gateway URL with no key in the env (Claude Desktop) never spawns a logged-out child =="
lcs gapauto direct false remoteurl --dry-run
r=0; [ "$(rc gapauto)" = 2 ] && grep -q 'no key' "$TMP/gapauto.err" || r=1; check $r "--route auto refuses, naming the missing key (exit 2)"
lcs gapinh direct false remoteurl --route inherit --dry-run
r=0; [ "$(rc gapinh)" = 2 ] && grep -q 'no key' "$TMP/gapinh.err" || r=1; check $r "--route inherit refuses, naming the missing key (exit 2)"
lcs gaplog direct true remoteurl --route login --dry-run
r=0; [ "$(rc gaplog)" = 0 ] || r=1; check $r "control: an explicit --route login still works there"

echo "== route-info =="
lcs info wrap false yes --route-info
r=0; [ "$(rc info)" = 0 ] && grep -qF 'route=wrapper launcher=gw agent claude' "$TMP/info.out" || r=1
check $r "--route-info reports the detected wrapper and its launcher words"

echo "== auto routes (dry-run) =="
lcs aw wrap false yes --dry-run
r=0; grep -qF '. <0600 env file>' "$TMP/aw.out" && grep -q "&& claude" "$TMP/aw.out" && grep -q '^inherits:' "$TMP/aw.out" || r=1
check $r "inside a wrapper-launched session, auto INHERITS (env file + plain claude)"
lcs al direct true no --dry-run
r=0; [ "$(rc al)" = 0 ] && grep -q '&& claude' "$TMP/al.out" || r=1; check $r "normal login: auto launches plain claude"
r=0; grep -qF '<0600 env file>' "$TMP/al.out" && r=1; grep -q '^inherits:' "$TMP/al.out" && r=1; check $r "normal login: no env file, nothing inherited"
lcs an direct false no --dry-run
r=0; [ "$(rc an)" = 2 ] && grep -q 'claude auth login' "$TMP/an.err" || r=1; check $r "nothing to inherit and not logged in => exit 2 with the fix"

echo "== joyia-keyswitch caller (0.77.0 paid-key takeover plan, Task 9) =="
( export JOYIA_KEYSWITCH_SESSION=1; lcs ks1 wrap false yes --dry-run )
r=0; grep -qF 'claude-cloud-lean' "$TMP/ks1.out" && ! grep -q '^inherits:' "$TMP/ks1.out" || r=1
check $r "a joyia-keyswitch session's auto route opens through claude-cloud-lean, not inherit"
( export JOYIA_KEYSWITCH_SESSION=1; lcs ks4 wrap false yes --dry-run --prompt hi -- --effort high )
r=0; grep -qF "claude-cloud-lean --effort high -- \"\$(cat <prompt file>)\"" "$TMP/ks4.out" && ! grep -qF 'claude-cloud-lean -- ' "$TMP/ks4.out" || r=1
check $r "claude-cloud-lean takes claude flags DIRECTLY (its own -- is already in front of them)"
( export JOYIA_KEYSWITCH_SESSION=1; lcs ks5 wrap false yes --dry-run --prompt hi )
r=0; grep -qF "claude-cloud-lean -- \"\$(cat <prompt file>)\"" "$TMP/ks5.out" || r=1
check $r "with no flags the prompt is still guarded by --"
( export JOYIA_KEYSWITCH_SESSION=1; lcs ks2 wrap false yes --dry-run --route inherit )
r=0; grep -q '^inherits:' "$TMP/ks2.out" && ! grep -qF 'claude-cloud-lean' "$TMP/ks2.out" || r=1
check $r "an explicit --route inherit still wins for a joyia-keyswitch session"
( unset JOYIA_KEYSWITCH_SESSION; lcs ks3 wrap false yes --dry-run )
r=0; grep -q '^inherits:' "$TMP/ks3.out" && ! grep -qF 'claude-cloud-lean' "$TMP/ks3.out" || r=1
check $r "without the marker the auto route is unchanged (inherit)"

echo "== explicit routes =="
lcs ln wrap false yes --dry-run --route launcher --prompt hi -- --effort high
r=0; grep -qF 'gw agent claude -- --effort high' "$TMP/ln.out" && grep -qF '"$(cat <prompt file>)"' "$TMP/ln.out" || r=1
check $r "--route launcher replays the launcher words, claude args after --"
rm -f "$LEARNED"; lcs lnx direct false yes --dry-run --route launcher
r=0; [ "$(rc lnx)" = 2 ] || r=1; check $r "--route launcher without a detected or learned launcher exits 2"
lcs lgx direct false yes --dry-run --route login
r=0; [ "$(rc lgx)" = 2 ] || r=1; check $r "--route login when the clean probe is not logged in exits 2"
lcs inx direct true no --dry-run --route inherit
r=0; [ "$(rc inx)" = 2 ] || r=1; check $r "--route inherit with no credentials exits 2"

echo "== secrets and the learned file =="
rm -f "$LEARNED"; lcs sec wrap false yes --route-info; lcs sec2 wrap false yes --dry-run --prompt hi
r=0; { out sec; out sec2; cat "$LEARNED" 2>/dev/null; } | grep -qF "$SECRET" && r=1; check $r "the credential value is in no output and not in the learned file"
r=0; [ -f "$LEARNED" ] && [ "$(stat -f %Lp "$LEARNED")" = 600 ] || r=1; check $r "learned route file exists with mode 600"
r=0; grep -q '"kind": "wrapper"' "$LEARNED" && grep -q '"gw"' "$LEARNED" || r=1; check $r "learned file records kind + launcher words"
lcs outl outside false no --dry-run
r=0; [ "$(rc outl)" = 0 ] && grep -qF 'gw agent claude' "$TMP/outl.out" || r=1
check $r "outside any session, auto uses the LEARNED launcher"

echo "== overrides fail loudly =="
LAUNCH_CLAUDE_LEAN_SETTINGS="$TMP/missing.json" lcs lean direct false yes --dry-run --lean
r=0; [ "$(rc lean)" = 2 ] && grep -q 'LAUNCH_CLAUDE_LEAN_SETTINGS' "$TMP/lean.err" || r=1; check $r "set-but-missing lean settings exits 2 naming the variable"
lcs lean2 direct false yes --dry-run --lean
grep -q -- '--strict-mcp-config' "$TMP/lean2.out"; check $? "--lean adds --strict-mcp-config"
LCS_TEST_LOGIN_CLEAN=maybe "$BIN" --dry-run > /dev/null 2> "$TMP/badli.err"; r=$?; rr=0; [ "$r" = 2 ] && grep -q LCS_TEST_LOGIN_CLEAN "$TMP/badli.err" || rr=1
check $rr "an invalid test seam value exits 2 naming it"

echo "== started verdict (fake driver) =="
# Fake run-in-terminal: optional session registration, optional decoy, transcript lines, rc/stderr.
# Env: FAKE_DRV_LOG, FAKE_LIVE_PID, FAKE_DRV_CWD, FAKE_DRV_RC, FAKE_DRV_ERR, FAKE_DRV_NOSESSION,
#      FAKE_DECOY_PID, FAKE_DRV_TRANSCRIPT (JSON lines for session s-test).
cat > "$TMP/driver" <<'DRV'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$FAKE_DRV_LOG"
python3 - <<'PY2'
import json, os, re, time
c = os.environ['CLAUDE_CONFIG_DIR']; d = os.path.join(c, 'sessions'); cwd = os.environ['FAKE_DRV_CWD']
now = int(time.time() * 1000) + 2000
def reg(name, pid, sid):
    json.dump({'pid': int(pid), 'sessionId': sid, 'cwd': cwd, 'kind': 'interactive', 'startedAt': now},
              open(os.path.join(d, name), 'w'))
if os.environ.get('FAKE_DECOY_PID'):
    reg('decoy.json', os.environ['FAKE_DECOY_PID'], 's-decoy')
if not os.environ.get('FAKE_DRV_NOSESSION'):
    reg('x.json', os.environ['FAKE_LIVE_PID'], 's-test')
t = os.environ.get('FAKE_DRV_TRANSCRIPT')
if t:
    pd = os.path.join(c, 'projects', re.sub(r'[^A-Za-z0-9]', '-', os.path.realpath(cwd))); os.makedirs(pd, exist_ok=True)
    open(os.path.join(pd, 's-test.jsonl'), 'w').write(t)
PY2
echo "WINDOW_ID=42"; echo "WINDOW_TTY=/dev/ttysWIN"
[ -n "${FAKE_DRV_ERR:-}" ] && echo "$FAKE_DRV_ERR" >&2
rc=${FAKE_DRV_RC:-0}; [ "$rc" = 0 ] && echo "VERIFIED after 0s"
exit "$rc"
DRV
chmod +x "$TMP/driver"
export FAKE_DRV_LOG="$TMP/drv.log" FAKE_LIVE_PID=$$ FAKE_DRV_CWD="$TMP/work" LCS_TEST_DRIVER="$TMP/driver"
# test-only tty map: the launched session ($$) sits on the window tty, a decoy ($PPID) elsewhere
export LCS_TEST_TTY_MAP="$$:ttysWIN,$PPID:ttysOTHER"
clean_sessions() { rm -f "$CLAUDE_CONFIG_DIR"/sessions/*.json; rm -rf "$CLAUDE_CONFIG_DIR/projects"; }

clean_sessions; lcs st wrap false yes --start-timeout 5
r=0; [ "$(rc st)" = 0 ] && grep -q '^STARTED pid=.* session=s-test route=inherit lane=gw.example.test' "$TMP/st.out" || r=1
check $r "a registered session => STARTED with route and lane"
r=0; grep -qF "$SECRET" "$TMP/drv.log" && r=1; check $r "the driver's command line carries no credential value"
r=0; ls "${TMPDIR:-/tmp}"/launch-claude-session-env-* > /dev/null 2>&1 && r=1; check $r "no env file is left behind"

echo "== review fixes: verdict honesty =="
REAL='{"type":"assistant","message":{"model":"claude-x","content":[{"type":"text","text":"OK"}]}}'
SYN='{"type":"assistant","isApiErrorMessage":true,"message":{"model":"<synthetic>","content":[{"type":"text","text":"API Error: 422"}]}}'
clean_sessions; FAKE_DRV_TRANSCRIPT="$SYN" lcs syn wrap false yes --start-timeout 5 --prompt hi --wait-reply 3
r=0; [ "$(rc syn)" = 1 ] && grep -q '^NO_REPLY' "$TMP/syn.out" || r=1; check $r "an API-error record is NOT a reply (NO_REPLY, exit 1)"
clean_sessions; FAKE_DRV_TRANSCRIPT="$REAL" lcs rep wrap false yes --start-timeout 5 --prompt hi --wait-reply 5
r=0; [ "$(rc rep)" = 0 ] && grep -q '^REPLIED' "$TMP/rep.out" || r=1; check $r "a real assistant record => REPLIED"
clean_sessions; FAKE_DRV_NOSESSION=1 FAKE_DRV_RC=1 FAKE_DRV_ERR='error: could not drive Terminal.app (Automation permission?)' lcs dfail wrap false yes --start-timeout 5
r=0; [ "$(rc dfail)" = 1 ] && out dfail | grep -q 'Automation permission' || r=1; check $r "a driver failure shows the driver's own message"
clean_sessions; FAKE_DRV_NOSESSION=1 FAKE_DRV_RC=2 FAKE_DRV_ERR='error: --timeout needs a whole number' lcs dusage wrap false yes --start-timeout 5
r=0; [ "$(rc dusage)" = 2 ] || r=1; check $r "a driver usage error exits 2, not NOT_STARTED/1"
lcs badst wrap false yes --start-timeout 0
r=0; [ "$(rc badst)" = 2 ] || r=1; check $r "--start-timeout 0 exits 2"
clean_sessions; FAKE_DECOY_PID=$PPID lcs decoy wrap false yes --start-timeout 5
r=0; [ "$(rc decoy)" = 0 ] && grep -q 'session=s-test' "$TMP/decoy.out" && ! grep -q 's-decoy' "$TMP/decoy.out" || r=1
check $r "a parallel session in the same folder is not mistaken for ours (tty match)"
clean_sessions; FAKE_DRV_NOSESSION=1 FAKE_DECOY_PID=$PPID lcs onlydecoy wrap false yes --start-timeout 5
r=0; [ "$(rc onlydecoy)" = 1 ] && grep -q NOT_STARTED "$TMP/onlydecoy.out" || r=1; check $r "only someone else's session => NOT_STARTED"
r=0; RIT_WINDOW_TTY= "$BIN" --check-started "$TMP/drv.log" "$TMP/work" && r=1; check $r "--check-started without a window tty never passes (no ALREADY_SATISFIED)"

echo "== review fixes: routes =="
rm -f "$LEARNED"; lcs keep1 wrap false yes --route-info; lcs keep2 direct false yes --route-info
r=0; grep -q '"gw"' "$LEARNED" || r=1; check $r "a direct-launched run does not overwrite the learned launcher"
lcs ord outside true no --dry-run
r=0; grep -qF 'gw agent claude' "$TMP/ord.out" || r=1; check $r "outside a session: learned launcher BEFORE the login"
lcs oenv outside true yes --dry-run
r=0; grep -qF '<0600 env file>' "$TMP/oenv.out" || r=1; check $r "outside a session with route variables set: inherit them"
lcs url direct true url --dry-run
r=0; grep -qF '<0600 env file>' "$TMP/url.out" && grep -q 'localhost:4141' "$TMP/url.out" || r=1
check $r "a token-less base URL is inherited, not swapped for the login"
rm -f "$LEARNED"; lcs lbl0 wrap false yes --route-info    # learn the gw launcher
lcs lbl2 outside false labels --dry-run
r=0; grep -qF 'gw agent claude' "$TMP/lbl2.out" && ! grep -q '^inherits:' "$TMP/lbl2.out" || r=1
check $r "outside a session, labels but no credentials: auto uses the LEARNED launcher, not inherit"
lcs lbl4 wrap false labels --dry-run
r=0; grep -qF 'gw agent claude' "$TMP/lbl4.out" && ! grep -q '^inherits:' "$TMP/lbl4.out" || r=1
check $r "inside a wrapper session with labels-only env: auto falls to the launcher, not a label-only inherit"
lcs lbl3 outside true url --dry-run
r=0; grep -qF '<0600 env file>' "$TMP/lbl3.out" || r=1; check $r "control: a real base URL is still inherited"
CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" lcs cfg direct true no --dry-run
r=0; grep -qF "export CLAUDE_CONFIG_DIR=" "$TMP/cfg.out" || r=1; check $r "CLAUDE_CONFIG_DIR is carried into the window"
FB="$TMP/fakeclaude"; mkdir -p "$FB"; printf '#!/bin/sh\necho "{\\"loggedIn\\": true}"\n' > "$FB/claude"; chmod +x "$FB/claude"
PATH="$FB:$PATH" lcs seam direct false yes --dry-run --route login
r=0; [ "$(rc seam)" = 2 ] || r=1; check $r "LCS_TEST_LOGIN_CLEAN=false wins over a logged-in claude on PATH"
lcs dash wrap false yes --dry-run --route launcher --prompt=-x -- --effort high
r=0; grep -qF 'gw agent claude -- --effort high -- "$(cat <prompt file>)"' "$TMP/dash.out" || r=1
check $r "launcher route: the prompt is separated from claude flags by --"

echo "== pre-trust (an untrusted folder stalls the session at the trust prompt) =="
mkdir -p "$TMP/w-trust" "$TMP/w-notrust" "$TMP/w-dry"
clean_sessions
( export FAKE_DRV_CWD="$TMP/w-trust"; lcs pt1 wrap false yes --cwd "$TMP/w-trust" --start-timeout 5 )
r=0; grep -q '^PRE_TRUSTED' "$TMP/pt1.out" && [ "$(trusted "$TMP/w-trust")" = True ] || r=1; check $r "the target folder is pre-trusted before the window opens"
r=0; ls "$CFG".bak.pre-trust-* > /dev/null 2>&1 || r=1; check $r "the config is backed up before the trust write"
clean_sessions; ( export FAKE_DRV_CWD="$TMP/w-trust"; lcs pt2 wrap false yes --cwd "$TMP/w-trust" --start-timeout 5 )
grep -q '^ALREADY_TRUSTED' "$TMP/pt2.out"; check $? "a trusted folder reports ALREADY_TRUSTED"
clean_sessions; ( export FAKE_DRV_CWD="$TMP/w-notrust"; lcs pt3 wrap false yes --cwd "$TMP/w-notrust" --start-timeout 5 --no-pre-trust )
r=0; [ "$(trusted "$TMP/w-notrust")" = None ] || r=1; check $r "--no-pre-trust leaves the folder untouched"
lcs pt4 wrap false yes --cwd "$TMP/w-dry" --dry-run
r=0; grep -q 'pre-trust' "$TMP/pt4.out" && [ "$(trusted "$TMP/w-dry")" = None ] || r=1; check $r "--dry-run reports the pre-trust and writes nothing"
cp "$CFG" "$CFG.good"; echo 'not json' > "$CFG"
clean_sessions; ( export FAKE_DRV_CWD="$TMP/w-dry"; lcs pt5 wrap false yes --cwd "$TMP/w-dry" --start-timeout 5 )
r=0; [ "$(rc pt5)" = 1 ] && out pt5 | grep -q -- '--no-pre-trust' && ! grep -q '^STARTED' "$TMP/pt5.out" || r=1
check $r "a failed trust write stops before the window, naming --no-pre-trust"
mv "$CFG.good" "$CFG"

echo "== --surface (native-surface spawning: the window opens where the parent runs) =="
# Every case is fenced: SPAWN_SINK (spawn.sh acts on nothing), stub hc + launchctl first on PATH,
# stub driver for the terminal path. The seam is exercised end to end: the launcher runs the real
# lib/spawn/spawn.sh, so its argv parser sits between the two halves.
SF="$TMP/sfbin"; mkdir -p "$SF"
printf '#!/bin/sh\n[ "${1:-}" = managername ] && printf "%%s\\n" "${FAKE_MANAGER:-Aqua}"\nexit 0\n' > "$SF/launchctl"
printf '#!/bin/sh\nif [ "${1:-}" = get ]; then [ "${2:-}" = tab1 ] && { printf "{\\"state\\":\\"live\\",\\"labels\\":{\\"herdr.space\\":\\"sp1\\"}}\\n"; exit 0; }; exit 1; fi\n[ "${1:-}" = run ] && { echo tb-1; exit 0; }\n[ "${1:-}" = server ] && exit 0\nexit 1\n' > "$SF/hc"
printf '#!/bin/sh\necho called >> "%s/drv.called"\nexit 0\n' "$TMP" > "$SF/drv"
printf '#!/bin/sh\necho 42\n' > "$SF/osascript"   # fence: a regression to the Terminal path can never drive the real app
chmod +x "$SF/launchctl" "$SF/hc" "$SF/drv" "$SF/osascript"
sfl() {  # sfl <case> <extra-env as VAR=val ...> -- <launcher args>
	local c=$1; shift; local ev=(); while [ "$1" != -- ]; do ev+=("$1"); shift; done; shift
	: > "$TMP/$c.sink"
	( export SPAWN_SINK="$TMP/$c.sink" SPAWN_HC_BIN="$SF/hc" SPAWN_NOTIFY=0 PATH="$SF:$PATH"; unset HC_TERMINAL_ID CLAUDE_CODE_ENTRYPOINT LCS_TEST_DRIVER   # a case that wants the driver sets it itself
	  # shellcheck disable=SC2163  # each $kv is a whole VAR=val assignment string, exported as such
	  for kv in ${ev[@]+"${ev[@]}"}; do export "$kv"; done
	  lcs "$c" wrap false yes "$@" )
}
sinklines() { wc -l < "$TMP/$1.sink" | tr -d ' '; }
sfl sf0 -- --surface bogus --dry-run
r=0; [ "$(rc sf0)" = 2 ] && grep -q 'bogus' "$TMP/sf0.err" || r=1; check $r "unknown --surface exits 2 naming it"
rm -f "$TMP/drv.called"
sfl sf1 HC_TERMINAL_ID=tab1 LCS_TEST_DRIVER="$SF/drv" -- --surface herdr --prompt hello --no-pre-trust
r=0; [ "$(rc sf1)" = 0 ] && grep -q '^SPAWNED herdr sink' "$TMP/sf1.out" && [ "$(sinklines sf1)" = 1 ] || r=1
check $r "--surface herdr opens one Herdr tab through the kit (exit 0, SPAWNED herdr)"
r=0; [ ! -e "$TMP/drv.called" ] || r=1; check $r "--surface herdr never touches the Terminal driver"
r=0; grep -q '"surface": *"herdr"' "$TMP/sf1.sink" && grep -qF "$TMP/work" "$TMP/sf1.sink" || r=1
check $r "the Herdr sink line carries the real cwd"
r=0; grep -qF "$SECRET" "$TMP/sf1.sink" "$TMP/sf1.out" "$TMP/sf1.err" && r=1; check $r "an inherited credential value appears in neither the spawn command nor the output"
sfl sf2 LCS_TEST_DRIVER="$SF/drv" -- --surface desktop --prompt "hello world" --no-pre-trust
r=0; [ "$(rc sf2)" = 0 ] && grep -q '^SPAWNED desktop draft' "$TMP/sf2.out" || r=1; check $r "--surface desktop yields a Desktop draft (SPAWNED desktop draft)"
r=0; grep -q 'claude://code/new' "$TMP/sf2.sink" && grep -q 'q=hello' "$TMP/sf2.sink" && grep -q 'folder=' "$TMP/sf2.sink" || r=1
check $r "the Desktop draft link carries the prompt and the folder"
rm -f "$TMP/drv.called"
sfl sf3 HC_TERMINAL_ID=tab1 LCS_TEST_DRIVER="$SF/drv" -- --surface auto --prompt hi --no-pre-trust --start-timeout 1
r=0; [ -e "$TMP/drv.called" ] && [ "$(sinklines sf3)" = 0 ] || r=1; check $r "--surface auto with LCS_TEST_DRIVER set keeps the Terminal path (seam preserved)"
sfl sf6 HC_TERMINAL_ID=tab1 -- --surface auto --prompt hi --no-pre-trust --start-timeout 2
r=0; [ "$(rc sf6)" = 0 ] && grep -q '^SPAWNED herdr sink' "$TMP/sf6.out" && grep -q '"surface": *"herdr"' "$TMP/sf6.sink" || r=1
check $r "--surface auto from a verified Herdr terminal opens a Herdr tab (kit detection reached)"
sfl sf7 CLAUDE_CODE_ENTRYPOINT=claude-desktop-3p -- --surface auto --prompt hi --no-pre-trust --start-timeout 2
r=0; [ "$(rc sf7)" = 0 ] && grep -q '^SPAWNED desktop draft' "$TMP/sf7.out" && grep -q 'claude://code/new' "$TMP/sf7.sink" || r=1
check $r "--surface auto from a Claude Desktop session opens a Desktop draft"
sfl sf4 HC_TERMINAL_ID=tab1 -- --surface herdr --dry-run
r=0; [ "$(rc sf4)" = 0 ] && grep -q '^surface=herdr' "$TMP/sf4.out" && [ "$(sinklines sf4)" = 0 ] || r=1; check $r "--dry-run names the surface and opens nothing"
sfl sf5 HC_TERMINAL_ID=tab1 FAKE_MANAGER=Background -- --surface herdr --prompt hi --no-pre-trust
r=0; [ "$(rc sf5)" = 1 ] && grep -q '^FAILED' "$TMP/sf5.out" && [ "$(sinklines sf5)" = 0 ] || r=1; check $r "a kit FAILED (no GUI session) is relayed with exit 1 and opens nothing"

echo
echo "launch-claude-session: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
