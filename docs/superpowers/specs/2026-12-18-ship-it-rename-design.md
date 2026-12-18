# Rename `ship` → `ship-it` (short design)

Date: 2026-12-18 · Size: small change · Status: draft, awaiting approval

## Intent

Claude Code 2.1.352 added a **built-in `/ship` command** (push a change as a PR, review it, watch
it; paired with a built-in `/steward`). That command takes the typed `/ship` that used to run
`run-to-completion:ship`. Every rtc user who types `/ship` will now get upstream's PR flow instead
of our ship loop. The fix has to work for every user, not only on this machine.

## Goals

- Rename the skill to **`ship-it`** (`skills/ship/` → `skills/ship-it/`, namespaced
  `run-to-completion:ship-it`). Keep the 🚢 brand, next to autopilot's ✈️.
- **Widen the prose triggers** in the description so plain-language requests still land on
  it: "ship it", "ship this", "ship this release", "ship the branch / this worktree", "ship
  loop", "shipping loop", "run the ship loop", "cut a release", "release this", "push to dev",
  "back up this branch", "/ship-it". The description also says how it differs from upstream:
  *not* Claude Code's built-in `/ship` (PR push/review/watch); this one runs the repo's own
  `rtc-ship.sh` policy, in whatever release mode `rtc-ship.json` sets.
- **Tell existing users once, visibly:** CHANGELOG + README entry, plus one line in rtc's
  existing SessionStart nudge: "`/ship` is now Claude Code's built-in PR command; rtc's ship loop
  is `/ship-it`."
- Update every reference that means the skill (about 116 hits: both SKILL.md, the portable build,
  `plugin.json`, tests, the README, and the ship-config cross-links), plus the playbook that
  mentions it outside the repo.
- Version bump **1.18.0** (minor: the way users invoke it changes).

## Non-goals / anti-goals

- **No disabling of built-in commands.** Users can't be expected to do that, so it would only fix
  this machine (user decision).
- **No `ship` alias or stub skill.** The built-in would shadow it anyway, and a pointer stub
  competes with the real skill.
- `rtc-ship.sh`, `ship-config`, and the `rtc-ship.json` keys keep their names: they never
  collided.
- The past-history record (CHANGELOG entries, old plans/specs) stays as written.

## Approaches considered

| Option | Why not / why |
|---|---|
| `/rtc-ship` | Unique, but "rtc" is a maintainers' acronym and doesn't explain itself to users |
| `/land` | Generic, so likely to collide next |
| `/set-sail`, `/launch` | Wrong moment: departure and app start, not delivery |
| `/ship-release` | Wrong: most release modes don't cut a release |
| `/ship-branch` | Accurate today, but would turn false once shipping from the default branch lands (below) |
| **`/ship-it`** (picked) | Short, a common dev idiom, close to the old habit; the vague "it" is accepted as the cost |

## Left to the builder

- Exact SessionStart line placement and wording, within the existing nudge.
- Which test assertions pin the old path and need a rename versus a rewrite.

## Follow-up (separate project, its own design)

**Ship from the default branch.** Let `rtc-ship.sh` ship work committed directly on the
default branch: branches stay preferred, but forcing one is sometimes needless ceremony. This
touches the rebase/merge/content-proof phases (`bin/rtc-ship.sh` around line 1905) and the
skill's on-default-branch path (`skills/ship/SKILL.md:18`), so it needs its own brainstorm. It
isn't part of this rename.
