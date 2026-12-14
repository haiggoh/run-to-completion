#!/usr/bin/env bash
# tests/test_door_kit.sh — the POSIX door kit: lib/door/door.sh, lib/door/door-uv.sh and
# bin/door-kit. Doors (hooks, bin/* commands, menus) must work on an UNTOUCHED Mac: no python3
# without the Command Line Tools (/usr/bin/python3 is then only Apple's installer shim), no
# Homebrew, /bin/bash 3.2. A door either works or prints ONE stderr reason naming a root-free
# way to get what is missing.
#
# Cases: door_need_python (shim excluded and never run / 3.12 found / 3.8 refused /
# DOOR_PYTHON override / SET-but-invalid DOOR_PYTHON exits 2), door_once (once per key,
# markers written), door_exec (DIR first on the child's PATH), door_need_uv (never downloads
# from a non-interactive door; a checksum mismatch names expected+actual and installs nothing;
# neither curl nor wget names both), and bin/door-kit vendor/check (fresh copy passes, a
# tampered byte fails naming the file, no manifest exits 2, bad arguments exit 2).
#
# Every door.sh/door-uv.sh case runs its snippet under EACH available shell — /bin/bash,
# /bin/sh and dash when present (a "skip:" line notes a missing dash) — so the kit is proven
# POSIX, not just bash. No network: curl is a stub on a temp PATH. Rig: tests/lib/rehearsal.sh
# (the same is/has/summary idiom as the sibling suites).
#
# Usage: bash tests/test_door_kit.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_door_kit.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

KIT="$ROOT/lib/door"
DK="$ROOT/bin/door-kit"
TMPDIR="$TMP/t"; mkdir -p "$TMPDIR"; export TMPDIR
export KIT

SHELLS=/bin/bash
SHELLS="$SHELLS /bin/sh"
if command -v dash >/dev/null 2>&1; then
  SHELLS="$SHELLS $(command -v dash)"
else
  echo "skip: dash not present — door.sh/door-uv.sh cases run under bash and /bin/sh only"
fi

# Read-only source of the pin (DOOR_UV_VERSION + the sha table) for assertions — the test
# derives its expected values from the kit's own table instead of keeping a second copy.
. "$KIT/door-uv.sh"

SNIPS="$TMP/snips"; mkdir -p "$SNIPS"

# --- snippets (POSIX; each runs under every shell; configuration arrives via the environment)
cat > "$SNIPS/need_python.sh" <<'EOF'
. "$KIT/door.sh"
door_need_python 3.9
EOF
cat > "$SNIPS/once.sh" <<'EOF'
. "$KIT/door.sh"
door_once keya "hello world"
door_once keya "hello world"
door_once keyb "second message"
EOF
cat > "$SNIPS/exec.sh" <<'EOF'
. "$KIT/door.sh"
door_exec "$EXEC_DIR" probe one-arg
EOF
cat > "$SNIPS/chase.sh" <<'EOF'
. "$KIT/door.sh"
door_chase "$1"
EOF
cat > "$SNIPS/root.sh" <<'EOF'
. "$KIT/door.sh"
DOOR_PROG=testdoor
door_root "$1"
EOF
cat > "$SNIPS/once_ttl.sh" <<'EOF'
. "$KIT/door.sh"
door_once "$1" "$2"
EOF
cat > "$SNIPS/need_uv.sh" <<'EOF'
. "$KIT/door.sh"
. "$KIT/door-uv.sh"
door_need_uv
EOF

nlines() { awk 'END{print NR}' "$1"; }

mk_version_stub() {  # mk_version_stub <dir> — a python3 that prints $FAKE_PY_VERSION and
                     # touches $PY_STUB_MARKER when run (so tests can prove it never ran)
  mkdir -p "$1"
  cat > "$1/python3" <<'EOF'
#!/bin/sh
[ -n "$PY_STUB_MARKER" ] && : > "$PY_STUB_MARKER"
printf '%s\n' "${FAKE_PY_VERSION:-3.12.0}"
EOF
  chmod +x "$1/python3"
}

mk_xc_stub() {  # mk_xc_stub <dir> — an xcode-select -p that fails (no Command Line Tools)
  mkdir -p "$1"
  printf '#!/bin/sh\nexit 1\n' > "$1/xcode-select"
  chmod +x "$1/xcode-select"
}

uv_platform() {  # the platform triple door-uv.sh will pick on THIS machine (test-side mirror)
  local s m libc
  s=$(uname -s); m=$(uname -m)
  [ "$m" = arm64 ] && m=aarch64
  case $s in
    Darwin) printf '%s-apple-darwin' "$m" ;;
    Linux)
      libc=gnu
      lv=$(ldd --version 2>&1 || true)
      case $lv in *musl*) libc=musl ;; esac
      if [ "$libc" = gnu ] && ls /lib/ld-musl-* >/dev/null 2>&1; then libc=musl; fi
      printf '%s-unknown-linux-%s' "$m" "$libc" ;;
    *) printf 'unknown' ;;
  esac
}

# ------------------------------------------------------------- door_need_python -------------
echo "== door_need_python: a PATH whose only python3 is the Apple shim (xcode-select fails) =="
S="$TMP/c1"; mk_xc_stub "$S/bin"; mk_version_stub "$S/fakeusr/bin"
for sh in $SHELLS; do
  PATH="$S/bin:$S/fakeusr/bin" DOOR_SHIM_PYTHON="$S/fakeusr/bin/python3" \
    PY_STUB_MARKER="$S/ran" FAKE_PY_VERSION=3.12.0 \
    "$sh" "$SNIPS/need_python.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 1 (nothing usable)" "1" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason carries the classifier token" "$(cat "$S/err")" "needs python:"
  has "  [$sh] reason names the need" "$(cat "$S/err")" "Python >= 3.9"
  has "  [$sh] reason names the root-free route" "$(cat "$S/err")" "xcode-select --install"
  is "  [$sh] the shim was NEVER run (no installer dialog)" "" "$([ -e "$S/ran" ] && echo ran)"
done

echo "== door_need_python: a 3.12 on PATH is found (numeric compare: 12 > 9) =="
S="$TMP/c2"; mk_xc_stub "$S/bin"; mk_version_stub "$S/bin"
for sh in $SHELLS; do
  PATH="$S/bin" DOOR_SHIM_PYTHON="$S/missing/python3" FAKE_PY_VERSION=3.12.5 \
    "$sh" "$SNIPS/need_python.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 0" "0" "$?"
  is "  [$sh] prints the stub's path" "$S/bin/python3" "$(cat "$S/out")"
  is "  [$sh] stderr is clean" "0" "$(nlines "$S/err")"
done

echo "== door_need_python: a 3.8 on PATH is refused =="
S="$TMP/c3"; mk_xc_stub "$S/bin"; mk_version_stub "$S/bin"
for sh in $SHELLS; do
  PATH="$S/bin" DOOR_SHIM_PYTHON="$S/missing/python3" FAKE_PY_VERSION=3.8.2 \
    "$sh" "$SNIPS/need_python.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 1 (3.8 < 3.9)" "1" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason carries the classifier token" "$(cat "$S/err")" "needs python:"
  has "  [$sh] reason names the need" "$(cat "$S/err")" "Python >= 3.9"
done

echo "== door_need_python: a good DOOR_PYTHON override wins without touching xcode-select =="
S="$TMP/c4"; mk_xc_stub "$S/bin"; mk_version_stub "$S/bin"
for sh in $SHELLS; do
  PATH="$S/bin" DOOR_PYTHON="$S/bin/python3" FAKE_PY_VERSION=3.12.5 \
    "$sh" "$SNIPS/need_python.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 0" "0" "$?"
  is "  [$sh] prints the override's path" "$S/bin/python3" "$(cat "$S/out")"
done

echo "== door_need_python: a SET-but-invalid DOOR_PYTHON is a hard error, exit 2 =="
S="$TMP/c5"; mk_xc_stub "$S/bin"
for sh in $SHELLS; do
  PATH="$S/bin" DOOR_PYTHON=/nonexistent/door-kit-python \
    "$sh" "$SNIPS/need_python.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 2" "2" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason names DOOR_PYTHON" "$(cat "$S/err")" "DOOR_PYTHON"
done

# ------------------------------------------------------------------ door_once ---------------
echo "== door_once: the same key prints once, another key prints, markers are written =="
S="$TMP/c6"; mkdir -p "$S/t"
for sh in $SHELLS; do
  # a session key PER SHELL RUN: the marker dir is the once-state, and sharing it across
  # the loop's shells would let bash's run swallow sh's and dash's (measured this session)
  sess="dk-once-$$_${sh##*/}"
  TMPDIR="$S/t" DOOR_SESSION="$sess" \
    "$sh" "$SNIPS/once.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 0" "0" "$?"
  is "  [$sh] two keys -> exactly two lines" "2" "$(nlines "$S/err")"
  is "  [$sh] the repeated key printed ONCE" "1" "$(grep -c 'hello world' "$S/err")"
  is "  [$sh] marker for keya written" "yes" "$([ -e "$S/t/door-once-$sess/keya" ] && echo yes)"
  is "  [$sh] marker for keyb written" "yes" "$([ -e "$S/t/door-once-$sess/keyb" ] && echo yes)"
done

# ---------------------------------------------------------------- door_exec -----------------
echo "== door_exec: the child sees DIR first on PATH and receives its arguments =="
S="$TMP/c7"; mkdir -p "$S/dir"
cat > "$S/dir/probe" <<'EOF'
#!/bin/sh
[ "${PATH%%:*}" = "$EXEC_DIR" ] || exit 9
printf '%s\n' "$1"
EOF
chmod +x "$S/dir/probe"
for sh in $SHELLS; do
  EXEC_DIR="$S/dir" "$sh" "$SNIPS/exec.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 0 (DIR was first on the child's PATH)" "0" "$?"
  is "  [$sh] the child got its argument" "one-arg" "$(cat "$S/out")"
done

# ------------------------------------------------- door_chase / door_root / once TTL -------
echo "== door_chase + door_root: the SHARED hardened chase and kit guard (one implementation, every door) =="
S="$TMP/c12"; mkdir -p "$S/repo/lib/door" "$S/repo/bin" "$S/linkdir"
cp "$KIT/door.sh" "$KIT/door-uv.sh" "$S/repo/lib/door/"
printf '#!/bin/sh\n' > "$S/repo/bin/entry"; chmod +x "$S/repo/bin/entry"
ln -s "$S/repo/bin/entry" "$S/linkdir/abs"
REL=$(python3 -c 'import os,sys;print(os.path.relpath(sys.argv[1],sys.argv[2]))' "$S/repo/bin/entry" "$S/linkdir")
ln -s "$REL" "$S/linkdir/rel"
for sh in $SHELLS; do
  is "  [$sh] door_chase resolves an ABSOLUTE symlink" "$S/repo/bin/entry" \
     "$(PATH=/usr/bin:/bin "$sh" "$SNIPS/chase.sh" "$S/linkdir/abs")"
  chase_out=$(PATH=/usr/bin:/bin "$sh" "$SNIPS/chase.sh" "$S/linkdir/rel")
  chase_norm=$(cd "$(dirname "$chase_out")" 2>/dev/null && pwd)/$(basename "$chase_out")
  is "  [$sh] door_chase joins a BARE-RELATIVE target to the LINK's own dir (resolves to the entry)" \
     "$S/repo/bin/entry" "$chase_norm"
  is "  [$sh] door_chase works with NO readlink on PATH (ls -l fallback)" "$S/repo/bin/entry" \
     "$(PATH=/bin "$sh" "$SNIPS/chase.sh" "$S/linkdir/abs")"
  is "  [$sh] door_root prints the repo root through the symlink" "$S/repo" \
     "$(PATH=/usr/bin:/bin "$sh" "$SNIPS/root.sh" "$S/linkdir/abs")"
done
ln -s "$S/linkdir/cyc-b" "$S/linkdir/cyc-a"; ln -s "$S/linkdir/cyc-a" "$S/linkdir/cyc-b"
for sh in $SHELLS; do
  PATH=/usr/bin:/bin timeout 10 "$sh" "$SNIPS/chase.sh" "$S/linkdir/cyc-a" >/dev/null 2>&1; rc=$?
  is "  [$sh] symlink cycle TERMINATES (hop cap), rc 0" "0" "$rc"
done
S2="$TMP/c13"; mkdir -p "$S2/repo/lib/door" "$S2/repo/bin"
cp "$KIT/door.sh" "$S2/repo/lib/door/"   # door-uv.sh deliberately absent: a half-kit
printf '#!/bin/sh\n' > "$S2/repo/bin/entry"; chmod +x "$S2/repo/bin/entry"
for sh in $SHELLS; do
  PATH=/usr/bin:/bin "$sh" "$SNIPS/root.sh" "$S2/repo/bin/entry" >"$S/out" 2>"$S/err"; rc=$?
  is "  [$sh] half-kit (door-uv.sh missing): exits 1" "1" "$rc"
  is "  [$sh] half-kit: exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] half-kit: reason carries the classifier token" "$(cat "$S/err")" "needs door-kit:"
  is "  [$sh] half-kit: stdout empty (no half-sourced kit)" "" "$(cat "$S/out")"
done

echo "== door_once: fresh marker silences; a STALE (old-epoch / recycled-PPID) or EMPTY marker reprints =="
S="$TMP/c14"; mkdir -p "$S/t"
now=$(date +%s); old=$((now - 99999))
for sh in $SHELLS; do
  sess="dk-ttl-$$_${sh##*/}"
  mkdir -p "$S/t/door-once-$sess"
  printf '%s\n' "$now" > "$S/t/door-once-$sess/fresh"
  printf '%s\n' "$old" > "$S/t/door-once-$sess/stale"
  : > "$S/t/door-once-$sess/empty"
  out=$(TMPDIR="$S/t" DOOR_SESSION="$sess" DOOR_ONCE_TTL=14400 "$sh" "$SNIPS/once_ttl.sh" fresh "fresh-msg" 2>&1)
  is "  [$sh] fresh marker: silent" "" "$out"
  out=$(TMPDIR="$S/t" DOOR_SESSION="$sess" DOOR_ONCE_TTL=14400 "$sh" "$SNIPS/once_ttl.sh" stale "stale-msg" 2>&1)
  is "  [$sh] stale marker (recycled \$PPID): REPRINTS" "stale-msg" "$out"
  out=$(TMPDIR="$S/t" DOOR_SESSION="$sess" DOOR_ONCE_TTL=14400 "$sh" "$SNIPS/once_ttl.sh" empty "empty-msg" 2>&1)
  is "  [$sh] empty marker (pre-fix shape): REPRINTS" "empty-msg" "$out"
done

# ------------------------------------------------------------- door_need_uv -----------------
echo "== door_need_uv: a non-interactive door NEVER downloads (no DOOR_ALLOW_INSTALL) =="
S="$TMP/c8"; mkdir -p "$S/bin" "$S/home"
cat > "$S/bin/curl" <<'EOF'
#!/bin/sh
: > "$UV_CURL_MARKER"
exit 0
EOF
chmod +x "$S/bin/curl"
for sh in $SHELLS; do
  PATH="$S/bin:/usr/bin:/bin" DOOR_HOME="$S/home" UV_CURL_MARKER="$S/curl-ran" \
    "$sh" "$SNIPS/need_uv.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 1 (interactive AND DOOR_ALLOW_INSTALL required)" "1" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason names the root-free route" "$(cat "$S/err")" "no admin rights"
  is "  [$sh] curl was NEVER called" "" "$([ -e "$S/curl-ran" ] && echo ran)"
  is "  [$sh] nothing was installed" "" "$([ -e "$S/home/uv-$DOOR_UV_VERSION/uv" ] && echo installed)"
done

echo "== door_need_uv: interactive alone is NOT enough — DOOR_ALLOW_INSTALL=1 is required =="
for sh in $SHELLS; do
  PATH="$S/bin:/usr/bin:/bin" DOOR_HOME="$S/home" UV_CURL_MARKER="$S/curl-ran2" \
    DOOR_ASSUME_TTY=1 \
    "$sh" "$SNIPS/need_uv.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 1 without DOOR_ALLOW_INSTALL" "1" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason names the root-free route" "$(cat "$S/err")" "no admin rights"
  is "  [$sh] curl was NEVER called" "" "$([ -e "$S/curl-ran2" ] && echo ran)"
  is "  [$sh] nothing was installed" "" "$([ -e "$S/home/uv-$DOOR_UV_VERSION/uv" ] && echo installed)"
done

echo "== door_need_uv: a bad checksum names expected+actual, deletes the download, installs nothing =="
S="$TMP/c9"; mkdir -p "$S/bin" "$S/home"
cat > "$S/bin/curl" <<'EOF'
#!/bin/sh
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-o" ]; then out=$2; shift 2; else shift; fi
done
[ -n "$out" ] || exit 3
printf 'definitely not uv\n' > "$out"
: > "$UV_CURL_MARKER"
exit 0
EOF
chmod +x "$S/bin/curl"
expected=$(_door_uv_sha_for "$(uv_platform)")
actual=$(printf 'definitely not uv\n' | shasum -a 256 | awk '{print $1}')
for sh in $SHELLS; do
  PATH="$S/bin:/usr/bin:/bin" DOOR_HOME="$S/home" UV_CURL_MARKER="$S/curl-ran" \
    DOOR_ALLOW_INSTALL=1 DOOR_ASSUME_TTY=1 \
    "$sh" "$SNIPS/need_uv.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 1 on the checksum mismatch" "1" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason names the EXPECTED sha" "$(cat "$S/err")" "$expected"
  has "  [$sh] reason names the ACTUAL sha" "$(cat "$S/err")" "$actual"
  is "  [$sh] curl WAS called (the install path really engaged)" "ran" "$([ -e "$S/curl-ran" ] && echo ran)"
  is "  [$sh] nothing at the final uv path" "" "$([ -e "$S/home/uv-$DOOR_UV_VERSION/uv" ] && echo installed)"
  is "  [$sh] the download was deleted (no temp left)" "0" \
     "$(find "$TMPDIR" -maxdepth 1 -name 'door-uv-install.*' | wc -l | tr -d ' ')"
done

echo "== door_need_uv: neither curl nor wget on PATH — the reason names both =="
S="$TMP/c10"; mkdir -p "$S/empty" "$S/home"
for sh in $SHELLS; do
  PATH="$S/empty" DOOR_HOME="$S/home" DOOR_ALLOW_INSTALL=1 DOOR_ASSUME_TTY=1 \
    "$sh" "$SNIPS/need_uv.sh" </dev/null >"$S/out" 2>"$S/err"
  is "  [$sh] exits 1" "1" "$?"
  is "  [$sh] exactly ONE reason line" "1" "$(nlines "$S/err")"
  has "  [$sh] reason names curl" "$(cat "$S/err")" "curl"
  has "  [$sh] reason names wget" "$(cat "$S/err")" "wget"
  is "  [$sh] nothing was installed" "" "$([ -e "$S/home/uv-$DOOR_UV_VERSION/uv" ] && echo installed)"
done

# ------------------------------------------------------------- bin/door-kit -----------------
echo "== door-kit vendor + check: a fresh copy passes, a tampered byte fails naming the file =="
R="$TMP/repo"; mkdir -p "$R"
"$DK" vendor "$R" >"$TMP/v.out" 2>"$TMP/v.err"; is "vendor exits 0" "0" "$?"
is "  door.sh copied" "yes" "$([ -f "$R/lib/door/door.sh" ] && echo yes)"
is "  door-uv.sh copied" "yes" "$([ -f "$R/lib/door/door-uv.sh" ] && echo yes)"
is "  needs copied" "yes" "$([ -f "$R/lib/door/needs" ] && echo yes)"
is "  manifest written" "yes" "$([ -f "$R/lib/door/door-kit.json" ] && echo yes)"
is "  manifest names the source kit" "run-to-completion" \
   "$(sed -n 's/.*"source": *"\([^"]*\)".*/\1/p' "$R/lib/door/door-kit.json")"
is "  manifest records the real door.sh sha" "$(shasum -a 256 "$R/lib/door/door.sh" | awk '{print $1}')" \
   "$(sed -n 's/.*"door.sh": *"\([0-9a-f]\{64\}\)".*/\1/p' "$R/lib/door/door-kit.json")"
"$DK" check "$R" >"$TMP/c.out" 2>&1; is "check passes on a fresh vendored copy" "0" "$?"
printf 'x' >> "$R/lib/door/door.sh"
"$DK" check "$R" >"$TMP/c.out" 2>&1; rc=$?
is "  tampered file: check exits 1" "1" "$rc"
has "  tampered file: check names it" "$(cat "$TMP/c.out")" "door.sh"

echo "== door-kit check without a manifest exits 2 =="
R2="$TMP/repo2"; mkdir -p "$R2"
"$DK" check "$R2" >"$TMP/c2.out" 2>&1; is "no door-kit.json -> exit 2" "2" "$?"

echo "== door-kit refuses bad arguments with exit 2 =="
"$DK" vendor "$TMP/definitely-not-there" >/dev/null 2>&1; is "vendor into a non-directory exits 2" "2" "$?"
"$DK" bogus >/dev/null 2>&1; is "unknown subcommand exits 2" "2" "$?"
"$DK" >/dev/null 2>&1; is "no subcommand exits 2" "2" "$?"

echo "== door-kit named kits: vendor --kit spawn from a temp RTC root =="
# door-kit takes its source root from its own path, so the worktree's bin/door-kit is copied
# into the temp root and run from there (the same mechanism the cases above rely on).
RT="$TMP/rtc"; mkdir -p "$RT/bin" "$RT/lib/spawn" "$RT/.claude-plugin"
printf 'echo spawn-a v1\n' > "$RT/lib/spawn/a.sh"
printf '{"name":"run-to-completion","version":"9.9.9"}\n' > "$RT/.claude-plugin/plugin.json"
cp "$DK" "$RT/bin/door-kit"
RS="$TMP/repo-spawn"; mkdir -p "$RS"
"$RT/bin/door-kit" vendor --kit spawn "$RS" >"$TMP/vs.out" 2>"$TMP/vs.err"; is "vendor --kit spawn exits 0" "0" "$?"
is "  the spawn file was copied" "yes" "$([ -f "$RS/lib/spawn/a.sh" ] && echo yes)"
is "  the manifest was written" "yes" "$([ -f "$RS/lib/spawn/door-kit.json" ] && echo yes)"
is "  manifest names the kit" "spawn" "$(sed -n 's/.*"kit": *"\([^"]*\)".*/\1/p' "$RS/lib/spawn/door-kit.json")"
is "  manifest stamps the source root's rtc version" "9.9.9" "$(sed -n 's/.*"kit_version": *"\([^"]*\)".*/\1/p' "$RS/lib/spawn/door-kit.json")"
"$RT/bin/door-kit" check --kit spawn "$RS" >"$TMP/cs.out" 2>&1; is "check --kit spawn on a fresh copy exits 0" "0" "$?"
mkdir -p "$TMP/repo-golden"
"$RT/bin/door-kit" vendor --kit spawn "$TMP/repo-golden" >"$TMP/vg.out" 2>&1
is "vendor stdout is the documented one-liner (golden)" "vendored the spawn kit into $TMP/repo-golden/lib/spawn (source: run-to-completion 9.9.9)" "$(cat "$TMP/vg.out")"
"$RT/bin/door-kit" check --kit spawn --against "$RT" "$RS" >"$TMP/cs.out" 2>&1
is "  --against the unchanged source also exits 0" "0" "$?"
printf 'x' >> "$RS/lib/spawn/a.sh"
"$RT/bin/door-kit" check --kit spawn "$RS" >"$TMP/cs.out" 2>&1; rc=$?
is "  an edited vendored file: exit 1" "1" "$rc"
has "  an edited vendored file: named" "$(cat "$TMP/cs.out")" "a.sh"
mv "$RS/lib/spawn/a.sh" "$TMP/a.sh.hidden"
"$RT/bin/door-kit" check --kit spawn "$RS" >"$TMP/cs.out" 2>&1; rc=$?
is "  a MISSING vendored file: exit 1" "1" "$rc"
has "  a missing vendored file: named" "$(cat "$TMP/cs.out")" "a.sh"
mv "$TMP/a.sh.hidden" "$RS/lib/spawn/a.sh"
cp "$RT/lib/spawn/a.sh" "$RS/lib/spawn/a.sh"   # restore: the manifest matches again
printf 'echo extra\n' > "$RT/lib/spawn/b.sh"    # the source gains a file the copy lacks
"$RT/bin/door-kit" check --kit spawn --against "$RT" "$RS" >"$TMP/cs.out" 2>&1; rc=$?
is "  a source-only file: exit 3 (stale)" "3" "$rc"
has "  a source-only file: named" "$(cat "$TMP/cs.out")" "b.sh"
rm "$RT/lib/spawn/b.sh"
printf 'echo spawn-a v2\n' > "$RT/lib/spawn/a.sh"   # the source file changes
"$RT/bin/door-kit" check --kit spawn --against "$RT" "$RS" >"$TMP/cs.out" 2>&1; rc=$?
is "  a changed source file: exit 3 (stale)" "3" "$rc"
has "  a changed source file: named" "$(cat "$TMP/cs.out")" "a.sh"
"$RT/bin/door-kit" check --kit spawn --against "$TMP/no-such-rtc" "$RS" >"$TMP/cs.out" 2>&1; rc=$?
is "  --against a missing root: exit 4" "4" "$rc"
has "  exit 4 names the path" "$(cat "$TMP/cs.out")" "$TMP/no-such-rtc"

echo "== door-kit keeps the default door kit compatible =="
RTCV=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$ROOT/.claude-plugin/plugin.json" | head -n 1)
RD="$TMP/repo-default"; mkdir -p "$RD"
"$DK" vendor "$RD" >/dev/null 2>&1; is "vendor without --kit exits 0" "0" "$?"
is "  default manifest names kit door" "door" "$(sed -n 's/.*"kit": *"\([^"]*\)".*/\1/p' "$RD/lib/door/door-kit.json")"
is "  default manifest stamps this checkout's version" "$RTCV" "$(sed -n 's/.*"kit_version": *"\([^"]*\)".*/\1/p' "$RD/lib/door/door-kit.json")"
"$DK" check "$RD" >/dev/null 2>&1; is "check without --kit accepts the new manifest" "0" "$?"
RO="$TMP/repo-oldfmt"; mkdir -p "$RO/lib/door"
cp "$KIT/door.sh" "$RO/lib/door/door.sh"
printf '{\n  "source": "run-to-completion",\n  "sha256": {\n    "door.sh": "%s"\n  }\n}\n' \
  "$(shasum -a 256 "$RO/lib/door/door.sh" | awk '{print $1}')" > "$RO/lib/door/door-kit.json"
"$DK" check "$RO" >/dev/null 2>&1; is "an old manifest without a kit key still checks 0" "0" "$?"

echo "== door-kit flag handling: --help exits 0, unknown flags exit 2 before any work =="
"$DK" --help >/dev/null 2>&1; is "--help exits 0" "0" "$?"
RN="$TMP/repo-nowork"; mkdir -p "$RN"
"$DK" vendor --bogus "$RN" >/dev/null 2>&1; is "unknown flag on vendor exits 2" "2" "$?"
is "  unknown flag did no work (no lib/ created)" "no" "$([ -e "$RN/lib" ] && echo yes || echo no)"
"$DK" check --bogus "$RD" >/dev/null 2>&1; is "unknown flag on check exits 2" "2" "$?"
"$DK" vendor --kit >/dev/null 2>&1; is "--kit without a value exits 2" "2" "$?"
"$DK" check --against >/dev/null 2>&1; is "--against without a value exits 2" "2" "$?"
"$DK" vendor --against "$RT" "$RD" >/dev/null 2>&1; is "--against on vendor exits 2" "2" "$?"

summary
