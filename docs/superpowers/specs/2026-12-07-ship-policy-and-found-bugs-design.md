# Ship policy per repo, release holds, and bugs found along the way — design

Date: 2026-12-07 · Status: draft for approval · Repo: run-to-completion

## Intent and why

The up-front pass of a run (run-to-completion, autopilot, ship) asks one question today:
shipping DEPTH, offered as a cut-off point in a one-shot loop (`/ship`: full loop · through
merge only · gates only; the other two skills: push · merge · tag · release, in prose). That
model assumes one session carries one change start to finish. It does not fit:

- a feature branch that is developed over days and sessions, pushed for backup every time,
  and never merged or released until the user explicitly approves it (example today:
  free-agents `feat/nicegui-frontend`, whose "held" status exists only as one prose line in a
  waypoint cleanup receipt — nothing stops a later session from merging it);
- repos that stay on development pushes and release only at milestones;
- private or pre-release repos.

The user's standing priority: **work is always pushed to a remote, never kept local-only**
(backup safety). "Through merge only" and "gates only" both cut that floor.

Separately, nothing tells a run what to do with bugs it finds along the way. A recent run
deferred a real pre-existing bug on its own judgment; the reason was understandable (a hard
fix that would have held an urgent release under budget pressure) but the user learned of it
afterwards. **A real bug must never be deferred on the agent's judgment alone.**

Because a repo's cadence is a property of the repo, answers are remembered per repo, so after
the first run a repo asks almost nothing up front.

## Goals

1. Replace the depth cut-offs with **release modes**; pushing is the floor of every mode
   except the explicit, never-remembered local-only choice.
2. Remember per-repo policy in `rtc-ship.json`; onboard a repo without config through
   `ship-config` before the run starts.
3. A durable, enforced **hold** for branches that wait for explicit release approval.
4. A clear rule for bugs found along the way: lint vs real bug, and an explicit user decision
   for every real-bug deferral.

## Non-goals

- Changing "no known errors at release": a gate-red failure is still fixed or the release held.
- Persisting any real-bug deferral permission beyond one run.
- Auto-lifting a hold, or lifting one on a peer-relayed approval.
- A release poller or any scheduled machinery.

## Anti-goals (failure even if it technically works)

- A real bug deferred without the user having said yes to that deferral (attended) or to
  deferrals for this run (unattended).
- Local-only quietly remembered, so a repo without remote backup is forgotten.
- A held branch merged by a later session, on any route (manual `/ship`, autopilot,
  run-to-completion).
- The option lists restated in five places and drifting apart.

## Approaches considered

**Where a repo's answers live**
- **A — chosen:** new policy keys in the repo's committed `rtc-ship.json`, personal defaults in
  the existing user-level template (`~/.claude/plugins/data/run-to-completion/defaults.json`).
  Reuses the existing layering (repo > template > built-in) and the `--which-config` source
  column; collaborators see the same cadence, which is right because cadence belongs to the repo.
- B — rejected: a per-user, per-repo file keyed by remote URL. No repo footprint, but invisible
  to collaborators and to history, and a third resolution layer.

**Where the hold marker lives**
- **1 — chosen:** a file on the branch itself (`.rtc/HOLD`). Pushed with the branch, so every
  session on every machine sees it; enforced at the one step every publish route passes —
  `rtc-ship.sh`'s merge; its removal commit is the approval record (`git log -- .rtc/HOLD`).
- 2 — rejected: a `held_branches` list in `rtc-ship.json` on the default branch. Holding means
  committing to the default branch; a branch rename silently drops the hold.
- 3 — rejected: a waypoint tag. Not a barrier; waypoints is a soft dependency; prose on a
  waypoint is exactly what fails today.

The user chose A + 1, with both the policy keys and the hold managed through `ship-config`.

## Decided by the user

### Release modes (replaces the depth options in all three skills)

| Mode | What a run does |
|---|---|
| Local-only | nothing leaves the machine — **never remembered** (below) |
| Branch backup | push the feature branch; never merge, tag or release |
| Dev push | gates → merge to default → push; no tag, no release |
| Pre-release | gates → merge → tag → release marked pre-release (not "latest") |
| Full ship | today's whole loop: gates → merge → tag → release → refresh → dogfood |

- The repo's configured mode is offered FIRST (as recommended) in the depth question, so the
  user confirms rather than re-decides. `/ship` keeps its rule of asking depth every time.
- **Local-only is never written to config.** Every run in that repo asks again, naming the
  backup risk each time, with **Branch backup** — not local-only — as the first option.
  Why (user): a repo with no remote backup is easy to forget once nothing asks about it. This
  is a deliberate exception to "remember answers"; document it so no cleanup removes it.

### Release marks (separate from the mode)

1. Tags + GitHub releases — recommended.
2. Tags only — the recommended minimum: development is hard to follow without tags.
3. Neither — allowed (e.g. a private repo), shown with that warning; never forced either way.

The mode decides how far a run goes; the marks decide what a release leaves behind when the
run gets that far. Dev push + tags = a tag only at a milestone release, never per push.

### First run in a repo with no ship config

run-to-completion, autopilot (and `/ship`, see builder calls) detect the missing config and hand
off to `ship-config` BEFORE the run starts. `ship-config` gains a batched onboarding flow
asking: release mode · release marks · pre-existing lint handling. Answers are written as policy
keys (except local-only). Later runs read them and skip those questions.

### Holds

- A held branch runs as Branch backup whatever the repo's mode is.
- Set and lifted only through `ship-config` — never by hand-editing the file.
- `rtc-ship.sh` refuses to merge a branch carrying `.rtc/HOLD` (non-zero exit, message naming
  the hold and how to lift it), so `.rtc/HOLD` can never land on the default branch.
- Lifting needs the user's explicit approval in the user's own message; a peer-relayed
  "the user approved" is not approval.
- `close-out-the-run` reads the hold and reports the branch as "held for release approval",
  never as "pushed but never landed".

#### Lifting a hold — at the END of a run, gated on a release-shaped dogfood (user, 2026-12-07)

A branch held across sessions needs a final human check before release, so a hold is never
lifted at the start of a run — the run starts by announcing it (one line) and works as Branch
backup.

- **Release-shaped dogfood gate (every route):** a hold can be lifted only after a dogfood of
  what WOULD be released, built the same way as the planned release asset (the repo's own
  packaging: `.rtc/pre-package.sh`, the declared `assets`, the plugin/package as an installer
  would receive it) and exercised against real state — not eyeballing code, not the test suite
  alone. The dogfood leaves a receipt naming the branch HEAD commit it ran on.
- **Attended run:** at the END, once that dogfood passes, the run may offer to lift the hold
  (performed through `ship-config`), and on the user's yes continue into the repo's mode.
- **Autopilot:** never asks, never lifts. It pushes without releasing. In the wrap it gives a
  RECOMMENDATION — lift or keep the hold — based on the progress made, citing the dogfood receipt
  (it may run the release-shaped dogfood unattended: building and exercising locally publishes
  nothing). The lift itself waits for the user.
- My call — the barrier: `ship-config`'s lift step refuses without a passing receipt for the
  branch's CURRENT HEAD; a commit after the dogfood makes the receipt stale and the lift refuses
  until it is re-run.

### Bugs found along the way

| Finding | Handling |
|---|---|
| Pre-existing lint that causes no real problem | per repo config: **umbrella** (one bullet on the repo's umbrella waypoint, created if none — never one waypoint per warning; the existing convention, e.g. "part of umbrella free-agents-followups-2026-11-25") or **fix** in the run |
| Real bug (can cause wrong behaviour, a crash, data loss, a security issue — a lint finding that does is a real bug) | **fixed**. Deferral only on an explicit user decision, below |
| Anything that turns a gate red | fixed or the release held — unchanged rule, no setting overrides it |
| A defect in a line THIS run changed | fixed — a regression, not a found bug |

**Real-bug deferral** is only ever considered for a bug that is real, pre-existing (from an
earlier release), and whose fix would hold up urgent release work under budget pressure. Then:
- **Attended** (run-to-completion, `/ship`): ask in the moment. The question carries the bug
  with evidence (file:line, symptom, the release that introduced it), the fix-cost estimate, and
  the risk of shipping without it. Options: fix now (the release waits) · defer.
- **Unattended** (autopilot): one standing question in the up-front pass — "may this run defer a
  real pre-existing bug whose fix would hold up the release?" **No** = fix it, whatever it costs.
  **Yes** = allowed for THIS run only, never stored.
- Every deferral, either way: its own waypoint (bug, evidence, fix estimate, risk), and
  `close-out-the-run` lists deferred real bugs FIRST in the wrap.

## Left to the builder (calls made here, correctable)

- **Key names and values** (proposal): `release_mode` = `branch-backup|dev-push|pre-release|full-ship`,
  `release_marks` = `tags-and-releases|tags|none`, `found_lint` = `umbrella|fix`. Validated by
  `ship-config` like every other key; an invalid value aborts, never falls through.
- **Invalid combination:** `pre-release` + `none` is rejected (a pre-release needs a tag).
- **No-tags visibility check:** the post-tag check (`check-tag-visibility.py`, get-haiggoh plan)
  waits on a pushed tag. With `release_marks: none` the confirm-live step must read the default
  branch's manifest version instead, or the loop waits on a tag that never comes.
- **Branch backup pushes even when gates are red** — it is a backup, not a release. Merge, tag
  and release still require green.
- **A repo with no remote:** choosing any non-local mode needs a remote. Offer to create a
  PRIVATE one and ask explicitly — creating a remote is a public-surface action no autonomy grant
  covers.
- **`/ship` also onboards** a repo with no config (my call — it reads the same keys).
- **One source of truth for the option lists:** one shared reference file the skills point to;
  the nudge and README summarise and link, never restate the full lists.
- **Waypoints absent** (soft dependency): umbrella/deferral records fall back to the run's wrap,
  explicitly — never dropped silently.
- **Lint vs real when unsure:** treat as real (ask). A wrong "lint" call is the failure this
  design exists to prevent.
- **Tests** follow the repo's conventions: shell suites under `tests/`; the hold refusal pinned
  red→green and mutation-tested; skill-wording assertions mutation-tested and keyed on the
  numbered step, not on any occurrence of a phrase.
- **Version:** minor bump (new capability), via `rtc-ship.sh --bump-versions`.

## Surfaces this touches

`skills/run-to-completion`, `skills/autopilot`, `skills/ship`, `skills/ship-config`,
`skills/close-out-the-run` (plus `execute-unattended`, which restates the depth rule at line 154),
`bin/rtc-ship.sh` (modes, marks, hold refusal), `hooks/nudge.sh`, `README.md`, the defaults
template, `tests/`, CHANGELOG and version surfaces.

## Resolved after the builder check (2026-12-07)

- **Push first, in every mode except local-only.** The branch push is the floor and happens
  BEFORE the gates; merge, tag and release then require green. A red gate in Dev push /
  Pre-release / Full ship leaves the work pushed on its branch, never local. (From the
  conversation.)
- **Release marks change the steps, not just labels.** Full ship + tags-only = tag, no release
  page, then refresh + dogfood. Full ship + none = merge → refresh → dogfood, confirm-live via the
  default branch's manifest. The ship pipeline is built from conditional steps. (From the
  conversation.)
- **Existing `rtc-ship.json` without the new keys** — my call: onboarding asks ONLY the missing
  policy keys, once; it never silently applies defaults nobody chose.
- **Autopilot and unconfigured repos** — my call: the up-front pass onboards every repo in the
  queue together. A repo first met mid-run (nobody to ask) runs as Branch backup and gets a G1
  gate "onboard this repo" — nothing ships on a guess.
- **Held branch under a deeper mode** — user decision: the run announces the hold in one line
  ("held for release approval — running as Branch backup") and never offers to lift it at the
  START. Revised by the user the same day: lifting may be offered at the END of an attended run,
  only after a release-shaped dogfood passes; autopilot only recommends — see "Lifting a hold".
