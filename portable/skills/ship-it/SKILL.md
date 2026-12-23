---
name: ship-it
description: 'Use when the user wants to ship ONE branch of ONE repo now, in whatever release mode its rtc-ship.json sets — "/ship-it", "ship it", "ship this", "ship this release", "ship this branch", "ship this worktree", "ship the branch I am on", "run the ship loop", "shipping loop", "cut a release", "push the branch to dev", "back up this branch". Not Claude Code''s built-in /ship (that one pushes a PR, reviews it and watches it). Infers the worktree and branch from the current session (AskUserQuestion only when sitting on the default branch with unmerged branches, or outside any repo), derives the version and release title, then runs that repo''s bin/rtc-ship.sh end to end — gates, merge to the default branch, tag, release, refresh of the plugin, dogfood — and relays every phase verdict. For a whole queue unattended use autopilot; for editing a repo''s rtc-ship.json use ship-config.'
---

# ship-it — one branch, one repo, shipped all the way out

`rtc-ship.sh` owns the loop; this skill owns the conversation around it: infer what can
be inferred from the session, ask only what genuinely needs a human, run the loop, relay
the verdicts. It does not re-implement any loop step.

## The flow

1. **Which worktree/branch — inferred first, asked only when ambiguous.** Resolve the
   session's own location: `git rev-parse --show-toplevel` and `git branch --show-current`.
   - Inside a repo on a NON-default branch → that worktree and branch are the ship
     target. State them ("shipping `<branch>` in `<toplevel>`") and move on — no question.
   - Inside a repo ON the default branch → list the unmerged branches
     (`git branch --no-merged <default>` plus `git worktree list`) and AskUserQuestion
     which one to ship (header "Branch", option labels `<branch> — <worktree path>`).
   - Not inside any repo at all → AskUserQuestion for the repo path (header "Repo",
     free-text Other), then pick the worktree from `git -C <path> worktree list`.
   The default branch is resolved, never assumed (`bin/rtc-ship.sh --which-config`),
   and a worktree is the only safe ship target — never the canonical checkout.
   - **Preflight the cwd (the reap):** the loop reaps the target worktree at the end and
     refuses up front (exit 2, "a shell is standing inside it") while any shell's cwd —
     including this session's — is inside it. Before running the loop, `cd` to the canonical
     checkout as its OWN foreground call (a `cd` inside a `run_in_background` command does
     not move the session cwd), then pass the worktree as the argument. After arming a
     background ship, `cd ~` as its own command immediately, or the next foreground command
     fails unrun when the reap deletes the cwd. In a harness that PINS the session cwd (a
     foreground `cd` resets — 2026-12-16, free-session lane), the remedy
     cannot run: launch via run-in-terminal instead — a real Terminal window has clean
     ancestry, so the PPID walk passes and the reap stays on.
2. **Version and title — derived, not asked.** Read the target repo's declared manifest
   (rtc-ship.json `manifest`, default `.claude-plugin/plugin.json`) and its top CHANGELOG
   entry: version = `X.Y.(Z+1)`; title = the CHANGELOG entry's text after the date, else
   the first line of `git log <default>..HEAD`. Print both. AskUserQuestion only when the
   derivation is genuinely ambiguous (header "Version/title", first option "use the
   derived `<version>` / `<title>`"). Never hand-edit version surfaces on the ship branch
   (obs 0197) — and the version must already be DECLARED there when the ship runs: the
   pre-flight refuses otherwise ("fix the argument or bump the tree"). So first
   `rtc-ship.sh --bump-versions <worktree> <version> "<title>"`, write the real CHANGELOG
   body over its placeholder, commit and push, then ship (obs 0258; lost twice).
3. **Which release mode — asked every time.** AskUserQuestion, header "Mode", options = the five
   release modes with the repo's configured mode FIRST (as recommended); the table lives in
   `ship-config/references/policy.md` — point at it, never restate it. Onboard first when the
   config is missing (`--policy-missing` → `ship-config`). A mode that stops at Branch backup
   or Dev push leaves nothing obtainable by installers — say so when the user picks one.
   **Ask it when the ship joins the plan, not when its loop is about to run.** If anything stands
   between now and the launch (a peer session, CI, a gate), ask it
   during that wait, batched with other human questions, while the user is still there —
   asked at launch, it can meet an empty room (2026-12-08: ~6 h idle).
   If the repo, branch or version changes after you asked, ask again before the launch. Run the
   cheap gates during the wait (`--test-only` or the quick `--versions-only`) and once more
   right before the real run — pins drift.
4. **Run it.** `cd` to the canonical checkout FIRST, as its own foreground call — the reap
   refuses a shell standing inside the worktree it deletes. Then launch the ship in the
   background to a FRESH log per run, and in the same response launch the vendored watcher on
   that log, so the first failure line wakes you immediately instead of at the end of a doomed
   gate retry:
   The gates inherit YOUR PATH (the floor gate prepends only its interpreter shim): the
   repo's floor/gate tools must resolve from the calling shell — a bare login shell fails
   the floor gate with `command not found`. Export the missing bin dir and prove it with
   `--test-only` first (2026-12-16: floor-sandbox.sh).
   `bash "$CLAUDE_PLUGIN_ROOT/scripts/rtc-ship.sh" <worktree-dir> <version> "<title>" > "$L" 2>&1; rc=$?; echo "EXIT:$rc" >> "$L"; exit $rc`
   (append `--no-reap` only when the user asked to keep THIS branch; a standing `"reap": false`
   is set via ship-config; never use it to bypass the standing-shell refusal — `cd` out
   instead) — `rc=$?; …; exit $rc` makes the background task's exit the ship's real rc (a
   trailing `echo "EXIT:$?"` exits 0 and the notice always reported success). Both launches with
   `run_in_background`, and the watcher:
   `${CLAUDE_PLUGIN_ROOT}/scripts/watch-until --file-regex "$L" '(?m)✖|^EXIT:' --deadline 90m`
   plus, also in the same response, a SILENCE watcher, because a hang prints no `✖` (2026-12-13:
   a hang sat 17 min with the `✖` watcher silent):
   `${CLAUDE_PLUGIN_ROOT}/scripts/watch-until --file-regex "$L" '^EXIT:' --stall 10 --deadline 90m`
   It fires DETECTED when the ship ends (`^EXIT:` in "$L") or STALL (exit 4) when "$L" has not
   changed for 10 min. A silence is a wake-up, not a verdict — a long gate keeps the ship log
   quiet while its own gate log grows: check the gate log rtc-ship named; if it still grows,
   re-arm the silence watcher; if not, report the hang (the watchdog ends a silent gate after
   2× `stall_seconds`).
   On a DETECTED `✖`: read the FAILED/`✖` lines in "$L", report them, `TaskStop` the ship only if it is still running
   (fail-fast normally exited it), confirm nothing was published (`git ls-remote` the default branch and tag), fix,
   relaunch ship AND watcher. On a non-zero EXIT: report the failing phase and the printed tail, STOP —
   do not retry blindly; say what must be fixed first (a red gate, a dirty canonical checkout, a version-surface split).
5. **Inspection modes first, when asked:** `--which-config` (what the repo resolves
   today), `--versions-only` / `--check-versions` (the gate alone, writes nothing),
   `--bump-versions <dir> <version>` (rewrite only the declared surfaces, then run the
   repo's `.rtc/post-bump.sh` if present). Offer these as
   a first AskUserQuestion choice when the user says "check" rather than "ship".
   After every `--bump-versions`, **show the CHANGELOG diff** (`git diff CHANGELOG.md`) before
   shipping — the version check reads the first VERSIONED heading, so a populated `[Unreleased]`
   above it ships placeholder notes (obs 0208; the door also refuses that shape).

## Rules that still apply

- **A hand-rolled pre-launch tag guard probes existence by OUTPUT EMPTINESS** —
  `[ -n "$(git ls-remote origin refs/tags/<tag>)" ]` — never `git ls-remote origin --exit-code
  <ref>`: with the flag after the repository argument git silently ignores it and returns 0 for
  a MISSING ref too (git 2.56.1, measured 2026-12-21: two ship runs falsely aborted on it,
  driving an unnecessary version renumber). Flags BEFORE the repo arg work — rtc-ship's own
  ls-remote calls use that form — but the emptiness probe is position-safe; prefer it.
- **Dogfooding a hook change (obs 0194):** feed the INSTALLED script the hook's stdin JSON as
  the verdict — the shipping session's own live calls still hit the PRE-install hook, so a
  pass/fail there is no verdict; the real end-to-end check is a FRESH session
  (`launch-claude-session`).
- The canonical checkout must be clean on the default branch when the config sets
  `require_default_branch_checkout` — back up any foreign dirt byte-identically, never
  discard it. Before shipping from a worktree, leave it: the session cwd must not be inside
  the worktree the reap deletes (rtc-ship refuses, exit 2 — obs 0197). A ship that skipped the
  reap ends with `PERMANENT` and the kept worktree/branches: relay them to the user as
  redundant leftovers and ask whether to prune — never report them as clean.
- Never force-push; a published tag that is wrong moves only with the user's explicit
  approval (delete + recreate), otherwise fix forward in the next version.
- **Preparing the next release while its predecessor is still in review:** merge A's branch
  into B (never rebase B — it is published), run B's gate and review in parallel, gate B's
  ship on A's TAG (`git ls-remote --tags`), and merge the default branch into B once more
  after A ships (worked example: `references/next-release-during-review.md`).
- Ask the release-mode question every time — an earlier "you may push" does not cover the
  merge, tag or release the repo's deeper modes perform.
- No known errors at release (user rule 2026-11-01): the full gate suite runs on the
  exact tree being tagged; a pre-existing failure found mid-work is fixed or the release
  is held — never shipped around, and never shipped as a "known issue" note.
- A STALLED gate is retried once automatically (read `<log>.attempt1.stall` for the cause);
  never hand-run gates with `RTC_SKIP_TESTS=1` to get past one — use
  `rtc-ship.sh --test-only <worktree>`.

## When NOT to use

- A whole standing queue to clear unattended — that is `autopilot`.
- Editing or inspecting a repo's `rtc-ship.json` — that is `ship-config`.
- A repo with no `bin/rtc-ship.sh` — say so and stop; do not improvise a loop by hand.
- The user only wants to read state (no ship intended) — use the inspection modes in
  step 5 and stop there.

## Branding (🏃)

When you begin working under this skill, lead your first substantive reply with
"🏃🚢 ship-it:" so the user can see which plugin just became active.
