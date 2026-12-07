# Ship policy per repo, release holds, bugs found along the way — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this
> plan task-by-task (NATIVE: the executor does every task itself, then one final whole-branch
> review). Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** in-progress

> **Lasting Plans:** when every task below is done, set the Status line to `completed` by running `lasting-plans complete "<this file>"` as the closing step.

**Highest granted boundary:** edit, commit and UNFORCED push of `docs/ship-policy-design`.
Merge, tag, release and plugin refresh need the user's separate yes at Task 9 Step 3.

**Goal:** Replace the one-shot shipping-depth cut-offs with per-repo release modes and marks
remembered in `rtc-ship.json`, add an enforced release hold lifted only after a release-shaped
dogfood, and give every run one rule for bugs found along the way.

**Architecture:** `bin/rtc-ship.sh` gains the mechanics (policy keys, `--mode`, marks, a
backup push before the gates, hold refusal at the merge, receipt-gated `--set-hold` /
`--lift-hold` / `--record-dogfood`). The skills gain the conversation: `ship-config` owns
onboarding and the hold flows plus ONE shared reference file holding every option list and the
bug rules; run-to-completion, autopilot, ship, execute-unattended and close-out-the-run point
at it instead of restating it.

**Tech Stack:** bash (3.2-compatible shipped code), python3 one-liners already used by
rtc-ship.sh, Markdown skills, framework-free shell test suites under `tests/` (`tests/lib/rehearsal.sh`:
`rehearse`, `ship`, `is`, `has`).

**Spec:** `docs/superpowers/specs/2026-12-07-ship-policy-and-found-bugs-design.md` (read it
first; it holds the why and every user decision).

## Global Constraints

- Every mode except local-only pushes the branch FIRST, unforced, before any gate; merge, tag
  and release require green gates.
- Local-only is NEVER written to any config file; a re-asked local-only repo offers Branch
  backup first.
- Key names and values, exactly: `release_mode` = `branch-backup|dev-push|pre-release|full-ship`;
  `release_marks` = `tags-and-releases|tags|none`; `found_lint` = `umbrella|fix`. An invalid
  value exits 2 naming the key; `pre-release` + `none` exits 2. Never fall through to a default.
- `.rtc/HOLD` can never reach the default branch; a hold is lifted only by `--lift-hold`, which
  refuses without a passing dogfood receipt for the branch's CURRENT HEAD.
- Never force-push; never move a published tag.
- Shipped scripts stay bash-3.2 compatible (`/bin/bash` on macOS); every new flag appears in
  `--help` and an unknown flag exits 2.
- The ship loop text lives only in `execute-unattended` (enforced by `tests/test_skills.sh`
  Case C); the option lists live only in `skills/ship-config/references/policy.md`.
- No other plugin is named in a skill body (test_skills.sh Case B) — say "the open-items
  store", not the plugin name.
- Version: minor bump 1.10.0 → 1.11.0 via `bin/rtc-ship.sh --bump-versions`, never sed.

## Review Focus

1. Branch names with a slash (`feat/nicegui-frontend`) — the receipt path must sanitise them;
   pinned in Task 5.
2. `origin/<branch>` already exists and diverged (another session pushed) — the unforced backup
   push is refused: branch-backup mode exits 1 naming it; deeper modes print `⚠ backup push
   refused` and continue (the merge push is the real publish); pinned in Task 3.
3. `.rtc/HOLD` present in the worktree but uncommitted — only the COMMITTED file holds; the door
   warns `⚠ uncommitted .rtc/HOLD` so the user is not misled; pinned in Task 2.
4. A hold removed by hand (`git rm`) instead of `--lift-hold` — the merge refuses because the
   removing commit lacks the receipt trailer; pinned in Task 5.
5. No `origin` remote at all — any non-local mode exits 2 with "no remote: choose local-only or
   add a private remote"; pinned in Task 3.

## Routing (Credit Efficient Mode)

Each task carries a tag. Tasks 1–5 change the publish path of a 2,282-line script (git push,
tag, release) → `cloud:publish-path` (checkable: the diff touches `git push`/`git tag`/`gh
release` lines; expires once those tasks land). Tasks 6–7 are skill prose that encodes the
user's decisions → `cloud:spec-encoding` for the numbered steps, `free:dispatch` for the
wording cross-check. Task 8's README/CHANGELOG draft → `free:dispatch` (returns text; the integrator applies it). Every milestone QC →
`free:dispatch`.

---

### Task 1: Policy keys, validation, `--which-config` display  `cloud:publish-path`

**Files:**
- Modify: `bin/rtc-ship.sh:487` (`POLICY_KEYS`), the header comment block (document the 3 keys),
  `validate_defaults_template` and the door (validation)
- Test: `tests/test_ship_policy_keys.sh` (new)

**Interfaces:**
- Produces: `policy_get <key>` — prints the resolved value of `release_mode` (default
  `full-ship`), `release_marks` (default `tags-and-releases`) or `found_lint` (default
  `umbrella`), exit 2 with `✖ rtc-ship.json: "<key>": '<v>' is not one of <list>` on an invalid
  value, in the repo file OR the template. Built on `cfg_get`.
- Produces: `policy_missing` — prints the policy keys absent from the REPO's `rtc-ship.json`
  (template values do not count), one per line; used by ship-config onboarding (Task 6).
  Exposed as `rtc-ship.sh --policy-missing`.

- [ ] **Step 1: Write the failing test** — cases, each with `is`/`has`:
  - repo `{"release_mode":"dev-push"}` → `--which-config` table shows `release_mode "dev-push" repo`
  - template `{"release_marks":"tags"}`, repo silent → row shows `template`
  - `{"release_mode":"nightly"}` → exit 2, stderr has `"release_mode": 'nightly' is not one of`
  - `{"release_mode":"pre-release","release_marks":"none"}` → exit 2, stderr has `pre-release needs a tag`
  - `--policy-missing` on a repo with only `release_mode` → prints `release_marks` and `found_lint`, not `release_mode`
  - `--help` lists `--policy-missing`
- [ ] **Step 2:** `bash tests/test_ship_policy_keys.sh` → FAIL (unknown keys / unrecognised option)
- [ ] **Step 3:** Add the 3 keys to `POLICY_KEYS`; implement `policy_get`, `policy_missing`, the
  combination check; call the validation at the door of EVERY mode (ship, `--test-only`, the new
  modes) so a bad value can never reach a merge.
- [ ] **Step 4:** test → PASS; `bash tests/test_ship_defaults.sh` still PASS (template validation)
- [ ] **Step 5:** commit `feat(policy): release_mode / release_marks / found_lint policy keys`

### Task 2: Hold refusal at the merge  `cloud:publish-path`

🚫 D2 applies (rehearsal rig only).

**Files:**
- Modify: `bin/rtc-ship.sh` — ONE call, right after the rebase on the throwaway gate branch and
  before the first gate (~line 1795): that tree is exactly what gets merged, and every merging
  mode passes this line
- Test: `tests/test_ship_hold.sh` (new)

**Interfaces:**
- Produces: `hold_check <ref>` — exit 1 with `✖ <branch> is HELD for release approval: <first
  line of .rtc/HOLD> — lift it with ship-config (needs a release-shaped dogfood)` when
  `git cat-file -e <ref>:.rtc/HOLD` succeeds. Task 5 extends it with the hand-removal check.
- `.rtc/HOLD` format (Task 5 writes it): line 1 reason, then `held-since: YYYY-MM-DD`, then
  `lift: ship-config only, after a release-shaped dogfood`.

- [ ] **Step 1: Write the failing test:**
  - committed HOLD, full-ship → exit 1; `origin.git` default branch unchanged (`git rev-parse` equal before/after); no tag; stderr has `is HELD for release approval`
  - same with `--mode dev-push` and `--mode pre-release` → exit 1, default unchanged
  - committed HOLD, `--mode branch-backup` → exit 0 (backup is allowed)
  - uncommitted HOLD only → ship proceeds AND output has `⚠ uncommitted .rtc/HOLD`
- [ ] **Step 2:** run → FAIL
- [ ] **Step 3:** implement `hold_check`; call it once, on `HEAD` of the throwaway gate branch after
  the rebase (one call = one barrier; a second "early" call would let a mutation of either survive).
  On refusal go through `gate_fail 1` so the real branch is restored.
- [ ] **Step 4:** run → PASS; **mutation:** delete the call (`grep -c 'hold_check HEAD'` must print 1
  first) → every refusal case goes RED; restore, `git diff` empty.
- [ ] **Step 5:** commit `feat(hold): refuse to merge a held branch`

### Task 3: Modes + the backup push floor  `cloud:publish-path`

🚫 D1, D2 apply (never a forced push; rehearsal rig only).

**Files:**
- Modify: `bin/rtc-ship.sh` — argument pre-pass (next to `--no-reap`, line ~1528), usage
  header, door, the tag/release block
- Test: `tests/test_ship_modes.sh` (new)

**Interfaces:**
- Consumes: `policy_get release_mode` (Task 1), `hold_check` (Task 2).
- Produces: `--mode <m>` in any position (overrides the configured mode for THIS run; invalid
  → exit 2). Invocation shapes:
  - `rtc-ship.sh --mode branch-backup <wt>` — push `$BR` to origin unforced, print
    `🚢 branch backup: <br> pushed (<n> uncommitted file(s) NOT included)`, exit 0. No gates.
  - `rtc-ship.sh --mode dev-push <wt>` — no version/title args; skips the version/changelog
    door checks and the tag gate; backup push → gates → merge → push default; no tag, no release;
    refresh + confirm-live still run (installers read the default branch).
  - `rtc-ship.sh [--mode pre-release|full-ship] <wt> <version> "<title>"` — today's loop, with the
    backup push before the rebase; pre-release passes `--prerelease --latest=false` to `gh
    release create`.
- Backup push: `git push -q origin "$BR"` (never `-f`), BEFORE the rebase. Refused → branch-backup
  exits 1; other modes print `⚠ backup push refused (origin/<br> diverged)` and continue.
- No `origin` → exit 2 `no remote: choose local-only or add a private remote`.

- [ ] **Step 1: Write the failing test** (rehearsal rig; `calls` file records gh):
  - branch-backup: `origin.git` has `refs/heads/<br>` == worktree HEAD; default branch unchanged; no tag; exit 0
  - branch-backup with a diverged `origin/<br>` → exit 1; nothing forced (`origin/<br>` sha unchanged)
  - dev-push: default branch == branch tip; `git tag -l` empty; `gh release create` not in `calls`
  - pre-release: `calls` has `--prerelease` and `--latest=false`
  - full-ship with a FAILING gate: exit 1, AND `origin.git` has `refs/heads/<br>` (the floor held), default unchanged
  - full-ship, diverged `origin/<br>`: output has `⚠ backup push refused`, ship still succeeds
  - no origin remote: exit 2, message has `no remote`
  - configured `release_mode: dev-push` + no `--mode` → behaves as dev-push
- [ ] **Step 2:** run → FAIL
- [ ] **Step 3:** implement as specified in Interfaces.
- [ ] **Step 4:** run → PASS; full suite still green:
  `parallel --will-cite -j 12 bash ::: tests/test_*.sh` (background it; 2–4 min per rehearsal suite)
- [ ] **Step 5:** commit `feat(modes): branch-backup / dev-push / pre-release, push-first floor`

### Task 4: Release marks  `cloud:publish-path`

🚫 D2 applies.

**Files:**
- Modify: `bin/rtc-ship.sh` — the tag block (~line 1944) and the release block (the existing
  `LA_GH_RELEASE_DENIED` skip branch, ~line 2070)
- Test: `tests/test_ship_marks.sh` (new)

**Interfaces:**
- Consumes: `policy_get release_marks` (Task 1).
- `tags`: tag + push exactly as today, then the SAME skip path `LA_GH_RELEASE_DENIED=1` takes
  (no `gh release create`, no assets, no post-release hook), announced as
  `⛔ release skipped — release_marks: tags`. Refresh + confirm-live run.
- `none`: no tag at all (skip `tag_gate`, `published_tag_check`, `git tag`); push the default
  branch only; skip release. Confirm-live still runs — `published_surface` already reads the
  default branch's manifest, so it needs no tag (verify with the test, do not re-implement).
- Phase line for both reflects what happened (`🚢 merged, pushed — no tag (release_marks: none)`);
  no line may claim a tag or a release that does not exist.

- [ ] **Step 1: Write the failing test:**
  - `tags`: `git -C origin.git tag -l v0.2.0` = `v0.2.0`; `calls` has no `gh release create`; out has `release_marks: tags`; out has no `release published`
  - `none`: `tag -l` empty; default branch == shipped tip; out has no `tagged`; the visibility phase still prints `VISIBLE` (stubbed raw fetch returns the manifest)
  - `tags-and-releases`: unchanged behaviour (`gh release create` in `calls`)
- [ ] **Step 2:** run → FAIL
- [ ] **Step 3:** implement; reuse the deny branch by making its condition
  `LA_GH_RELEASE_DENIED=1 OR marks != tags-and-releases`, with the announcement naming the cause.
- [ ] **Step 4:** run → PASS; `bash tests/test_ship_release_denied.sh` still PASS
- [ ] **Step 5:** commit `feat(marks): tags-only and no-tag releases`

**▶ QC milestone M1 (after Task 4)** — see Quality-control milestones.

### Task 5: Hold set / dogfood receipt / lift  `cloud:publish-path`

🚫 D1, D2 apply.

**Files:**
- Modify: `bin/rtc-ship.sh` — three new modes + `hold_check` extension
- Test: `tests/test_ship_hold_lift.sh` (new)

**Interfaces:**
- `rtc-ship.sh --set-hold <wt> "<reason>"` — writes `.rtc/HOLD` (format in Task 2), commits it
  (`chore(hold): hold <br> for release approval`), backup-pushes the branch. Refuses on the
  default branch (exit 2).
- `rtc-ship.sh --record-dogfood <wt> <evidence-file>` — refuses (exit 1) when the evidence file is
  missing or empty, or the worktree is dirty. Runs `.rtc/pre-package.sh` when present (fails →
  exit 1, no receipt); notes `built: plain checkout` when absent. Writes the receipt to
  `$(git rev-parse --git-common-dir)/rtc/dogfood/<br with / → __>.receipt`: `commit <HEAD sha>`,
  `date`, `built: pre-package|plain checkout`, `evidence: <abs path>`, `sha256 <of evidence>`.
  Never committed (lives in the git dir).
- `rtc-ship.sh --lift-hold <wt>` — refuses (exit 1) unless the receipt exists AND its `commit`
  equals HEAD (stale → `✖ dogfood receipt is for <sha>, HEAD is <sha> — re-run the dogfood`);
  then `git rm .rtc/HOLD`, commits with the trailer `Rtc-Dogfood-Receipt: <receipt commit sha>`,
  backup-pushes. It does NOT ship — the run continues with the repo's mode afterwards.
- `hold_check` extension: a commit in `origin/<default>..HEAD` that DELETES `.rtc/HOLD`
  (`git log --diff-filter=D --format=%H -- .rtc/HOLD`) must carry the trailer and have the
  receipt commit as its PARENT; otherwise refuse `✖ .rtc/HOLD was removed by hand — lift holds
  with ship-config (--lift-hold)`.
- User approval is NOT checkable by the script — the skills enforce it (Task 6).

- [ ] **Step 1: Write the failing test:**
  - set-hold on `feat/x` → `.rtc/HOLD` committed, `origin.git` has the branch; a following full-ship → exit 1 (Task 2 path)
  - set-hold on the default branch → exit 2
  - record-dogfood with an empty evidence file → exit 1, no receipt
  - record-dogfood on `feat/nicegui-frontend` (slash) → receipt file `feat__nicegui-frontend.receipt` exists with `commit <HEAD>`
  - record-dogfood with a failing `.rtc/pre-package.sh` → exit 1, no receipt
  - lift-hold without receipt → exit 1; HOLD still committed
  - record, then one more commit, then lift → exit 1 `receipt is for`
  - record, lift → HOLD gone, last commit has `Rtc-Dogfood-Receipt:`; a following full-ship → exit 0
  - hand removal (`git rm .rtc/HOLD && git commit`) → full-ship exit 1 `removed by hand`
- [ ] **Step 2:** run → FAIL
- [ ] **Step 3:** implement as specified.
- [ ] **Step 4:** run → PASS; mutations, each RED then restored: (a) drop the `commit == HEAD`
  comparison → the stale case goes RED; (b) drop the hand-removal check → that case goes RED.
- [ ] **Step 5:** commit `feat(hold): receipt-gated lift, set-hold, record-dogfood`

**▶ QC milestone M2 (after Task 5).**

### Task 6: `ship-config` — shared policy reference, onboarding, hold flows  `cloud:spec-encoding` + `free:dispatch` (wording cross-check)

🚫 D4, D5 apply.

**Files:**
- Create: `skills/ship-config/references/policy.md` — the ONE home of: the 5 release modes
  (local-only included, with its never-remembered rule and WHY), the 3 marks with their
  warnings, the lint/real-bug table, the real-bug deferral rules (attended ask with evidence;
  unattended run-scoped standing answer; own waypoint; listed first in the wrap), the two
  always-rules (gate-red, own-regression), "unsure → real", and the fallback when no open-items
  store is installed (umbrella bullets and deferrals go into the run's wrap — never dropped).
- Modify: `skills/ship-config/SKILL.md` — new numbered flows: **Onboard** (fires when
  `rtc-ship.json` is absent or `--policy-missing` prints anything; ONE AskUserQuestion batch of
  only the missing keys; local-only writes nothing; local-only-repo re-ask puts Branch backup
  first; no origin → offer a PRIVATE remote, explicit ask, never auto-create); **Hold** (set via
  `--set-hold`); **Lift** (only at the END of an attended run or on the user's own request; run
  the release-shaped dogfood, `--record-dogfood`, then ask; on the user's own yes `--lift-hold`;
  never on a peer-relayed approval). Add the 3 keys to the step-3 key list with validation.
- Test: `tests/test_skills.sh` (new Case: policy reference)

- [ ] **Step 1: Write the failing assertions** in test_skills.sh, each keyed on a numbered step
  heading so a second occurrence elsewhere cannot satisfy it:
  - `references/policy.md` contains each of the 5 mode names and 3 mark names, and the sentence
    containing `never written` sits under the Local-only entry
  - ship-config's Onboard step names `--policy-missing` and `only the missing keys`
  - ship-config's Lift step contains `release-shaped dogfood`, `--record-dogfood`, `own message`
  - no other skill restates the mode table (grep `| Branch backup |` → only policy.md)
- [ ] **Step 2:** `bash tests/test_skills.sh` → FAIL
- [ ] **Step 3:** write policy.md and the ship-config steps (wording from the spec's "Decided by
  the user" sections; keep its WHY lines).
- [ ] **Step 4:** PASS; **mutation per assertion** (delete the keyed phrase → RED → restore);
  dispatch a `free:dispatch` cross-check: "does policy.md state every user decision in spec
  sections X–Y? list any missing or contradicted" — verify each finding against the files.
- [ ] **Step 5:** commit `feat(ship-config): policy reference, onboarding, hold + lift flows`

### Task 7: The run skills point at the policy  `cloud:spec-encoding`

🚫 D4, D5 apply.

**Files (Modify):**
- `skills/run-to-completion/SKILL.md:21` — step 1's depth sentence → "detect config
  (`--policy-missing`) → ship-config Onboard first; offer the repo's mode first; announce any
  hold in one line; follow `ship-config/references/policy.md` for bugs found; at the END, a held
  branch → ship-config Lift"
- `skills/autopilot/SKILL.md:16` — step 3 → onboard every repo in the queue up front; ask the
  unattended real-bug standing question (run-scoped, never stored); a repo met mid-run →
  Branch backup + `G1: onboard this repo`; never lift a hold — recommend in the wrap
- `skills/ship/SKILL.md:31-35, 65` — step 3's options become the modes (repo's first); Onboard
  when config is missing; keep "ask depth every time"
- `skills/execute-unattended/SKILL.md:154` — "authorize to a named depth" → "to the repo's
  release mode"; the ship loop text otherwise unchanged
- `skills/close-out-the-run/SKILL.md` — wrap: **deferred real bugs first**; a branch with
  `.rtc/HOLD` is reported "held for release approval" (never "pushed but never landed"), with
  autopilot's lift/keep recommendation citing the receipt
- Test: `tests/test_skills.sh` (Case: run skills)

- [ ] **Step 1: Failing assertions** (keyed on the numbered steps named above): each of the 5
  skills references `ship-config/references/policy.md`; autopilot step 3 has `never stored` and
  `G1: onboard`; close-out has `deferred real bugs` before any other wrap section heading and
  `held for release approval`; `grep -c 'through push / through merge'` across skills = 0.
- [ ] **Step 2:** FAIL · **Step 3:** edit · **Step 4:** PASS + one mutation per assertion
- [ ] **Step 5:** commit `feat(skills): release modes, holds and found-bug rules across the run skills`

**▶ QC milestone M3 (after Task 7).**

### Task 8: Nudge, README, CHANGELOG, version  `free:dispatch` (draft text, pattern D) → applied here

🚫 D5 applies.

**Files:** `hooks/nudge.sh:24` (replace the depth list with "the repo's release mode —
branch backup / dev push / pre-release / full ship — see ship-config", keep everything else),
`README.md:179-185` (same, link the policy reference), `CHANGELOG.md` (1.11.0 entry),
version surfaces via `bin/rtc-ship.sh --bump-versions <wt> 1.11.0 "<title>"`.
- [ ] **Step 1:** update `tests/test_nudge.sh`'s depth assertion to the new wording → FAIL
- [ ] **Step 2:** edit nudge + README → PASS; README word-diff: no trigger vocabulary lost
- [ ] **Step 3:** bump, write the CHANGELOG body (real notes — the door refuses the placeholder)
- [ ] **Step 4:** `bash bin/rtc-ship.sh --versions-only <wt>` → green
- [ ] **Step 5:** commit `release(1.11.0): per-repo release modes, holds, found-bug rules`

### Task 9: Ship + dogfood  `cloud:publish-path`

🚫 D2, D3, D6, D7 apply.

- [ ] **Step 1:** Phase 0 checks: `git fetch`, `git ls-remote origin 'refs/tags/v1.11*'` empty,
  origin/main unchanged since the branch base (else merge it in — never rebase the pushed branch).
- [ ] **Step 2:** Onboard run-to-completion ITSELF through the new ship-config flow (the user
  answers; expected full-ship + tags-and-releases) — the first dogfood of onboarding.
- [ ] **Step 3:** `cd` to the canonical checkout (foreground), then ship in the background with
  the watcher, per `skills/ship/SKILL.md` step 4, depth confirmed by the user.
- [ ] **Step 4:** verify: `git ls-remote origin refs/tags/v1.11.0 refs/heads/main`; installed
  version = 1.11.0.
- [ ] **Step 5:** dogfood through the INSTALLED copy on a scratch repo (`mktemp -d`, file://
  origin): set-hold → full-ship refused; record-dogfood + lift → ship succeeds; `--mode
  branch-backup` pushes only; `release_marks: none` leaves no tag. Quote each result line.

**▶ QC milestone M4 (before Task 9's ship, after Task 8).**

## Quality-control milestones

Per `~/.claude/plans/_PLAYBOOKS/Playbook-milestone-qc-offload-test-proof.md`. Standing rule,
verbatim: *"At each milestone, run /offload (free-agents:offload) — a stateless dispatch to an
out-of-family reviewer — with the brief below. Treat its findings as hypotheses: run every
proposed mutation; fix or rebut each finding with evidence. Do not start the next task with an
open finding."* Omit `avoid_family` (Claude-written code; every free lane is out-of-family).
Also run `superpowers:verification-before-completion` at each.

| Milestone | Requirements under review | Files attached |
|---|---|---|
| M1 (after T4) | keys validate + never fall through; hold refuses every merging mode; push-first floor holds on a red gate; marks never claim a tag/release that does not exist | bin/rtc-ship.sh, tests/test_ship_{policy_keys,hold,modes,marks}.sh, tests/lib/rehearsal.sh, spec |
| M2 (after T5) | lift refuses without a CURRENT-HEAD receipt; hand removal refused at merge; receipt path safe for `/` | bin/rtc-ship.sh, tests/test_ship_hold_lift.sh, spec |
| M3 (after T7) | every user decision present in policy.md once; local-only never stored; unattended bug answer run-scoped; held ≠ unlanded in the wrap | skills/*/SKILL.md (6), policy.md, tests/test_skills.sh, spec |
| M4 (before ship) | full suite green at the tagged tree; nudge/README carry no stale depth list | full test log, hooks/nudge.sh, README.md |

Receipt per milestone: model + route, the verdict table, each mutation with its RED line, the
final green line.

## Authority matrix

| Operation | Authority |
|---|---|
| Edit, commit, run tests in the worktree `~/ClaudeWorkspace/.wt/rtc-ship-policy-design` | allowed now |
| Unforced push of `docs/ship-policy-design` | allowed now (the user's push-always floor) |
| `free:dispatch` QC / cross-checks | allowed now |
| Writing the open-items store (umbrella bullets, deferrals) | allowed via its CLI only, never the JSON |
| Merge to `main`, tag `v1.11.0`, GitHub release, plugin refresh | **separate user yes at Task 9 Step 3** — ask ONE question: "Ship run-to-completion 1.11.0? Full suite green (<log line>), M4 receipt clean. Options: full ship · dev push (merge only) · branch backup only" — then STOP until answered |
| Writing `rtc-ship.json` in ANY other repo (free-agents, motion-pipeline, …) | prohibited — onboarding those is the user's later choice |
| Force push, moving a tag, deleting branches beyond rtc-ship's own reap | prohibited |

## Phase 0 — forced preflight (read-only, before Task 1)

1. Write three sentences linking Task 1 to the outcome (installed 1.11.0 onboards a repo,
   refuses a held merge, and asks the new bug questions).
2. Confirm: `git -C <wt> branch --show-current` = `docs/ship-policy-design`; `git status
   --porcelain` empty; `git fetch && git log -1 origin/main` = the branch base or note the move;
   `grep '"version"' .claude-plugin/plugin.json` = 1.10.0; `command -v parallel python3 gh`.
3. Baseline: full suite in the background (`parallel --will-cite -j 12 bash ::: tests/test_*.sh
   > "$L" 2>&1; rc=$?; echo EXIT:$rc >> "$L"; exit $rc`) — record the pass/fail count. A
   pre-existing failure is fixed or reported to the user BEFORE Task 1 (no known errors).

## 🚫 Do-not list (inversion pass)

Assumed failure a week later: "1.11.0 shipped, every test green, and it still ships held
branches / asks the old depth question / force-pushed someone's branch."

- **D1 DON'T** add `-f`/`--force`/`--force-with-lease` to any push (backup, set-hold, lift) →
  **INSTEAD** unforced push, refused ⇒ report → **DETECT** Task 3's diverged case (origin sha
  unchanged) + `git diff origin/main -- bin/rtc-ship.sh | grep -E '^\+.*push.*(-f|--force)'` empty
  → **AT** Tasks 3, 5.
- **D2 DON'T** run tests or dogfoods against the real GitHub origin or the installed plugin cache
  → **INSTEAD** `tests/lib/rehearsal.sh` (file:// origin, stubbed gh writing `calls`), a `mktemp
  -d` scratch repo in Task 9 → **DETECT** every new test sources `rehearsal.sh`; the Task 9 scratch
  repo's `git remote get-url origin` starts with `file://` → **AT** Tasks 2–5, 9.
- **D3 DON'T** edit the installed copy to make the Task 9 dogfood pass → **INSTEAD** fix the
  source, bump, re-ship → **DETECT** installed version read back = 1.11.0 and the installed
  `bin/rtc-ship.sh` byte-equal to `git show v1.11.0:bin/rtc-ship.sh` → **AT** Task 9.
- **D4 DON'T** satisfy a skill assertion with the phrase anywhere in the file → **INSTEAD** key it
  on the numbered step → **DETECT** a mutation per assertion goes RED → **AT** Tasks 6, 7.
- **D5 DON'T** restate the mode table outside `policy.md` → **INSTEAD** link it → **DETECT**
  `grep -rl '| Branch backup |' skills hooks README.md` prints only policy.md → **AT** Tasks 6–8.
- **D6 DON'T** ship with `RTC_SKIP_TESTS=1` or hand-run gates → **INSTEAD** let rtc-ship run them
  (`--test-only` to pre-stamp) → **DETECT** the ship log has the gate phase lines → **AT** Task 9.
- **D7 DON'T** merge/tag/release before the Task 9 question is answered → **INSTEAD** ask and
  stop → **DETECT** the Task 9 receipt quotes the user's answer → **AT** Task 9.

**Plan-level false success:** all suites green, but the INSTALLED 1.11.0 never onboards a real
repo or still offers the old depth list. Ruled out by Task 9 Step 2 (onboarding run-to-completion
itself through the installed flow) and Step 5's quoted dogfood lines.

## Adversarial review

- Hold check placed at the door only → a later code path merges without it → held branch ships →
  one call on the gate-branch HEAD every merge passes → Task 2 mutation RED.
- Receipt keyed on branch name only → a stale dogfood approves new code → lift on unverified
  work → receipt carries HEAD sha, lift compares → Task 5 stale case.
- Marks `none` reuses tag-dependent visibility code → loop waits forever / false "VISIBLE" →
  `published_surface` reads the default-branch manifest → Task 4 `none` case asserts VISIBLE.
- A background test run piped to `tail` → exit 0 over red → `rc=$?; echo EXIT:$rc; exit $rc`
  pattern → read the `EXIT:` line in every receipt.
- One entry point updated (ship skill) while nudge/README keep the old list → mixed guidance →
  D5 grep + Task 8 nudge test.

## Playbooks applied

- `Playbook-milestone-qc-offload-test-proof.md` (mandatory) — the QC milestones section above.
- `Workflow — Feature Branches, Git Checkpoints, and Safe Work Preservation.md` — worktree
  branch, a commit per task, unforced push after each task (the push-always floor).
- `Playbook-split-monolithic-test-suites.md` — one new test file per task, so the parallel
  runner keeps its spread.
- `Playbook-portable-repos.md` — no machine path in shipped files: the receipt lives under
  `git rev-parse --git-common-dir`, never a `~/…` literal (test_skills Case B guards skills).

## Delegated steps (item 11)

Integrator = this session (owns `docs/ship-policy-design`, merges nothing from anyone else,
writes every file). All delegates are **pattern D, read-only**: a stateless dispatch with its
inputs attached, returning a report or draft text; none writes to the tree.

| Step | Delegate (resolved at launch via `free-agent-tool.py --list`, announced first) | Pattern | Check |
|---|---|---|---|
| QC M1–M4 | out-of-family free dispatch, `avoid_family` omitted | D | each finding verified against the file; a "no issues" verdict counts only if the SAME call also caught the planted positive (below) |
| Task 6 wording cross-check | free dispatch | D | each "missing/contradicted" claim checked against the spec section it names |
| Task 8 README/CHANGELOG draft | free dispatch | D | integrator applies the text, then the README word-diff + `test_nudge.sh` |

- **Planted positive:** every QC payload carries one known defect in a COPY of an attached test
  (e.g. Task 2's refusal assertion removed); a report that misses it is re-dispatched to the
  next route, never accepted.
- **Payload hygiene:** run `redact-secret.py --scan-only` (audit-loose-ends) on each payload
  file before sending; payloads carry repo files and the spec only — never env, argv or keys.
- **DETECT per call:** `git status --porcelain` identical before and after.
- **Shared runtime:** rehearsal suites each use their own `mktemp` dir and file:// origin
  (per-agent scratch); the canonical checkout, the plugin refresh and the real origin are owned
  by the integrator alone, and only in Task 9.
- **Fallback:** a failed dispatch falls over to the next route (the tool does this); a killed
  background dispatch is resumed with `free-agent-tool.py --resume <run-dir>` (always launch with
  `--background <run-dir>`), never re-run in parallel.
- **Attribution:** delegates write no commits; the close-out names the model per row.

## Final delivery questions (answer in the closing receipt)

Implemented vs planned? Which receipts ran (quote each `EXIT:` line)? Was user work preserved
(no other repo's config touched)? Did the run stop at the Task 9 boundary until the user
answered? Did every D-line's DETECT run, and did any fire? Which agent did each delegated step (model +
route per row of the Delegated steps table), and how was its work checked?

End of life (lasting-plans `plan-end-of-life.md`): this plan ships inside the 1.11.0 merge with
Status `in-progress`. After Task 9's receipts, flip Status to `completed` on a short-lived
`docs/plan-ship-policy-complete` branch and push it; the USER fast-forward merges it (the
executor never merges it); then remove its worktree and delete the remote branch.

Closing step, after Task 9's receipts:
`lasting-plans complete "docs/superpowers/plans/2026-12-07-ship-policy.md"`
