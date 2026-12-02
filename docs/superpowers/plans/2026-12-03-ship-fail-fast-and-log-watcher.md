# rtc-ship fail-fast + vendored log watcher — Implementation Plan

**Status:** approved

> **Lasting Plans:** when every task below is done, set the Status line to `completed` by running `lasting-plans complete "docs/superpowers/plans/2026-12-03-ship-fail-fast-and-log-watcher.md"` as the closing step.

> **Highest granted boundary: the FULL ship loop of T4** (gates → merge → tag → release → refresh →
> dogfood) — user AskUserQuestion answer 2026-12-03 ~00:16 CET: "Approve; ship full loop"; the T4 gate
> counts as answered. Nothing outside the worktree is edited.

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (native: implement every
> task in this session, then ONE final whole-branch review). Milestone QC per
> `~/.claude/plans/_PLAYBOOKS/Playbook-milestone-qc-offload-test-proof.md` at M1 and M2.

**Goal:** A failing ship surfaces the moment its first gate fails — rtc-ship stops the other gates
and exits — and the ship skill arms a log watcher with every background ship, so no user has to
remind the agent and every rtc user (agent, terminal, CI) gets it with only rtc installed.

**Architecture:** `gates()` in `bin/rtc-ship.sh` gains a fail-fast policy (env > rtc-ship.json >
default on): the first FINAL gate failure — after any stall retry — `kill_tree`s the gates still
running and exits; a background pre-flight that fails while the foreground suite runs is noticed
inside `watch_gate`'s poll and ends the foreground gate too. `watch-until` (free-agents) is vendored
byte-identical into `bin/` with a provenance file; `skills/ship/SKILL.md` launches every background
ship together with `watch-until --file-regex <log> '(?m)✖|^EXIT:'`.

**Tech Stack:** bash 3.2-compatible (`/bin/bash` on macOS), python3 stdlib (watch-until), shell
test suites under `tests/test_*.sh` run by GNU parallel (`rtc-ship.json` `test_cmd`).

**Spec:** user requests 2026-12-03 00:03–00:10 CET (session c1e987c9): *"set up the correct watchers
… so you'll catch failing ships asap rather than waiting on them when we already know the outcome"*;
*"can we set this up as a normal process during ship? … maybe it should become part of the repo so we
can make this process the standard … other users of my plugins would benefit from it even if they
only have rtc installed"*; AskUserQuestion answer: **"Fail-fast + vendored watcher"**. Evidence: the
free-agents 0.68.1 ship log `~/ClaudeWorkspace/backups/rtc-ship-logs/fa-0.68.1.log` (*dated
observation*: `✖ tests (config) FAILED` at 1128 s, then the script kept waiting on the parallel
pre-flight gates, `bin/rtc-ship.sh` ≈L1020 `watch_maybe_retry "pre-flight gates"`).

## Global Constraints

- Shell stays bash 3.2-compatible: no `declare -A`, no `${var,,}`, no `wait -n`. `LC_ALL=C` in tests.
- Every new knob follows the `stall_retries` resolver shape (`bin/rtc-ship.sh` ≈L145-160): env var >
  `rtc-ship.json` key > default; a SET but invalid value exits **2** naming the key, before any gate launches.
- Names (decisions): env `RTC_FAIL_FAST` (`1`|`0`), config key `"fail_fast"` (`true`|`false`), default ON.
- A STALL keeps its one automatic retry (`stall_retries`); fail-fast acts on the gate's FINAL result.
- Never kill a process the gate did not start: cancellation goes through `kill_tree <pid>` of a pid
  `gates()` launched itself.
- Portable: no `~/ClaudeWorkspace`, no plugin-cache version path anywhere in shipped files; the skill
  names `${CLAUDE_PLUGIN_ROOT}/bin/watch-until` (portable build rewrites to `scripts/`).
- `bin/watch-until` is byte-identical to its provenance sha256; local edits are refused by test —
  fixes go to free-agents first, then `scripts/vendor-watch-until.sh`.
- Every commit adds its line under the top `## [Unreleased]`/next-version entry of `CHANGELOG.md`.

## Standing rules for the executor

1. Work only in `~/ClaudeWorkspace/.wt/rtc-failfast` (branch `feat/ship-fail-fast`). Never switch the
   branch of `~/ClaudeWorkspace/run-to-completion` (the plugin and `~/.local/bin/rtc-ship.sh` resolve through it).
2. Never edit the plugin cache or `~/.local/bin/*`. Never merge, tag, release or `claude plugin update` before the T4 gate's yes.
3. Tests that launch gates use `tests/lib/stall_rig.sh` (temp repos, owned guard). Never run a fail-fast
   test against a real repo or a real remote.
4. Stage by path. Redirect test output to a file and read `EXIT:$?`.
5. Every new assertion is seen RED (a temporary mutation of the code it pins) before it counts.
6. A gate that needs the user: ONE AskUserQuestion naming gate, evidence, options — then stop that task.

## Authority matrix

| Operation | Status |
|---|---|
| Edit/commit in the worktree; run `tests/test_*.sh` and `--test-only` against stall-rig temp repos | allowed now |
| `git push origin feat/ship-fail-fast` | allowed after M1 / M2 receipts are green |
| Copy `bin/watch-until` from the free-agents checkout (read-only source) | allowed now |
| Merge / tag / release / plugin refresh (T4) | needs separate user permission — ask: "rtc 1.8.0 (fail-fast + watcher) is green at M2 [receipts]. Ship it: full loop / through merge only / not now?" |
| Editing free-agents, the plugin cache, `~/.local/bin`, settings, memory | prohibited in this plan |

## Phase 0 — forced preflight (read-only)  `cloud: this session already holds the context; expires at Task 1`

- [ ] Three sentences: how T1 (rtc-ship exits at the first failure) makes the background-task
  notification itself the fast signal; how T2+T3 add a visible earliest line for the agent; what T4 ships.
- [ ] `git -C ~/ClaudeWorkspace/.wt/rtc-failfast status --porcelain` → only this plan file untracked
  or committed; `git log --oneline -1` = `33a19ba` (*confirmed live 2026-12-03*) or the plan commit on top.
- [ ] `git -C ~/ClaudeWorkspace/run-to-completion rev-parse --abbrev-ref HEAD` → `main`.
- [ ] Baseline: `parallel --will-cite -j 12 bash ::: tests/test_*.sh > /tmp/rtc-base.log 2>&1; echo EXIT:$?` → `EXIT:0`; record the count of suites.
- [ ] `command -v parallel python3`; free-agents checkout has `bin/watch-until` and `tests/test_watch_until.py` (*confirmed live 2026-12-03*: 533 lines, stdlib only).

## Review Focus

1. A stall on one gate while another FAILS → the failure ends the run; the stall's diagnosis file is still written (no half-written `.stall`).
2. Fail-fast with `RTC_BASELINE=1` → the baseline diagnosis still runs on the failed gate (it is diagnosis, not a gate) → T1 case `baseline_still_runs`.
3. A pre-flight that exits non-zero within the first poll interval while the suite is long → the suite is killed within ~2 polls, not at its end → T1 case `preflight_fail_ends_foreground`.
4. Gate trees with grandchildren (`parallel` → `bash` → `sleep`) → nothing survives the cancel → T1 asserts no orphan via a pidfile the stub writes.
5. Two ships at once in different repos → each cancel touches only its own pids (no `pkill` by name) → T1 code review point; `kill_tree` only.

---

### Task 1: Fail-fast in `gates()`  `cloud: edits the gate supervisor every ship in every repo depends on — expires once T1's cases are green at M1 (later edits free:session)`

**Files:**
- Modify: `bin/rtc-ship.sh` (`stall_retries` resolver ≈L145-160 → add `fail_fast()` beside it; `watch_gate` ≈L253; `gates()` ≈L920-1040; env doc block ≈L60-80)
- Create: `tests/test_gate_failfast.sh` (same header/`--help`/unknown-arg shape as `tests/test_gate_supervision.sh`, sources `tests/lib/stall_rig.sh`)
- Modify: `CHANGELOG.md`, `README.md` (the env-var table, if it lists `RTC_STALL_RETRIES`)

**Interfaces — Produces:**
- `fail_fast()` → prints `1` or `0`; returns 2 with `✖ RTC_FAIL_FAST='x' …` / `✖ rtc-ship.json "fail_fast" …` on an invalid set value.
- Phase line on cancel, exact text: `✖ fail-fast: cancelled <label>[, <label>…] after <failed-label> failed (RTC_FAIL_FAST=0 runs every gate)`.
- `watch_gate <label> <log> <pid> [<bg-pid>]`: optional 4th arg; when `<bg-pid>` has exited non-zero, the foreground tree is `kill_tree`d and `watch_gate` returns **125** (new code: "ended by a sibling's failure"; 124 stays "stall").

- [ ] **Step 1: write `tests/test_gate_failfast.sh`** with these cases (all via `mkrepo` + `stall_gate`, `STALL_RIG_GUARD_SECONDS=60`):
  - `config_fail_cancels_preflight`: `test_cmd` = `exit 1`; `.rtc/pre-flight.sh` = `echo $$ > "$GATES_LOG/pf.pid"; exec sleep 300`. Assert `RIG_RC` ≠ 0, elapsed < 20 s (`SECONDS` before/after), out `has` `✖ fail-fast: cancelled pre-flight gates after tests (config) failed`, and `kill -0 $(cat log/pf.pid)` fails (no orphan).
  - `preflight_fail_ends_foreground`: `test_cmd` = `echo $$ > "$GATES_LOG/t.pid"; exec sleep 300`; pre-flight = `exit 3`; `RTC_STALL_POLL=1`. Assert rc ≠ 0, elapsed < 20 s, out `has` `cancelled tests (config) after pre-flight gates failed`, no orphan for `t.pid`.
  - `optout_runs_every_gate`: as case 1 but pre-flight = `sleep 3; echo pf-done`, env `RTC_FAIL_FAST=0`. Assert out `has` `pre-flight gates: pass` and `lacks` `fail-fast: cancelled`.
  - `config_key_optout`: rtc-ship.json `"fail_fast": false` → same as `optout_runs_every_gate`.
  - `invalid_value_refused`: `RTC_FAIL_FAST=maybe` → `RIG_RC` = 2, out `has` `RTC_FAIL_FAST`, and `lacks` `tests (config)` (refused before any gate).
  - `stall_keeps_its_retry`: pre-flight stalls once (stub writes a marker on first run, `exec sleep 300`; second run exits 0), `test_cmd` = `exit 0` → out `has` `STALLED — retrying once`, rc 0 (fail-fast does not pre-empt a stall retry).
  - `stall_and_failure_together` (Review Focus 1): `test_cmd` = `exit 1`, pre-flight stalls (`exec sleep 300`, `RTC_STALL_SECONDS=3 RTC_STALL_POLL=1 RTC_STALL_KILL_GRACE=1`) → rc ≠ 0, out `has` the cancel line, and no `*.stall` file under `log/` is empty or truncated mid-line (`awk 'END{exit !(NR>0)}'` on each).
  - `baseline_still_runs` (Review Focus 2): `RTC_BASELINE=1`, case 1's repo with an `origin` remote (copy the setup from `tests/test_gate_baseline.sh`) → out `has` `baseline` diagnosis line.
- [ ] **Step 2: run it** — `bash tests/test_gate_failfast.sh > /tmp/ff.log 2>&1; echo EXIT:$?` → EXIT ≠ 0; `config_fail_cancels_preflight` and `preflight_fail_ends_foreground` FAIL on elapsed/phase text, `invalid_value_refused` FAILs (no resolver yet).
- [ ] **Step 3: implement.** `fail_fast()` copying `stall_retries()`'s precedence + loud-invalid shape. In `gates()`: record `pf_pid`; pass it as `watch_gate`'s 4th arg for the foreground gates; after each gate is classified failed (rc 1 for FAILED or 124 STALLED after its retry, or 125), if `fail_fast` = 1: `kill_tree` every launched-but-unwatched pid, `wait` them, print the cancel phase line, skip the remaining gates and fall through to the existing `rc`/baseline/stamp tail (do not `exit` from inside `gates()`). In `watch_gate`'s poll loop: if a bg-pid is set and `kill -0` fails, `wait "$bg"` for its rc (non-blocking once exited); non-zero → kill the foreground tree, return 125, and leave the bg rc where `gates()` reads it (one global `BG_RC`). Comment the one-line why at each site.
- [ ] **Step 4: green** — same command → `EXIT:0`; then the whole repo gate: `parallel --will-cite -j 12 bash ::: tests/test_*.sh > /tmp/rtc-all.log 2>&1; echo EXIT:$?` → `EXIT:0`.
- [ ] **Step 5: mutations (each RED, then restore, `git diff` shows only the real change):** (a) delete the `kill_tree` of unwatched pids → `config_fail_cancels_preflight` RED (elapsed/orphan); (b) make `watch_gate` ignore the 4th arg → `preflight_fail_ends_foreground` RED; (c) default `fail_fast` to 0 → cases 1–2 RED.
- [ ] **Step 6: commit** `bin/rtc-ship.sh tests/test_gate_failfast.sh CHANGELOG.md README.md` — `feat(rtc-ship): fail-fast — the first gate failure cancels the rest (RTC_FAIL_FAST / "fail_fast")`.

### Milestone M1 — fail-fast proven

- [ ] Full gate green twice; QC dispatch (playbook) over `bin/rtc-ship.sh` diff + `tests/test_gate_failfast.sh`, requirements = Task 1 Interfaces + Review Focus; every proposed mutation RED; push; `git ls-remote origin refs/heads/feat/ship-fail-fast` = HEAD.

### Task 2: Vendor `watch-until`  `free:session (mechanical copy + provenance test; brief = this task)`

**Files:**
- Create: `bin/watch-until` (byte copy of free-agents `bin/watch-until`), `bin/watch-until.provenance` (3 lines: `source: https://github.com/haiggoh/free-agents bin/watch-until`, `commit: <sha>`, `sha256: <hex>`), `scripts/vendor-watch-until.sh` (`--help`; arg = a free-agents checkout dir; copies the file, rewrites provenance from that checkout's `git rev-parse HEAD` + `shasum -a 256`; refuses a dirty source file)
- Create: `tests/test_watch_until_vendored.sh`
- Modify: `scripts/build-portable.py` (`COPY_FILES` + `HOST_TO_PORTABLE`: `bin/watch-until` → `scripts/watch-until`; skill rewrite `${CLAUDE_PLUGIN_ROOT}/bin/watch-until` → `${CLAUDE_PLUGIN_ROOT}/scripts/watch-until`), regenerate `portable/`

- [ ] **Step 1: test first** — cases: `sha_matches_provenance` (`shasum -a 256 bin/watch-until` = provenance `sha256:`); `help_runs` (`bin/watch-until --help` rc 0, has `--file-regex`); `self_test_passes` (`--self-test` rc 0); `midfile_failure_line_detected` (temp log with `✖ x` on line 5 → `--file-regex <f> '(?m)✖|^EXIT:' --deadline 3s` rc 0, `DETECTED`); `clean_log_times_out` (same file without the ✖/EXIT lines → rc 1 `TIMEOUT`); `exit_line_detected` (`EXIT:0` on line 3 → rc 0). Run → RED (files missing).
- [ ] **Step 2:** `bash scripts/vendor-watch-until.sh ~/ClaudeWorkspace/free-agents` (executor-local path; the script itself takes it as an argument, never hardcodes it) → GREEN; mutation: append one byte to `bin/watch-until` → `sha_matches_provenance` RED; restore.
- [ ] **Step 3:** portable map + `python3 scripts/build-portable.py` + `--check` → `matches a fresh build`; `python3 -m pytest -q tests/test_portable.py` green. Commit.

**Ruling (canonical home):** free-agents stays canonical for `watch-until` (it owns the tests and the
provider-specific modes); rtc carries a byte-identical vendored copy guarded by provenance.
Cost if wrong: a fix landed in free-agents reaches rtc only when someone runs
`scripts/vendor-watch-until.sh` — recorded as a CHANGELOG line and a README "vendored tools" note.

### Task 3: The ship skill arms the watcher with every background ship  `free:session (skill + README text; reviewed at M2)`

**Files:** Modify `skills/ship/SKILL.md` (step 4 "Run it", ≈L36-41), `README.md` (≈L185-195 usage block, ≈L312 note), `CHANGELOG.md`; Create `tests/test_ship_skill_watcher.sh`; regenerate `portable/`.

- [ ] **Step 1: test first** — `tests/test_ship_skill_watcher.sh` asserts on `skills/ship/SKILL.md`: has `run_in_background`; has `${CLAUDE_PLUGIN_ROOT}/bin/watch-until --file-regex`; has the literal regex `'(?m)✖|^EXIT:'`; has "same response" (the watcher is launched WITH the ship, not after); has `TaskStop` (what to do on a ✖); and the portable copy `portable/skills/ship/SKILL.md` has `scripts/watch-until` instead of `bin/watch-until`. Run → RED.
- [ ] **Step 2: rewrite step 4** to: launch `bash bin/rtc-ship.sh … > "$L" 2>&1; echo "EXIT:$?" >> "$L"` with `run_in_background` (`$L` = a FRESH log per run), and in the SAME response launch `"${CLAUDE_PLUGIN_ROOT}/bin/watch-until" --file-regex "$L" '(?m)✖|^EXIT:' --deadline 90m` with `run_in_background`. On the watcher's DETECTED with a `✖`: read the `FAILED`/`✖` lines, report them, `TaskStop` the ship only if it is still running (with fail-fast it normally has already exited), confirm nothing was published (`git ls-remote` default branch + tag), fix, relaunch both. Keep the existing "do not retry blindly" rule. Plus one line: the `cd` to the canonical checkout is its own FOREGROUND call before the launch (the reap refuses a shell standing inside the worktree).
- [ ] **Step 3: GREEN**; mutation: drop the watcher line from the skill → RED; restore. README usage block gains the same two-launch example. Regenerate portable, `--check`. Commit.

### Milestone M2 — ready to ship

- [ ] Full gate green twice; QC dispatch over the T2+T3 diff (requirements: Global Constraints "byte-identical", "portable", T3 Step 2 text); `bash tests/test_*.sh --help` for the three new suites prints usage; push; `ls-remote` = HEAD.

### Task 4: Ship rtc 1.8.0 and dogfood  `cloud: release authority is the user's, asked at this gate — expires at their answer`

- [ ] **Gate:** ask the authority-matrix question verbatim. Stop on "not now".
- [ ] `rtc-ship.sh --bump-versions <wt> 1.8.0 "ship fails fast; the ship skill arms a log watcher"`, fix the CHANGELOG header if the tool reused the previous title, commit.
- [ ] Foreground `cd ~/ClaudeWorkspace/run-to-completion`; launch the ship (this branch's OWN `bin/rtc-ship.sh` — dogfoods fail-fast on itself) per the new T3 recipe, watcher included.
- [ ] Verify by outcome: `git ls-remote origin refs/tags/v1.8.0`, `gh release view v1.8.0 -R haiggoh/run-to-completion`, `hooks/check-tag-visibility.py` (or `get-haiggoh plan`) shows 1.8.0 — re-check once after ~60 s before calling a negative.
- [ ] Dogfood through the INSTALLED copy: a stall-rig-style temp repo with `test_cmd` `exit 1` and a 300 s pre-flight → installed `rtc-ship.sh --test-only` exits in < 20 s with the cancel line; installed `bin/watch-until --help` runs.

## Quality-control milestones (playbook, mandatory)

At M1 and M2: *"run /offload (free-agents:offload) — a stateless dispatch to an out-of-family reviewer
— with the brief below. Treat its findings as hypotheses: run every proposed mutation; fix or rebut
each finding with evidence. Do not start the next task with an open finding."* Reviewer: strongest
free lane from `free-agent-tool.py --list`, `avoid_family` omitted (Claude-written change). Brief:
the requirement lines named at the milestone + the diff + the new test file, asking "name an input or
mutation under which these tests stay green while the requirement is unmet". Also run
superpowers:verification-before-completion for every claim in the milestone receipt.

## Side effects in this plan

- Tests start gate processes and kill their trees — only inside stall-rig temp repos, under the rig's owned guard.
- `git push` of the feature branch (matrix). T4 merge/tag/release/refresh only after the gate's yes.
- Reads (never writes) the free-agents checkout in T2.

## Adversarial review

- Cancel by name (`pkill sleep`) → test green → kills another session's gate → rule: `kill_tree <pid>` of launched pids only → receipt: Review Focus 5 code review + orphan pidfile checks.
- Fail-fast pre-empts a stall retry → flaky gates now fail ships that used to recover → rule: act on FINAL result → receipt: `stall_keeps_its_retry`.
- `exit` inside `gates()` on fail-fast → skips the baseline/stamp tail and leaves `$d` dirty → rule: fall through → receipt: `baseline_still_runs`.
- Watcher regex without `(?m)` → `^EXIT:` never matches mid-file → watcher sits silent → rule: literal regex pinned → receipt: `exit_line_detected`, `midfile_failure_line_detected`.
- Vendored copy edited in place → silent drift from free-agents → rule: provenance sha test → receipt: `sha_matches_provenance` RED on a 1-byte mutation.
- Skill updated, portable copy not → Chat/Cowork users get the old recipe → rule: regenerate + `--check` each task → receipt: `test_portable.py` + T3's portable assertion.
- A pipeline hides the gate's exit → green receipt on a red run → rule: redirect + `EXIT:$?` → every receipt below quotes EXIT.
- A lower permission read as higher ("push allowed" read as "ship allowed") → rule: T4 gate question → receipt: the user's answer quoted.

## Playbooks applied

- `Playbook-milestone-qc-offload-test-proof.md` (mandatory) → M1, M2 QC section above.
- `Playbook-portable-repos.md` → Global Constraints "Portable" line; T2's vendor script takes the checkout as an argument.
- Skipped `Playbook-split-monolithic-test-suites.md`: new behaviour gets its own new suite files, nothing is split.

## Receipts (append per milestone: command, expected observation, EXIT, invariant)

A receipt that did not run is written "NOT RUN". On an unexpected failure: stop, diagnose, fix, rerun, paste both result lines.

## Final delivery questions

Implemented vs planned? Which receipts ran? Canonical checkout still on `main` and untouched? Stopped at the granted boundary? Blockers?

## Closing step

`lasting-plans complete "docs/superpowers/plans/2026-12-03-ship-fail-fast-and-log-watcher.md"` (the plan rides this branch's merge).

