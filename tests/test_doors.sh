#!/usr/bin/env bash
# tests/test_doors.sh — run-to-completion's DOORS at the floor. Every user/agent-facing entry
# point (bin/rtc-door + the entries it routes, bin/watch-until, bin/launch-claude-session, and
# the four already-working bash doors) is probed twice: at the BASE floor (curated PATH, no
# CLT: DEVELOPER_DIR=/nonexistent so /usr/bin/python3 is only Apple's installer shim) and at
# the CLT floor (/usr/bin/python3 = 3.9 first). A door test NEVER skips for a floor reason: the
# assertion is the verdict — base floor REASON with a classifier token (`needs <token>:`,
# matched against floor-sandbox.sh's own REASON_RE) or WORKS; CLT floor WORKS.
#
# Probes also cover the install shapes a door must survive: via an absolute symlink, via a
# BARE-RELATIVE symlink (joined to the link's own dir), and a broken install (no lib/door ->
# ONE `needs door-kit:` reason, never a crash). A non-interactive door must never download:
# a stub curl that fails the test if called guards that.
#
# Usage: bash tests/test_doors.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_doors.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

# The classifier regex, derived from floor-sandbox.sh (never a second copy).
REASON_RE=$(sed -n "s/^REASON_RE='\(.*\)'$/\1/p" "$ROOT/bin/floor-sandbox.sh")
[ -n "$REASON_RE" ] || { echo "test_doors.sh: could not read REASON_RE from bin/floor-sandbox.sh" >&2; exit 2; }

BASE_ENV=(env -i PATH=/usr/bin:/bin HOME="$TMP/home" DEVELOPER_DIR=/nonexistent)
CLT_ENV=(env -i PATH=/usr/bin:/bin HOME="$TMP/home")
MODERN_ENV=(env -i PATH=/opt/homebrew/bin:/usr/bin:/bin HOME="$TMP/home")
mkdir -p "$TMP/home"

nlines() { awk 'END{print NR}' "$1"; }

# probe <label> <expected: WORKS|REASON> <env-array-name> <door> [args...]
# Runs the door with stdin=/dev/null; classifies exactly like floor-sandbox.sh --probe.
probe() {
  local label=$1 expect=$2 envname=$3; shift 3
  # shellcheck disable=SC2034  # the three *_ENV arrays are read through the eval below
  local envcmd
  # shellcheck disable=SC2034  # the three *_ENV arrays are read through the eval below
  # shellcheck disable=SC1087  # the eval indirection is deliberate (an env-array by name)
  eval "envcmd=(\"\${$envname[@]}\")"
  "${envcmd[@]}" "$@" </dev/null >"$TMP/p.out" 2>"$TMP/p.err"; local rc=$?
  local verdict
  if [ "$rc" -eq 0 ] && [ -s "$TMP/p.out" ]; then verdict=WORKS
  elif [ "$rc" -ne 0 ] && [ -s "$TMP/p.err" ] && grep -qE "$REASON_RE" "$TMP/p.err"; then verdict=REASON
  elif [ "$rc" -eq 0 ] || [ ! -s "$TMP/p.err" ]; then verdict=SILENT
  else verdict=CRASH; fi
  is "$label: verdict is $expect" "$expect" "$verdict"
  if [ "$expect" = REASON ]; then
    is "  $label: exactly ONE reason line" "1" "$(nlines "$TMP/p.err")"
  fi
  return 0
}

echo "== the four already-working bash doors: WORKS at the base floor (declared, not rewritten) =="
for d in rtc-ship.sh door-kit floor-sandbox.sh run-in-terminal; do
  probe "base floor bin/$d --help" WORKS BASE_ENV "$ROOT/bin/$d" --help
done

echo "== the Python entries routed through bin/rtc-door: base floor REASON, CLT WORKS =="
for e in rtc_changelog.py rtc_version_surface.py claude_launch_route.py claude_pre_trust.py; do
  probe "base floor rtc-door bin/$e --help" REASON BASE_ENV "$ROOT/bin/rtc-door" "bin/$e" --help
  has "  bin/$e reason names the need + root-free route" "$(cat "$TMP/p.err")" "needs python:"
  probe "CLT rtc-door bin/$e --help" WORKS CLT_ENV "$ROOT/bin/rtc-door" "bin/$e" --help
done

echo "== bin/watch-until (sh door over lib/watch/watch-until): base REASON, CLT WORKS =="
probe "base floor bin/watch-until --help" REASON BASE_ENV "$ROOT/bin/watch-until" --help
has "  watch-until reason carries the token" "$(cat "$TMP/p.err")" "needs python:"
probe "CLT bin/watch-until --help" WORKS CLT_ENV "$ROOT/bin/watch-until" --help

echo "== bin/launch-claude-session (needs Python >= 3.10): base REASON naming 3.10, modern WORKS =="
probe "base floor bin/launch-claude-session --help" REASON BASE_ENV "$ROOT/bin/launch-claude-session" --help
has "  launch-claude-session reason names 3.10" "$(cat "$TMP/p.err")" "Python >= 3.10"
probe "modern-python bin/launch-claude-session --help" WORKS MODERN_ENV "$ROOT/bin/launch-claude-session" --help

echo "== install shapes: via absolute symlink, via BARE-RELATIVE symlink, broken install =="
L="$TMP/linkdir"; mkdir -p "$L"
ln -s "$ROOT/bin/rtc-door" "$L/wd-abs"
probe "base floor via ABSOLUTE symlink" REASON BASE_ENV "$L/wd-abs" bin/rtc_changelog.py --help
# bare-relative: the link's target must join to the LINK's own directory, never the caller's
# cwd (the joyia-keyswitch 0.5.2 crash class). The fixture lives under /tmp because this
# box's TMPDIR (/var/folders) refuses a relative symlink traversal into itself from a
# sandboxed shell — an environment limit, not the door's behaviour.
FT=$(mktemp -d /tmp/rtc-doors.XXXXXX)
trap 'rm -rf "$TMP" "$FT"' EXIT
mkdir -p "$FT/repo/lib/door" "$FT/repo/bin" "$FT/link"
cp "$ROOT/bin/rtc-door" "$FT/repo/bin/"
cp "$ROOT/lib/door/door.sh" "$ROOT/lib/door/door-uv.sh" "$FT/repo/lib/door/"
printf 'print("entry ok")\n' > "$FT/repo/entry.py"
REL=$(python3 -c 'import os,sys;print(os.path.relpath(sys.argv[1],sys.argv[2]))' "$FT/repo/bin/rtc-door" "$FT/link")
ln -s "$REL" "$FT/link/wd-rel"
probe "base floor via BARE-RELATIVE symlink" REASON BASE_ENV "$FT/link/wd-rel" entry.py --help
# CLT through the same link: WORKS only if the join resolved to the REAL repo (a wrong join
# finds no lib/door and prints `needs door-kit:` instead) — this is the discriminating case.
probe "CLT via BARE-RELATIVE symlink (join resolved to the real root)" WORKS CLT_ENV "$FT/link/wd-rel" entry.py --help
B="$TMP/broken"; mkdir -p "$B/bin"; cp "$ROOT/bin/rtc-door" "$B/bin/"
probe "broken install (no lib/door): ONE needs door-kit: reason" REASON BASE_ENV "$B/bin/rtc-door" bin/rtc_changelog.py --help
has "  broken install names the kit" "$(cat "$TMP/p.err")" "needs door-kit:"
# the broken-install door must still resolve a real entry path in its message, not crash
is "  broken install: exit code 1 (not a traceback/127)" "1" \
   "$(env -i PATH=/usr/bin:/bin HOME="$TMP/home" DEVELOPER_DIR=/nonexistent "$B/bin/rtc-door" bin/rtc_changelog.py --help </dev/null >/dev/null 2>&1; echo $?)"

echo "== a non-interactive door NEVER downloads: a stub curl that fails the test if called =="
S="$TMP/nodl"; mkdir -p "$S/bin"
cat > "$S/bin/curl" <<'EOF'
#!/bin/sh
: > "$CURL_MARKER"
exit 0
EOF
chmod +x "$S/bin/curl"
env -i PATH="$S/bin:/usr/bin:/bin" HOME="$TMP/home" DEVELOPER_DIR=/nonexistent CURL_MARKER="$S/ran" \
  "$ROOT/bin/rtc-door" bin/rtc_changelog.py --help </dev/null >"$TMP/p.out" 2>"$TMP/p.err"; rc=$?
is "  non-interactive base floor: exit 1 (REASON)" "1" "$rc"
is "  non-interactive: exactly ONE reason line" "1" "$(nlines "$TMP/p.err")"
has "  non-interactive: reason carries the token" "$(cat "$TMP/p.err")" "needs python:"
is "  curl was NEVER called" "" "$([ -e "$S/ran" ] && echo ran)"

echo "== rtc-door argument handling: --help exits 0, unknown flag exits 2 before any work =="
"$ROOT/bin/rtc-door" --help >/dev/null 2>&1; is "  rtc-door --help exits 0" "0" "$?"
"$ROOT/bin/rtc-door" --bogus >/dev/null 2>&1; is "  rtc-door --bogus exits 2" "2" "$?"
"$ROOT/bin/rtc-door" >/dev/null 2>&1; is "  rtc-door with no entry exits 2" "2" "$?"

summary
