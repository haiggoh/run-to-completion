#!/usr/bin/env bash
# run-to-completion — SessionStart hook.
#
# Stateless: emits ONE JSON object carrying a one-line, MODEL-ONLY nudge
# (hookSpecificOutput.additionalContext). No markers, no reconciliation, no
# user-visible banner — purely REACTIVE, meant to fire the skill at the moment
# an elaborate multi-step task or an explicit autonomy request comes up.
#
# Pure bash (3.2-compatible); no jq/python dependency at runtime.

set -uo pipefail

# --- pure-bash JSON string escaper (bash 3.2 verified) ---
json_escape() {
  local s=$1
  s=${s//\\/\\\\}    # backslash -> \\  (MUST run first)
  s=${s//\"/\\\"}    # "         -> \"
  s=${s//$'\n'/\\n}  # newline   -> \n
  s=${s//$'\t'/\\t}  # tab       -> \t
  s=${s//$'\r'/\\r}  # CR        -> \r
  printf '%s' "$s"
}

NUDGE="🏃 run-to-completion: when facing an elaborate multi-step plan or several open projects AND you've reached a phase where you have most of the info you need, OR the user says 'autonomous' / 'continuous' / 'full auto' / 'run to completion' — proactively OFFER to execute continuously and autonomously: no stopping between steps. If they take that mode: ask any genuinely blocking, matter-of-taste questions UP FRONT, then proceed; fold any prompts you would otherwise send mid-run into the next natural task seam instead of stopping; reserve mid-run stops for decisions that truly can't be weighed with pros and cons (otherwise decide and note it). This does NOT relax the separate rule about confirming destructive or hard-to-reverse actions (deletes, force-pushes, publishing) — autonomy covers routine step-by-step continuation, not skipping those checks; so authorize the SHIP LOOP to the repo's release mode up front — branch backup / dev push / pre-release / full ship, see the ship-config skill — rather than reading 'you may push' as covering what comes after it. Carry a shipped change all the way: verify, DOGFOOD PRE-MERGE from the branch whenever the delivery mechanism can consume a local checkout (merging in order to test has it backwards) — but check whether that route LINKS or COPIES your checkout, because a copy plus a version-gated refresh reports 'already up to date', exits 0 and copies NOTHING, so you test the old behaviour while every command succeeds; and NEVER edit the installed/derived copy (a plugin or package cache) to make a test pass — the next update overwrites it silently, so the change can neither ship nor be trusted, and a sandbox refusing that write is not a permissions problem to work around but a sign the loop is wrong, bump the version EVERYWHERE it is stated, commit, push, MERGE to the branch consumers actually resolve — an installer fetches the DEFAULT branch, so a pushed branch is not yet obtainable and the refresh/confirm steps will happily verify the OLD version and report success — TAG it, and the moment the tag is pushed VERIFY THE UPDATE IS VISIBLE: run get-haiggoh plan — or run-to-completion's own fallback, hooks/check-tag-visibility.py <repo-url> <installed-version>, when get-haiggoh is not installed or unresponsive — and confirm it reports the new version — the check fetches the HEAD manifest, so a manifest that disagrees with the tag (conflict markers, an unbumped version surface) reads as NO update, a broken release hiding behind a successful-looking push; if the check does not see it, STOP and correct before continuing — align every version surface, then move the tag onto the corrected commit and say plainly that it moved (a broken update is worse than having shipped nothing at all); but re-check ONCE after a short delay first, because a read seconds after the push sits inside the host's propagation window (measured 2026-10-14: raw + ls-remote served the pre-push state for about a minute) and a stale negative is not a verdict — cut a RELEASE when that is how a consumer obtains or learns about the change, refresh the installed copy, confirm it is live there — and then DOGFOOD it, exercising the new behaviour through the installed copy against real state. A correct version string proves the copy arrived, not that the feature works: live-and-inert looks identical from the version number, so stopping at 'confirmed live' is the usual miss. If the request covers a whole standing QUEUE of open items to clear unattended (rather than a plan already in view in this conversation), start at the 'autopilot' skill, which sequences triage-for-autonomy then execute-unattended then close-out-the-run as an explicit checklist. If instead the user is present and wants to clear the BLOCKED items, that is 'ungate-queue' — and that pass is narrow ON PURPOSE: ask the one question that releases each item cheapest-gate-first, RECORD the answer on the item, and move on WITHOUT doing the work you just unblocked; the released work belongs to a later autopilot run. For any step needing a REAL terminal — a sudo or password prompt, an interactive login, a session the user should watch or a new interactive Claude session — use run-in-terminal / launch-claude-session (skill: terminal-handoff), which return a VERIFIED outcome; never approximate them with a headless or backgrounded run. rtc's single-repo ship loop is /ship-it — /ship is now Claude Code's built-in PR command, not ours."

printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' \
  "$(json_escape "$NUDGE")"
