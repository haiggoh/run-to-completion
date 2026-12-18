# 🏃 run-to-completion

Claude behavior for **running a queue of open work to completion without stopping**,
for **shipping every finished change all the way to a verified, live release**, and
for stopping *well* when the only work left needs a human.

It started as a single rule ("offer to run a big multi-step plan continuously
instead of checking in after every step") and now covers the whole loop. Composable
skills score the queue, execute the autonomous part unattended and close out with an
honest account of what was left and why. An integrated ship tool then takes each
finished change from its worktree to a release that is merged, tagged, published,
installed and checked, in one command.

The two halves need each other. Autonomy without a reliable ship step produces a pile
of work that is *done* but not *out*: branches nobody merged, tags nobody can see,
releases whose installed copy is still the old version. A ship step without the
autonomy is just a script. Together they make "finished" mean the user already has it.

## What you get

| Skill | Phase | Owns |
|---|---|---|
| ✈️ `autopilot` | whole run | Entry point for "run everything you can while I'm away." Sequences the three phases below as an explicit checklist, plus the up-front kickoff, which asks once whether this is a **scoped run** (agreed items and the repositories they may touch) or a **whole-queue run**, and how far the ship loop may go. |
| `triage-for-autonomy` | before | Scores any queue — a to-do list, an issue tracker, plan steps, a persistent open-items store — into **do-now** / **autonomous-but-heavy** / **gated**, recording a gate reason per blocked item, and ranking the gated pile by how cheaply each one could be released. |
| `execute-unattended` | during | Keeping moving: wrap-and-switch the instant something needs a human, reversibility before touching a file, useful work while a delegate runs long (never idle polling), a killed or timed-out test suite counted as **unknown, never passing**, and the ship loop that carries a change all the way out — verified, **dogfooded pre-merge** where the delivery mechanism can consume a local checkout, version-bumped, committed, pushed, **merged to the branch consumers actually resolve**, **tagged**, **released** where that is how a consumer obtains it, refreshed in the *installed* copy, and then **dogfooded** there against real state. |
| `close-out-the-run` | after | Reconcile the durable records the run touched, stop cleanly at the gated boundary instead of churning, and write a wrap whose gated list says why each remaining item was left and how to resume it. |
| `ungate-queue` | attended | The other half: walks the **blocked** pile *with* you, cheapest gate first, turning each gate reason into the one question that releases it — then **records the answer and stops**. It removes gates; it does not do the work it releases. |
| — | planning | The execution-safety layer for handed-off plans moved to the **lasting-plans** plugin as `lasting-plans:plan-airtight` (v1.3.0): authority matrix, forced Phase 0 preflight, receipts with a known-bad discriminant, side-effect classification, adversarial review — use that one for plans another executor runs or that cross publish/merge/tag/release boundaries. |
| `run-to-completion` | offer | The original rule, for a plan already in view in the conversation: offer continuous execution, ask blocking matter-of-taste questions up front, fold mid-run prompts in at task seams. |
| `ship-it` | attended | Ship ONE branch of ONE repo now: infers the worktree/branch from the current session (AskUserQuestion only on the default branch with unmerged branches, or outside any repo), derives version and title, then runs `bin/rtc-ship.sh` end to end and relays every phase verdict. For a whole queue unattended use `autopilot`. |
| `ship-config` | attended | Inspect or change a repo's `rtc-ship.json`: shows what `--which-config` resolves today, asks which key and which value, validates, writes atomically, re-runs the version gate. For shipping a branch use `ship-it`. |
| `terminal-handoff` | any time | Hands a step that needs a REAL terminal — a sudo or password prompt, an interactive login, a session the user should watch, a new interactive Claude session — to a Terminal.app window through `run-in-terminal` / `launch-claude-session`, and gets a **verified** verdict back. See [Real terminal windows](#real-terminal-windows). |

**Renamed in 1.18.0: `/ship` is now `/ship-it`.** Claude Code added a built-in `/ship` (push a PR, review it, watch it) that took the old name, in the CLI and the desktop app alike. Type `/ship-it`, or just say "ship this release" / "run the ship loop". `/ship-config` is unchanged.

**🚢 The ship tool, `rtc-ship.sh`.** This is the ship loop from `execute-unattended`
turned into a script that cannot skip a step. One command takes a worktree through
the version check, rebase, gates, merge, tag, visibility check, release, installed-copy
refresh and cleanup, and checks the result of each step. See
[Shipping a release](#shipping-a-release-rtc-shipsh).

Plus a one-line, stateless **SessionStart hook** that reminds Claude the skills
exist so they fire when the mode becomes relevant. No markers, no first-run pass,
no state written anywhere — purely reactive.

## Why the ship loop is a tool, not a paragraph

The ship loop is the most important thing this plugin enforces, and it was the
weakest while it lived only in prose. A loop that is *described* gets followed as well
as it is remembered. Its last steps come at the end of a long run, when attention is
lowest, and every one of them can fail while looking like success: a push that is not a
merge, a tag the host is not serving yet, a refresh that exits 0 having copied nothing.
Each skipped or misread step leaves a change that reads as shipped and is not.

Putting the loop in a script turns those rules into guarantees:

- **Nothing can be forgotten.** The gates, the version check and the read-backs are
  *in* the command, so no step depends on someone remembering to run it.
- **Every step checks its result, not its exit code.** The release is listed back from
  the host, the published manifest is polled, the installed version is compared.
- **A failure stops before anything irreversible.** Checks run ahead of the merge, the
  tag and the release. A run that halts leaves a state that is clean to redo, never a
  half-published one.
- **Every repo ships the same way.** One loop, configured per repo by data, means a fix
  for one repo's release mistake protects all of them on the next ship.

The skills decide *what* is ready to ship. The tool makes shipping it reliable, and
that is what lets an unattended run end with things actually delivered.

## The shape of a run

```
kickoff  → establish the resource picture, warm any delegate,
           ask every blocking question ONCE
triage   → tier 1 do-now │ tier 2 heavy │ gated (+ reason, + how cheap to release)
execute  → do tier 1, ship each finished change, wrap-and-switch on any gate,
           re-triage between batches
close    → reconcile records, pause rather than churn,
           wrap with a GATED list + how to resume each item
```

The gated list is the highest-value output. It turns "I stopped" into a menu you
can act on in seconds — and it is nearly free, because triage already recorded
why each item was blocked.

## The attended half is deliberately narrow

`ungate-queue` is the pass you run when *you* are in the room. It spends your
**attention**, not compute — which is what makes it the affordable pass when
compute is scarce or metered. That only holds while it stays cheap, so the skill
draws a hard boundary: ask the one question, write the answer onto the item,
retier it, move on. It handles **only the first gate**, and it does not open the
files. The work it releases goes back into the queue for the next `autopilot` run.

To make sure the best questions get asked first, the gated pile is not flat:

| | The gate is… | Worth asking? |
|---|---|---|
| **G1** | one answer away from being gone permanently | first, always |
| **G2** | a setup step an existing script already performs | cheap, yes |
| **G3** | a custom installation needing real work | after G1/G2 |
| **G4** | a human interacting throughout — no answer releases it | attended work, not ungating |
| **ENV** | a recurring external precondition (an app open, a network joined) | ask only "is it true now?" — never solvable |

An `ENV` precondition readable from local state may be checked every run; one that
needs a network call is not, because that is real spend for an answer that is almost
always no.

Two more kinds of block stay out of the question pile entirely, because no answer from
you releases them:

- **WAIT** — waiting on another item in the queue. It releases itself, so filing it
  with the questions would tell you that you owe answers you do not owe. The record
  names the **milestone** that releases it, which is often not "that item is done".
- **EXT** — waiting on a third party. This label has to be *earned*: it carries a note
  of the options under our own control and why each one fails. "Blocked externally"
  is a conclusion, and it goes stale; without that note it is where items go to die.

A date is not a gate either: scheduled work carries a future date instead of a block.

An item that is *not* gated now but expects a gate later is not on this list at
all: it is promoted straight into the actionable queue with a note saying where it
will stop, and the part before the gate is done on purpose. Most gated items are
ordinary work followed by one question, and skipping the whole item throws away
progress nobody else will make.

The tier is persisted as a short marker on the front of the gate reason the queue
already stores — so judging is one-time rather than per-run, there is exactly one
record of gate state, and any view that prints a gate reason shows the tier free.

## What this does **not** relax

Autonomy here covers **routine step-by-step continuation**. It is not a license to
skip the standing rule about confirming destructive or hard-to-reverse actions —
deleting data, force-pushing, publishing to a shared or public destination,
changing shared infrastructure. Those confirmations apply at full strength inside
an unattended run, unless you authorized that specific action's scope up front.
`autopilot` deliberately asks for that scope during kickoff so the loop doesn't
stall on it late.

## Pushed is not shipped, and merging to test is backwards

An installer or update command resolves an artifact from the repository's
**default branch**. So a change that is committed and pushed to a working branch
is not yet obtainable — and the steps that come after the push will refresh,
confirm and exercise the *previous* version while reporting success. That green
check is the dangerous part: it is indistinguishable from a real one. The loop
therefore has an explicit step for landing the change on the ref consumers
actually resolve, and `close-out-the-run` looks for work stranded on an unmerged
branch, which reads as finished from the repository side.

The fix is not to merge earlier. Merging *in order to test* makes the default
branch the place unverified work lands, and the pressure to merge fast is exactly
when verification gets skipped. Instead the loop dogfoods twice: **pre-merge**
from the working branch, wherever the delivery mechanism can consume a local
checkout (a local source, a path-based install, a link mode, an editable
install) — which answers *does the behavior work*; and **post-distribution**
through the real fetch and install path — which answers the different question
*does it work the way a consumer receives it*. Packaging-only failures surface
nowhere but the second.

Find out whether the pre-merge route **links** your checkout or **copies** it
before trusting it, because a copy is the case that wastes an afternoon: the
refresh command is often version-gated, so it reports "already up to date", exits
0, and copies nothing, leaving you testing the old behavior while every command
succeeds. Verify with an observable change through the installed path, not with an
exit code. And when that bites, do not edit the installed copy to move on — it is
derived state that the next update overwrites silently, so the change can neither
ship nor be trusted. Editing a derived copy to make a test pass means the loop is
wrong, not the permissions.

Where an installer can be pointed at a branch or commit, that is deliberately not
the routine path: a pin written into a published catalog is mutable state where
consumers read it, it keeps succeeding after the branch stops mattering, and
removing it depends on someone remembering. Pinning is for holding consumers at a
known-good version after a bad release.

The ship loop makes this sharper rather than looser, because its own later steps
publish: a merge to the default branch makes the change obtainable by everyone, and
a pushed tag and a cut release are both visible and awkward to retract.
So the scope is asked as the repo's **release mode** — branch backup, dev push,
pre-release, or full ship — remembered per repo in `rtc-ship.json` and onboarded
through the `ship-config` skill, instead of a bare yes to "may you push", which
settles nothing about what comes after it. A backup-only or dev-push mode is
still the gap where "shipped" gets claimed too early: a pushed branch affects
nobody, while landing it on the default branch is what makes the change
obtainable. Where the mode stops, the loop stops with it: the remaining steps are
recorded as a gate, and the run says which step it stopped at rather than calling
the item done. The mode table, the release marks and the rules for bugs found
along the way live in `skills/ship-config/references/policy.md` — point at it,
never restate it.

## Shipping a release: `rtc-ship.sh`

```
rtc-ship.sh <worktree> <version> "<title>"              the full ship loop
rtc-ship.sh <worktree> <version> "<title>" --no-reap    same, but keep the worktree and branches
rtc-ship.sh --test-only <worktree>                      gates only, ship nothing
rtc-ship.sh --versions-only <worktree>                  the version gate alone (fast, pre-commit)
rtc-ship.sh --which-config                              the config this repo uses
```

Run a long ship in the background and watch its log in the same response — the vendored
`bin/watch-until` fires on the first `✖` failure line or the final `EXIT:` line, so a failing
gate is reported as soon as it fails, not after every remaining gate (fail-fast usually ends
the run at the first failure anyway):

```bash
# both launched with run_in_background, in the same response; $L is a FRESH log per run
bash bin/rtc-ship.sh <worktree> <version> "<title>" > "$L" 2>&1; echo "EXIT:$?" >> "$L"
${CLAUDE_PLUGIN_ROOT}/bin/watch-until --file-regex "$L" '(?m)✖|^EXIT:' --deadline 90m
```

The loop runs nine phases in a fixed order: **door check** (the `<version>` you typed is the one
the manifest carries, and the CHANGELOG has an entry for it) → **rebase** on
`origin/<default-branch>` (a conflict is aborted and stops the ship) → **gates** (the repo's suite
plus `.rtc/pre-flight.sh`, with the version surfaces checked in lockstep) → **merge**
(fast-forward) → **tag** (annotated; title and notes from the `CHANGELOG.md` entry) → **visibility**
(the published manifest must already declare the new version — a pushed tag is not yet a released
one) → **release** (with the packaged assets, read back from GitHub afterwards) → **installed-copy
refresh** (read back and verified) → **cleanup** (reap what shipped — see below).

The gates cannot be skipped by forgetting to run a script — they are *in* it. The version gate
runs after the rebase and **before the merge**, which is the only place it still means something:
the version bump usually lands *after* the test suite has run, so the surfaces can drift apart
between "tests green" and the merge, and only a re-check at that point catches it. It prefers the
repo's own `tests/test_version_consistency.sh` and otherwise compares the surfaces declared in
`rtc-ship.json`; a surface it cannot read is a **failure**, never a silent pass.

The gates are quick to repeat. `.rtc/pre-flight.sh` runs alongside the main suite rather than
before it, and a tree that already passed every gate is stamped and skipped on the next run. The
stamp is keyed on the **working tree**, so an uncommitted edit always runs the suites again, and a
tree edited while the suites ran is not stamped at all.

Every phase that can fail on its own words — the rebase, `pre-package`, the upload — keeps its full
output in `RTC_SHIP_LOG_DIR` (default `${TMPDIR:-/tmp}/rtc-ship-logs/<repo>-<version>`) and prints a
✓/✖ verdict; a failure also prints the last 15 lines of what the step said. A phase whose output
goes to `/dev/null` cannot be judged: "ran quietly" and "died having done nothing" look identical.

A repo configures the tool with two things, both inside the repo and both committed:

- **`rtc-ship.json`** — data: `tag_prefix` (usually `v`), the `manifest` and `changelog`, which
  other version surfaces exist (`version_file`, `roadmap`, and `extra_version_surfaces` — a JSON
  array of `{"path", "kind": "json"|"toml-package"|"cargo-lock", "key"?, "crate"?}` files whose
  version token the bump writes and the gate reads through ONE shared resolver,
  `bin/rtc_version_surface.py`), asset globs, the plugin to refresh and its marketplace (`refresh_plugin`, `refresh_marketplace`),
  `default_branch`, `require_default_branch_checkout` (recommended — see below), the test command and worker count (`test_cmd`, `test_workers`), the interpreter floors (`python_floor`, `shell_floor`, each with a `<key>_test_cmd` defaulting to `test_cmd` — see "Floor gates" below), and `reap`
  (set `false` to permanently skip the post-release cleanup — see below).
- **`.rtc/{pre-flight,pre-package,post-release}.sh`** — commands only that repo has. **Opt-in by
  presence**: a repo with no `.rtc/` directory is fully supported.

**Recommended: `"require_default_branch_checkout": true`.** With it, the ship refuses unless the
canonical checkout is clean on the default branch, so a release can never go out around work that is
in progress there. It is opt-in because repos are run in different ways, and the tool should not
impose one. Until a repo makes a choice, every ship prints a one-line recommendation; setting the key
to `true` or `false` silences it. Without strict mode, a checkout that is on another branch or
mid-edit is never touched: the shipped tip goes to origin by ref (a plain fast-forward push, never
forced, refused if origin moved since the rebase), and the release notes come from the shipped tree.

A repo with no changelog (a web app with only `package.json`, say) is supported too: leave
`changelog` empty, the version gate checks the manifest alone and says so, and the release notes
are generated by GitHub instead of being published empty.

`rtc-ship.sh --help` lists every environment variable the tool reads. The ones you are most likely
to reach for: `RTC_TEST_WORKERS` (beats `test_workers`), `RTC_SKIP_REFRESH=1`, and
`RTC_TAG_VISIBILITY=0` for a repo whose install path is not a published manifest, with
`RTC_TAG_VISIBILITY_TRIES` / `RTC_TAG_VISIBILITY_DELAY` to tune the poll. An invalid worker count
fails the gate naming where it came from, rather than falling back to the default.

These guards make a *silent* half-ship impossible. Each one exists because its absence once
produced a release that looked complete and was not:

- **An asset glob that matches nothing fails the ship.** `compgen -G` exits non-zero on no match
  and `|| true` used to swallow it, so a release published **with an asset missing** while the loop
  reported success — the worst shape of failure, because nothing looks wrong until someone tries
  to install from it.
- **A stale asset fails the ship.** A version-bearing asset that does not carry the release
  version — last release's tarball left behind by a packaging step that did nothing — is refused
  instead of published. Version-free assets such as install scripts pass.
- **The bump regenerates what embeds the version.** `--bump-versions` ends by running the repo's
  optional `.rtc/post-bump.sh` (cwd = the worktree, `RTC_VERSION` set) and lists what it changed.
  A generated copy that carries the version — free-agents' `portable/` — is rebuilt by the step
  every release passes, instead of failing the gate minutes later (it did in 0.70.1, 0.70.2 and
  0.72.0). A failing hook, or one present but not executable, fails the bump.
- **A failing `.rtc/post-release.sh` fails the ship.** That hook is where a repo verifies the
  refresh it just performed; warning and continuing let a release whose installed copy is still the
  old version print "done — v1.2.3 is live".
- **The release is read back.** After the upload, the loop lists the assets GitHub actually holds
  and fails if a declared one is missing — the upload's exit code is a claim, the served list is
  the outcome.
- **The refresh itself is verified.** The refresh uses `get-haiggoh apply` when it is installed and
  Claude Code's own `claude plugin update` otherwise. Either can exit 0 having copied nothing when
  the manifest it reads is still the old version (a CDN propagation window, a stale marketplace
  cache), so a green exit code is not proof. The installed version is read back and
  compared, and a mismatch fails the ship naming both versions.
- **The tag must be VISIBLE, not merely pushed.** A push returns before the host serves the new
  state, so installers can still resolve the previous version while the loop reports success —
  this happened once with a release that was live while the refresh copied nothing. The loop polls
  the published manifest and refuses to create the release until it declares `$V`, leaving a pushed
  tag and no release, which is clean to redo. The same check also works without `get-haiggoh`:
  `hooks/check-tag-visibility.py <repo-url> <installed-version>` fetches the manifest, diagnoses
  conflict markers, invalid JSON or a missing version key, and prints a VISIBLE /
  BROKEN-OR-HIDDEN verdict.

`tests/test_ship_*.sh` rehearse the whole loop — merge, tag, push, release, refresh, cleanup —
against a **local origin with a stubbed `gh`**, so the irreversible half is covered without
publishing anything. The rig is `tests/lib/rehearsal.sh`; the cases are split across six files
so the gate runs them in parallel.

After the release is confirmed live, the loop **reaps what it shipped**: the worktree and its branch
are removed (locally *and* on the remote), every other local branch already contained in the default
branch is deleted — except one a worktree still has checked out, because a concurrent session may be
standing in it — and the same set of remote-tracking refs is pushed away, since `git fetch --prune`
cannot clean a branch that was never deleted there.

Pruning merged branches is good practice beyond tidiness: a merged branch is a dead name that
still looks alive, every `git branch` listing grows noisier, and a stale name gets mistaken for
work in progress — fully merged, tagged and shipped worktrees have sat unreaped for weeks because
no tool was willing to remove them.

Reaping is the **default**, and any one of three opt-outs skips the whole cleanup step — always
**announced in the output**, never silently:

- `--no-reap` — transient: keep the worktree and branches for **this ship only**;
- `"reap": false` in `rtc-ship.json` — permanent, committed with the repo (a value that is not
  a boolean fails the ship **before** anything irreversible runs);
- `RTC_SKIP_CLEANUP=1` — the environment route, for scripted invocations.

The reap deletes the worktree's directory, and a shell standing inside it loses its working
directory when that happens (measured three times, latest 2026-11-28). So when reaping is on,
the door **refuses with exit 2** if the caller's own cwd *or any ancestor process's cwd* lies
inside the worktree — the ancestor walk matters because the ship often runs as
`cd <canonical> && rtc-ship.sh <wt>` in a background shell, whose `cd` does not move the session
shell. Run the ship from the canonical checkout (`cd <repo>`, then invoke it) or pass
`--no-reap`. After a real reap the output also prints the orphan warning naming the removed
worktree and the `cd` remedy (since 1.7.8), so the background route — which never trips the
door — still tells the caller whose cwd died.

The ship-it skill arms exactly this watcher with every background ship: the vendored
`bin/watch-until`, a shim for the **watch kit** `lib/watch/watch-until` (owned here; other repos
vendor it with `door-kit vendor --kit watch`; `scripts/watch-until` in the portable package).

Nothing is lost to a judgment call. What may be reaped without a backup is decided in
`cleanup_extra()`, and its rules match those of a separate manual `worktree remove` guard —
deliberately **duplicated rather than shared**, because this is the *automatic* path: an
auto-reaper that leans on a guard written for manual commands is safe only while that guard
happens to be installed.

- `.DS_Store` and `*.pyc` are noise anywhere;
- a path is excused by a **directory component**, never a substring — `venv/x` is cache, but
  `myvenv/plan.md` is a ledger;
- a directory git **collapsed** because everything in it is ignored (`!! sub/`) is *inspected*, never
  judged by its name, because the name cannot separate a Finder-junk directory from one holding the
  only copy of something;
- an ignored file **byte-identical** to the same path in the canonical checkout is not information
  this worktree alone holds;
- anything else is **backed up to a timestamped directory** first — `RTC_BACKUP_DIR` moves it —
  because a removed worktree once took an uncommitted handover with it. A backup that cannot be
  written (an unwritable directory, a full disk) **keeps the worktree** and says so; it never
  proceeds to the removal.

An unmerged, dirty, or canonical-checkout tree is kept, and says why. A cleanup failure never fails a
confirmed release: the release outranks the tidy.

`default_branch` is resolved from config, then the remote's own `origin/HEAD`, and only then
assumed to be `main` — some repos use `master`, and a hardcoded `main` would mis-ship them. In prose,
"merge to main" means **this repo's default branch**, never a branch literally named `main`.

When a gate fails, `RTC_BASELINE=1` re-runs that same gate on `origin/<default>` in a throwaway
worktree and labels the failed test lines `branch-only:` vs `pre-existing:` — diagnosis only: the
gate still fails, and the worktree is always removed afterwards, even when the baseline run itself
stalls.

### When a gate stalls

A gate that produces **neither output nor CPU time** for the stall window is stuck, not slow.
Every gate (the repo's `test_cmd`, the default pytest run, `.rtc/pre-flight.sh`) runs in the
background, stdin-detached, supervised by `watch_gate`: when both signals freeze, the ship fails
with `✖ <gate> STALLED — diagnosis in <log>.stall` and both the ship loop and `--test-only` exit
**124** (the `timeout(1)` convention), distinct from an ordinary test failure (1). The diagnosis file lives
next to the gate's log (kept on failure) and holds a `STALLED <gate>: no output and no CPU for
<N>s` header, the gate's process tree (`comm` only — argv can carry secrets), and the last 30 log
lines. Only the gate's own process tree is killed (TERM, then KILL after a grace); processes the
gate did not start are untouched.

- `RTC_STALL_SECONDS` / `stall_seconds` in `rtc-ship.json` — the stall window (env > config >
  600 s default); a set-but-invalid value aborts the gate naming its source, as a config error
  (exit **2**, like `stall_retries` and `test_workers`).
- `RTC_STALL_RETRIES` / `stall_retries` in `rtc-ship.json` — whether a STALLED gate is re-run
  **once** (env > config > **1**; `0` = never retry, the pre-1.4.0 behaviour; values > 1 still
  mean one retry). A set-but-invalid value
  exits **2** naming the key before any gate launches. On a stall the gate is re-run once: a
  retry that passes prints `⚠ <gate> STALLED once — passed on retry` plus a run summary, counts
  as a pass (tree stamped), and keeps the first attempt as `<log>.attempt1` /
  `<log>.attempt1.stall` — the artefacts dir is kept on recovered green runs so the promised
  diagnosis path exists. A second stall exits 124 as before; a retry that fails normally is rc 1
  with both logs; only the stalled gate is re-run, never the whole set.
- `RTC_FAIL_FAST` / `fail_fast` in `rtc-ship.json` — fail-fast (env > config > **1** = ON): the
  first FINAL gate failure (after any stall retry) cancels the gates still running and ends the
  run — `watch_gate` returns **125** when a watched sibling gate failed first, so a failing
  pre-flight ends a long suite within ~2 polls. `0` / `false` runs every gate. A set-but-invalid
  value exits **2** naming the key before any gate launches.
- The `.stall` report of a pytest gate also carries the per-test timeout dump under a
  `-- per-test timeout dump --` section (the first dump, up to 200 dump lines under the
  one-line section header) — the stack that
  names the wedged test. And a gate whose largest `--timeout=N` is ≥ the stall window gets a
  `⚠ <gate>: per-test --timeout=Ns ≥ stall window Ss` line before it launches: the watchdog
  kills a stalled gate first, so a dump at that timeout could never print otherwise.
- `RTC_BASELINE=1` — see above.
- `RTC_SKIP_TESTS=1` is **no longer the stall workaround** — the watchdog ends a stuck gate in
  bounded time, with a diagnosis file.

### Floor gates

A repo can declare the interpreter floor its suite must also pass on: `"python_floor": "3.9"`
runs a `python floor (3.9)` gate and `"shell_floor": "3.2"` a `shell floor (bash 3.2)` gate,
each right after the tests gate, through the same fail-fast path, with a shim dir putting the
floor interpreter first on PATH (`python3`/`python`, or `bash`/`sh` — a brew bash must never
satisfy a bash 3.2 floor) and `RTC_FLOOR_PYTHON` / `RTC_FLOOR_SHELL` exported. The command is
`python_floor_test_cmd` / `shell_floor_test_cmd`, defaulting to `test_cmd`; for a pytest suite the
recommended floor command is `uv run --no-project --python 3.9 --with pytest pytest -q tests`.
Unset key = gate off.

- A declared floor with **no matching interpreter fails the run** — never skips quietly. The log
  says `no interpreter found (tried …)` with the root-free hint `uv python install <ver>`.
  Candidate order: `RTC_PYTHON_FLOOR_BIN` → `uv python find <ver>` → `$RTC_FLOOR_SYSTEM_PYTHON`
  (default `/usr/bin/python3`) → `python<ver>` on PATH; a candidate counts only when its
  reported `major.minor` equals the floor.
- The only skip is `RTC_PYTHON_FLOOR=0` / `RTC_SHELL_FLOOR=0`, and it prints its SKIPPED line.
- `RTC_PYTHON_FLOOR_BIN` / `RTC_SHELL_FLOOR_BIN` are explicit overrides: set but not executable,
  or reporting a different major.minor, **exits 2 naming the variable**.

### Exit codes

Every surface (the ship loop, `--test-only`, `--versions-only`) uses one vocabulary: **0** success,
**1** a gate/version/ship-step failure, **2** usage or config error, **124** a gate STALLED
(dominating a mixed run). The mapping is additive — any caller that treats non-zero as failure is
unaffected; callers may branch on 124, e.g. to re-run with `RTC_BASELINE=1`.

## Independence

Every skill is written in capability terms and names no other plugin. If you have
a persistent open-items store, that's the queue; if you have a local-execution
capability or a free/cheap remote-API lane (or both), delegatable steps route to
whichever fits, including split across both in parallel when independent items
are ready together; if you have a reconciliation discipline, the closing phase
uses it. None of them are required — the skills work on whatever queue you
already keep, including one they didn't create. The ship tool's installed-copy refresh
uses `get-haiggoh` when it is installed and Claude Code's own `claude plugin update` otherwise.

## Why

The mode earned its keep across several long multi-part sessions: once
requirements are clear, asking permission before every routine step costs time
without adding signal. Making it a plugin (rather than one project's local
`CLAUDE.md` rule) makes it portable and independently toggleable.

## Install — Claude Code (one-click)

```
/plugin marketplace add haiggoh/get-haiggoh
/plugin install run-to-completion@haiggoh
```

> The marketplace catalog lives in the
> [`get-haiggoh`](https://github.com/haiggoh/get-haiggoh) repo and lists several
> plugins. Add the marketplace once from there, then install `run-to-completion`
> by name. This repo ships the plugin itself, not a marketplace catalog.

### Putting `rtc-ship.sh` on PATH

The ship tool lives at `~/.local/bin/rtc-ship.sh`, and `install/link-shortcuts.sh`
installs it as a **shim** — a small generated file that resolves the installed plugin
copy on every call — rather than a symlink:

```
bash install/link-shortcuts.sh --dry-run   # show what would change, write nothing
bash install/link-shortcuts.sh             # back up anything replaced, then install
bash install/link-shortcuts.sh --force     # also replace a file this plugin did not write
```

Because it resolves per call, a plugin update takes effect with **no re-wiring**, and a
branch switch in a workspace checkout changes nothing live. Re-running is safe: when the
path already carries the `# haiggoh-shim v1` header it changes nothing. Ask it where it
resolved with `~/.local/bin/rtc-ship.sh --which`.

The shim looks in a fixed order: `RUN_TO_COMPLETION_PLUGIN` if you set it, then the install path
Claude Code records for the plugin, then the highest version in the plugin cache. An override that
is set but points nowhere is an error, never a silent fallback to another copy. Every other
argument, `--help` included, is passed straight through to the tool.

Anything replaced is copied to `~/.claude/backups/run-to-completion-link-<timestamp>/`
with its mode preserved, and a plain file this plugin did not write is **refused** rather
than overwritten unless you pass `--force`.

## Install — Claude Desktop / claude.ai (copy-paste)

These apps have no plugin marketplace. Open
[`templates/custom-instructions.md`](templates/custom-instructions.md) and paste the
rule block into **Settings → Custom Instructions** (or a Project's instructions).
The ship tool needs a shell, so it is available only in Claude Code.

## Real terminal windows

An agent's shell tool has no TTY and no screen, so a `sudo` prompt, an interactive login or a
session the user should watch used to end in "please run this yourself and tell me". Two
commands on PATH (macOS, Terminal.app) close that gap. Each opens a real window and reports a
**checked** verdict, never just "a window opened":

- **`run-in-terminal --command CMD --verify TEST [--label TEXT]`** runs `CMD` in a new window
  (the user answers the prompt), then polls `TEST`: `VERIFIED` / `NOT_VERIFIED` /
  `EXITED_EARLY` (with the window's last lines, tokens masked). If `TEST` already passes it
  prints `ALREADY_SATISFIED` and opens nothing.
- **`launch-claude-session [--prompt TEXT] [--lean] [-- claude flags]`** opens an interactive
  Claude Code session and proves it `STARTED` (a new live session registered in that folder)
  and `REPLIED` (its transcript gained an answer).

The session's route is **learned, not configured**: the command walks the process tree to the
calling `claude` and looks at its parent. A shell parent means a direct launch, so it inherits
the caller's route variables, or uses plain `claude` when the caller is on a normal Anthropic
login (checked with `claude auth status` in a clean environment). Any other parent is a
launcher program, such as a gateway CLI; `--route launcher` re-runs its leading words, which
picks its own key. The route (kind, launcher words, lane host, never a credential) is
remembered with mode 0600 under `${CLAUDE_CONFIG_DIR:-~/.claude}/launch-claude-session/`, so a call from
outside any session can reuse it. `launch-claude-session --route-info` shows both. Credentials
travel in a 0600 file the window sources and deletes; they never reach a command line,
Terminal history or output.

Before opening the window, `launch-claude-session` pre-trusts the target folder (one field in the
Claude config, backed up and verified; `--no-pre-trust` opts out), because a session in an
untrusted folder stops at the trust prompt and never registers.

Both commands support `--help`, and exit 2 on a usage error or an invalid override.

## Requirements and floor

Every user/agent-facing entry point (a **door**) runs on an untouched Mac — `/bin/sh`, bash 3.2,
no python3 without the Command Line Tools (`/usr/bin/python3` is then only Apple's installer
shim and is never executed) — and either **works** or prints **one** `needs <token>:` reason on
stderr naming the dependency and its root-free route (CLT, or a private uv-fetched Python via
the interactive door, no admin rights). The classifier (`bin/floor-sandbox.sh --probe`) has no
fifth bucket, so nothing unclassified can read as WORKS.

| door | needs | on the base floor (no CLT) | root-free route |
|---|---|---|---|
| `bin/rtc-ship.sh`, `bin/door-kit`, `bin/floor-sandbox.sh`, `bin/run-in-terminal` | bash | WORKS | — (pure bash 3.2) |
| `bin/rtc-door <entry>` (routes `bin/rtc_changelog.py`, `bin/rtc_version_surface.py`, `bin/claude_launch_route.py`, `bin/claude_pre_trust.py`) | Python >= 3.9 | REASON `needs python:` | `xcode-select --install`, or one interactive run fetches a private Python via uv |
| `bin/watch-until` | Python >= 3.9 | REASON `needs python:` | same |
| `bin/launch-claude-session` | Python >= 3.10 (`X \| None` annotations) | REASON `needs python:` naming 3.10 | `xcode-select --install`, or uv-fetched Python 3.10+ |

Full compatibility at the floor: **partial** — the four bash doors work outright; the Python
doors need one Python >= their floor, which the interactive door fetches root-free (uv, pinned
and checksum-verified) after one confirmation, remembered per session. Internals that need more
carry a `# requires: … (door: …)` header in their first 5 lines (e.g.
`bin/launch-claude-session.py` needs 3.10; the planted bash-4 probe controls in `tests/` and
`lab/controls/assoc.sh` are exempt via the same marker). Floors are declared in `rtc-ship.json`
(`python_floor` 3.9, `shell_floor` 3.2) and enforced by the ship gate: `python_floor_test_cmd`
runs the door tests (`tests/test_doors.sh`), which assert a WORKS/REASON verdict per probe —
never a skip. `bin/watch-until.provenance` no longer exists (removed in 1.17.0 when the watch
kit moved to `lib/watch/`); the audit's "unlisted door" row for it is closed by that removal.

## Floor lab

`bin/floor-sandbox.sh` runs installer step-lists (or one `--probe` command) inside a restricted
"floor" environment — fresh `HOME`, a curated `PATH`, `stdin=/dev/null`, and on macOS
`DEVELOPER_DIR=/nonexistent` ("no CLT") — so an install route is tried exactly as an untouched Mac
sees it. On linux the steps run inside the floor VM (`limactl shell`) created from
`lab/floor.yaml`.

```
bin/floor-sandbox.sh macos lab/steps/install-chain.txt     # run a step list
bin/floor-sandbox.sh linux lab/steps/alternatives.txt      # inside the floor VM
bin/floor-sandbox.sh macos lab/steps/install-chain.txt --probe 'bash lab/controls/plain.sh'
# -> one verdict line: WORKS|REASON|SILENT|CRASH <exit> <first stderr line>
```

- `lab/steps/install-chain.txt` — the documented root-free install chain (uv, pixi, mise/npm,
  the Claude Code installer) plus the bash-3.2 probe controls; `lab/steps/alternatives.txt` —
  alternative routes (micromamba, fnm) and bash ≥ 4 without root (`pixi global install bash`,
  `mise use -g bash`, the pkgx installer + `pkgx bash@5 --version`). Each step's EXIT, new files
  under `HOME`, and any password/sudo mentions are recorded in the run's `summary.txt`.
- `lab/controls/assoc.sh` / `plain.sh` — known-bad / known-good bash probes: `assoc.sh` must CRASH
  under the floor bash 3.2 (`declare -A`), `plain.sh` must WORK.
- Verdict rules for `--probe`: exit 0 + non-empty stdout → `WORKS`; non-zero + stderr naming a
  dependency or an install command → `REASON`; exit 0 + empty stdout, or non-zero with no stderr
  → `SILENT`; anything else (a Python traceback, `command not found` for an internal file, bash
  3.2's `declare: -A: invalid option`) → `CRASH`. The classifier has no fifth bucket, so nothing
  unclassified can read as WORKS.
- Exit status: `0` all steps green (probe: WORKS), `1` a step failed (probe: REASON/SILENT/CRASH),
  `2` usage error, invalid override, or refusal (admin account on macOS, VM missing on Linux).
- VM name, lab dir, workdir and the tool binaries (`limactl`, `dseditgroup`, floor-bin dir, VM
  home, sandbox runner) come from flags / `FLOOR_SANDBOX_*` env vars with loud validation: a
  SET-but-invalid override exits 2 naming the variable. `--help` lists them all.
  `tests/test_floor_sandbox.sh` covers the harness with stubbed `limactl` / `dseditgroup` /
  runner — no VM, no network.
- `--runner PATH` replaces the built-in per-line executor (called as `RUNNER <line>` with the
  `SANDBOX_*` vars exported). Intended contract: with `--runner` set, the linux VM user check
  and the lab-dir copy are both skipped — a custom runner owns its whole environment, so
  `STEPS_DIR` keeps the host path.

## Tests

```
parallel --will-cite -j 12 bash ::: tests/test_*.sh   # every suite, in parallel (needs GNU parallel, jq)
bash tests/test_run_in_terminal.sh                    # real-window runner, osascript stubbed
bash tests/test_launch_claude_session.sh              # session launcher, routes + secrets
bash tests/test_launch_route.sh                       # launch-route detection fixtures + live walk
bash tests/test_nudge.sh                              # hook output contract
bash tests/test_skills.sh                             # frontmatter + independence checks
bash tests/test_ship_rehearsal.sh                     # the ship loop against a local origin
```

## License

MIT © Heiko Brantsch
