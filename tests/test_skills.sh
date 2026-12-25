#!/usr/bin/env bash
# Framework-free checks on the shipped skills.
#
# Enforces the three properties that are easy to break by hand-editing a skill:
#   1. frontmatter is valid YAML, and `name` matches the directory
#   2. no OTHER plugin is named anywhere in a skill body (capability terms only),
#      and no machine-specific absolute path leaks into a published file
#   3. the ship loop lives in exactly ONE skill (execute-unattended) — it is
#      finish-discipline, and duplicating it across skills is how it drifts
#
# Requires: python3 with PyYAML (frontmatter parse). Everything else is shell.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HERE/.."
SKILLS="$ROOT/skills"

pass=0; fail=0
check() { if [ "$1" -eq 0 ]; then echo "  PASS: $2"; pass=$((pass+1)); else echo "  FAIL: $2"; fail=$((fail+1)); fi; }
# Print a captured multi-line grep result, indented under its check line.
indent() { while IFS= read -r line; do [ -n "$line" ] && echo "      $line"; done; }

echo "== Case A: frontmatter is valid YAML and name matches directory =="
python3 - "$SKILLS" <<'PY'
import sys, pathlib, re
try:
    import yaml
except ImportError:
    print("  SKIP: PyYAML not installed (pip install pyyaml)"); sys.exit(0)

skills = pathlib.Path(sys.argv[1])
bad = 0
for d in sorted(p for p in skills.iterdir() if p.is_dir()):
    f = d / "SKILL.md"
    if not f.exists():
        print(f"  FAIL: {d.name} has no SKILL.md"); bad += 1; continue
    text = f.read_text()
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not m:
        print(f"  FAIL: {d.name} has no frontmatter block"); bad += 1; continue
    try:
        meta = yaml.safe_load(m.group(1))
    except Exception as e:
        print(f"  FAIL: {d.name} frontmatter does not parse: {e}"); bad += 1; continue
    if not isinstance(meta, dict):
        print(f"  FAIL: {d.name} frontmatter is not a mapping"); bad += 1; continue
    if meta.get("name") != d.name:
        print(f"  FAIL: {d.name} name field is {meta.get('name')!r}"); bad += 1; continue
    desc = meta.get("description")
    if not isinstance(desc, str) or not (80 <= len(desc) <= 1200):
        print(f"  FAIL: {d.name} description missing or implausible length"); bad += 1; continue
    print(f"  PASS: {d.name} ({len(desc)} char description)")
sys.exit(1 if bad else 0)
PY
r=$?
check $r "all skills have valid frontmatter with matching name"

echo "== Case B: no other plugin named, no machine-specific paths =="
# Capability terms only. This plugin must work with none of these installed, so it
# must not name them; see the independence section of the README.
FOREIGN='get-haiggoh|local-agents|brief-agents|audit-loose-ends|no-hidden-changes|resume-interrupted|measure-twice|mcp-smoke-test|task-observer|superpowers'
hits="$(grep -rniE "$FOREIGN" "$SKILLS" 2>/dev/null)"
r=0; [ -z "$hits" ] || r=1; check $r "no foreign plugin names in skills/"
[ -n "$hits" ] && indent <<<"$hits"

paths="$(grep -rnE '/Users/|/home/[a-z]|~/\.claude/' "$SKILLS" 2>/dev/null)"
r=0; [ -z "$paths" ] || r=1; check $r "no machine-specific absolute paths in skills/"
[ -n "$paths" ] && indent <<<"$paths"

echo "== Case C: the ship loop lives only in execute-unattended =="
# Concept-grepped with several precise patterns rather than one loose word: a
# single broad term ("reinstall") manufactures false positives on unrelated prose.
SHIP='version bump|bump the version|bump its version|git commit|git push|installed cache|installed copy|marketplace'
strays=0
for f in "$SKILLS"/*/SKILL.md; do
  name="$(basename "$(dirname "$f")")"
  [ "$name" = "execute-unattended" ] && continue
  h="$(grep -niE "$SHIP" "$f" 2>/dev/null)"
  if [ -n "$h" ]; then
    echo "      $name: $h"; strays=$((strays+1))
  fi
done
r=0; [ "$strays" -eq 0 ] || r=1; check $r "ship-loop content confined to execute-unattended"
r=0; grep -qiE 'installed copy|installed cache' "$SKILLS/execute-unattended/SKILL.md" 2>/dev/null || r=1
check $r "execute-unattended does carry the confirm-live step"

echo "== Case D: every skill declares when NOT to use it =="
missing=0
for f in "$SKILLS"/*/SKILL.md; do
  # Accept any explicit scope-bounding section or clause; the original skill uses
  # "When NOT to apply", the phase skills use "When NOT to use this".
  grep -qiE 'when NOT to (use|apply)|Do NOT use|Do not trigger' "$f" || { echo "      $(basename "$(dirname "$f")")"; missing=$((missing+1)); }
done
r=0; [ "$missing" -eq 0 ] || r=1; check $r "all skills bound their own scope"

echo "== Case E: ungate-queue stays narrow, and the gated tiers agree across skills =="
# The whole point of v0.3.0 is that this pass removes a gate and STOPS. These greps
# fail if a future edit quietly restores "act immediately" behaviour, or if the tier
# vocabulary drifts apart between the pass that writes it and the triage that reads it.
UQ="$SKILLS/ungate-queue/SKILL.md"
TR="$SKILLS/triage-for-autonomy/SKILL.md"

r=0; grep -qiE 'record and return|removing the gate is the whole job|STOPS there' "$UQ" || r=1
check $r "ungate-queue states the record-and-return boundary"

r=0; grep -qiE 'first gate is yours|Only the FIRST gate' "$UQ" || r=1
check $r "ungate-queue limits itself to the first gate"

# An earlier revision told this skill to do the work in the same sitting. That
# instruction is the regression this case exists to catch.
stray="$(grep -niE 'convert answers into progress in the same sitting|either do it now' "$UQ")"
r=0; [ -z "$stray" ] || r=1; check $r "ungate-queue no longer tells you to do the work"
[ -n "$stray" ] && indent <<<"$stray"

# Tier vocabulary must exist in BOTH files, or one side writes markers the other cannot read.
missing=""
for tier in G1 G2 G3 G4 ENV; do
  grep -q "$tier" "$UQ" || missing="$missing ungate-queue:$tier"
  grep -q "$tier" "$TR" || missing="$missing triage:$tier"
done
r=0; [ -z "$missing" ] || r=1; check $r "ungate tiers G1-G4 and ENV appear in both skills"
[ -n "$missing" ] && echo "      missing:$missing"

r=0; grep -qiE 'not equally gated|cheapest first|cheapest-to-release' "$TR" || r=1
check $r "triage ranks the gated pile rather than treating it as flat"

r=0; grep -qiE 'read the stored tier|read it and move on|Re-judge only when' "$TR" || r=1
check $r "triage reads a persisted tier instead of re-deriving it"

# The tier must ride in the queue's EXISTING gate-reason field: a second store of
# gate state is the failure mode this wording guards against.
r=0; grep -qiE 'field the queue already has|gate reason the queue already stores' "$UQ" "$TR" || r=1
check $r "the tier is stored in the existing gate-reason field, not a parallel record"

echo "== Case D: the ship loop runs past the push =="
# A change that is committed and pushed is not shipped: there is no immutable reference to what
# went out, and nothing has yet demonstrated the new behaviour actually runs. These assertions pin
# the three steps that live BEYOND the push, because "pushed, therefore done" is the specific
# failure this skill exists to prevent and the easiest one to quietly re-introduce by trimming.
EU="$SKILLS/execute-unattended/SKILL.md"
r=0; grep -qiE '^5\..*[Tt]ag the version|\*\*Tag the version' "$EU" || r=1
check $r "the ship loop has a tag step"
r=0; grep -qiE 'Cut a release' "$EU" || r=1
check $r "the ship loop has a release step"
r=0; grep -qiE '\bDogfood' "$EU" || r=1
check $r "the ship loop has a dogfood step"

# Dogfooding is only meaningful if it is distinguished from the version check that precedes it --
# otherwise a reader satisfies it by re-reading the version they just wrote.
r=0; grep -qiE 'killed, timed out' "$EU" && grep -qiE 'UNKNOWN(\*\*)?, never as passing' "$EU" || r=1
check $r "a killed or timed-out suite is UNKNOWN, never passing"
r=0; grep -qiE 'version string.*(proves|evidence)|live and inert|live-and-inert' "$EU" || r=1
check $r "says a correct version string is not evidence the feature works"

# "When appropriate" must carry a criterion, or it collapses into always/never at the reader's whim.
r=0; grep -qiE 'appropriate.*(real judgement|not a euphemism)|how a consumer' "$EU" || r=1
check $r "gives a criterion for when a release is appropriate"

# Tag and release are PUBLIC actions, so the standing confirmation rule has to reach them. A bare
# "you may push" must not be readable as clearance for everything downstream of the push.
r=0; grep -qiE 'ship.loop depth|named depth|release mode' "$EU" || r=1
check $r "ship-loop authorization is asked to the repo's release mode, not a bare push yes"
r=0; grep -qiE 'release mode' "$SKILLS/autopilot/SKILL.md" || r=1
check $r "autopilot kickoff asks for the repo's release mode"
r=0; grep -qiE 'release mode' "$SKILLS/run-to-completion/SKILL.md" || r=1
check $r "the attended up-front pass asks for the repo's release mode"

# The merge step and the pre-merge dogfood are the 0.6.0 additions. An installer resolves the
# DEFAULT branch, so a pushed-but-unmerged change is not obtainable while every downstream step
# still reports success against the OLD version -- a green "confirmed live" that proves nothing.
# These assertions exist because that failure is invisible from inside the branch.
r=0; grep -qE '^6\. \*\*Land it on the branch consumers actually resolve' "$EU" || r=1
check $r "the ship loop has a default-branch/merge step as step 6"
r=0; grep -qiE 'pushed branch is not yet obtainable' "$EU" || r=1
check $r "says a pushed branch is not yet obtainable"
r=0; grep -qiE 'merging \*?in order to test\*? has (it|the loop) backwards|has the loop backwards' "$EU" || r=1
check $r "warns against merging in order to test"
r=0; grep -qiE '[Dd]ogfood it pre-merge|[Pp]re-merge \(step' "$EU" || r=1
check $r "the ship loop dogfoods pre-merge as well as post-distribution"
# The copy-vs-link trap and the derived-copy prohibition. Measured failure mode: when a source
# edit does not show up installed, the reflex is to edit the artifact cache directly -- which is
# silently overwritten by the next update. The pre-merge advice is actively harmful without these.
r=0; grep -qiE 'LINKS the checkout or COPIES it|links your checkout or copies' "$EU" || r=1
check $r "pre-merge advice says to establish link-vs-copy first"
r=0; grep -qiE 'already up to date' "$EU" || r=1
check $r "names the version-gated refresh that exits 0 having copied nothing"
r=0; grep -qiE 'edit the installed copy directly. Do not|derived state' "$EU" || r=1
check $r "forbids editing the installed/derived copy"

# The depth vocabulary was replaced by per-repo RELEASE MODES (design 2026-12-07). The ship loop is
# now authorized to the repo's mode; the old cut-off phrases must not come back.
r=0; grep -qiE "the repo's release mode" "$EU" || r=1
check $r "execute-unattended authorizes the ship loop to the repo's release mode"
r=0; grep -qiE 'release mode' "$SKILLS/autopilot/SKILL.md" || r=1
check $r "autopilot kickoff authorizes to the repo's release mode"
r=0; grep -qiE 'release mode' "$SKILLS/run-to-completion/SKILL.md" || r=1
check $r "the attended up-front pass offers the repo's release mode"
# Close-out must look for the specific shape: committed, pushed, and never landed.
r=0; grep -qiE 'unmerged branch|branch consumers resolve' "$SKILLS/close-out-the-run/SKILL.md" || r=1
check $r "close-out looks for work stranded on an unmerged branch"

# Stopping early is a legitimate outcome, but only if it is REPORTED as early rather than as done.
r=0; grep -qiE 'gate on that item|record the rest as a gate' "$EU" || r=1
check $r "an unavailable tag/release is a recorded gate, not a redefined done"
r=0; grep -qiE 'whole.*ship loop|name the step' "$SKILLS/close-out-the-run/SKILL.md" || r=1
check $r "close-out verifies the ship loop ran to its end"

echo "== Case F: writing-execution-plans MOVED to lasting-plans as plan-airtight (v1.3.0) =="
# The layer lives with the plans it hardens now (waypoint run-to-completion-rename, user decision
# 2026-11-13). The old dir must be GONE and the move documented, so no reference dangles.
r=0; [ ! -e "$SKILLS/writing-execution-plans" ] || r=1
check $r "the writing-execution-plans dir is removed (no stale copy)"
r=0; grep -qiE 'plan-airtight|lasting-plans' CHANGELOG.md 2>/dev/null || r=1
check $r "the CHANGELOG records the move to lasting-plans:plan-airtight"

echo "== Case G: autopilot asks run scope as a neutral question =="
AP="$SKILLS/autopilot/SKILL.md"
r=0; grep -qiE 'scoped run' "$AP" && grep -qiE 'whole.queue run' "$AP" || r=1
check $r "autopilot offers both a scoped run and a whole-queue run"
r=0; grep -qiE 'neither (is )?(labelled |marked )?recommended|equally legitimate' "$AP" || r=1
check $r "autopilot presents the two scopes as equals"
r=0; grep -qiE 'noticed, not touched' "$AP" "$SKILLS/close-out-the-run/SKILL.md" || r=1
check $r "a scoped run reports out-of-scope findings without touching them"

echo "== Case H: a long-running delegate is not idle-polled =="
r=0; grep -qiE 'while a delegate runs long|while a long.running delegate' "$EU" || r=1
check $r "execute-unattended covers the wait for a long-running delegate"
r=0; grep -qiE 'idle.poll' "$EU" && grep -qiE 'files? the delegate (will not|won.t) touch' "$EU" || r=1
check $r "it says: no idle-polling, interim work only in files the delegate will not touch"

echo "== Case I: every skill directory is named in the README table =="
# A skill that exists on disk but is absent from the README is invisible to a reader
# choosing what to invoke — the table is the inventory, so it must be derived-complete.
missing=""
for f in "$SKILLS"/*/; do
  name="$(basename "$f")"
  /usr/bin/grep -qF "\`$name\`" "$ROOT/README.md" || missing="$missing $name"
done
r=0; [ -z "$missing" ] || r=1
check $r "every skills/ dir appears in README.md (missing:${missing:- none})"

echo "== Case J: the ship policy has ONE home (ship-config/references/policy.md) =="
# The option lists live only in policy.md (D5); the skills point at it; onboarding and the hold
# flows are keyed on their numbered step headings so a second occurrence elsewhere cannot satisfy
# them (D4).
POL="$SKILLS/ship-config/references/policy.md"
r=0; [ -f "$POL" ] || r=1; check $r "skills/ship-config/references/policy.md exists"
for m in "Local-only" "Branch backup" "Dev push" "Pre-release" "Full ship"; do
  r=0; grep -qF "$m" "$POL" 2>/dev/null || r=1; check $r "policy.md names the mode: $m"
done
for k in "Tags and releases" "Tags only" "Neither"; do
  r=0; grep -qF "$k" "$POL" 2>/dev/null || r=1; check $r "policy.md names the mark: $k"
done
# the never-remembered rule sits UNDER the Local-only entry, not anywhere in the file
r=0
awk '/Local-only/{f=1} f && /never written/{ok=1} /^## /{if (f && !ok) exit 1} END{exit ok?0:1}' "$POL" 2>/dev/null || r=1
check $r "the 'never written' rule sits under the Local-only entry"
r=0; grep -qF 'umbrella' "$POL" 2>/dev/null && grep -qF 'fix' "$POL" 2>/dev/null || r=1
check $r "policy.md holds the lint/real-bug table (umbrella | fix)"
SC="$SKILLS/ship-config/SKILL.md"
r=0; grep -qF -- '--policy-missing' "$SC" 2>/dev/null || r=1; check $r "ship-config's Onboard step names --policy-missing"
r=0; grep -qF 'only the missing keys' "$SC" 2>/dev/null || r=1; check $r "onboarding asks only the missing keys"
r=0; grep -qF 'release-shaped dogfood' "$SC" 2>/dev/null || r=1; check $r "the Lift step names the release-shaped dogfood"
r=0; grep -qF -- '--record-dogfood' "$SC" 2>/dev/null || r=1; check $r "the Lift step runs --record-dogfood"
r=0; grep -qF 'own message' "$SC" 2>/dev/null || r=1; check $r "the Lift step requires the user's own message"
# D5 DETECT: the mode table appears in NO other shipped surface
r=0; [ "$(grep -rlF '| Branch backup |' "$SKILLS" "$ROOT/hooks" "$ROOT/README.md" 2>/dev/null | tr '\n' ' ')" = "$POL " ] || r=1
check $r "the mode table lives only in policy.md (grep -rl '| Branch backup |')"

echo "== Case K: the run skills point at the ship policy (design 2026-12-07) =="
# Keyed on the NUMBERED steps (D4), not on any occurrence of a phrase. step_block extracts one
# numbered step's text so a second mention elsewhere cannot satisfy the check.
step_block() {  # step_block <file> <section-heading-regex> <n> — the n-th numbered step INSIDE that section
  awk -v re="$2" -v n="$3" '
    $0 ~ re { insec=1 }
    insec && /^[0-9]+\./ { i++ }
    insec { if (i == n) print }
  ' "$1"
}
RTC="$SKILLS/run-to-completion/SKILL.md"; AP="$SKILLS/autopilot/SKILL.md"
SHIP="$SKILLS/ship-it/SKILL.md"; CLOSE="$SKILLS/close-out-the-run/SKILL.md"
s1=$(step_block "$RTC" 'If the user takes the mode' 1)
r=0; grep -qF -- '--policy-missing' <<<"$s1" || r=1
check $r "run-to-completion step 1 detects missing config via --policy-missing"
r=0; grep -qF 'ship-config/references/policy.md' "$RTC" || r=1
check $r "run-to-completion points at the policy reference"
s3=$(step_block "$AP" '^## Kickoff' 3)
r=0; grep -qF 'never stored' <<<"$s3" || r=1
check $r "autopilot step 3 asks the run-scoped real-bug question (never stored)"
r=0; grep -qF 'onboard this repo' <<<"$s3" || r=1
check $r "a repo met mid-run is onboarded, not guessed (G1: onboard this repo)"
r=0; grep -qF 'ship-config/references/policy.md' "$AP" || r=1
check $r "autopilot points at the policy reference"
s3=$(step_block "$SHIP" '^## The flow' 3)
r=0; grep -qF 'release mode' <<<"$s3" || r=1
check $r "ship step 3 offers the release modes (repo's first)"
r=0; grep -qiE 'every time' <<<"$s3" || r=1
check $r "ship still asks the mode question every time"
r=0; grep -qF 'ship-config/references/policy.md' "$SHIP" || r=1
check $r "ship points at the policy reference"
r=0; grep -qF "the repo's release mode" "$EU" || r=1
check $r "execute-unattended authorizes to the repo's release mode"
r=0; grep -qF 'ship-config/references/policy.md' "$EU" || r=1
check $r "execute-unattended points at the policy reference"
# close-out: deferred real bugs FIRST in the wrap, and a held branch is never "pushed but never landed"
r=0; dl=$(grep -niF 'deferred real bugs' "$CLOSE" | head -1 | cut -d: -f1); wl=$(grep -nF 'A GATED list' "$CLOSE" | head -1 | cut -d: -f1)
[ -n "$dl" ] && [ -n "$wl" ] && [ "$dl" -lt "$wl" ] || r=1
check $r "close-out lists deferred real bugs before the gated list"
r=0; grep -qF 'held for release approval' "$CLOSE" || r=1
check $r "a held branch is reported held, not unlanded"
r=0; grep -qF 'ship-config/references/policy.md' "$CLOSE" || r=1
check $r "close-out points at the policy reference"
# the old depth cut-off phrase stays dead
r=0; [ "$(grep -r 'through push / through merge' "$SKILLS" 2>/dev/null | wc -l | tr -d ' ')" = "0" ] || r=1
check $r "the depth cut-off phrase is gone everywhere"

echo "== Case: unattended child sessions never wait on a desktop start card =="
# A desktop child started on Claude's own initiative waits on a card nobody clicks in an unattended
# run (user 2026-12-25: "a real dealbreaker for unattended runs"). Each pin keys on the new
# subsection or the kickoff sentence itself, so a stray mention elsewhere cannot keep it green.
EUC="$(awk '/^### Starting child sessions/{f=1;next} f&&/^##/{exit} f' "$SKILLS/execute-unattended/SKILL.md")"
r=0; [ -n "$EUC" ] || r=1
check $r "execute-unattended has a 'Starting child sessions' subsection"
r=0; grep -qF 'child-session grant' <<<"$EUC" && grep -qF 'never stored' <<<"$EUC" || r=1
check $r "the child-session grant is per run, never stored"
r=0; grep -qF 'kickoff turn' <<<"$EUC" || r=1
check $r "foreseeable children start in the kickoff turn"
r=0; grep -qF 'launch-claude-session --surface terminal' <<<"$EUC" || r=1
check $r "a child needed later goes through launch-claude-session --surface terminal"
# --surface auto follows the CALLER: from Desktop it opens a draft that waits for Send — a card again
r=0; grep -qiE 'never `--surface auto`' <<<"$EUC" || r=1
check $r "the Desktop-draft surface is ruled out for unattended children"
r=0; grep -qF 'Never leave a card waiting' <<<"$EUC" && grep -qF 'G1' <<<"$EUC" || r=1
check $r "no route open -> a G1 gate, never a waiting card"
r=0; grep -qE 'child-session grant.*never stored' "$SKILLS/autopilot/SKILL.md" || r=1
check $r "autopilot kickoff asks the child-session grant"
r=0; grep -qE 'child-session grant.*never stored' "$SKILLS/run-to-completion/SKILL.md" || r=1
check $r "run-to-completion asks the child-session grant up front"

echo; echo "PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
