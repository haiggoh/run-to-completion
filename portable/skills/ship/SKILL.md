---
name: ship
description: 'Use when the user wants to ship ONE branch of ONE repo right now — "/ship", "ship this worktree", "ship the branch I am on". Infers the worktree and branch from the current session (AskUserQuestion only when sitting on the default branch with unmerged branches, or outside any repo), derives the version and release title, then runs that repo''s bin/rtc-ship.sh end to end — gates, merge to the default branch, tag, release, refresh of the plugin, dogfood — and relays every phase verdict. For a whole queue unattended use autopilot; for editing a repo''s rtc-ship.json use ship-config.'
---

# ship — one branch, one repo, shipped all the way out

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
     fails unrun when the reap deletes the cwd.
2. **Version and title — derived, not asked.** Read the target repo's declared manifest
   (rtc-ship.json `manifest`, default `.claude-plugin/plugin.json`) and its top CHANGELOG
   entry: version = `X.Y.(Z+1)`; title = the CHANGELOG entry's text after the date, else
   the first line of `git log <default>..HEAD`. Print both. AskUserQuestion only when the
   derivation is genuinely ambiguous (header "Version/title", first option "use the
   derived `<version>` / `<title>`"). Never bump version surfaces on the ship branch
   yourself — pass the version to rtc-ship and let `--bump-versions` rewrite them after
   the rebase (obs 0197).
3. **Which release mode — asked every time.** AskUserQuestion, header "Mode", options = the five
   release modes with the repo's configured mode FIRST (as recommended); the table lives in
   `ship-config/references/policy.md` — point at it, never restate it. Onboard first when the
   config is missing (`--policy-missing` → `ship-config`). A mode that stops at Branch backup
   or Dev push leaves nothing obtainable by installers — say so when the user picks one.
   **Ask it when the ship joins the plan, not when its loop is about to run.** If anything stands
   between now and the launch (a peer session, CI, a review, a long gate), ask it
   during that wait, batched with any other known human question, while the user is still there:
   asked at launch, it can meet an empty room (2026-12-08: asked after the user left, ~6 h idle).
   If the repo, branch or version changes after you asked, ask again before the launch. Run the
   cheap gates during the wait too (`--test-only`, which includes the pre-flight pin checks, or
   the quick `--versions-only`), and once more right before the real run, because pins drift.
4. **Run it.** `cd` to the canonical checkout FIRST, as its own foreground call — the reap
   refuses a shell standing inside the worktree it deletes. Then launch the ship in the
   background to a FRESH log per run, and in the same response launch the vendored watcher on
   that log, so the first failure line wakes you immediately instead of at the end of a doomed
   gate retry:
   `bash "$CLAUDE_PLUGIN_ROOT/scripts/rtc-ship.sh" <worktree-dir> <version> "<title>" > "$L" 2>&1; rc=$?; echo "EXIT:$rc" >> "$L"; exit $rc`
   (append `--no-reap` only when the user asked to keep THIS ship's branch; a standing preference
   is `"reap": false`, set via ship-config per repo or in the template; never use it to get past
   the standing-shell refusal — `cd` out instead) — `rc=$?; …; exit $rc` makes
   the background task's own exit the ship's real rc (a trailing `echo "EXIT:$?"` alone exits 0,
   so the run_in_background notice always reported success). Both launches with
   `run_in_background`, and the watcher:
   `${CLAUDE_PLUGIN_ROOT}/scripts/watch-until --file-regex "$L" '(?m)✖|^EXIT:' --deadline 90m`
   plus, also in the same response, a SILENCE watcher, because a hang prints no `✖` (2026-12-13:
   a self-exec'ing door-kit shim sat 17 min with the `✖` watcher silent):
   `${CLAUDE_PLUGIN_ROOT}/scripts/watch-until --cmd "grep -aq '^EXIT:' \"$L\" || [ -n \"\$(find \"$L\" -mmin +10)\" ]" --deadline 90m`
   It fires when the ship ends (`^EXIT:` in "$L") or when "$L" has not changed for 10 min. A
   silence is a wake-up, not a verdict: a long gate keeps the ship log quiet while its own gate log
   grows. So check the gate log rtc-ship named. If it still grows, re-arm the silence watcher. If
   not, report the hang (rtc-ship's watchdog ends a silent gate after 2× `stall_seconds` even when
   it burns CPU).
   On the watcher's DETECTED with a `✖`: read the FAILED/`✖` lines in "$L", report them,
   `TaskStop` the ship only if it is still running (with fail-fast it normally already
   exited), confirm nothing was published (`git ls-remote` the default branch and the tag),
   fix, then relaunch ship AND watcher the same way. On a non-zero EXIT, report the failing
   phase and the tail the script already printed, and STOP — do not retry blindly; say what
   has to be fixed first (a red gate, a dirty canonical checkout, a version-surface split).
5. **Inspection modes first, when asked:** `--which-config` (what the repo resolves
   today), `--versions-only` / `--check-versions` (the gate alone, writes nothing),
   `--bump-versions <dir> <version>` (rewrite only the declared surfaces, then run the
   repo's `.rtc/post-bump.sh` if present). Offer these as
   a first AskUserQuestion choice when the user says "check" rather than "ship".
   After every `--bump-versions`, **show the CHANGELOG diff** (`git diff CHANGELOG.md`) before
   shipping — the version check reads the first VERSIONED heading, so a populated
   `[Unreleased]` left above it ships placeholder notes (obs 0208; the door now also refuses
   that shape via `rtc_changelog.py check`).

## Rules that still apply

- **Dogfooding a hook change (obs 0194):** feed the INSTALLED script the hook's stdin JSON as
  the verdict, and remember the shipping session's own live calls still hit the PRE-install
  hook — a pass/fail there is no verdict. The real end-to-end check is a FRESH session
  (`launch-claude-session`).
- The canonical checkout must be clean on the default branch when the config sets
  `require_default_branch_checkout` — back up any foreign dirt byte-identically, never
  discard it. Before shipping from a worktree, leave it: the session cwd must not be inside
  the worktree the reap deletes (rtc-ship refuses, exit 2 — obs 0197). A ship that skipped the
  reap ends with `PERMANENT` and the kept worktree/branches: relay those lines to the user as
  redundant leftovers and ask whether to prune them — never report them as clean.
- Never force-push; a published tag that is wrong moves only with the user's explicit
  approval (delete + recreate), otherwise fix forward in the next version.
- **Preparing the next release while its predecessor is still in review.** If release B must contain release A and B's branch is already pushed, merge A's branch into B (never rebase B: it is published) and run B's gate and review in parallel. Gate B's ship on A's TAG existing (`git ls-remote --tags`), never on A's branch; after A ships, merge the default branch into B once more and re-gate if A's tip moved. The ship's own rebase onto the default branch then drops the merge commit and the already-shipped commits by itself.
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
"🏃 ship:" so the user can see which plugin just became active.
