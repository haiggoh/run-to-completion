#!/usr/bin/env bash
# tests/test_rtc_ship.sh — the generalized ship loop's GATE, in both directions.
#
# The gate is the reason rtc-ship.sh exists: the version bump lands after the suite has run, so a
# split is introduced between "tests green" and "PR opened" and only a re-check catches it. A gate
# that has never been observed to fail is indistinguishable from a decorative one, so both
# directions are tested here.
#
# Usage: bash tests/test_rtc_ship.sh
set -uo pipefail
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; }
is()  { [ "$2" = "$3" ] && ok "$1" || bad "$1" "$2" "$3"; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# --help must print help and write nothing
before=$(cksum < "$ROOT/CHANGELOG.md")
"$ROOT/bin/rtc-ship.sh" --help >"$TMP/help" 2>&1
is "--help exits 0" "$?" "0"
# Exactly the worktree-taking invocation shapes: the plain one and the --no-reap variant.
# A new flag that takes <worktree-dir> must be added here, or this count goes red on purpose.
is "--help prints a usage block" "$(grep -c 'rtc-ship.sh <worktree-dir>' "$TMP/help")" "2"
# The shebang is not help: usage()'s old awk had only `NR>1`, so line 1 printed with its '#'
# stripped and --help led with '!/usr/bin/env bash' (found 2026-10-28).
is "--help's first line is the banner, not the shebang" "1" "$(head -1 "$TMP/help" | grep -c 'rtc-ship.sh —')"
is "--help never prints a '!'-led line" "0" "$(grep -c '^!' "$TMP/help")"

# --help must document EVERY mode flag the dispatcher accepts. --versions-only was handled and
# absent from the usage block (found 2026-10-31). Flags are DERIVED from the dispatch `case`, so a
# new mode cannot be added undocumented; an empty extraction is itself a failure.
flags=$(sed -n '/^case "${1:-}" in/,/^esac/p' "$ROOT/bin/rtc-ship.sh" | grep -oE '^  --[a-z-]+\)' | tr -d ' )')
is "dispatch flags extracted (non-empty)" "$([ -n "$flags" ] && echo yes)" "yes"
for f in $flags; do
  is "--help documents $f" "1" "$([ "$(grep -cw -- "rtc-ship.sh $f" "$TMP/help")" -ge 1 ] && echo 1 || echo 0)"
done

# --help must document EVERYTHING the script reads. `usage()` used to print a hardcoded line range,
# so any env var added past line 31 was live and invisible — 0.6.11 shipped its tag-visibility gate
# exactly that way. Assert the LAST documented env var too, so a range regression fails here.
for v in RTC_MAIN RTC_SKIP_TESTS RTC_TEST_WORKERS RTC_SKIP_REFRESH RTC_TAG_VISIBILITY \
         RTC_TAG_VISIBILITY_TRIES RTC_TAG_VISIBILITY_DELAY RTC_SKIP_CLEANUP RTC_BACKUP_DIR; do
  # -w matters: RTC_TAG_VISIBILITY must not be "documented" by a line about its _TRIES sibling
  is "--help documents $v" "1" "$(grep -cw -- "$v" "$TMP/help")"
done
# and the LAST line of the header really is printed (the fixed-range bug's signature)
is "--help prints to the end of the header, not a fixed line range" \
   "1" "$(grep -c 'RTC_BACKUP_DIR' "$TMP/help")"
after=$(cksum < "$ROOT/CHANGELOG.md")
is "--help writes nothing" "$before" "$after"

# The declared-surface FALLBACK, exercised on a scratch copy of this repo's surfaces with no
# tests/ dir — this repo now has its own tests/test_version_consistency.sh, which the gate prefers,
# so running against $ROOT would test the other path. The copy also means nothing here ever writes
# to the real tree (these cases used to edit and restore $ROOT's own plugin.json and CHANGELOG).
FB="$TMP/fb"; mkdir -p "$FB/.claude-plugin"
cp "$ROOT/.claude-plugin/plugin.json" "$FB/.claude-plugin/"; cp "$ROOT/CHANGELOG.md" "$ROOT/rtc-ship.json" "$FB/"
"$ROOT/bin/rtc-ship.sh" --versions-only "$FB" >"$TMP/v" 2>&1
is "a consistent tree passes the gate" "$?" "0"
is "the gate reports both surfaces it checked" "$(grep -c 'plugin.json\|CHANGELOG' "$TMP/v")" "2"

# A split must FAIL, and name the offending surface.
python3 - "$FB/.claude-plugin/plugin.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p)); d["version"] = "9.9.9"
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
"$ROOT/bin/rtc-ship.sh" --versions-only "$FB" >"$TMP/split" 2>&1
rc=$?
is "a split fails the gate" "$rc" "1"
is "the failure names the disagreeing surface" "$(grep -c 'changelog top is' "$TMP/split")" "1"
cp "$ROOT/.claude-plugin/plugin.json" "$FB/.claude-plugin/"

# An UNREADABLE changelog must fail too — an empty extraction is a failure, never a pass.
# (The first run of this script let a planted split through for exactly this reason.)
printf '# Changelog\n\nno numbered heading here\n' > "$FB/CHANGELOG.md"
"$ROOT/bin/rtc-ship.sh" --versions-only "$FB" >"$TMP/nohdr" 2>&1
is "an unreadable changelog fails the gate" "$?" "1"
is "and says so rather than passing silently" "$(grep -c 'no numbered heading' "$TMP/nohdr")" "1"

# And THIS repo, through its own test: consistent passes.
"$ROOT/bin/rtc-ship.sh" --versions-only "$ROOT" >"$TMP/own" 2>&1
is "this repo passes the gate through its own consistency test" "$?" "0"
is "and the gate really used that test" "$(grep -c 'a planted split fails' "$TMP/own")" "1"

# Both heading styles: bracketed (free-agents) and bare (this repo).
# Both heading styles, through the REAL gate (this used to test a copy of the regex, which a
# regression in the script would have left green — 2026-10-25 review).
for style in '## [1.2.3]' '## 1.2.3'; do
  H="$TMP/h$RANDOM"; mkdir -p "$H/.claude-plugin"
  printf '{\n  "version": "1.2.3"\n}\n' > "$H/.claude-plugin/plugin.json"
  printf '# Changelog\n\n%s\n\n### Added\n- x\n' "$style" > "$H/CHANGELOG.md"
  is "the gate parses a '$style' heading" "0" "$("$ROOT/bin/rtc-ship.sh" --versions-only "$H" >/dev/null 2>&1; echo $?)"
done

# A declared version_file or roadmap that yields NO version is a failure, never a skipped
# comparison (2026-10-25 review: both used to pass silently).
for key in version_file roadmap; do
  E="$TMP/e$RANDOM"; mkdir -p "$E/.claude-plugin"
  printf '{\n  "version": "1.2.3"\n}\n' > "$E/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## 1.2.3\n' > "$E/CHANGELOG.md"
  # empty for version_file (any text would just MISMATCH), versionless prose for a roadmap
  if [ "$key" = version_file ]; then : > "$E/SURFACE"; else printf 'no version here\n' > "$E/SURFACE"; fi
  printf '{"%s": "SURFACE"}\n' "$key" > "$E/rtc-ship.json"
  "$ROOT/bin/rtc-ship.sh" --versions-only "$E" >"$TMP/e.out" 2>&1
  is "a declared $key with no version FAILS the gate" "$?" "1"
  is "  and names it" "1" "$(grep -q "SURFACE is declared but holds no version" "$TMP/e.out" && echo 1 || echo 0)"
done

# --- --bump-versions writes exactly the declared surfaces; --check-versions writes NOTHING. ---
# The split (waypoint rtc-ship-sh-split-the-version, observed on free-agents 0.49.3): the check
# looked like a bump and the handoff assumed it bumped — 4 surfaces stayed hand-edited.
B="$TMP/bump"; mkdir -p "$B/.claude-plugin"
printf '{\n  "name": "x",\n  "version": "1.2.3"\n}\n' > "$B/.claude-plugin/plugin.json"
printf '# Changelog\n\n## 1.2.3\n\n- old entry\n' > "$B/CHANGELOG.md"
printf '1.2.3\n' > "$B/VERSION"
printf 'roadmap mentions 1.2.3 here\n' > "$B/ROADMAP.md"
printf '{"manifest": ".claude-plugin/plugin.json", "changelog": "CHANGELOG.md", "version_file": "VERSION", "roadmap": "ROADMAP.md"}\n' > "$B/rtc-ship.json"

"$ROOT/bin/rtc-ship.sh" --check-versions "$B" >/dev/null 2>&1
is "--check-versions is an alias of --versions-only on a consistent tree" "$?" "0"
"$ROOT/bin/rtc-ship.sh" --check-versions "$B" >"$TMP/cv" 2>&1
is "check-only writes nothing (manifest untouched)" "1.2.3" "$(sed -n 's/.*"version": "\([^"]*\)".*/\1/p' "$B/.claude-plugin/plugin.json")"
is "check-only writes nothing (changelog untouched)" "1" "$(grep -c '^## 1\.2\.3' "$B/CHANGELOG.md")"

"$ROOT/bin/rtc-ship.sh" --bump-versions "$B" 2.0.0 >"$TMP/bump.out" 2>&1
is "--bump-versions exits 0 on a declared-surface tree" "$?" "0"
is "manifest bumped" "2.0.0" "$(sed -n 's/.*"version": "\([^"]*\)".*/\1/p' "$B/.claude-plugin/plugin.json")"
is "changelog got a new top entry for 2.0.0" "1" "$(grep -c '^## 2\.0\.0' "$B/CHANGELOG.md")"
is "the old changelog entry is preserved" "1" "$(grep -c '^## 1\.2\.3' "$B/CHANGELOG.md")"
is "version_file bumped" "2.0.0" "$(tr -d '[:space:]' < "$B/VERSION")"
is "roadmap first version bumped" "2.0.0" "$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+' "$B/ROADMAP.md" | head -1)"
"$ROOT/bin/rtc-ship.sh" --versions-only "$B" >/dev/null 2>&1
is "the gate passes after the bump" "$?" "0"

"$ROOT/bin/rtc-ship.sh" --bump-versions "$B" not.a.version >/dev/null 2>&1
is "a malformed version is refused" "$?" "2"
is "and wrote nothing" "2.0.0" "$(sed -n 's/.*"version": "\([^"]*\)".*/\1/p' "$B/.claude-plugin/plugin.json")"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$B" 2.0.0 >/dev/null 2>&1
is "re-bumping the same version does not duplicate the changelog heading" "1" "$(grep -c '^## 2\.0\.0' "$B/CHANGELOG.md")"

# 2026-11-16: the placeholder seed shipped as the published release body on three releases. C2
# (2026-11-29): the title argument now seeds the new HEADING — as its subtitle, never the
# previous entry's — while the body keeps the placeholder the door still refuses to publish
# (tested in test_ship_door.sh); the section is door-clean only once real notes are written.
"$ROOT/bin/rtc-ship.sh" --bump-versions "$B" 2.0.1 "fix: seeded from the title argument" >/dev/null 2>&1
is "bump with a title exits 0" "$?" "0"
has "  the new heading carries the title as subtitle" "$(awk '/^## 2\.0\.1/{print; exit}' "$B/CHANGELOG.md")" "fix: seeded from the title argument"
is "  and the title is on the heading line, not a bullet" "1" "$(grep -c '^## 2\.0\.1 — fix: seeded from the title argument$' "$B/CHANGELOG.md")"
is "  and the body keeps the placeholder the door refuses" "1" "$(sed -n '/^## 2\.0\.1/,/^## 2\.0\.0/p' "$B/CHANGELOG.md" | grep -c 'release notes go here')"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$B" 2.0.2 >/dev/null 2>&1
is "  and a dateless bump inherits NO subtitle" "1" "$(grep -c '^## 2\.0\.2$' "$B/CHANGELOG.md")"
has "  without a title the placeholder remains (the door still refuses it)" \
  "$(sed -n '/^## 2\.0\.2/,/^## /p' "$B/CHANGELOG.md")" "(release notes go here)"

# A changelog with an [Unreleased] section on top must get a VERSIONED entry — the style
# source may not be the Unreleased heading (council review 2026-10-31).
U="$TMP/unrel"; mkdir -p "$U/.claude-plugin"
printf '{\n  "version": "1.0.0"\n}\n' > "$U/.claude-plugin/plugin.json"
printf '# Changelog\n\n## [Unreleased]\n\n- pending\n\n## [1.0.0] — 2026-10-30\n\n- old\n' > "$U/CHANGELOG.md"
printf '{}\n' > "$U/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$U" 1.1.0 >/dev/null 2>&1
is "bump past an [Unreleased] heading exits 0" "$?" "0"
is "the new entry is versioned, not a duplicate Unreleased" "1" "$(grep -c '^## \[1\.1\.0\]' "$U/CHANGELOG.md")"
is "the [Unreleased] section survives" "1" "$(grep -c '^## \[Unreleased\]' "$U/CHANGELOG.md")"

# Roadmap surface: bump the first VERSIONED HEADING, never a backticked historical
# version in the prose above it (waypoint rtc-ship-sh-bump-versions).
R="$TMP/rmap"; mkdir -p "$R/.claude-plugin"
printf '{\n  "version": "1.0.0"\n}\n' > "$R/.claude-plugin/plugin.json"
printf '# Changelog\n\n## 1.0.0\n' > "$R/CHANGELOG.md"
printf '# Roadmap\n\nsupersedes `0.9.0` (historical)\n\n## 1.0.0 — current\n\n- x\n' > "$R/ROADMAP.md"
printf '{"roadmap": "ROADMAP.md"}\n' > "$R/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$R" 2.0.0 >/dev/null 2>&1
is "roadmap: heading bumped" "1" "$(grep -c '^## 2\.0\.0 — current' "$R/ROADMAP.md")"
is "roadmap: historical backticked version untouched" "1" "$(grep -c '`0\.9\.0`' "$R/ROADMAP.md")"
"$ROOT/bin/rtc-ship.sh" --versions-only "$R" >/dev/null 2>&1
is "gate reads the same heading the bump wrote" "$?" "0"

# Changelog with a leading HTML comment before the title: the new entry must land
# above the old release and below the title — not at an arbitrary mid-file '#' line
# (waypoint run-to-completion-bump).
C2="$TMP/cld2"; mkdir -p "$C2/.claude-plugin"
printf '{\n  "version": "1.0.0"\n}\n' > "$C2/.claude-plugin/plugin.json"
printf '<!-- internal -->\n# Changelog\n\n## 1.0.0\n\n- old\n' > "$C2/CHANGELOG.md"
printf '{}\n' > "$C2/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$C2" 2.0.0 >/dev/null 2>&1
is "changelog: new entry directly above the old release" "1" "$(awk '/^## 2\.0\.0/{a=1;next} /^## 1\.0\.0/{if(a) print 1}' "$C2/CHANGELOG.md" | head -1)"
is "changelog: title still right after the leading comment" "2" "$(grep -n '^# Changelog' "$C2/CHANGELOG.md" | head -1 | cut -d: -f1)"

# Roadmap with a '## Current released version' heading whose version sits in BACKTICKS on the
# line after the heading (free-agents docs/ROADMAP.md layout) and historical versions cited in
# the preamble prose: bump AND gate must target the backticked line, never the prose
# (waypoint run-to-completion-bump — free-agents 0.50.2 needed a hand-fix).
R2="$TMP/rmap2"; mkdir -p "$R2/.claude-plugin"
printf '{\n  "version": "1.0.0"\n}\n' > "$R2/.claude-plugin/plugin.json"
printf '# Changelog\n\n## 1.0.0\n' > "$R2/CHANGELOG.md"
printf '# Roadmap\n\nIt exists because `0.13.0` claimed docs that never landed.\n\n---\n\n## Current released version\n\n`1.0.0`. See CHANGELOG.md.\n\nVersions `0.13.1`-`0.13.5` were consolidated on 2026-09-01.\n' > "$R2/ROADMAP.md"
printf '{"roadmap": "ROADMAP.md"}\n' > "$R2/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --versions-only "$R2" >/dev/null 2>&1
is "gate reads the backticked version under 'Current released version'" "$?" "0"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$R2" 2.0.0 >/dev/null 2>&1
is "bump exits 0 on the Current-released-version roadmap" "$?" "0"
is "roadmap: backticked current version bumped" "1" "$(grep -c '^`2\.0\.0`\.' "$R2/ROADMAP.md")"
is "roadmap: preamble historical version untouched" "1" "$(grep -c '`0\.13\.0`' "$R2/ROADMAP.md")"
is "roadmap: consolidation prose untouched" "1" "$(grep -c '`0\.13\.1`-`0\.13\.5`' "$R2/ROADMAP.md")"
is "roadmap: no versioned heading invented" "0" "$(grep -c '^## 2\.0\.0' "$R2/ROADMAP.md")"
"$ROOT/bin/rtc-ship.sh" --versions-only "$R2" >/dev/null 2>&1
is "gate passes after the bump (same target)" "$?" "0"

# Changelog with NO '# ' title and versioned headings in a style the versioned-heading regex
# does not match ('## [v1.0.0]'): the new entry must go to the TOP of the file — the title
# search must be a real H1 ('^#[^#]'), not any '#' line (waypoint run-to-completion-bump).
C3="$TMP/cld3"; mkdir -p "$C3/.claude-plugin"
printf '{\n  "version": "1.0.0"\n}\n' > "$C3/.claude-plugin/plugin.json"
printf '## [v1.0.0] — 2026-10-30\n\n- old\n' > "$C3/CHANGELOG.md"
printf '{}\n' > "$C3/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$C3" 2.0.0 >/dev/null 2>&1
is "bump exits 0 on a titleless changelog" "$?" "0"
is "changelog: new entry is the FIRST line, not after the old heading" "1" "$(head -1 "$C3/CHANGELOG.md" | grep -c '^## \[2\.0\.0\]')"
is "changelog: old v-style heading preserved" "1" "$(grep -c '^## \[v1\.0\.0\]' "$C3/CHANGELOG.md")"

# The default branch is RESOLVED, never assumed: config first, then the remote's own HEAD, then
# `main`. Asked of the REAL script (--which-config prints what it resolved), in fixture repos —
# this used to read a sibling checkout on one machine through a copy of the logic.
mkrepo() {  # mkrepo <dir> <origin-default> — a clone whose origin/HEAD names <origin-default>
  git init -q --bare "$1.git"; git -C "$1.git" symbolic-ref HEAD "refs/heads/$2"
  git init -q -b "$2" "$1"; ( cd "$1" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init \
    && git remote add origin "$1.git" && git push -q origin "$2" && git remote set-head origin -a >/dev/null )
}
mkrepo "$TMP/rm" master
is "a repo whose origin default is master resolves to master" "default_branch: master" \
   "$(cd "$TMP/rm" && "$ROOT/bin/rtc-ship.sh" --which-config | grep '^default_branch:')"
mkrepo "$TMP/rk" main; printf '{"default_branch": "trunk"}\n' > "$TMP/rk/rtc-ship.json"
is "an explicit config key overrides the remote's HEAD" "default_branch: trunk" \
   "$(cd "$TMP/rk" && "$ROOT/bin/rtc-ship.sh" --which-config | grep '^default_branch:')"
git init -q -b dev "$TMP/rn"
is "no config and no origin/HEAD falls back to main" "default_branch: main" \
   "$(cd "$TMP/rn" && "$ROOT/bin/rtc-ship.sh" --which-config | grep '^default_branch:')"

# A repo's own consistency test is preferred over the config fallback: a fixture whose surfaces
# DISAGREE passes, because its own test (which says yes) is the one consulted.
O="$TMP/ownrepo"; mkdir -p "$O/.claude-plugin" "$O/tests"
printf '{\n  "version": "1.0.0"\n}\n' > "$O/.claude-plugin/plugin.json"; printf '# Changelog\n\n## 9.9.9\n' > "$O/CHANGELOG.md"
printf '#!/usr/bin/env bash\nexit 0\n' > "$O/tests/test_version_consistency.sh"; chmod +x "$O/tests/test_version_consistency.sh"
is "a repo with its own test is judged by that test" "0" "$("$ROOT/bin/rtc-ship.sh" --versions-only "$O" >/dev/null 2>&1; echo $?)"

# The gate must resolve its repo root even where there is NO git repo. The installed plugin cache
# is a plain directory, and free-agents' release tarball extracts into one too. `git rev-parse
# --show-toplevel` failing there left `top` EMPTY, so both surfaces were read through "/" and came
# back "<none>" — a perfectly consistent tree reported as disagreeing. (Found by dogfooding the
# installed 0.6.6: its own suite passed while this gate called 0.6.6 split against itself.)
NG="$TMP/nongit"; mkdir -p "$NG/.claude-plugin"
cp "$ROOT/.claude-plugin/plugin.json" "$NG/.claude-plugin/"
ngv=$(python3 -c "import json;print(json.load(open('$NG/.claude-plugin/plugin.json'))['version'])")
printf '# Changelog\n\n## %s\n\nconsistent\n' "$ngv" > "$NG/CHANGELOG.md"
"$ROOT/bin/rtc-ship.sh" --versions-only "$NG" >"$TMP/ng" 2>&1
is "the gate works outside a git repo (the installed cache is not one)" "0" "$?"
is "and actually READ the surfaces rather than reporting <none>" \
   "$(grep -c '<none>' "$TMP/ng")" "0"
is "and it agrees with itself" "$(grep -c 'version surfaces agree' "$TMP/ng")" "1"

# A RED suite must fail --test-only non-zero. The 2026-10-28 free-agents 0.47.0 ship attempt
# printed '✖ tests failed' and still exited 0, so a caller scripting off $? read a failed gate
# as a pass. Planted positive: this scratch repo's only test fails on purpose.
RED="$TMP/red"; mkdir -p "$RED/.claude-plugin" "$RED/tests"
git init -q "$RED"
printf '{"version":"0.1.0"}' > "$RED/.claude-plugin/plugin.json"
printf '# Changelog\n\n## 0.1.0\n\nx\n' > "$RED/CHANGELOG.md"
printf 'def test_red():\n    assert False, "deliberately red gate"\n' > "$RED/tests/test_red.py"
( cd "$RED" && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
"$ROOT/bin/rtc-ship.sh" --test-only "$RED" >"$TMP/red-out" 2>&1
is "a red suite fails --test-only" "$?" "1"
is "and says the tests failed" "1" "$(grep -c 'tests failed' "$TMP/red-out")"

# 1.4.2: a worktree on a DETACHED HEAD (what a finished rebase leaves behind) must be refused at
# the door with the remedy — before it dies at `git merge --ff-only ""` with git's "nothing to
# merge". Planted positive: the same repo ON A BRANCH must not print that message.
# 1.5.0 layering: the DOOR (canonical/non-work-tree, exit 2) fires before the detached-HEAD
# check, so the detached scenario must be pinned on a LINKED worktree — the shape it actually
# guards (a worktree left detached by a finished rebase). A detached PRIMARY checkout is the
# door's verdict now (pinned in tests/test_ship_door.sh).
DET="$TMP/det"; mkrepo "$TMP/det0" main
cp -r "$TMP/det0" "$DET"; git -C "$DET" worktree add -q "$DET-wt" -b feat/ship
git -C "$DET-wt" checkout -q --detach HEAD
"$ROOT/bin/rtc-ship.sh" "$DET-wt" 1.0.0 "title" >"$TMP/det-out" 2>&1
is "a detached-HEAD worktree is refused" "$?" "1"
is "and the refusal names the detached HEAD" "1" "$(grep -c 'detached HEAD' "$TMP/det-out")"
is "and prints the remedy (switch -c)" "1" "$(grep -c 'switch -c' "$TMP/det-out")"
BR2="$TMP/br"; mkrepo "$TMP/br0" main; cp -r "$TMP/br0" "$BR2"
git -C "$BR2" worktree add -q "$BR2-wt" -b feat/ship
"$ROOT/bin/rtc-ship.sh" "$BR2-wt" 1.0.0 "title" >"$TMP/br-out" 2>&1
git -C "$BR2-wt" branch --show-current >/dev/null  # still on the branch
is "a branch worktree is NOT hit by the detached guard" "0" "$(grep -c 'detached HEAD' "$TMP/br-out")"

# 1.4.2 (waypoint rtc-ship-extra-version-surfaces): extra_version_surfaces are read by the gate
# AND written by --bump-versions through one shared resolver — the echoprism set: package.json,
# tauri.conf.json (json), Cargo.toml [package] (toml-package), Cargo.lock (cargo-lock).
X="$TMP/extra"; mkdir -p "$X/.claude-plugin" "$X/src-tauri"
printf '{"name":"x","version":"1.0.0"}' > "$X/.claude-plugin/plugin.json"
printf '# Changelog\n\n## 1.0.0\n\n- old\n' > "$X/CHANGELOG.md"
printf '{"package":{"name":"x","version":"1.0.0"}}' > "$X/package.json"
printf '{"package":{"version":"1.0.0"}}' > "$X/src-tauri/tauri.conf.json"
printf '[package]\nname = "x"\nversion = "1.0.0"\nedition = "2021"\n' > "$X/src-tauri/Cargo.toml"
printf '[[package]]\nname = "x"\nversion = "1.0.0"\n\n[[package]]\nname = "other"\nversion = "9.9.9"\n' > "$X/src-tauri/Cargo.lock"
printf '{"manifest":".claude-plugin/plugin.json","changelog":"CHANGELOG.md","extra_version_surfaces":[{"path":"package.json","kind":"json"},{"path":"src-tauri/tauri.conf.json","kind":"json"},{"path":"src-tauri/Cargo.toml","kind":"toml-package"},{"path":"src-tauri/Cargo.lock","kind":"cargo-lock","crate":"x"}]}' > "$X/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --versions-only "$X" >"$TMP/x1" 2>&1
is "extra surfaces: a consistent tree passes the gate" "$?" "0"
is "and the gate lists every extra surface" "4" "$(grep -cE '^  (package.json|src-tauri/)' "$TMP/x1")"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$X" 2.0.0 >/dev/null 2>&1
is "extra surfaces: bump exits 0" "$?" "0"
is "json surface bumped (package.json)" "2.0.0" "$(python3 -c "import json;print(json.load(open('$X/package.json'))['package']['version'])" 2>/dev/null || python3 -c "import json;print(json.load(open('$X/package.json'))['version'])")"
is "json surface bumped (tauri.conf.json)" "2.0.0" "$(python3 -c "import json;print(json.load(open('$X/src-tauri/tauri.conf.json'))['package']['version'])")"
is "toml-package bumped, other keys intact" "1" "$(grep -c '^edition = "2021"' "$X/src-tauri/Cargo.toml")"
is "Cargo.toml [package] version bumped" "2.0.0" "$(sed -n '/^\[package\]/,/^\[/p' "$X/src-tauri/Cargo.toml" | sed -n 's/^version = "\(.*\)"/\1/p')"
is "cargo-lock: the named crate's version bumped" "2.0.0" "$(sed -n '/name = "x"/,/version/p' "$X/src-tauri/Cargo.lock" | sed -n 's/^version = "\(.*\)"/\1/p')"
is "cargo-lock: the OTHER crate untouched" "9.9.9" "$(sed -n '/name = "other"/,/version/p' "$X/src-tauri/Cargo.lock" | sed -n 's/^version = "\(.*\)"/\1/p')"
"$ROOT/bin/rtc-ship.sh" --versions-only "$X" >/dev/null 2>&1
is "gate passes after the bump (all five surfaces agree)" "$?" "0"
# a split in one extra surface must fail the gate and name it
printf 'version = "3.0.0"\n' >> "$X/src-tauri/Cargo.toml.tmp"; python3 - "$X/src-tauri/Cargo.toml" <<'PY'
import re, sys
p = sys.argv[1]
t = open(p).read()
open(p, "w").write(re.sub(r'(?m)^version = "[^"]*"', 'version = "3.0.0"', t, count=1))
PY
"$ROOT/bin/rtc-ship.sh" --versions-only "$X" >"$TMP/x2" 2>&1
is "a split in an extra surface fails the gate" "$?" "1"
is "and names the disagreeing surface" "1" "$(grep -c 'Cargo.toml says 3.0.0' "$TMP/x2")"
# a declared-but-absent extra surface fails too
printf '{"manifest":".claude-plugin/plugin.json","changelog":"CHANGELOG.md","extra_version_surfaces":[{"path":"nope.json","kind":"json"}]}' > "$X/rtc-ship.json"
"$ROOT/bin/rtc-ship.sh" --versions-only "$X" >"$TMP/x3" 2>&1
is "a declared-but-absent extra surface fails the gate" "$?" "1"

printf '\npassed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
