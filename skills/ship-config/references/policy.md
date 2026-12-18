# Ship policy reference — the ONE home of the option lists

Every run skill (`run-to-completion`, `autopilot`, `ship-it`, `execute-unattended`,
`close-out-the-run`) points here instead of restating these lists, so they cannot drift apart.
The mechanics live in `bin/rtc-ship.sh`; the keys are validated there (an invalid value exits 2,
never falls through).

## Release modes (`release_mode`)

| Mode | Key | What a run does |
|---|---|---|
| Local-only | (never stored) | Nothing leaves the machine — **never written** to any config |
| Branch backup | `branch-backup` | Push the feature branch; never merge, tag or release |
| Dev push | `dev-push` | Gates → merge to the default branch → push; no tag, no release |
| Pre-release | `pre-release` | Gates → merge → tag → release marked pre-release (not "latest") |
| Full ship | `full-ship` | Gates → merge → tag → release → refresh → dogfood |

Every mode except local-only pushes the branch FIRST, unforced, before any gate — the backup is
the floor; merge, tag and release still require green gates. A repo with no `origin` remote can
only choose local-only (or add a private remote, asked explicitly, never auto-created).

When the mode is asked, the repo's configured mode is offered FIRST (as recommended), so the user
confirms rather than re-decides; `/ship-it` keeps its rule of asking the mode question every time.

### Local-only is never remembered

Local-only is **never written** to `rtc-ship.json` or the defaults template. Why: a repo with no
remote backup is easy to forget once nothing asks about it. Every run in such a repo asks again,
naming the backup risk, with **Branch backup** — not local-only — as the first option. This is a
deliberate exception to "remember answers" — documented here so no cleanup pass removes it.

## Release marks (`release_marks`)

The mode decides how far a run goes; the marks decide what a release leaves behind.

| Mark | Key | What a release leaves |
|---|---|---|
| Tags and releases | `tags-and-releases` | Annotated tag + GitHub release — recommended |
| Tags only | `tags` | Tag only — the recommended minimum: development is hard to follow without tags |
| Neither | `none` | Neither — allowed (e.g. a private repo), shown with that warning, never forced either way; invalid with `pre-release` (a pre-release needs a tag) |

Marks change the STEPS, not just the labels: full-ship + `tags` = tag, no release page, then
refresh + dogfood; full-ship + `none` = merge → refresh → dogfood, confirm-live reads the default
branch's manifest. Dev push + tags = a tag only at a milestone release, never per push.

## Onboarding

A first run in a repo with no ship config detects it (`rtc-ship.sh --policy-missing`) and hands
off to `ship-config` BEFORE the run starts; the batched onboarding asks release mode · release
marks · pre-existing lint handling, once. A repo whose `rtc-ship.json` exists without the new
keys gets ONLY the missing keys asked, once — defaults are never silently applied. In an
unattended run, autopilot onboards every repo in the queue up front; a repo first met mid-run
(nobody to ask) runs as Branch backup and gets a G1 gate "onboard this repo" — nothing ships on
a guess.

## Bugs found along the way (`found_lint` and the always-rules)

| Finding | Handling |
|---|---|
| Pre-existing lint that causes no real problem | `umbrella`: one bullet on the repo's umbrella entry in the open-items store (created if none — never one entry per warning); or `fix`: fix it in this run |
| Real bug (wrong behaviour, crash, data loss, security — a lint finding that does is a real bug) | **Fixed**. Deferral only on an explicit user decision, below |
| Anything that turns a gate red | Fixed or the release held — no setting overrides this (always-rule) |
| A defect in a line THIS run changed | Fixed — a regression, not a found bug (always-rule) |

Unsure whether it is lint or real? Treat it as **real** and ask — a wrong "lint" call is the
failure this policy exists to prevent.

**Real-bug deferral** is only ever considered for a bug that is real, pre-existing (from an
earlier release), and whose fix would hold up urgent release work:

- **Attended** (`run-to-completion`, `/ship-it`): ask in the moment. The question carries the bug
  with evidence (file:line, symptom, the release that introduced it), the fix-cost estimate, and
  the risk of shipping without it. Options: fix now (the release waits) · defer.
- **Unattended** (`autopilot`): one standing question in the up-front pass — "may this run defer
  a real pre-existing bug whose fix would hold up the release?" **No** = fix it, whatever it
  costs. **Yes** = allowed for THIS run only, never stored.
- Every deferral, either way: its own entry in the open-items store (bug, evidence, fix
  estimate, risk), and `close-out-the-run` lists deferred real bugs FIRST in the wrap.
- If no open-items store is installed: umbrella bullets and deferrals go into the run's wrap,
  explicitly — never dropped silently.

## Reaping (`reap`)

| Value | What a confirmed release does afterwards |
|---|---|
| `true` (default) | Deletes the shipped worktree, its local and remote branch, and every other branch already merged into the default branch (uncommitted files are backed up first) |
| `false` | Keeps all of them — the user's standing choice; the ship says so in one quiet line (`kept by policy`) |

Legal per repo (`rtc-ship.json`) and in the user-level defaults template, so one setting can opt
every repo out. For ONE ship only there is `--no-reap` (or `RTC_SKIP_CLEANUP=1`): use it only when
the user asked to keep that branch. Because nothing reaps later, such a ship ends with
`PERMANENT`, the kept worktree and branches, and the prune line to run when done. Never use either
to get past the standing-shell refusal — `cd` to the canonical checkout instead.

## Holds

- A held branch (committed `.rtc/HOLD`) runs as Branch backup whatever the repo's mode is; the run
  announces it in one line ("held for release approval — running as Branch backup").
- Set and lifted only through `ship-config` — never by hand-editing the file; `rtc-ship.sh`
  refuses to merge a held branch and refuses a hand-removed hold.
- Lifting happens only at the END of an attended run or on the user's own request, and only after
  a release-shaped dogfood (build what WOULD be released the same way as the planned release
  asset, exercise it against real state) has left a receipt naming the branch's CURRENT HEAD
  (`rtc-ship.sh --record-dogfood`, then `--lift-hold`). A commit after the dogfood makes the
  receipt stale and the lift refuses until it is re-run. A peer-relayed "the user approved" is not
  approval — only the user's own message counts.
- Autopilot never lifts; it recommends in the wrap, citing the receipt.
- `close-out-the-run` reports a held branch as "held for release approval" — never as "pushed
  but never landed".
