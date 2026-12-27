# Changelog

## [1.21.1] — 2026-12-27 — watch-until self-test passes under hardened git

### Fixed — `watch-until --self-test` passes when git refuses implicit bare repos
- **The self-test opts its own scratch bare repo in.** Claude Code runs every session with
  `safe.bareRepository=explicit` in `GIT_CONFIG_PARAMETERS`, so git refuses `-C` into a bare
  repository with exit 128. The self-test points its throwaway bare repo's HEAD at `main` that way,
  so `--self-test` failed in every session. It now passes `-c safe.bareRepository=all` for that one
  call. Nothing else changes: the opt-in applies only to the self-test's own temporary repo.
- New test `test_self_test_passes_under_hardened_git` runs the self-test under the hardened setting
  and is not marked `load_sensitive`, so the ship gate runs it. Repos that vendor the watch kit
  (free-agents) pick the fix up with their next `door-kit vendor --kit watch`.

## [1.21.0] — 2026-12-25 — unattended runs start child sessions without a desktop start card

### Added — the child-session grant
- **An unattended run in Claude Desktop no longer stalls on a session start card.** A session Claude
  proposes or offers waits on a card until someone clicks it, and in an unattended run nobody does —
  every child session stopped the run (user, 2026-12-25: "a real dealbreaker for unattended runs";
  the terminal CLI never had the problem). `autopilot` and `run-to-completion` now ask one more
  kickoff question, the **child-session grant** ("may this run start child sessions for independent
  work without asking each time?"). It covers that run only and is never stored, like the real-bug
  question beside it.
- `execute-unattended` gains **Starting child sessions**, three rules:
  1. Start every child you can foresee **in the kickoff turn**, as a user-asked start naming the
     grant. The app refuses a start on any turn a background notice or a peer message began, which
     is most turns of an unattended run, so the kickoff turn is the one that works.
  2. A child needed later goes through **`launch-claude-session --surface terminal`**: a verified
     Terminal window running the CLI, with no card. Never `--surface auto` there: from Desktop it
     opens a draft that waits for Send, which is the same stall again.
  3. **Never leave a card waiting.** With no grant, no macOS, or a failed launch, the run records a
     `G1` gate carrying the brief and keeps working.
- `tests/test_skills.sh` pins all of it (8 new checks, 82 total). Each pin was mutation-tested
  against a green baseline: all 8 mutations went RED, each through its own check.

### Not tested
- No real unattended run was driven through the new rules end to end; the change is skill guidance,
  so it takes effect the next time an agent follows it. `launch-claude-session --route-info` from a
  Desktop session reports `route=none`, which with the default `--route auto` means "inherit this
  session's credentials". No window was opened to prove a launch from Desktop.

## [1.20.4] — 2026-12-23 — fix: launch-claude-session never inherits a keyless remote gateway URL

### Fixed — a window launched from Claude Desktop started "Not logged in"

- **The cause:** `has_route` counted `ANTHROPIC_BASE_URL` alone as a complete route. Claude
  Desktop's Code tab carries a remote gateway URL but supplies its key out of band, so
  `--route auto` / `--route inherit` copied the URL without a key and the new window printed
  "Not logged in · Please run /login" (2026-12-21 routing probe: `STARTED`, then `NO_REPLY`).
- **Now:** a base URL with no key or token beside it counts as a route only on loopback (the
  token-less local proxy that rule protects). A keyless REMOTE URL makes `auto` and `inherit`
  refuse with the reason and name the two routes that work there: `--route launcher` and
  `--route login`. The fix is in the shared `has_route`, so every route decision gets it; the
  `JOYIA_KEYSWITCH_SESSION` special case remains for its own launcher mirror.
- Tests: a remote-URL-only fixture classifies as `kind=none`; `auto` and `inherit` refuse naming
  "no key"; an explicit `--route login` still works (control). All three new cases seen RED first.

## [1.20.3] — 2026-12-23 — tag-existence probes use output emptiness, not --exit-code after the repo arg

### Fixed — tag-collision preflight no longer aborts on a git 2.56.1 quirk

- `rtc-ship.sh`'s tag-existence probe used `git ls-remote origin --exit-code refs/tags/<tag>` — with the flag AFTER the repository argument, git 2.56.1 silently ignores `--exit-code` and returns 0 even for a MISSING ref, so a ship run wrongly believed a tag already existed and aborted. Two prior ship runs (free-agents 0.98.x cycle) failed this way.
- The probe now uses output emptiness — `[ -n "$(git ls-remote origin refs/tags/<tag>)" ]` — which is unambiguous: empty output means the tag does not exist. `rtc-ship.sh`'s own ls-remote calls (lines 2008/2046) already used the flags-before-the-repo form deliberately; this change aligns the help text (bin/rtc-ship.sh --help block and skills/ship-it/SKILL.md) with the code, and the probe guidance now lives next to the calls it governs.

## [1.20.2] — 2026-12-22 — the load_sensitive mark is per-test

### Fixed — the gate deselects only the wall-clock tests

- **1.20.0's gate filter deselected the WHOLE `tests/test_watch_until.py` module from every
  ship gate (26 tests) — 1.20.2 restores 18 of them.** The module-level `pytestmark` (0.57.3)
  is gone; the mark stays per-test on the by-design wall-clock consumers: deadline-to-expiry
  (git-tag absent), the three stall-window tests, and 0.57.3's three named failures
  (help-never-polls, refs-change-detects-push, self-test-exit0). The gate's python-kit bridge
  now reads **38 passed, 8 deselected**. Found in the post-1.20.0 adversarial review (the
  source session, resumed by the user for exactly that review); the narrowing was approved
  verbatim. Guard updated to the narrowed contract and mutation-checked (a restored
  module-level mark turns it red).

## [1.20.1] — 2026-12-21 — spawn: the osascript empty-stderr && line can no longer become a silent early-exit

### Fixed — lib/spawn hardening

- `spawn.sh`'s `[ -s "$_oerr" ] && sed …` returned 1 whenever osascript failed WITHOUT stderr —
  harmless under `set -u` today (the kit suite passed both ways), a silent function exit the day
  `set -e` is armed or the line is repositioned last. Explicit `if`, byte-identical behaviour.
  Found by the free-agents 0.88.2 review dispatch against the vendored copy and fixed HERE,
  upstream — a vendored kit is never hand-edited (mutation receipt: arming `set -e` turns the
  kit suite red on the terminal-path tests; hardened restore 133/0).

## [1.20.0] — 2026-12-21 — the spawn kit lets the caller pick the Herdr space

### Added — `spawn.sh open --space NAME`

- **A caller can now choose the Herdr space a tab opens in.** Until now the space was the live
  parent terminal's `herdr.space`, else `default`, so every automatic takeover landed in one
  space. `--space NAME` (herdr surface only, ignored on terminal/desktop) overrides both. An empty
  value, or one starting with `-`, is refused with exit 2 and a message naming the flag.
  `tests/test_spawn_kit.sh` grew 3 checks that fail without it, a control that the inherited space
  still applies without the flag, and two refusal checks; `lib/spawn/CONTRACT.md` documents it.
- Motivation (user 2026-12-21): free-agents' free-session takeovers should open in their own
  `free` space, apart from keyswitched ones. free-agents re-vendors this kit and passes the flag.

### Fixed — the gate no longer runs the load_sensitive python kits

- **`tests/test_python_kits.sh` deselects the marked load_sensitive kits** (`-m 'not load_sensitive'`),
  and a new `tests/conftest.py` registers the mark. The mark moved here from free-agents
  2026-12-13 with the watch kit, but its consumer did not: the gate's python-kit bridge ran
  `tests/test_watch_until.py` unfiltered and the mark was unregistered. Under the gate's 12-way
  parallel load the whole module is wall-clock — each loaded run failed a DIFFERENT test in it,
  and the 1.20.0 ship gate died on `RefsChange::test_refs_change_detects_push` (313s for 46
  tests; its 10s deadline expired before the fixture's push landed). A direct manual pytest
  still runs everything. Guarded by `tests/test_load_sensitive_deselect.sh`.

## [1.19.2] — 2026-12-21 — terminal-handoff: --verify predicates assert growth or an artifact, not existence

### Docs

- **`skills/terminal-handoff/SKILL.md`: a `--verify` predicate must prove the EFFECT, not an
  artifact's existence (obs 0304).** The launcher creates the transcript even when the session
  dies seconds later at a trust prompt, so bare existence (`test -f`, `find -name`, `grep -rl`)
  passes on a corpse; the doc now requires growth or a downstream artifact (e.g. a size
  threshold on the transcript), and the launch-claude-session verdicts line gains "a verify
  that passed on a corpse proves nothing either".
- **Lane/catalog verification is not generation.** A model can be catalog-listed yet refuse
  every real payload (measured 2026-12-21: a free-tier 402 "too large for this model's free
  per-minute token limit" on a full-stack prompt while `--verify <alias>` passed).

## [1.19.1] — 2026-12-20 — launch-claude-session suite is hermetic; stray 1.14.0 placeholder removed

### Fixed — the gate no longer fails when it is run from inside a gateway session

- **`tests/test_launch_claude_session.sh` re-execs itself under `env -i` with an allowlist**
  (HOME, PATH, TERM, TMPDIR, LANG, and the `LCS_*` test seams). Its old hermeticity was a
  blocklist of prefixes (`ANTHROPIC_`, `AWS_`, ...), so a session's other route variables
  (`CLAUDE_CODE_*`, `FA_*`, gateway keys) still reached the "auto inherits" probes: 10 of 64
  checks failed inside a wrapper session, identically on untouched `main`, and passed 64/0
  under a scrubbed env (measured 2026-12-19, found while shipping 1.18.1). Now 64/0 from any
  session, under bash 5 and the bash 3.2 floor; removing the re-exec turns it RED again.

- **`tests/test_gate_failfast.sh` `baseline_still_runs` no longer races its own pre-flight stub.**
  Its failing suite command exited instantly, so on a busy machine fail-fast cancelled the pre-flight
  before the stub had written `pf.pid` ("the pre-flight process is gone": `no pidfile (the stub never
  ran)`, seen in the bash 3.2 floor phase at 1.19.1 ship time). The suite command now waits for the
  pidfile, as the other scenario already did. Proven by slowing the stub 2 s: old test 38/1, fixed 39/0.

### Docs

- The 1.14.0 entry no longer ends with a leftover `(release notes go here)` bullet (its real
  notes were already above it).
## [1.19.0] — 2026-12-20 — spawn: Herdr whenever it is installed

### Changed — `spawn.sh open --surface auto` opens a Herdr tab whenever Herdr is installed

- **A Terminal or unknown parent no longer means a Terminal window.** Terminal windows from
  takeovers and keyswitch-forced launches pile up and are hard to track (user, 2026-12-19: "herdr
  is the superior choice … if it's installed"). `--surface auto` from a `terminal` or `none`
  parent now opens a Herdr tab when `hc` is installed and `hc server status` answers (bounded 5 s).
  A `desktop` parent still resolves to `desktop`: the caller owns the in-place / draft rung.
- **No parent terminal id is needed.** The old guard fell back to a Terminal window whenever
  `HC_TERMINAL_ID` was unset or stale, which is the normal case for a takeover started by a launchd
  watcher. Probe P-H (2026-12-20): `hc run --no-parent …` opened a tab with the id unset, also from a
  launchd-like `env -i`; `hc read`/`hc get` showed the output and labels. A live id still lends its
  `herdr.space`; otherwise the space label is `default`. Not checked by eye: that the tab appears in
  Herdr.app (needs a person; asked of the user).
- **Fallbacks stay announced** (never silent): installed but the server does not answer →
  `FELL_BACK herdr terminal unreachable`; explicit `--surface herdr` without `hc` →
  `FELL_BACK herdr terminal hc-not-installed`. Herdr absent on `auto` → Terminal, silently (the
  right behaviour on machines without Herdr). `no-terminal-id` / `stale-terminal-id` are gone.
- **`hc` is also found at `~/.local/bin/hc`** (a launchd PATH lacks it).
- `detect` is unchanged (it still describes the PARENT's surface). `lib/spawn/CONTRACT.md` §1 updated.
- **Callers:** free-agents (`fa-takeover`, vendored kit) picks this up with its next kit vendoring.

### Tests
- **Consumer suites:** `tests/test_launch_claude_session.sh` (64) and `tests/test_run_in_terminal.sh` (31)
  fake `hc` with only `get`/`run`; the kit's new `hc server status` check read that as "Herdr down" and
  three Herdr-route cases fell back to Terminal — the ship gate caught it, the kit's own suite could not.
  Both doubles now answer `server status`, as the real `hc` does. `run-in-terminal` pinned the old
  `no-terminal-id` fallback; it now asserts that explicit herdr opens a tab with no parent id.
- `tests/test_spawn_kit.sh`: 127 passed under `bash`, `/bin/sh` and `/bin/bash` (3.2). 3 cases were
  retargeted from "Terminal parent → Terminal window" to "Herdr not installed" and 2 from the
  stale-id fallback; 8 new cases pin the preference, both fallbacks, the `~/.local/bin/hc` lookup
  and the space rule. 7 deliberate-break mutants (auto stays Terminal, no unreachable FELL_BACK,
  server status ignored, `~/.local/bin` lookup dropped, terminal id required again, absence
  announced on the preferred rung, live parent id ignored) each fail their intended case.

## [1.18.1] — 2026-12-19 — spawn: long takeover/terminal commands go through a private script (1024-byte tty limit)

### Fixed — a takeover/terminal launch with a long command no longer hangs the new window

- **`lib/spawn/spawn.sh` types at most a short line into the new Terminal/iTerm window.** The
  terminal's cooked-mode input line holds 1024 bytes (macOS MAX_CANON); a 1061-byte takeover
  command was cut mid-quote, the quote never closed and the window sat there, so the successor
  never started (measured 2026-12-16: 900 bytes reach a fresh shell, 1100 never do).
- **Commands over 700 bytes are written to a private 0700 script** and only
  `. '<script>'; rm -f '<script>'` is typed; sourcing keeps the `cd`. If the script cannot be
  written the spawn fails with `FAILED terminal trampoline-unwritable` — it never falls back to
  the long line. Short commands and herdr/wezterm are unchanged.
- **Tests:** `tests/test_spawn_kit.sh` 115/0 on this tree; 5 of 5 deliberate-break mutants caught.

## [1.18.0] — 2026-12-18 — ship skill renamed ship-it — Claude Code's built-in /ship took the name

### Changed — `/ship` is now `/ship-it`

- **`/ship` is now `/ship-it`.** Claude Code 2.1.352 ships a built-in `/ship` (push a PR,
  review it, watch it), in the CLI and the desktop app alike, and it takes the typed name
  that used to start rtc's ship loop. Type `/ship-it`, or just say "ship this release" /
  "run the ship loop" — the skill's description now carries those plain-language phrases and
  names the built-in, so the two never compete. `/ship-config` is unchanged, as are
  `rtc-ship.sh` and every `rtc-ship.json` key. No `ship` alias is kept: the built-in would
  shadow it.
- **Where users hear about it:** a README note under the skills table, and one sentence in
  the SessionStart nudge ("rtc's single-repo ship loop is /ship-it — /ship is now Claude
  Code's built-in PR command, not ours").
- Brand line `🏃🚢 ship-it:`, next to autopilot's `🏃✈️`.
- `tests/test_ship_it_rename.sh` pins the rename end to end (dirs, name, trigger phrases,
  brand, no live old reference, nudge, README and CHANGELOG notices); every case was seen RED.
- **Final-review fold-in:** the README's ship-config row now points at `ship-it` — a
  bare-backtick `ship` reference slipped past every earlier slash-shaped pattern. The pin
  suite also greps that shape, and its Case E exemption now strips only the four exact
  notice wordings before re-matching, so a stale reference sharing a notice line can't
  hide (each side mutation-proved: old filter blind, tightened filter red).
## [1.17.10] — 2026-12-18 — fix: a -1743 Automation denial is named with its fix

### Fixed — a macOS Automation denial (-1743) now says what it is and how to fix it (user 2026-12-18)
- `bin/run-in-terminal` and `lib/spawn/spawn.sh` ran `osascript` with its stderr discarded, so when macOS
  refused to let the calling app control Terminal (error -1743) the user saw only a guess ("could not
  drive Terminal.app (Automation permission?)") or `FAILED terminal osascript-failed`. Any macOS user
  can hit this: a Deny click on the consent prompt, a permissions reset, a migration, or a managed-Mac
  privacy profile.
- Both now keep osascript's error. A -1743 names the calling app (`__CFBundleIdentifier` when set) and
  the fix, System Settings > Privacy & Security > Automation, and the kit reports
  `FAILED terminal automation-denied`. Any other osascript error is shown as osascript reported it.
  Exit codes are unchanged (1, nothing opened).
- Tests: `tests/lib/fake_osascript.sh` gains `FAKE_OSA_DENY` / `FAKE_OSA_FAIL`; new cases in
  `test_run_in_terminal.sh` and `test_spawn_kit.sh`, RED before the fix and mutation-verified.
- Consumers that vendor `lib/spawn` need a re-vendor (`door-kit vendor --kit spawn`) for the kit check.

## [1.17.9] — 2026-12-18 — fix: Claude Desktop's wrapper is never learned as a launcher

### Fixed — `launch-claude-session` learned Claude Desktop's wrapper as a launcher (K10 dogfood 2026-12-15)
- Every Claude Desktop Code-tab process runs under `Claude.app/Contents/Helpers/disclaimer`. The route
  learner saw it as claude's parent, recorded it as a replayable wrapper in `launch-route.json`, and later
  `--route auto` launches (e.g. from a Herdr tab) replayed it and exited 127.
- `bin/claude_launch_route.py`: any process inside an `.app/Contents/` bundle counts as the app itself,
  never a launcher, so Desktop now classifies as `route=env`; and `launcher_words` refuses an app-bundle
  word, so a `launch-route.json` already learned before this fix is not replayed.
- `tests/test_launch_route.sh`: a Desktop-ancestry fixture and the poisoned-file check (both RED before
  the fix, mutation-verified).

## [1.17.8] — 2026-12-16 — ship skill: the bump is a committed pre-step; PATH inheritance and pinned-cwd routes documented

### Fixed — the ship skill's step 2 no longer reads as if the ship bumps the version for you

- **The bump is a committed pre-step (obs 0258, promoted).** The pre-flight refuses a ship
  whose target version the tree does not declare ("fix the argument or bump the tree"); the
  skill now says so and gives the sequence: `--bump-versions`, write the real CHANGELOG body
  over its placeholder, commit and push, THEN ship. A reader of the old wording ("let
  --bump-versions rewrite them after the rebase") lost one ship attempt to the refusal twice
  — 2026-12-13 (cost-tracker 0.32.3) and 2026-12-16 (cost-tracker 0.38.1).
- **The gates inherit the CALLER's PATH** (skill step 4 + `--help`). A floor gate prepends
  only its interpreter shim, so the repo's floor/gate tools must already resolve from the
  calling shell: a bare Terminal login shell fails the floor gate with "command not found"
  (measured 2026-12-16: floor-sandbox.sh). Export the missing bin dir and prove the suite
  with `--test-only` before the real run.
- **A cwd-pinning harness cannot run the reap refusal's remedy** (skill step 1). Where a
  foreground `cd` is reset to the launch dir, every in-session launch stands inside the
  reap target: launch via run-in-terminal instead — a real Terminal window has clean
  process ancestry, so the PPID walk passes and the reap stays on.
- `rtc-ship.sh --help` documents the PATH requirement next to the floor gates.
- Skill budget kept: the next-release-during-review worked example moved to
  `skills/ship/references/next-release-during-review.md` (pointer in its place).

## [1.17.7] — 2026-12-14 — feat: spawn in the parent's own terminal app (iTerm2/WezTerm)

### Added — terminal spawns open in the terminal the parent actually runs in
- `lib/spawn/spawn.sh open_terminal` maps `TERM_PROGRAM`: `Apple_Terminal` → Terminal.app
  (AppleScript unchanged), `iTerm.app` → iTerm2 (`create window with default profile` +
  `write text`), `WezTerm`/`wezterm` → `wezterm cli spawn --cwd <realpath> -- /bin/zsh -lic
  <inner>`; any other `TERM_PROGRAM` → `FELL_BACK terminal Terminal.app …` line + notice, then
  Terminal.app. The final line keeps the `SPAWNED terminal <id>` shape, so consumers are
  unaffected. Detection already treated any tty as `terminal`; this fixes the Open side.
- `lib/spawn/labels.json` surface_toggle wording: "switch Claude Code (this terminal) ⇄ Claude
  Desktop" (the binary toggle its consumers now use).
- Consumers re-vendor with `door-kit vendor --kit spawn .` after this release.

## [1.17.6] — 2026-12-14

### Added
- **`lab/linux-floor.md`** — the Task 8 Linux floor definition, MEASURED on lima VMs
  (limactl 2.3.1, 2026-12-14): per-family minimal-install tables (Debian 12, Ubuntu 24.04,
  Fedora 41, Arch, Alpine 3.21 — /bin/sh, bash, python3, curl/wget, sha256sum, git, package
  manager, libc) with image/instance sizes, door-kit verdicts per family (Debian/Ubuntu/Fedora/
  Arch SUPPORTED; Alpine SUPPORTED for POSIX-sh doors + the uv-musl route, REASON-ONLY for
  bash≥4 features), the no-downloader discriminant (REASON, never SILENT), and the root-free
  bootstrap sizes. Pilot verified on Debian 12 via claude-code-desktop-sync v2.2.3.

## [1.17.5] — 2026-12-14 — dependency floor: every door works or prints one reason (sh doors, kit fixes, floors declared)

### Added — every door at the dependency floor (floor rollout Task 7, run-to-completion)
- **`bin/rtc-door`** — the generic POSIX sh door for this repo's Python entries:
  `rtc-door [--min MAJOR.MINOR] <entry> [args...]` (args forwarded unparsed; the entry owns the
  parser). `bin/watch-until` and `bin/launch-claude-session` are now sh doors at their public
  names (the watch kit stays `lib/watch/watch-until`; the launcher body moved to
  `bin/launch-claude-session.py`, sibling imports unchanged). At the base floor (no CLT) each
  door prints ONE `needs python:` reason and exits 1 — the Apple installer shim at
  `/usr/bin/python3` is never executed — and on a TTY offers the root-free private-Python fetch
  once per session; a non-interactive door never downloads (stub-`curl` pinned in the tests).
- **`tests/test_doors.sh`** — the door suite: every entry probed at the base floor (REASON with
  a classifier token matched against `floor-sandbox.sh`'s own `REASON_RE`) and at CLT (WORKS),
  plus via-absolute-symlink / bare-relative-symlink / broken-install probes and the four
  already-working bash doors declared WORKS. 44 assertions, never a skip. Declared as
  `python_floor_test_cmd`; `python_floor: "3.9"` added to `rtc-ship.json` (`shell_floor` 3.2 was
  already declared and keeps running the full suite).

### Fixed — the door kit source (`lib/door/door.sh`, `door-uv.sh`)
- **`door_chase` / `door_root`** — the hardened symlink chase is now ONE shared implementation in
  the kit (readlink when present, else a pure-builtin `ls -l` parse, hop cap 10, bare-relative
  targets joined to the LINK's own directory), and `door_root` guards BOTH kit files, printing
  ONE `needs door-kit:` reason on a broken/half install instead of sourcing a half-kit and
  crashing. Every vendored copy drift-gates to this via `door-kit.json`.
- **`door_once`** — the marker now records its write epoch; a marker older than
  `DOOR_ONCE_TTL` (default 14400 s) or an empty one (the pre-fix shape) is stale and the notice
  reprints, so a recycled `$PPID`'s leftover marker can no longer silence a live session.
- **Classifier tokens on EVERY failure line** — `door_need_python`, `door_need_uv` (including the
  TTY-gated refusal) and `bin/door-kit` now all print `needs <token>:` first, so a refusal
  classifies REASON, never CRASH.
- **obs 0241 follow-up in `bin/rtc-ship.sh`** — the `find tests …` fan-out guard's result-line
  vocabulary now includes `node --test`'s own summary (`ℹ/# tests|pass|fail`, `not ok`), which
  prints no "passed/failed"; a green node suite over `tests/test_*.mjs` no longer fails as
  "0 recognisable result lines". One `node --test` summary is accounted like the pytest one
  (covers every file it ran). Mutation RED: removing the vocabulary turns the node case red.
- **9 SILENT-STDERR hits in `bin/rtc-ship.sh`** (the floor-interpreter version probes) now use the
  exempted `|| :` form — the assignment already yields empty on failure, and the caller still
  prints the full `tried:` list with the root-free route.
- **`# requires:` headers** on the 4 files with bash-4 constructs: `bin/launch-claude-session.py`
  (`python>=3.10`, door `bin/launch-claude-session`) and the three planted floor-negative
  controls (`lab/controls/assoc.sh`, `tests/test_floor_sandbox.sh`, `tests/test_python_floor_gate.sh`,
  door `bin/floor-sandbox.sh` / `bin/rtc-ship.sh`).

### Tests
- `tests/test_doors.sh` 44 passed (RED first: the pre-fix Python doors probed CRASH —
  `xcrun: error: missing DEVELOPER_DIR path`, the installer shim ran); mutation removing the
  door's floor check turns 11 probes red, restored green.
- `tests/test_door_kit.sh` 221 passed (new `door_chase`/`door_root`/`door_once`-TTL cases under
  bash, /bin/sh and dash; half-kit guard; symlink cycle terminates).
- `tests/test_gate_suite_count_and_derived_0241_0190.sh` 19 passed (2 new node cases).
- `tests/test_watch_until.py` 54 passed with the other pytest files (the shim-import guard now
  accepts that the sh door raises on import — the invariant "importing the entry never execs"
  holds).

## [1.17.4] — 2026-12-14 — --stall/--file-regex: honest clock comment and a discriminating reset control

### Fixed
- **`--stall`/`--file-regex` clock semantics now documented honestly.** A wall-clock probe call (tests, `--self-test`) uses the file's mtime for prior idleness, but the engine's clock is `time.monotonic()` (uptime), so there an already-stale file still needs one stall-window of watcher uptime to fire. The comment claimed mtime idleness unconditionally, which was misleading; the inline comment now states both cases. No behavior change (the ≥30m-free file-regex semantics, the STALL exit code and the regex-wins precedence are unchanged).
- **The "a changed file is not stalled" control is now discriminating.** It called the probe at `t0+30` against a 60 s window, so it passed even with the sig-change reset branch removed. It now calls at `t0+120` (past the window), so removing the reset turns it RED — verified by mutation (removed reset: self-test FAIL + the test fails; restored: green). Same strengthened in the kit's `--self-test` and `tests/test_watch_until.py`.

### Tests
- `tests/test_watch_until.py` 26 passed; `tests/test_ship_skill_watcher.sh` 25 passed; `tests/test_watch_kit.sh` 9 passed; mutation RED→restored→GREEN on the new control.

## [1.17.3] — 2026-12-14 — watch-until --stall for --file-regex; ship-skill silence watcher uses it

### Added
- **`--stall MIN` now works with `--file-regex PATH REGEX`.** A file whose (size, mtime) sig is unchanged for MIN minutes fires as STALL (exit 4) with a verdict line naming the window, reusing the session probe's stall pattern; a regex match still wins as DETECTED. The ≥30m refusal (obs 0237) stays on `--session-progress` only — a log's silence is a wake-up signal, the kill lives in the ship watchdog. `--stall` without `--session-progress`/`--file-regex` is a usage error (exit 2).

### Changed
- **The ship skill's silence watcher (step 4)** now runs `--file-regex "$L" '^EXIT:' --stall 10 --deadline 90m` instead of the `--cmd "grep … || find -mmin +10"` stopgap shipped in 1.16.1 — same semantics (fires on `^EXIT:` or 10 min of log silence), one vendored tool, no shell-quoting.

### Tests
- `tests/test_watch_until.py` `FileRegexStall` (4 tests): probe-level STALL on a silent file, regex-beats-stall, change-resets-the-clock control; CLI exit 4 on a silent log, exit 2 for `--stall` on an unsupported predicate, DETECTED with `--stall` on an `EXIT:` line. RED first (TypeError / exit 2); mutation (stall branch disabled) back to RED; restored green; full module 26 passed.
- The kit's `--self-test` gained the file-regex stall positive plus both controls (silent file fires, changing file does not, match beats stall).
- `tests/test_ship_skill_watcher.sh` pins the new `--stall 10` form, lacks `-mmin`, and behaviourally runs the documented watcher against quiet (exit 1) / silent (exit 4) / `EXIT:` (exit 0) logs — 25 passed; `tests/test_watch_kit.sh` 9 passed.
## [1.17.2] — 2026-12-14 — ship preflight primer: run rtc-ship from outside the worktree it reaps

### Docs — the reap-refusal preflight now lives where sessions read it at decision time

- `rtc-ship.sh --help` (the header block `usage()` prints) gained a "Preflight the cwd"
  section: run from OUTSIDE `<worktree-dir>`; the reap deletes it and the ship refuses up
  front (exit 2) while any shell's cwd — including the session's own — is inside; a `cd`
  inside a `run_in_background` command does NOT move the session cwd; after arming a
  background ship, `cd ~` immediately.
- `skills/ship/SKILL.md` flow step 1 gained the same preflight as a bullet next to the
  ship-target rule, so `/ship` surfaces it at the exact moment.
- No behavior change and no new hook — the exit-2 refusal remains the barrier. The
  recurring trap (~8 sessions; memory `rtc-ship-invocation-and-reaping.md`, observation
  0266) was a placement defect: the sentence previously lived only in recall-only memory.
  A user-scope primer for consumer repos already exists at
  `~/.claude/rules/plain-repo-rtc-ship.md` (`paths: **/rtc-ship.json`); this release
  propagates the same sentence to all plugin users.

## [1.17.1] — 2026-12-13 — the watch shim refuses to be imported instead of exec'ing the importer

### Fixed
- **`bin/watch-until` (the shim) raises `ImportError` when imported** instead of running its module-level `execv`, which replaced the importer's process with a watcher. Latent in rtc itself (its tests load the kit directly), but live in consumers: free-agents hit it when a status-line test imported the shim and each of 59 pytest workers died at collection with exit 5 'no tests ran' (fixed there in fff41df2, shipped 0.83.0). This ports the same guard and wording, so both shims stay in lockstep.

### Tests
- `test_shim_import_raises_instead_of_exec` (tests/test_watch_until.py): a SourceFileLoader import of the shim must raise `ImportError` naming the kit. The RED run was the hazard itself — against the unguarded shim the pytest process was replaced mid-run (output cut during the test, exit 2). Also fixes the stale `load_module` docstring (it said bin/watch-until; the kit moved to lib/watch/ in 1.17.0).

## [1.17.0] — 2026-12-13 — watch kit: rtc owns watch-until, other repos vendor it with door-kit

### Added
- **Watch kit** (`lib/watch/watch-until`): the transient watcher is now a run-to-completion kit, like spawn and tls. Other repos vendor it with `door-kit vendor --kit watch <repo>` and their ship gate catches a hand edit (exit 1) or a stale copy (exit 3). The kit is free-agents' current watch-until, so rtc now has the `DETECTED-FAILED` / `DONE` verdict split and the `--stall` ≥ 30 refusal it had missed: the old vendored copy was five free-agents commits behind.
- `tests/test_python_kits.sh`: the gate now runs the kits' Python tests (`test_pretrust.py`, `test_watch_until.py`). Before this, nothing in the gate ran `test_pretrust.py`. It fails, never skips, when no pytest is found (`RTC_PYTEST` overrides).

### Changed
- Spawn kit `labels.json`: new `surface_line` (info-only form until the broker exists); `surface_toggle` and `model_names_toggle` take a `{key}` placeholder instead of a fixed `t` / `m` (both letters are already taken in csl's lane screens).
- `bin/watch-until` is a shim that runs the kit; `portable/scripts/watch-until` is built from the kit.
- `tests/test_watch_until_vendored.sh` is now `tests/test_watch_kit.sh` (the ship-log pattern checks are kept; the provenance checks are gone with the provenance file).
- The shipped-paths scan in `test_ship_skill_watcher.sh` skips `__pycache__` (git-ignored, never shipped).

### Removed
- `scripts/vendor-watch-until.sh` and `bin/watch-until.provenance`: they copied watch-until from free-agents and pinned its sha, but nothing compared the pin with the source, so the copy went stale unnoticed. Fixes to watch-until now go to `lib/watch/` here.

## [1.16.1] — 2026-12-13 — the door-kit shim can no longer exec itself; the watchdog catches a silent spin

### Fixed
- **Canonical consumer shim `install/door-kit-shim.sh`.** The `bin/door-kit` shim in consumer repos ended in a bare `exec door-kit "$@"`. When another plugin's identical shim, or the shim's own `bin/`, came first on PATH, it re-exec'd itself forever. On 2026-12-13 a lasting-plans ship sat 17 min in the `door-kit check` gate with no output. The shim now execs the first `door-kit` on PATH that is not a shim: it skips its own directory and any file carrying the line `shim to the door-kit tool`, which every shim, old or new, has. When only shims are on PATH it exits 127 with one line saying so. Consumers copy this file verbatim.
- **The stall watchdog now catches a gate that burns CPU and prints nothing.** CPU without output used to count as progress forever, so a spinning gate (~40% of a core) never tripped. CPU now buys one extra window only: a gate with no output for 2× `stall_seconds` (default 1200 s) is STALLED (124), whatever the CPU. The `.stall` diagnosis names it: `no output for Ns while burning CPU (a spin, not progress)`.
- **The ship skill now arms a SILENCE watcher next to the `✖` watcher.** A hang prints no `✖`, so the `✖` watcher sat quiet for all 17 min. Step 4 now also launches `watch-until --cmd "…find "$L" -mmin +10…"`, which wakes the agent once the ship log has been still for 10 min and ends with the ship on `^EXIT:`. The skill says a silence is a wake-up to check the gate log, not a verdict.

### Tests
- `tests/test_door_kit_shim.sh` (7 checks): two shims first on PATH (a new one and an old-style `exec door-kit` one) still reach the real tool, `--help` is forwarded, and with only shims on PATH the shim exits 127 in under 5 s. All 7 fail against the old shim.
- `tests/test_stall_progress.sh`: a new spin case (silent, busy for 80 s against a 3 s window) must end as 124 with the spin diagnosis. The busy-silent case now runs against a 6 s window, so it still outlives one window.

## [1.16.0] — 2026-12-12 — native-surface kits: spawn, pretrust and tls kits, --surface launchers, door-kit named kits

### Added
- **Spawn kit** (`lib/spawn/spawn.sh`, `pretrust.py`, `labels.json`): one place that knows where the caller runs (`spawn.sh detect` → desktop | herdr | terminal | none) and opens a new session there (`spawn.sh open --surface auto|terminal|herdr|desktop`). A Herdr tab for a Herdr caller, a Terminal window for a terminal, a Claude Desktop draft (`claude://code/new`) for Desktop. Every open pre-trusts the folder first (realpath key), resolves `--cwd` to its real path, and says what happened in one result line (`SPAWNED` / `FELL_BACK` / `FAILED`); a fallback is never silent. `SPAWN_SINK` is the test fence: it records the exact command and acts on nothing.
- **TLS kit** (`lib/tls/tls_trust.py`): the canonical truststore shim. `inject()` is idempotent and never raises; `client_context()` clears only `VERIFY_X509_STRICT` (chain and hostname checks stay on).
- **`door-kit` named kits**: `door-kit vendor --kit NAME <repo>` copies `lib/NAME/` into a consumer; `door-kit check --kit NAME --against RTC_ROOT <repo>` now also fails with exit 3 when a vendored copy is stale against rtc's current source and exit 4 when that source is unavailable, so a release gate can refuse a stale copy. Without `--kit` everything behaves as before.
- **`--surface auto|terminal|herdr|desktop`** on `launch-claude-session` and `run-in-terminal`. `auto` follows the caller; the verified Terminal window path is unchanged. A Herdr or Desktop open goes through the spawn kit and relays its result line (STARTED/REPLIED verification stays Terminal-only). `run-in-terminal` refuses `desktop` (a Desktop session cannot host a password prompt) and, called from Desktop, opens a Terminal window and says so.

### Changed
- `claude_pre_trust.py` is now a thin wrapper over `lib/spawn/pretrust.py` (same CLI and API; the kit keeps the guards both earlier copies had: flock, mkstemp, 0600 backups, verified re-read, home-folder refusal). It no longer crashes on the system Python 3.9.
- `run-in-terminal` builds the window command in one place for both the Terminal and Herdr paths.

### Tests and known gaps
- Pinned by tests/test_spawn_kit.sh (87 checks, incl. the non-sink `SPAWNED` verification), tests/test_pretrust.py, tests/test_tls_trust.py, and new cases in test_door_kit.sh, test_launch_claude_session.sh and test_run_in_terminal.sh; the milestone reviewer's mutations each go RED.
- Known and recorded, not fixed here: `launch-claude-session` itself still uses definition-time `X | None` annotations, so it cannot start under the system Python 3.9 (waypoint `claude-pre-trust-py-73-uses`).

## [1.15.1] — 2026-12-12 — the 0241 suite-count gate stops refusing a single green pytest run

### Fixed

- obs 0241 fan-out guard: one pytest summary line (`N passed … in 1.23s`) now accounts for every `tests/test_*.py` file it collected, instead of counting as one suite. 1.15.0 refused every repo whose `test_cmd` is one pytest run over more than one test file — watch-your-step 0.17.1 on 549 passed, joyia-keyswitch 0.4.2 (which dropped its `test_cmd` to get through). The original incident shape (one `ALL PASS` for many shell suites) still fails. Tests: `g-pytest`, `g-mixed` (a `.sh` suite with no result line + a pytest summary), `g-pyfail` in `tests/test_gate_suite_count_and_derived_0241_0190.sh`; both new pass-cases were RED before the fix.

## [1.15.0] — 2026-12-12 — obs 0190/0208/0241 + prune-line quoting: fast derived-artefact door, CHANGELOG shape check, executed-suite count in the gate, quoted prune paths

### Changed
- obs 0190: `version_gate` now runs a derived-freshness check at the FAST door — `scripts/build-portable.py --check` must pass before the long suite starts (previously drift was caught only there, 17 min in; the v1.8.1 ship even merged with stale portable/).
- obs 0208: new `rtc_changelog.py check <changelog>` fails on a populated `[Unreleased]` section above the top versioned entry or a placeholder-only top body; `version_gate` runs it for every repo (also when the repo has its own `test_version_consistency.sh`). The ship skill now shows the CHANGELOG diff after `--bump-versions`.
- obs 0241: the `test_cmd` gate prints the executed result-line count (`pass (N result line(s), M suite file(s))`) and FAILS on zero recognisable result lines, or on exactly 1 when the repo has more than one `tests/test_*` file. ship-config gains the whole-job-list grouping recipe plus the planted-failure check.
- The skip-report prune line single-quotes `$MAIN`/`$WT`/`$BR` (peer review 2026-12-11, user decision recorded in d77af606): a worktree path with a space now pastes and executes as-is (u13d).
- Pinned by tests/test_gate_suite_count_and_derived_0241_0190.sh, tests/test_changelog_check.py, tests/test_ship_cleanup_optouts.sh (u13*), tests/test_ship_skill_rules_0208_0241.sh; each mutation-checked RED.


## [Unreleased]

## [1.14.1] — 2026-12-11 — a skipped reap says what it leaves

### Fixed
- **A ship refused for a shell standing in its worktree no longer suggests `--no-reap`.** Its one
  remedy is now: run `cd <canonical checkout>` as its own command, then ship again. The old hint
  traded a cwd problem for permanent leftovers: on 2026-12-10, four ships took `--no-reap`
  and kept 4 worktrees and 8 branches that nothing reaped or tracked.
- **A ship that skips the reap (`--no-reap` or `RTC_SKIP_CLEANUP=1`) now says what it leaves.** It
  ends with `PERMANENT: nothing reaps these later`, the kept worktree and its branch, the kept
  origin branch (when there is one), and one `prune when done:` line that removes the worktree
  before the branch. A `"reap": false` policy stays one quiet line, `kept by policy`. When a policy and
  a one-ship opt-out both apply, the report is printed.

### Docs
- ship-config labels the `reap` key in its menu, and `references/policy.md` documents it: what
  `true` deletes, that `false` is legal in the user-level template, and when `--no-reap` is right
  (only when the user asked to keep that ship's branch).

## [1.14.0] — 2026-12-10 — obs 0194/0197/0212/0191: dogfood-hook note, reap-in-finale, ship rules, visual-verify note

### Changed

- obs 0212: when the ship reaps the worktree, the finale line ("… is live") now also announces "worktree <path> was reaped — cd out first", not only the log.
- obs 0197: ship SKILL.md rules — never bump version surfaces on the ship branch yourself (pass the version; `--bump-versions` rewrites after the rebase); before shipping from a worktree, leave it (reap refuses a shell standing inside, exit 2).
- obs 0194: ship SKILL.md dogfood rule — a hook change is verified by feeding the INSTALLED script the hook's stdin JSON; the shipping session's live calls still hit the pre-install hook (not a verdict); a fresh `launch-claude-session` is the real end-to-end check.
- obs 0191: terminal-handoff gains a visual-verification rule (CPR with timeouts in a real window; raw-byte cards for a human verdict when capture is unavailable, kept open until a key press; fake-action harness preferred).
- obs 0181 was verified already applied (rebase/merge-predecessor rule) — closed with evidence. Gate: shell suites 34/34 + portable 8/8.

## [1.13.2] — 2026-12-10 — launch-claude-session mirrors a key-switch launcher caller's route

### Fixed
- **A window opened from a session started by a key-switch launcher could not log in.** `--route auto`
  copied the gateway address into the new window but not the key, which that kind of session
  gets from a helper. Such a caller (marked by the launcher's session environment variable) now opens windows through
  `claude-cloud-lean`, the same lean route. An explicit `--route` is still yours to choose.
  Extra claude flags go straight after `claude-cloud-lean` (it adds its own `--`), so they are
  never read as prompt text.

## [1.13.1] — 2026-12-09 — floor lab linux profile fixes (VM ssh user, home dir, lab copy, controls split)

### Fixed
- **Floor lab, linux profile:** `lab/floor.yaml` now pins the instance ssh user
  (`user: name: floor`) — without it `limactl shell` runs as the host-matching guest user,
  so `HOME=/home/floor` is not writable and every install-chain step failed with
  "Permission denied" (measured on a real rebuilt VM, 13/13 steps red). The provisioning now
  also ensures `/home/floor` exists and is floor-owned (cloud-init creates the account without
  `-m`). `bin/floor-sandbox.sh` checks `limactl shell <vm> -- id -un` against `--vm-user` /
  `FLOOR_SANDBOX_VM_USER` (default `floor`) at startup and exits 2 naming both users on
  mismatch; the lab dir is copied into the VM (`limactl copy` to the home parent — copying into
  an existing dest nests `lab/lab`) and `STEPS_DIR` is repointed there, with the old dir wiped
  first so reruns stay idempotent. The bash-3.2 controls moved from `install-chain.txt` to
  `controls.txt` so the install chain exits 0 while `controls.txt` is expected to exit 1
  (assoc.sh must fail under floor bash, plain.sh must pass). Added the PEP 723 proof fixture
  (`lab/controls/pep723.py` + `lab/steps/python-route.txt`): `uv run --script` at the base
  floor works on linux (pep723-ok 3.21) and macOS.
- **Fixed (final review):** finding 1 — the lab wipe and the `limactl copy` destination follow
  `--vm-home` / `FLOOR_SANDBOX_VM_HOME` (`VM_LAB=$VM_HOME/lab`, copy to the `$VM_HOME/` parent)
  instead of a hardcoded `/home/floor`; finding 4 — `STEPS_DIR` is repointed only when the steps
  file lives under the lab dir, an ad-hoc steps file outside it keeps its host path; findings 5/6 —
  the test stub allows only the exact `$VM_HOME/lab` wipe and execs only `env|bash|sh|true`,
  refusing anything else; finding 7 — the repoint test uses a lab-layout fixture
  (`<lab>/steps/steps.txt`) and asserts the exact `STEPS_DIR=<VM_HOME>/lab/steps` value;
  finding 8 — wipe/copy assertions match the exact logged lines.
  Documented, no behaviour change: finding 2 (`--runner` owns its environment — the VM user check
  and lab copy are skipped; now stated in `--help` and the README "Floor lab" section);
  finding 3 (copy destination is the home parent — comment already in place, now test-asserted);
  finding 9 (no change).

## [1.13.0] — 2026-12-09 — door kit + floor lab + ship-skill exit-code fix + door-kit ship gate

### Added
- **Door kit** (`lib/door/`, `bin/door-kit`): POSIX sh helpers that every repo's "doors" (hooks,
  user-facing `bin/*`, menus) use on an untouched Mac — `door_need_python`, `door_once`,
  `door_exec`, and `door_need_uv` (a private, pinned, checksum-verified uv; musl-aware asset
  choice; never touches PATH or rc files). `door-kit vendor <repo>` writes a generated copy plus
  `door-kit.json`; `door-kit check <repo>` exits 1 on drift — and **rtc-ship runs it as a gate**
  whenever the shipped repo carries `lib/door/door-kit.json`, so a hand-edited vendored copy
  fails the ship. 149 door-kit tests, green under bash 3.2 / sh / dash; shellcheck clean.
- **`bin/floor-sandbox.sh` + `lab/`**: the floor-lab harness, ported portable (no hardcoded
  checkout paths, loud-invalid env overrides); `--probe <cmd>` prints exactly one verdict line
  `WORKS|REASON|SILENT|CRASH <exit> <first stderr line>` for the audit's classifier; `--help`
  runs without side effects, an unknown flag exits 2.

### Fixed
- **`ship` skill, step 4:** the background-ship launch line now propagates the ship's real exit
  code (`rc=$?; echo "EXIT:$rc" >> "$L"; exit $rc`) — previously the watcher's notice always
  reported exit 0 no matter how the ship ended.

## [1.12.1] — 2026-12-09 — ship asks the release-mode question when the ship joins the plan

### Changed
- **`ship` skill, step 3: the release-mode question is asked when the ship joins the plan,
  not when its loop is about to run.** It said "asked every time" but not when, so a ship
  queued behind a wait (a peer session, CI, a review) asked it at launch, by which time the
  user may have left. Measured 2026-12-08 on motion-pipeline 0.9.6: the question went out
  after the user had gone, about six idle hours followed, and meanwhile the hyperframes pin
  drifted, so the first attempt failed at pre-flight. Now: ask it during the wait, batched
  with any other known human question, and ask again if the repo, branch or version changes
  afterwards; run `--test-only` (which includes the pre-flight pin checks) during the wait and
  once more right before the real run. `tests/test_ship_mode_timing.sh` pins the
  clauses in step 3 of both the host and the portable skill.

## [1.12.0] — 2026-12-08 — interpreter floor gates (python_floor / shell_floor)

### Added
- **Opt-in floor gates in `bin/rtc-ship.sh`**: `rtc-ship.json` keys `python_floor` (`"3.9"`) and
  `shell_floor` (`"3.2"`), each with a `<key>_test_cmd` defaulting to `test_cmd`. The gate runs
  serially after the tests gate passed, through the same `gate_once` / fail-fast path, labelled
  `python floor (3.9)` / `shell floor (bash 3.2)`, with a shim dir putting the floor interpreter
  first on PATH (`python3`/`python` or `bash`/`sh`) and `RTC_FLOOR_PYTHON` / `RTC_FLOOR_SHELL`
  exported. Unset key = gate off.
- **A declared floor with no matching interpreter FAILS**, never skips quietly: the log names
  `no interpreter found (tried …)` with the root-free hint `uv python install <ver>`. The only
  skip is `RTC_PYTHON_FLOOR=0` / `RTC_SHELL_FLOOR=0`, and it prints its SKIPPED line.
- **Explicit overrides fail loudly**: `RTC_PYTHON_FLOOR_BIN` / `RTC_SHELL_FLOOR_BIN` that are set
  but not executable, or report a different `major.minor`, exit 2 naming the variable.
  `RTC_FLOOR_SYSTEM_PYTHON` (default `/usr/bin/python3`) is the test seam for the system-python
  candidate. Candidate order: override → `uv python find <ver>` → system python → `python<ver>`
  on PATH; a candidate counts only when its reported `major.minor` equals the floor.
- run-to-completion opts itself into `"shell_floor": "3.2"`: its own suite now also runs under
  `/bin/bash` 3.2 in the gate (the shim matters here — brew's bash 5.3 is first on PATH).
- Docs: the `--help` header (keys + env), `README.md` ("Floor gates"), `skills/ship-config/SKILL.md`.

### Fixed
- **An unparseable `rtc-ship.json` no longer ships on defaults** (waypoint
  `rtc-ship-unparseable-rtc-ship`, found by the 1.11.0 M1 QC): every reader read a parse error as
  `{}`, so a typo'd config ran with the built-in `release_mode` full-ship. `policy_validate` — the
  one check every mode calls at top level — now exits 2 naming the file and the parse error, or
  "must be a JSON object"; a MISSING file stays legal. New `tests/test_cfg_malformed.sh` (14
  checks: broken and array configs on `--test-only`, `--which-config`, `--policy-missing`; absent
  file still works) — RED on the old reader (9 failures).
- Floor gates (M2 QC): in a pytest repo (no `test_cmd`) the floor ran BEFORE the pytest gate; it
  now runs after it and only when it passed. A declared floor with neither `<kind>_floor_test_cmd`
  nor `test_cmd` ran an EMPTY command and passed vacuously; it now exits 2 naming the key.

### Fixed — final review (2026-12-08; the reviewer reproduced 1–3 on macOS)
- **A skipped floor no longer stamps the tree green.** `RTC_*_FLOOR=0` let the run pass AND wrote
  the tree stamp, so the next run — without the skip — was served "already passed every gate" and
  the red floor never ran. A run with a skipped floor is now never stamped, and says so.
- **Floor config errors resolve at the door**, next to `stall_seconds` / `fail_fast`: a bad
  `RTC_*_FLOOR` value, a SET but invalid `RTC_*_FLOOR_BIN`, or a floor with nothing to run exit 2
  BEFORE the suite and the pre-flight start (a late exit 2 left the pre-flight running
  unsupervised). "No interpreter found" stays a gate failure.
- **The `python` shim name reaches Apple's system python.** `/usr/bin/python3` is an xcrun
  trampoline that picks the tool from argv[0]: a symlink named `python` failed with rc 72
  ("unable to find utility python") and could pop the CLT install dialog mid-gate. `python` is now
  a two-line `exec <interpreter>` wrapper; `python3` stays a symlink.
- The shell floor command's own TOP level now runs under the floor bash (`exec bash -c` through
  the shim); before, only its child processes did.
- A failure creating the shim dir is a FAILED floor gate, never the stale pass of the gate before
  it. `python_floor` / `shell_floor` must be `"major.minor"` strings (a JSON number 3.10 read as
  3.1): exit 2 naming the key. Under fail-fast, a pre-flight failure already reaped stops the
  floors from starting.

### Tests
- New `tests/test_python_floor_gate.sh` (57 checks): off-when-unset, pass, fail,
  missing-interpreter-fails with the hint, bad/wrong-version override exit 2, the PATH shim
  (python3 and bash resolve into the shim dir, `RTC_FLOOR_PYTHON`/`RTC_FLOOR_SHELL` exported,
  stub marker printed), `declare -A` RED under the real `/bin/bash` 3.2 with `echo ok` GREEN,
  and both skip envs. Went RED before the gate existed (21 failures), green after (35/35 at first; 57/57 with the QC and final-review checks — 11 of those RED on the code before the final-review fixes);
  all four plan mutations (drop the PATH shim; rc-0-with-empty-path; skip the version
  comparison; shim bash → PATH bash) turn the matching checks RED, then were reverted.

## [1.11.0] — 2026-12-08 — per-repo release modes, release holds, found-bug rules

### Added
- **Per-repo ship policy in `rtc-ship.json`** — three new policy keys, validated wherever they
  resolve (repo file or the user-level defaults template; an invalid value exits 2 naming key,
  value and allowed list, never falls through): `release_mode` (`branch-backup|dev-push|
  pre-release|full-ship`), `release_marks` (`tags-and-releases|tags|none`), `found_lint`
  (`umbrella|fix`). `pre-release` + `none` is rejected (a pre-release needs a tag).
  `rtc-ship.sh --policy-missing` prints the keys a repo has not chosen (template values do not
  count) so onboarding asks exactly those, once.
- **Release modes + the push-first floor** (`--mode <m>` in any position, or the configured
  `release_mode`): every mode except local-only pushes the branch unforced BEFORE any gate, so a
  red gate leaves the work pushed on its branch, never local. `branch-backup` pushes and exits;
  `dev-push` merges and pushes the default branch with no tag and no release; `pre-release` adds
  `--prerelease --latest=false` to the release; `full-ship` is the previous loop. A repo with no
  `origin` remote exits 2 ("no remote: choose local-only or add a private remote").
- **Release marks** (`release_marks`): `tags` tags and pushes then skips the release (the same
  path `LA_GH_RELEASE_DENIED=1` takes, announced with the cause); `none` skips the tag entirely
  and confirm-live reads the default branch's manifest, so no phase line claims a tag or release
  that does not exist.
- **Release holds**: `rtc-ship.sh --set-hold <wt> "<reason>"` commits `.rtc/HOLD` and pushes the
  branch (refused on the default branch); the ship refuses to merge a held branch on the throwaway
  gate branch, before any gate, so `.rtc/HOLD` can never reach the default branch; an uncommitted
  `.rtc/HOLD` only warns. `--record-dogfood <wt> <evidence>` writes a receipt naming the branch's
  CURRENT HEAD into the git dir (never committed, slash-safe branch name), running
  `.rtc/pre-package.sh` when present; `--lift-hold` refuses without a current-HEAD receipt, then
  removes the hold in a commit carrying the `Rtc-Dogfood-Receipt` trailer. A hold removed by hand
  (no trailer / wrong parent) is refused at the merge.
- **One policy reference**: `skills/ship-config/references/policy.md` is the single home of the
  mode/mark tables (local-only is never remembered, with the why), onboarding, the lint/real-bug
  table, the real-bug deferral rules and the hold rules; the run skills, the nudge and the README
  point at it instead of restating it. The depth cut-off options are gone: the ship loop is
  authorized to the repo's release mode, offered first when configured.

## [1.10.0] — 2026-12-06 — the bump regenerates what embeds the version

### Added
- **`.rtc/post-bump.sh` hook point** (`bin/rtc-ship.sh` `bump_versions()`): after every declared
  surface is written, `--bump-versions` runs the repo's optional hook with cwd = the worktree and
  `RTC_VERSION` set, then lists what it changed. A generated copy that embeds the version is
  rebuilt by the one step every release passes. free-agents' `portable/` failed the ship gate
  after the bump in 0.70.1, 0.70.2 and 0.72.0 because nothing regenerated it.
- A failing hook fails the bump, naming the hook and its exit code. A hook file that is present
  but not executable is refused loudly, never silently skipped. No hook means the old behaviour,
  unchanged.
- run-to-completion uses the hook itself: its `.rtc/post-bump.sh` rebuilds its own `portable/`.
  This release's bump was the first real run (the bump regenerated 4 portable files, and
  `build-portable.py --check` passes).

### Tests
- New `tests/test_post_bump_hook.sh` (10 checks: version and cwd seen by the hook, runs after the
  manifest bump, changed files listed, failing and non-executable hooks fail the bump, no hook =
  no change). It went RED before the code existed (7 of 10). The mutation "ignore the hook's exit
  code" turns 2 checks RED.

## [1.9.0] — 2026-12-05 — Run premortem at autopilot kickoff

### Added
- **A run premortem at autopilot kickoff** (new Kickoff step 4, `skills/autopilot`): assume the user returns and the run **certainly failed** — harm, a false success, work silently skipped — and write 3–7 lines, each in the four-label form **DON'T** → **INSTEAD** → **DETECT** → **AT**, plus one false-success line, recorded where the run's goal lives. The checklist stays exactly three phases; the premortem is a kickoff step, not a fourth phase, and it asks the user nothing.
- **`execute-unattended`**: one line at each item's start — re-read the run's Do-not lines whose **AT** names the item and run their **DETECT** in the item's receipt (the skill is already over the word budget, so a line, not prose).
- **`close-out-the-run`**: the final wrap now lists the run's Do-not lines — each **DETECT** ran? fired? what was done.
- Unattended runs are where a false success survives longest, because nobody is watching; premortem framing (failure certain) cuts overconfidence most (Veinott et al. 2010).

### Tests
- New `tests/test_run_premortem.py`: red-first pins on kickoff step 4 (labels, `certainly failed`, false-success line, recording), the three-phase checklist invariant, the execute-unattended line, and the close-out DETECT report. Mutation-checked: stripping the `**INSTEAD**` label from step 4 turns the pin RED (the first pin draft missed this because the step's own prose also contained the word "INSTEAD" — the needle is the bold label).

## [1.8.6] — 2026-12-05 — the version is checked against the tags origin has published, at the bump, the door and the tag

### Fixed
- **A version another session already published, or one below the newest, is refused before it
  costs anything.** Tags are a shared namespace across concurrent sessions, and nothing compared
  the version with what origin had published: a version LOWER than the newest one shipped as a
  confusing older tag, and a duplicate died only after every gate, with an opaque
  `fatal: tag … already exists` — or, published after the ship's fetch, the non-atomic push could
  land the default branch and then reject the tag (merged, never tagged). Seen: free-agents v0.64.3
  picked two minutes before v0.65.0 was published (2026-11-28); rtc v1.8.3 published by another
  session between a fetch and a bump (2026-12-05).
- The check asks ORIGIN (`git ls-remote --tags`), never the local tag list, at every point that
  commits to a version: `--bump-versions` before any surface is written, the ship door before any
  gate, and again right before `git tag`, since another session can publish while the gates run.
  Versions are compared by value (an empty `tag_prefix` still sees `v1.2.3`; `0.03.0` is `0.3.0`).
  No origin remote = no shared namespace = no check; an origin that cannot be listed fails closed.
- New test: `tests/test_ship_tag_preflight.sh` (26 cases, 13 red on 1.8.5; seven mutants each turn
  their own case red). Out-of-family review: Gemini 3.8 Flash — two findings fixed, two rejected
  with reasons in the commit (`6076bfd`).

## [1.8.5] — 2026-12-05 — credential-free ANTHROPIC_* labels no longer count as a route

### Fixed
- **`--route auto` no longer mistakes model-menu labels for credentials.** `has_route()` counted
  any `ANTHROPIC_[A-Z0-9_]+` variable, including the credential-free
  `ANTHROPIC_CUSTOM_MODEL_OPTION*` labels Claude Code's model menu writes into the shell. On a
  shell that carries those labels but no real route, `auto` resolved `inherit` and launched a
  plain `claude` with no route, instead of the learned launcher. A route now requires
  `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL`, `CLAUDE_CODE_USE_*`, or
  `CLAUDE_CODE_OAUTH_TOKEN`. What gets *copied* into the new window (`CREDENTIAL_VARS`) is
  unchanged — copying harmless labels along is fine. Tests: `tests/test_launch_route.sh`
  (labels-only fixture classifies `none`; labels + a real base URL still classify `env`),
  `tests/test_launch_claude_session.sh` (outside a session with labels only, `auto` uses the
  learned launcher; inside a wrapper session with labels-only env, `auto` falls to the launcher;
  control: a real base URL is still inherited).

## [1.8.4] — 2026-12-05 — a failed ship never rewrites the real branch; shipped branches leave origin only with a content proof

### Fixed
- **A failed ship no longer rewrites the branch you shipped.** The rebase onto the default branch
  ran on the real branch BEFORE the gates, so a gate that then failed left it rebased (same
  patches, new shas) and the next push of the same work was non-fast-forward (seen 3×,
  2026-11-28/29). The rebase and every gate now run on a throwaway `rtc-gate/<branch>-<ts>`; the
  real branch moves only after all gates pass, and any failure or INT/TERM restores it and deletes
  the throwaway. A leftover `rtc-gate/` checkout is refused at the door. 1.7.13's rule is kept
  inside the throwaway: a branch that already contains the default branch is not rebased at all.
  Test: `tests/test_c1_failed_ship_branch.sh`.
- **Shipped branches no longer pile up on origin.** After a rebased ship the branch's pushed commits
  are reachable only from `origin/<branch>`, so the blind `git push --delete` was refused by
  watch-your-step's git-level branch guard and the branch stayed behind. The cleanup now proves the
  content first — ancestor, tree, or patch-id inside THIS ship's range (bounded by the pre-ship
  default tip), or the tip's tree matching the tagged release — and only then deletes, through the
  guard's documented `WYS_ALLOW_BRANCH_DELETE` exemption. With no proof the branch is kept and the
  log says so loudly; the release itself still succeeds. Enumeration fails closed: a broken ref
  can never "prove" a branch by producing an empty list. Test:
  `tests/test_ship_cleanup_origin_branch.sh` (mutations: dropping the proof, the override, the
  tagged-release proof or the fail-closed capture each turn a case red).
- Merge of the two with 1.7.13 verified by mutation (`test_ship_rebase_contained.sh`: disabling the
  contained check turns 8 of 20 red); out-of-family review of the merged block: StepFun Step 5
  Preview, no defects.

## [1.8.3] — 2026-12-05 — the stall watchdog no longer mistakes a hung test's idle event loop for progress

### Fixed
- The gate stall watchdog counted ANY gain in the gate tree's CPU time (one centisecond) as
  progress. A hung Textual/asyncio test keeps its event loop ticking at ~2% of one core (measured
  1.83% for an animated widget), so the motion-pipeline 0.8.15 gate sat 2 h 52 min with no output
  and the watchdog never fired. CPU now counts as progress only at `STALL_MIN_CPU_PCT` (10%) of one
  core between samples, scaled by the real time between samples. A silent gate burning CPU and a
  gate that prints while sleeping are still never stalls. A gate that is legitimately silent AND
  near-idle for longer than the window needs a larger `stall_seconds`.
- New cases in `tests/test_stall_detect.sh`: a ~2–5% trickle at 1 s polls and a ~5% trickle at 4 s
  polls both end as 124 (the second pins the scaling: a fixed 10 cs floor passes the first and
  fails it). Out-of-family QC: Gemini 3.8 Flash.

## [1.8.2] — 2026-12-04 — --bump-versions takes the title as the heading subtitle, never the previous entry's

### Fixed
- `rtc-ship.sh --bump-versions <wt> <ver> "<title>"` copied the PREVIOUS entry's whole heading,
  subtitle included, and dropped the title into a bullet — cost-tracker 0.25.1 and free-agents
  0.68.1 both got the prior release's subtitle (and audit-loose-ends 0.13.14 a stale plan path).
  The inherited structure (level, brackets, date) is kept, everything after the date is cut, and
  the title argument becomes the only subtitle; without a title the heading carries none. The body
  keeps the placeholder the release door refuses to publish, so real notes are still required.
  New test: `tests/test_c2_bump_subtitle.sh` (red on 1.8.1, green here).
- `portable/` was left at 1.8.0 by the 1.8.1 ship; regenerated.

### Docs
- The fail-fast + log watcher plan (`docs/superpowers/plans/2026-12-03-…`) is marked `completed`
  — its work shipped as 1.8.0 / 1.8.1, but the closing step never ran.

## [1.8.1] — 2026-12-03 — a branch that already contains main ships without a rebase

### Fixed
- `rtc-ship.sh` rebased every branch onto `origin/<default>` before its gates, even one that
  already contained it. A branch that took main in by a **merge** (the rule for a pushed branch)
  was flattened: the merge was dropped, every commit replayed, and a conflict the merge had
  already resolved came back, so the ship refused (2026-12-03, motion-pipeline 0.8.16:
  `CONFLICT … tests/test_render_screen.py`). Now, after the fetch, a branch that contains
  `origin/<default>` skips the rebase and the log says
  `already contains origin/<default> — no rebase`; a branch behind it rebases as before, and the
  fast-forward merge after the gates is unchanged. New `tests/test_ship_rebase_contained.sh`
  (rehearsal rig, cases A–E: merged-in conflict, behind-and-linear, plainly ahead, main moved
  from a second clone): it failed on 1.7.12 and passes now; six mutations all RED.

## [1.8.0] — 2026-12-03 — ship fails fast; the ship skill arms a log watcher

### Added
- **Fail-fast gates** (`RTC_FAIL_FAST` / `rtc-ship.json "fail_fast"`, default **ON**): the first
  FINAL gate failure — after any stall retry — cancels the gates still running and ends the run.
  `watch_gate` gains an optional sibling-pid argument and returns **125** when that sibling failed
  first, so a failing pre-flight ends a long suite within ~2 polls; the cancel path `kill_tree`s
  only the pids `gates()` launched (never a name-based kill). `0` / `false` runs every gate; a
  set-but-invalid value exits **2** naming the key before any gate launches.
  Pinned by `tests/test_gate_failfast.sh` (mutations RED: no `kill_tree` → orphan RED,
  4th arg ignored → RED, default 0 → RED).
- **Vendored `bin/watch-until`** — byte-identical copy of free-agents' transient watcher, pinned by
  `bin/watch-until.provenance` (source URL + commit + sha256). `scripts/vendor-watch-until.sh`
  re-vendors from a free-agents checkout (passed as an argument, never hardcoded) and refuses a
  dirty source. The portable package carries it as `scripts/watch-until`. Pinned by
  `tests/test_watch_until_vendored.sh` (mutation RED: a 1-byte local edit breaks the sha test).
- **The ship skill arms a log watcher with every background ship**: step 4 launches
  `rtc-ship.sh … > "$L" 2>&1; echo "EXIT:$?" >> "$L"` with `run_in_background` (a FRESH log per
  run) and, in the same response, the vendored `${CLAUDE_PLUGIN_ROOT}/bin/watch-until
  --file-regex "$L" '(?m)✖|^EXIT:' --deadline 90m`; a detected `✖` is reported, `TaskStop`s the
  ship only if still running (fail-fast normally already exited it), confirms nothing was
  published via `git ls-remote`, then ship and watcher are relaunched together. The `cd` to the
  canonical checkout is its own foreground call before the launch. Pinned by
  `tests/test_ship_skill_watcher.sh` (mutation RED: watcher line dropped).

### Fixed
- A FAILED gate whose log carries no `FAIL`/`✖` lines (a quiet `exit 1`) no longer errexit-kills
  the ship mid-classification (grep's rc 1 under `set -euo pipefail` stopped the run before the
  cancel/baseline/tail steps); the classification greps are now `|| :`-guarded.
- QC review (out-of-family dispatch, 2026-12-03) fixed two fail-fast edges: the pytest
  `no tests ran` branch now sets `failed_label`/`failed_log` (the cancel line no longer prints
  `after  failed` and the baseline diagnoses the real gate), and `watch_gate` reaps an
  already-exited foreground (ps zombie check) before honoring a sibling's failure, so a passed
  gate is never reported cancelled. Pinned by `no_tests_ran_names_the_failed_gate` and
  `finished_gate_not_mislabeled` in `tests/test_gate_failfast.sh`.
- QC review #2 (out-of-family dispatch, 2026-12-03): the vendored-watcher suite now pins the
  upstream sha as a literal — a coordinated file+provenance edit goes RED, not just a local
  edit — and drives `scripts/vendor-watch-until.sh` itself (clean-checkout vendoring with
  provenance commit+sha, dirty-source refusal rc 2 leaving the copy untouched, and the
  --help / unknown-flag / no-args / non-git argument contracts); the vendor script refuses a
  non-git directory with rc 2 instead of crashing on `rev-parse`. The ship-skill suite pins the
  step-4 clauses (cd-first, `EXIT:$?`, `--deadline 90m`, `git ls-remote` confirmation,
  TaskStop-only-if-running, do-not-retry-blindy, relaunch-both) inside the step-4 block and
  scans shipped files for `~/ClaudeWorkspace` / plugin-cache paths.
- Final review (out-of-family dispatch, 2026-12-03) fixed two more fail-fast edges: with
  fail-fast OFF the sibling watch in `watch_gate` is never armed (a failing pre-flight no
  longer cancels a running suite under `RTC_FAIL_FAST=0` — previously silent), and a gate that
  reaps 0 after the cancel attempt keeps its true rc instead of being reported 125. Pinned by
  `optout_preflight_fail_runs_suite_to_end`. The fail-fast suite's whole-run elapsed bound is
  60 s against a 90 s rig guard: under the ship's 12-way parallel gate the version-gate overhead
  alone measured up to ~40 s (the same load flaked `test_gate_supervision.sh`'s 30 s bound).

## [1.7.12] — 2026-12-01 — cleanup reports tree-identical but unmerged remote branches (report-only)

### Added
- After a ship, `rtc-ship.sh`'s cleanup prints a notice for every remote branch whose tree is
  identical to the shipped default branch's tree but whose commits are not its ancestors — the
  hand-flattened-duplicate shape (2026-12-01: the get-haiggoh 0.13.6 ship left
  `feat/shipped-tree-smoke-ci` behind because its merge-shaped commits are no ancestor of main).
  Report-only: tree-equality is not a disposable criterion (another machine's worktree may sit on
  the ref), so nothing is deleted; the notice names the manual `git push origin --delete`.
  Pinned by `tests/test_cleanup_leftover_report.sh` (mutations RED: deleting instead of
  reporting, and reporting already-merged branches).

## [1.7.11] — 2026-12-01

### Fixed — `run-in-terminal` never hands Terminal.app another session's identity
- A Terminal.app cold-started by a Claude session's `osascript` keeps that environment and
  gives it to EVERY later window (2026-12-01: windows ran with transcript saving off —
  "inherited CLAUDE_CODE_CHILD_SESSION marker"). The session-identity set is now unset for the
  script itself (every `osascript` call), and the window command unsets it again, so a
  Terminal that is already poisoned still starts the command clean. Route credentials are
  untouched (`launch-claude-session` inherits them on purpose).
- Tests: the fake `osascript` records env NAMES; the captured window command is EXECUTED in a
  poisoned shell and must start with none of the identity (mutations RED, incl. an echoed
  `unset` that a string check alone passed).

## [1.7.10] — 2026-12-01

- honour `LA_GH_RELEASE_DENIED=1`: free-agents exports it where its blind-trust "Always block Github
  releases" deny entry is installed — an entry that only matched `gh release create` typed into the
  Bash tool, never the same command inside this loop. The ship now merges, tags and pushes, then
  skips the assets, the GitHub release and post-release, and says so (finale + a ⛔ phase line).

## [1.7.9] — 2026-11-30

- refuse to ship when a caller shell stands inside the reaped worktree

## [1.7.8] — 2026-11-30

- feat: post-reap orphan warning naming the reaped worktree

  After every successful reap (clean-tree and backup-first), cleanup now also prints
  `⚠ worktree <WT> no longer exists — any shell or session whose cwd is inside it is
  orphaned; cd elsewhere (e.g. cd ~) before the next command`. An in-rtc `$PWD` check
  cannot see this route — the ship ran as `cd <canonical> && rtc-ship.sh <wt>` while the
  harness session's cwd was left inside the worktree (3 recurrences on 2026-11-29, first
  post-ship verify failed unrun). No warning on any keeping path (`--no-reap`,
  `RTC_SKIP_CLEANUP=1`, `"reap": false`). Tests: positive pins on both reap paths naming
  the exact reaped path, negative pins on both skip routes; full gate
  (`parallel -j 12 bash ::: tests/test_*.sh`) green.

## [1.7.7] — 2026-11-28

### Fixed — the post-tag visibility probe works for PRIVATE repos

- A private GitHub repo has no public CDN copy: the probe curled raw.githubusercontent.com
  unauthenticated, got 404 six times AFTER the tag was pushed, and failed the ship blaming
  "installers" (a private key-switch tool, 2026-11-28 — which had to document `RTC_TAG_VISIBILITY=0`).
  The probe now asks GitHub once (`gh api repos/<slug> --jq .private`) and, for a private repo,
  reads the published surface authenticated (`gh api …/contents/<path>?ref=<branch>`), still
  proving the default branch carries the new version. Public repos keep the raw CDN read; a
  failed privacy lookup reads as public (the old behaviour).

### Fixed — a plain repo without a version file is probed on its CHANGELOG

- `"manifest": ""` with no `version_file` polled an undeclared `VERSION` file that does not
  exist. The published surface is now the declared version file, else the CHANGELOG top entry
  (read through the fence-aware scanner) — the same anchor `version_gate` uses. Every plain repo
  here that has a `VERSION` file declares it, so none changes behaviour.

### Fixed — the gate names its real anchor on a plain repo

- `version_gate` printed an empty-label line (`   : 0.1.2`) and said "… manifest says X" on
  repos that have no manifest. It now names the anchor it compares against: the manifest, the
  version file, or the CHANGELOG.

Tests: `tests/test_ship_visibility_private.sh` (12 checks, red first; forcing "public" → 2 red);
all shell suites 801 passed.

## [1.7.6] — 2026-11-28

### Added — `"kind": "regex"` extra version surface (a version that lives in source code)

- `extra_version_surfaces` entries may now be `{"path": …, "kind": "regex", "pattern": …}` for
  versions in source files — Python `__version__ = "x"`, `VERSION = "x"`, any language. The
  pattern needs exactly ONE capture group (the version) and must match exactly ONCE: zero matches
  and two or more both fail loudly, never pick one. A bad regex, a missing pattern, or a pattern
  with zero/two groups is refused at load time. The write replaces only the captured span.
- Motivated by a private key-switch tool (version only in `keyswitch/__init__.py`, no JSON manifest),
  which had to ship 0.1.2 by hand on 2026-11-27.

### Fixed — `--bump-versions` on a plain repo (`"manifest": ""`)

- The bump opened `os.path.join(top, "")` — the repo directory — and died with
  `IsADirectoryError`, so the 1.6.3 plain-repo path only ever worked for the gate. An empty
  manifest is now skipped, as the gate already does.
- `portable/` regenerated (it had drifted on main before this change: `tests/test_portable.py`
  failed 2 on 2026-11-28 main as well).

Tests: `tests/test_regex_surface.sh` (20 checks, red first; mutating the ambiguity guard → 2 red).

## [1.7.5] — 2026-11-28

### Added — `tag_gate`: the commit a tag lands on must carry the ship version on every surface

- 2026-11-28, free-agents v0.65.0 shipped broken: the release rebase dropped the version-bump
  commit, every surface still agreed (on 0.64.2), the door and `version_gate` read the *worktree*
  *before* the rebase, and nothing compared the *committed* tree to the version being shipped — so
  tag v0.65.0 landed on a commit reading 0.64.2 and was invisible to version-keyed installers until
  the tag was moved (broken-tag exception). Root fix: `tag_gate <repo> <ref>` reads every declared
  surface via `git show <ref>:<path>` (manifest, changelog top, version_file, roadmap,
  extra_version_surfaces — the same readers `version_gate` uses, no second implementation) and
  refuses unless each equals the ship version; a declared-but-absent surface fails, never passes.
- The ship calls it twice: after the rebase (a rebase that drops the bump is named in the refusal)
  and again right before `git tag`, on the exact ref about to be tagged (both merge routes). New
  standalone mode `rtc-ship.sh --tag-gate <dir> <ref> <version>` runs the same check without a full
  ship, so hand-rolled ships can gate their own tag step.
- Pinned by `tests/test_ship_tag_gate.sh`: 21 cases, including the dropped-bump shape, per-surface
  regressions (changelog, VERSION, ROADMAP, extra surface), absent-surface refusal, a healthy
  full ship still tagging with the gate visible at both call sites, and a planted negative (wrong
  version argument). Mutation-checked: silencing the tag_gate changelog comparison turns exactly
  the changelog-regression cases red.

## [1.7.4] — 2026-11-27

### Fixed — the version gate and `--bump-versions` ignore fenced headings too

- Closes the two scans 1.7.3 listed as known: a `## x.y.z` inside a ```` ``` ```` / `~~~` fence
  above the top entry was read as the CHANGELOG's version (false "version surfaces disagree"), and
  `--bump-versions` treated a fenced heading of the new version as an existing entry (no entry
  written) or used a fenced heading as its style source and insertion point (the entry landed
  inside the fence). The generic gate, this repo's own `tests/test_version_consistency.sh`, and
  the bump now read through `bin/rtc_changelog.py`: a new `top` subcommand, and `mask()` — fenced
  lines blanked in place at the same length, so the bump's offsets stay valid in the real file.
- Pinned by 4 new cases in `tests/test_ship_changelog_fences.sh` (9 red first, incl. the repo's
  own version test against a planted fenced tree); 7 mutants of `rtc_changelog.py` each killed.
- Not covered: the ROADMAP resolver (`roadmap_target`) still reads headings fence-blind — a
  different file, no reported case.

## [1.7.3] — 2026-11-27

### Fixed — CHANGELOG scans no longer read headings inside fenced code blocks

- A `## x.y.z` line inside a ```` ``` ```` / `~~~` fence is an example, not an entry, but four ship
  scans matched it anywhere: the door's "has an entry" grep (a fenced example could stand in for a
  MISSING entry — false pass), the door's placeholder check, the 1.6.4 tag/entry count (false WARN,
  or false HARD when the fence showed the shipped or previous version), and the release-notes
  extraction (a fenced example above the entry was published as the release body; one inside the
  entry truncated it). All four now read through `bin/rtc_changelog.py`, one fence-aware scanner
  with CommonMark rules (only the same fence character at ≥ the opening length closes a fence).
- The door's placeholder check read the body from mid-heading-line, so a dated
  `## [x] — date` placeholder — the form `--bump-versions` writes — passed the door and was only
  refused at tag time, after a full gate run. The body now starts on the line after the heading.
- Pinned by `tests/test_ship_changelog_fences.sh` (new, 8 red first) and 3 new cases in
  `tests/test_ship_changelog_tags.sh` (4 red first); 5 mutants of `rtc_changelog.py`
  (any-char-closes, never-closes, no-fence-skip, body-from-heading-line, `###`-ends-entry) are
  each killed — the last needed a new `###` sub-section assertion, a rule that was never pinned.
- Known, not yet fixed (fail loudly, never publish): the version gate's top-heading read and
  `--bump-versions`' "entry exists?" check still see fenced headings.

## [1.7.2] — 2026-11-26

### Changed — release-train paragraph in the ship skill (plan 2026-11-26-merge-not-rebase-published-branches)

- `skills/ship/SKILL.md` "Rules that still apply" now covers preparing the next release while
  its predecessor is still in review: merge the predecessor's branch into a pushed release
  branch (never rebase it — it is published), run gate and review in parallel, gate the ship on
  the predecessor's TAG existing (`git ls-remote --tags`), and re-merge the default branch once
  more after it ships.

## [1.7.1] — 2026-11-26

### Fixed — a launch into an untrusted folder no longer stalls at the trust prompt

- `launch-claude-session` now pre-trusts its `--cwd` folder before opening the window
  (`PRE_TRUSTED` / `ALREADY_TRUSTED`). A session in a folder Claude Code had not trusted yet
  stopped at the trust prompt, never registered, and the launch timed out as `NOT_STARTED`
  (found dogfooding 1.7.0 on the launcher route). The writer, `bin/claude_pre_trust.py`, is
  vendored from the free-agents plugin's probed and reviewed helper: it sets exactly one field,
  `projects[<realpath>].hasTrustDialogAccepted`, after a backup, and verifies it by re-read.
  `--no-pre-trust` opts out; `--dry-run` writes nothing; a failed trust write opens no window.

## [1.7.0] — 2026-11-26

### Added — real terminal windows with a verified outcome

- `run-in-terminal`: runs a command in a real Terminal.app window for steps that need a human
  at a TTY (sudo or password prompts, interactive logins, pickers, TUIs) and reports
  `VERIFIED` / `NOT_VERIFIED` / `EXITED_EARLY` by polling a `--verify` test; an already-true
  state prints `ALREADY_SATISFIED` and opens nothing. The early-exit window tail masks
  token-shaped strings.
- `launch-claude-session`: opens an interactive Claude Code session and proves it `STARTED` and
  `REPLIED`. The route is learned from the process tree instead of configured by name: it
  inherits the caller's credentials by default, launches plain `claude` with nothing copied on a
  normal Anthropic login, and with `--route launcher` re-runs the program that started the
  calling session. The route is remembered (no credentials, mode 0600) for calls from outside
  any session; `--route-info` shows it.
- `terminal-handoff` skill plus one sentence in the SessionStart hint, so sessions know the
  commands exist and never approximate a real window with a headless run.

## [1.6.4] — 2026-11-26

### Added — door refuses a CHANGELOG that lost or duplicated a released entry

- The ship door now checks the CHANGELOG against the repo's published tags right after the
  rebase: HARD-fail when the version being shipped has more than one entry, or when the newest
  published tag below it has zero or more than one — the rename-in-place case that made
  motion-pipeline v0.7.1 replace 0.7.0's entry (2026-11-22) and the duplicated [0.20.1]/[0.20.0]
  headings waypoints carried (2026-11-25). WARN-only for older published tags without an entry
  and for other duplicated headings, so legacy history cannot block future releases
  (user decision 2026-11-25: "every tag, warn-only for old"). Tags reach the checker through the
  environment, not a pipe — the heredoc is python's stdin.
- Pinned by `tests/test_ship_changelog_tags.sh`: 14 assertions, 9 red first, 5 mutants killed
  (renamed_previous_refused, duplicate_new_refused, duplicate_previous_refused,
  older_gap_warns_and_ships, healthy_changelog_ships_silently).

## [1.6.3] — 2026-11-24

### Fixed — the tag-visibility gate and the version gate could never pass for a plain repo

- A repo declaring `"manifest": ""` (e.g. mac-claude-migration) has no `.claude-plugin/plugin.json`
  on the CDN. `published_version()` fetched the empty manifest path (`raw .../main/` → 404) and
  read `<nothing>` forever, so after merge+tag+push the visibility gate failed all 6 polls and the
  release had to be finished by hand (mcm v0.3.1, 2026-11-24). The gate now polls the declared
  `version_file` (default `VERSION`) on the default branch and compares its whole trimmed content;
  the failure message names the real surface. The local version gate anchors on the version file
  (or changelog) when no manifest is declared, instead of refusing with an empty `no version in` path.
  Pinned by `tests/test_ship_visibility_plain_repo.sh` (mutation-checked: the old script goes RED,
  the fixed one 6/6; adjacent suites green: visibility_remotes 12/12, tag_visibility 4/4, gates
  33/33, ship_door 19/19, rtc_ship 94/94, declared_surface 100/100).

## [1.6.2] — 2026-11-16

### Fixed — two ship-loop defects found by shipping 2026-11-16 (both reproduced live)

- **Vacuous test_cmd guard:** a `test_cmd` whose final, unpiped segment quotes an interpreter
  call inside `echo '...'` PRINTS the suite command and never runs it — the gate then passes on
  red trees (brief-agents' rtc-ship.json shipped that shape; its v0.2.4 gate stamped a
  4-failure tree green). `gates()` now refuses such a test_cmd as a config error (exit 2)
  before any gate launches and never stamps the tree. A quoted line that IS piped into
  `parallel` still executes and stays legal. Pinned in `tests/test_gates.sh`
  (mutation: guard removed -> red tree stamped -> RED; restored -> 33/33).
- **Placeholder release notes:** `--bump-versions` accepted an optional title that seeds the
  new CHANGELOG section (placeholder remains without it), the ship DOOR refuses a
  placeholder-only section for the shipped version, and the release step itself refuses to
  tag/publish when the extracted notes are the placeholder — three releases
  (brief-agents v0.2.4/v0.2.5, cost-tracker v0.20.13) published "(release notes go here)"
  bodies before this. Pinned in `tests/test_rtc_ship.sh` + `tests/test_ship_door.sh`
  (mutation: door check removed -> RED; restored -> 19/19).

## [1.6.1] — 2026-11-15

### Added — Wave D: committed portable package (COORDINATION C1/C2)

- New `scripts/build-portable.py` (from the reviewed pilot pattern) generates the committed
  `portable/` package: same-name manifest, all 9 workflow skills, both hooks, and the
  shipper scripts at `scripts/` (moved from `bin/` byte-identical — rtc-ship.sh resolves its
  dir from BASH_SOURCE). Skill refs to this plugin's `${CLAUDE_PLUGIN_ROOT}/bin/rtc-ship.sh`
  are rewritten to `scripts/`; generic `<repo>/bin/rtc-ship.sh` refs are untouched. The ship
  loop itself is host-only (git+gh+TTY+push) — components say so (`code: true` only).
  Emits PORTABLE-BUILD.json + deterministic dist zip.
- tests/test_portable.py pins freshness, same-name manifest, no bin/, the byte-identical
  move + doc rewrite, closure, C2 schema, zip, and a functional check that the portable
  shipper answers --which-config from the portable root.

## [1.6.0] — 2026-11-14

### Added — user-level defaults template (waypoint rtc-ship-user-level-default)

- One `defaults.json` under the plugin data dir (RTC_DEFAULTS_FILE override, or
  $CLAUDE_PLUGIN_DATA, else ~/.claude/plugins/data/run-to-completion/) whose POLICY keys
  (require_default_branch_checkout, reap, stall_seconds, stall_retries, test_workers) every repo
  inherits: a repo's own rtc-ship.json value always wins, `"extends": false` opts a repo out.
  Created on the first ship / ship-config invocation (announced, full path printed); a
  repo-specific key in the template is a loud exit-2 config error; an RTC_DEFAULTS_FILE that is
  set but missing fails loudly. `--which-config` ends with a key | value | source table
  (repo / template / built-in default) and always prints the template's full path. cfg_get is
  layered through ONE shared resolver (cfg_resolve scalar|table — not a second reader).
  19 cases in tests/test_ship_defaults.sh.

### Fixed — resolver hardening (the deferred minors from the 1.5.0 review)

- `rtc_version_surface.py` write with an empty version argument fails loudly instead of rewriting
  surfaces to "".
- Explicit-key json writes now use a char-level scanner: compact ONE-LINE JSON is rewritten
  correctly (a nested decoy with the same key at a different path stays untouched); pretty-printed
  files behave exactly as before. Both contracts pinned in test_extra_surfaces.sh (28 cases) and
  test_rtc_ship.sh (92 cases); both mutations red.

### Changed — writing-execution-plans moved to lasting-plans as plan-airtight

- The execution-safety layer now ships as `lasting-plans:plan-airtight` (lasting-plans 1.3.0,
  released FIRST so no reference dangles); this repo removes its copy. References updated:
  CLAUDE.md Architectural Discipline, the milestone-QC playbook, README skill table.

## [1.5.0] — 2026-11-13

### Added — the three hardening items from the do-now triage

- **Ship door (exit 2):** the 3-arg ship path refuses the canonical checkout — and any directory
  that is not a linked worktree (`--git-dir` vs `--git-common-dir` identity check, so symlinks and
  trailing slashes are refused the same way; a target that cannot be `cd`'d into is refused too).
  Shipping a canonical checkout used to fail its git steps mid-loop (or exit 0 having shipped
  nothing — the summon-skills incident, caught only by ls-remote). Read-only modes
  (`--test-only`, `--versions-only`, `--bump-versions`) stay allowed on the canonical checkout.
  16 door cases; the identity check is mutation-tested red; u10 inverted to the refusal.
- **Native refresh fallback:** when get-haiggoh is present but leaves the installed version behind
  (it exits 0 having copied nothing when the manifest it reads is stale — obs 0060, three misses
  in one day), the loop falls back to `claude plugin marketplace update` + `claude plugin update`
  and reads back again, crediting whichever refresher moved the copy. Only when BOTH leave it
  behind does the ship fail — without advising a CDN delay when the tag-visibility probe already
  saw the new version. 4 new cases; the fallback call is mutation-tested red.
- **Extra version surfaces hardened** (1.4.2 introduced `extra_version_surfaces` with an inline
  resolver; 1.5.0 moves it into `bin/rtc_version_surface.py` — a standalone CLI both sides call,
  so the two cannot drift — and strengthens it): an explicit json `key` targets that dotted path
  depth-aware (a nested decoy with the same key is never touched), a duplicated crate across
  `[[package]]` blocks is REFUSED instead of silently picking one, writes validate every surface
  before writing any (a broken third surface cannot leave a half-bump) and re-extract as a
  post-write check. Both contracts pinned: 24 cases in `tests/test_extra_surfaces.sh` (decoys for
  nested-json, dependencies-inline, decoy-block) plus 1.4.2's fixture cases in
  `tests/test_rtc_ship.sh` through the same resolver. `--which-config` lists the extras.

## [1.4.2] — unreleased

### Fixed
- A worktree left on a DETACHED HEAD (what a finished `git rebase` leaves behind when the branch
  was not checked out) made `BR` empty, and the ship then died mid-loop at
  `git merge --ff-only ""` with git's locale-dependent "nothing to merge" — no diagnosis, and a
  piped caller read the pipeline's rc, not the ship's (observed 2026-11-13 on the free-agents
  0.57.0 bundle ship). The ship now refuses at the door: "✖ <wt> is on a detached HEAD — the ship
  merges a branch, so create one first: git -C <wt> switch -c <branch-name>", exit 1. Pinned by
  four cases in `tests/test_rtc_ship.sh` (refused rc=1, message, remedy, and a planted positive:
  a branch worktree is NOT hit by the guard).
- `tests/test_gate_supervision.sh` stdin-timing assertions raised `< 10 s` → `< 30 s`: the bound
  timed the WHOLE stall_gate run (version gate + git ops + polling), so it flaked on a loaded
  shared box (load avg 4.5-6.4, 2026-11-12, waypoint rtc-tests-test-gate). A real stdin hang is
  still caught structurally — the stall detector fires (rc 124) and the `got=[]` EOF evidence is
  asserted separately — so the timing bound only needs to catch "ran away", not "took long".

### Added
- `extra_version_surfaces` in rtc-ship.json (waypoint rtc-ship-extra-version-surfaces, owner
  2026-11-05): additional version surfaces the gate reads AND `--bump-versions` writes through
  ONE shared resolver (`extra_surface`, mirroring `roadmap_target` — two implementations drift).
  Kinds: `json` (first `"version"` field, line-preserving splice), `toml-package` (`[package]`
  table's `version` line), `cargo-lock` (the `[[package]]` block named `crate`, scanning ahead for
  its version line — name precedes version in the block). Writes are atomic (tmp + os.replace);
  an absent declared surface, an empty extraction, or an unknown kind is a hard failure, never a
  silent pass. Pinned by fixture cases in `tests/test_rtc_ship.sh`: consistent tree passes, bump
  rewrites all four kinds (other crates/keys untouched, newlines preserved), gate passes after,
  a split in one extra surface fails and names it, a declared-but-absent surface fails.


## [1.4.1] — unreleased

### Fixed
- `gates()` end block: a recovered stall whose tree changed mid-run now KEEPS the gate-log dir
  (with `<log>.attempt1` / `<log>.attempt1.stall`), so the printed diagnosis path never dangles
  (validator minor M4; pinned by the `tree_changed_recovery` case in `tests/test_stall_retry.sh`,
  red→green).
- Exit-code consistency (validator minor M2): a set-but-invalid `RTC_STALL_SECONDS` /
  `stall_seconds` / `RTC_TEST_WORKERS` / `test_workers` now exits **2** — a config error,
  matching the documented vocabulary — instead of 1; same as `stall_retries` since 1.4.0.
  Pins updated in `tests/test_stall_scope.sh` / `tests/test_gates.sh` (mutation-checked).
- `gate_once` resolves `stall_retries` BEFORE forking the gate (validator minor M3): an invalid
  value returns 2 with no gate launched, never leaving a running gate unsupervised.
  Unit-pinned in `tests/test_stall_retry.sh` (mutation: fork-before-resolve goes red).

## [1.4.0] — 2026-11-12 — stall self-recovery: a STALLED gate retries once and names its cause

- **Added:** a STALLED gate is re-run ONCE automatically (`stall_retries` in rtc-ship.json /
  `RTC_STALL_RETRIES`, env > config > 1; `0` = never retry, the pre-1.4.0 behaviour; a
  set-but-invalid value exits 2 naming the key before any gate launches). A retry that passes
  prints `⚠ <gate> STALLED once — passed on retry` plus a `⚠ recovered stalls this run:` summary,
  counts as a pass (the tree is stamped), and keeps the first attempt as `<log>.attempt1` /
  `<log>.attempt1.stall` (kept on recovered green runs too, so the diagnosis path exists). A
  second stall still exits 124; a retry that fails normally is rc 1 with both logs kept; only
  the stalled gate is re-run, never the whole set; the baseline gate is never retried.
- **Added:** the `.stall` diagnosis of a pytest gate now carries the per-test timeout dump under
  a `-- per-test timeout dump --` section (first dump, bounded at 200 lines) — the stack that
  names the wedged test, which the watchdog's window previously always beat.
- **Added:** a `⚠ <gate>: per-test --timeout=Ns ≥ stall window Ss` phase line is printed before
  any gate whose largest `--timeout` meets or exceeds the stall window launches (scanned in
  `test_cmd` and in `.rtc/pre-flight.sh`).
- **Docs/skills:** README stall section, `--help` env list, and the `ship` skill rule updated;
  also folds the standing user-rule primers into `skills/ship/SKILL.md` (no known errors at
  release) and `skills/writing-execution-plans/SKILL.md` (native plan execution).

## [1.3.1] — 2026-11-10 — test hardening for the exit-code vocabulary (QC milestone)

- **Tests:** `tests/test_ship_exit_codes.sh` grew from 4 to 15 assertions after an out-of-family
  QC dispatch (GLM 5.3 Flash, nvidia) found two unpinned claims: the docs (R4) and the 0/2 ends
  of the vocabulary (R5). Now pinned: `--help` prints the Exit codes block and pins 124/2, README
  has the Exit codes section, a stalled **pre-flight** gate on the full ship path also exits 124
  (gate-kind coverage beyond `test_cmd`), `--versions-only` success exits 0, an unknown flag
  exits 2, and every failed ship case asserts the scratch repo was tagged NOTHING. Each full-path
  run sits under a 120 s guard the test owns (30 s/60 s proved too tight under machine load ~100 —
  the guard then read as rc 143 and masked the ship's real rc). Every strengthening was
  mutation-checked RED (docs deleted, `exit 2`→`exit 3`, pre-flight `stall_seen` dropped), then
  restored cmp-identical; clean run 15/15.

## [1.3.0] — 2026-11-10 — exit-code vocabulary on the ship path

- **Changed:** the full ship loop now propagates the gate vocabulary instead of flattening every
  gate failure to exit 1: a stalled gate exits **124** (the `timeout(1)` convention, dominating a
  mixed run), an ordinary gate failure still exits **1**, usage/config errors keep **2**, success
  **0** — identical to what `--test-only` already did. Additive: callers that treat any non-zero
  exit as failure keep working; callers may branch on 124 (e.g. re-run with `RTC_BASELINE=1`).
- **Docs:** the vocabulary is documented where the verdict is read — the `--help` header and a
  README "Exit codes" section.
- **Tests:** `tests/test_ship_exit_codes.sh` drives the real ship entry point against a scratch
  repo (local bare origin): stall → rc 124 + STALLED output, ordinary failure → rc 1,
  `--test-only` parity → 124; each full-path run under a 30 s guard the test owns.

## [1.2.0] — 2026-11-10 — gate stall watchdog

- **Added:** a stuck test gate no longer hangs the ship forever. Every gate (the repo's
  `test_cmd`, the default pytest run, `.rtc/pre-flight.sh`) runs in the background,
  stdin-detached (`</dev/null`), supervised by `watch_gate`: when BOTH the gate's log size and
  its process tree's CPU time are unchanged for the stall window, the ship fails with
  `✖ <gate> STALLED — diagnosis in <log>.stall` and `--test-only` exits **124**, distinct from
  an ordinary test failure (1). The `.stall` file holds a `STALLED <gate>: no output and no CPU
  for <N>s` header, the process tree (`comm` only — never argv, which can carry secrets), and the
  log tail; only the gate's own process tree is killed (TERM, then KILL after a grace).
- **Added:** `RTC_STALL_SECONDS` env var and `stall_seconds` in `rtc-ship.json` set the stall
  window (env > config > 600 s default; a set-but-invalid value aborts naming its source);
  `RTC_STALL_POLL` (tests only) sets the sample interval. `RTC_BASELINE=1` re-runs a failed gate
  on `origin/<default>` in a throwaway worktree and labels the failed lines `branch-only:` vs
  `pre-existing:` — diagnosis only, the gate still fails, and no worktree is left behind.
- **Changed:** `RTC_SKIP_TESTS=1` is no longer the way around a stuck gate — the watchdog ends it
  in bounded time with a diagnosis file.
- **Tests:** `tests/test_stall_detect.sh`, `test_stall_progress.sh`, `test_stall_scope.sh`,
  `test_gate_supervision.sh`, `test_gate_baseline.sh` over the shared `tests/lib/stall_rig.sh`
  (each gate run under a 30 s guard the test owns).

## [1.1.0] — 2026-11-03 — /ship and /ship-config skills

- **Added:** `/ship` — ship ONE branch of ONE repo attended: infers the worktree/branch
  from the current session (AskUserQuestion only when sitting on the default branch with
  unmerged branches, or outside any repo), derives the version (`X.Y.(Z+1)`) and release
  title, asks the ship depth once, then runs `bin/rtc-ship.sh` end to end and relays every
  phase verdict.
- **Added:** `/ship-config` — inspect/edit a repo's `rtc-ship.json` via AskUserQuestion:
  shows what `--which-config` resolves today, validates the new value (booleans,
  integers, repo-relative paths), writes the JSON atomically, re-runs the version gate.
- **Test:** test_skills.sh Case I — every `skills/` dir must be named in README.md
  (mutation-checked: hiding a row turns the check red).

## [1.0.4] — 2026-11-03 — bump_versions: one shared roadmap resolver + real-H1 changelog title

- **Fixed:** the `roadmap` surface now resolves through ONE helper (`roadmap_target`) that
  BOTH the bump and the gate call, so the two can never disagree: a `## Current released
  version`-style heading wins and the version is read/rewritten inside that section
  (free-agents docs/ROADMAP.md keeps it in backticks on the line after the heading) —
  historical versions cited in the preamble can no longer be rewritten (free-agents 0.50.2
  needed a hand-fix; waypoint run-to-completion-bump). Versioned-heading and first-token
  fallbacks unchanged.
- **Fixed:** the changelog's leading title/comment match is now a real H1 (`^#[^#]`), so on a
  changelog with no `# ` title the new entry lands at the TOP of the file, not after the
  first `##` heading.
- Regression fixtures for both layouts in tests/test_rtc_ship.sh, mutation-checked (reverting
  either fix turns the new assertions red).

## [1.0.3] — 2026-11-02 — bump_versions edge cases fixed (roadmap heading, changelog placement)

- **Fixed:** the `roadmap` surface now bumps the first VERSIONED HEADING — the same line
  the version gate reads — instead of the first version-shaped token in the file, so a
  backticked historical version in the prose can no longer be rewritten (the gate falls
  back to first-token for legacy plain-prose roadmaps, so bump and check always agree).
- **Fixed:** the new CHANGELOG entry is inserted directly above the previous release
  entry (after any title/comment block), never at an arbitrary mid-file `#` line; a
  changelog with no versioned heading yet (first release) gets the entry after the
  leading comment block instead of failing.
- Tests: regression fixtures for both cases in tests/test_rtc_ship.sh (65/65 green).

## [1.0.2] — 2026-10-31 — bump_versions hardened (council review)

- **Fixed:** the changelog style source is now the first VERSIONED heading, not just any
  `##` heading — with `## [Unreleased]` on top, 1.0.1 copied the word "Unreleased" and
  produced a versionless entry. The bracket was also made optional in both regexes, which
  1.0.1 had as required — bare `## 1.2.3` headings then failed the bump outright (caught by
  the extended test fixture, 6 red -> 60/60 green).
- **Fixed:** all four surface writes are now tmp-file + `os.replace` (atomic) instead of
  direct `open(...,"w")`, so a mid-bump crash can no longer truncate a surface to 0 bytes.
- Tests: `test_rtc_ship.sh` adds an `[Unreleased]`-on-top fixture (new entry must be
  versioned, Unreleased survives).

## 1.0.1

- **Added:** `rtc-ship.sh --bump-versions <worktree-dir> <version>` — rewrites exactly the version
  surfaces `rtc-ship.json` declares (manifest `"version"` field with indent preserved, a new top
  CHANGELOG entry in the file's own heading style and idempotent against re-bumps, `version_file`,
  and the first X.Y.Z in `roadmap`), then runs the version gate and refuses to exit 0 unless all
  surfaces agree. Malformed versions are refused before anything is written.
- **Changed:** `--versions-only` stays check-only and writes nothing; new alias `--check-versions`.
  The bump/check split was observed on free-agents 0.49.3, where the handoff assumed
  `--versions-only` bumped (waypoint rtc-ship-sh-split-the-version).
- Tests: `tests/test_rtc_ship.sh` pins both directions — check-only leaves the tree byte-identical,
  bump writes exactly the declared surfaces and the old changelog entry survives, the gate passes
  after a bump, and disabling the bump write turns the new tests red (mutation-checked 2026-10-31);
  `--help` documents both new flags (the dispatch-derived flag test covers them).

## 1.0.0

run-to-completion is two halves that need each other: skills that run a queue of open work unattended,
and an integrated ship tool that carries every finished change all the way out. 1.0.0 makes both
dependable for people other than their author.

### Added
- **`rtc-ship.sh` ships around a busy canonical checkout.** When the checkout is on another branch or
  mid-edit, the shipped tip goes to origin by ref (an unforced fast-forward push, refused if origin
  moved since the rebase), the tag is cut on that tip, notes come from the shipped tree, and the
  checkout is never touched. A clean checkout on the default branch is fast-forwarded as before.
- **`"require_default_branch_checkout": true` — the recommended setting.** Opt-in strict mode that
  refuses to ship unless the canonical checkout is clean on the default branch. Until a repo sets it to
  `true` or `false`, every ship prints a one-line recommendation; a non-boolean fails at the door.
- **The refresh works without get-haiggoh.** It falls back to `claude plugin marketplace update` +
  `claude plugin update <plugin>@<marketplace>` (`refresh_marketplace`, default `haiggoh`); having
  neither tool fails the ship naming both. The read-back still decides whether the copy moved.
- **`autopilot` has its own mark, ✈️**: its first reply leads with "🏃✈️ autopilot:", the way the ship
  tool carries 🚢.
- `--which-config` prints the resolved `default_branch`.
- The Desktop / claude.ai template carries the ship loop and its depths.

### Fixed
- The tag-visibility check failed every ship from an SSH remote (`git@github.com:o/r` became
  `github/o/r`) and from any non-GitHub or local-path remote. It now reads the configured URL, accepts
  every GitHub form, and skips other remotes out loud.
- Cleanup decides "merged" against origin and deletes by explicit ancestry: `git branch -d` judged
  against the checkout's HEAD and left the shipped branch behind when that HEAD was another branch.
  The default-branch skips in both sweeps are now load-bearing and pinned.
- pytest is found where it is installed (pipx path, PATH, or `python3 -m pytest`), not only at one path.
- A declared `version_file` or `roadmap` that holds no version fails the gate instead of passing.
- Release notes come from the configured `changelog` (they were read from a hardcoded `CHANGELOG.md`, so a
  `CHANGES.md` repo failed to ship).
- `--help` lists `--versions-only`, names no internal repos or incidents; the shim's comments say what
  its cache is keyed on (a checksum).

### Tests
- New: `test_version_consistency.sh` (the repo's own version gate, with a planted-split self-test),
  `test_ship_any_checkout.sh`, `test_ship_cleanup_property.sh` (vanished files were noise or are backed
  up; local-only branches survive), `test_ship_visibility_remotes.sh`, `test_ship_changelog_config.sh` (the configured changelog, and the
  no-changelog path's generated notes).
- The refresh success path is proven (the cache starts old and only a real refresh moves it); the
  branch-resolution and heading tests ask the real script in fixtures instead of a copied resolver
  reading sibling checkouts; no test writes to the real tree any more.

### Docs
- README rewritten to describe today's full capabilities, with the ship tool as a core half and
  `require_default_branch_checkout` as the recommended setting; every plugin surface describes
  shipping.

## 0.9.5

### Fixed — three rtc-ship.sh defects found by the 2026-10-28 free-agents 0.47.0 ship review

- `--help` no longer leads with `!/usr/bin/env bash`: `usage()`'s awk had only `NR>1`, so line 1
  printed with its `#` stripped. Now `NR==1 {next}` (the form the fa-ship retirement stub already
  used). Pinned: first line is the banner, no `!`-led line anywhere in the output.
- A red suite now provably fails `--test-only` with exit 1 (rehearsal with a deliberately failing
  pytest, the planted positive for the 2026-10-28 report of `'✖ tests failed'` followed by exit
  0 — the current `gates; exit $?` / `gates || exit 1` paths verified by execution, now pinned by
  a test so a future refactor cannot reintroduce the fail-open exit).
- cleanup()'s backup no longer loses C-quoted names: `git status` runs with
  `-c core.quotePath=false` so a non-ASCII ignored file (`café.local.md`) is listed raw instead of
  as `"caf\303\251.local.md"`; a listed path that still does not exist on disk (control-char names
  stay quoted) is now "cannot tell" — `bk_ok=0`, the worktree is KEPT — instead of a silent skip
  that let `worktree remove --force` destroy the only copy (measured 2026-10-28, rehearsal p7).
  The log line counts copied files, not listed lines. Rehearsals: non-ASCII name rescued under its
  real name; newline-named file keeps the worktree with a "kept" reason.

## 0.9.4

### Changed — the ship mark 🚢 appears only at the ship moments (user amendment 2026-10-30)

- 0.9.3 branded every rtc-ship phase header with 🏃; the user ruled that too much. The ship CLI now
  carries the literal ship 🚢 only at the moments they named: the invocation line
  (`🚢 starting the shipping loop …`), the tag-push and visibility confirmations, the release
  confirmation, and the --help banner — with the finale combining both identities
  (`🏃🚢 done — … is live`). All other phase headers (tests, rebase, refresh, cleanup) are back to
  plain `[   4s] …` lines.
- `execute-unattended`'s Branding section gains the approval moment: the ship-approval question is
  asked with the mark — "🚢 are you approving to ship the new release?".
- tests/test_branding.sh pins every ship moment with exact source strings, pins the negative too
  (exactly one 🏃 phase call, four 🚢 calls), and keeps the 0.9.3 plugin-surface pins.

## 0.9.3

### Added — 🏃 credit-moment branding across the plugin's surfaces

- The repo's GitHub About emoji (🏃) now leads what the user and model read at the plugin's credit
  moments (plan 2026-10-28, §Wave 2 Task 6): the SessionStart nudge's first token, rtc-ship.sh's
  step headers (`[   5s] 🏃 …`) and its --help banner, a ≤3-line Branding section in all seven
  SKILL.md files, the plugin.json description, and the README h1.
- New tests/test_branding.sh pins every surface with exact strings; test_nudge.sh's label check
  strengthened from substring to exact prefix.

## 0.9.2

### Fixed — the fa-ship.sh features the port dropped, found by a call-site parity sweep

Before retiring `~/.claude/scripts/fa-ship.sh`, every command it runs was looked up in
`rtc-ship.sh` by call site, not by header or CHANGELOG text. Five of its capabilities were missing,
and the documentation claimed two of them. Each fix below has a rehearsal case that was RED first and
is mutation-checked (removing the fix turns its case red again).

- **The rebase is back.** The worktree is rebased onto `origin/<default-branch>` before any gate,
  as fa-ship did. Without it, a branch behind the default branch passed every gate and then died at
  `merge --ff-only`. A conflicting rebase is aborted (never left half-done) and stops the ship
  before anything is tested, tagged or published, naming the rebase as the cause.
- **The version argument is checked against the tree, at the door.** The version gate compared the
  surfaces with *each other* only; nothing compared them with the `<version>` you typed. A typo
  merged the default branch locally and then died inside the release-notes extraction with **no
  message**. Now a mismatch with the manifest, or a CHANGELOG with no entry for that version, fails
  first, naming both versions, before the default branch is touched.
- **A failing phase is shown, not discarded.** `pre-package` and `gh release create` ran
  `>/dev/null`, the blind spot fa-ship closed on 2026-10-26 with `run_logged`, one day after this
  script was ported from it. Both phases now print a ✓/✖ verdict, and on failure the last 15 lines
  of what the step itself said. Full logs are kept in `RTC_SHIP_LOG_DIR` (new; default
  `${TMPDIR:-/tmp}/rtc-ship-logs/<repo>-<version>`).
- **The release is asked what it holds.** After publishing, the loop lists the assets GitHub
  actually serves back, as fa-ship did, and **fails** if a declared asset is not among them, rather
  than counting the upload's exit code as proof.
- **A failed backup keeps the worktree. This was a data-loss bug.** `cleanup` runs as
  `cleanup || …`, which makes bash switch `set -e` off for the function's whole body, so a backup
  whose `mkdir`/`cp` failed printed "backed up" and went on to `git worktree remove --force`. The
  rehearsal reproduced it: an ignored file holding the only copy of its contents was destroyed.
  Every backup step is now checked by hand, and a failure keeps the worktree and says so. A
  dangling symlink is now backed up too instead of being skipped.

The rehearsal also stopped sharing one log directory across every scratch repo (they are all named
`main`): each rehearsal now pins its own, which is how a mutant was found reading an earlier run's
log and passing for the wrong reason.

### Corrections to earlier entries

These entries are left as written; this is the correction, not a rewrite.

- **0.6.4** said the loop runs "the version gate after the rebase". There was no rebase until 0.9.2.
- **0.6.4** listed "worktree cleanup" among the steps. It arrived in 0.9.0 (that entry already says so).
- **0.6.4–0.9.1** described the loop as a generalisation of `fa-ship.sh`. It was missing the five
  capabilities above, and fa-ship's later `run_logged` fix never reached it.

## 0.9.1

### Added — reaping gets opt-outs, and the packaging phase gets the guard it never had

Two changes to `rtc-ship.sh`, one asked for, one owed:

- **The post-release reaping now has opt-outs** (reaping stays the default, and every skip is
  announced in the output, never silent): `--no-reap` for a single ship, `"reap": false` in
  `rtc-ship.json` permanently — a non-boolean value fails the ship **before** anything
  irreversible runs — and the pre-existing `RTC_SKIP_CLEANUP=1` environment route. The silent
  env-var skip is gone: the loop now names which route skipped the cleanup.
- **The version-match assertion after pre-package** (observation 0057, the free-agents
  0.45.2/0.45.3 incident): a version-bearing asset that does not carry the release version —
  the stale `dist/free-agents-0.44.1.tar.gz` a no-op packaging phase leaves behind — fails the
  ship instead of being published. Version-free assets (install scripts) pass. Both new guards
  are mutation-checked; two contract pins were re-pinned deliberately (the announced skip, and
  the usage block now documenting two worktree-taking invocation shapes). The README now walks
  the whole loop, the pruning rationale, and the opt-outs.

## 0.9.0

### Added — the ship loop reaps what it shipped: worktree, branches, and merged remote refs

`rtc-ship.sh` now ends with the step its own CHANGELOG has advertised since 0.7.0 — *"ff-merge into
main, an annotated tag from the CHANGELOG entry, push, release with the repo's assets,
installed-copy refresh, **worktree cleanup**"* — but which the generalization from `fa-ship.sh`
never carried. **The cleanup was dropped, and every repo except free-agents has shipped without it
since.** That gap is why two fully-merged, tagged and published worktrees (`fa-wt-config` in
free-agents, `rtc-wt-glob` here) sat unreaped for weeks with no tool willing to remove them. The
0.7.0 entry is left exactly as written; this entry is the correction, not a rewrite.

After a **confirmed** release the loop:

- removes the shipped worktree and deletes its branch, locally **and on the remote**;
- sweeps every other local branch already contained in the default branch, except one a worktree
  still has checked out — a concurrent session may be standing in it;
- sweeps the same set of remote-tracking refs, because `git fetch --prune` cannot clean a branch
  that was never deleted there;
- backs up every uncommitted file that would be lost to a timestamped directory before removing
  the worktree — a removed worktree once took an uncommitted handover with it;
- keeps an unmerged, dirty, or canonical-checkout tree, and says why.

**Nothing is lost to a judgement call.** What may be reaped without a backup is decided by
`cleanup_extra()`, whose rules are harmonised with watch-your-step's `worktree remove` guard —
deliberately **duplicated rather than shared**, because the two repos have no dependency on each
other and this is the *automatic* path: an auto-reaper leaning on a guard written for manual
commands is safe only while that guard happens to be installed.

- `.DS_Store` and `*.pyc` are noise anywhere;
- a path is excused by a **directory component**, never a substring — `venv/x` is cache, but
  `myvenv/plan.md` is a ledger, and a substring rule would have thrown the ledger away;
- a directory git **collapsed** because everything in it is ignored (`!! sub/`) is *inspected*, never
  judged by its name, since the name cannot separate a Finder-junk directory from one holding the
  only copy of something;
- an ignored file **byte-identical** to the same path in the canonical checkout is not information
  this worktree alone holds — this generalises `fa-ship.sh`'s hardcoded `config/config.local.sh`
  special case, which had to be dropped on porting rather than baked into a general tool;
- anything else is backed up first.

`RTC_SKIP_CLEANUP=1` keeps everything; `RTC_BACKUP_DIR` moves the backups. A cleanup failure never
fails a confirmed release — the release outranks the tidy.

`tests/test_ship_rehearsal.sh` grows from 32 to 72 checks. Eight mutations — each safeguard removed
or degraded in turn — establish which ones actually carry weight:

- **pinned:** the remote-sweep worktree guard, `cleanup_extra` answering "nothing precious", the
  substring-degraded component match, a removed collapsed-dir inspection, and the
  canonical-checkout guard;
- **expected-not-pinned, and documented as such in the script:** the two `$DEFAULT_BRANCH` skips and
  the local-sweep worktree guard. Git refuses these deletions first — `git branch -d` will not
  delete a checked-out branch, and the default branch is *always* checked out, because the ship has
  already required `$MAIN` to be on it. They are kept as belt-and-braces; they are not claimed as
  covered.

That last group is itself a finding: a safeguard nobody can observe failing is indistinguishable
from one that is working, which is how the 0.7.0 drift survived at all.

## 0.8.3

### Fixed — `--test-only` no longer skips the suites on uncommitted edits

- The "already passed every gate" stamp was keyed on `HEAD^{tree}`, the COMMITTED tree. On a
  worktree with uncommitted edits, `--test-only` matched the stamp an earlier green run of the same
  commit had left, printed "tree … already passed every gate — skipped", and tested nothing
  (measured 2026-10-27 on free-agents and cost-tracker: the edits ran only once committed, and
  then exposed a red suite). The key is now the WORKING tree, hashed into a temporary index so the
  real one is never touched: an uncommitted or untracked change runs the suites, and a dirty
  tree's own pass is cached in turn. A clean tree still hashes to `HEAD^{tree}`, so the ship
  path's lookup is unchanged; ignored files are not part of the key.
- A tree edited WHILE the suites run is no longer stamped: neither the tree they started on nor
  the one on disk is proven green. The gate still reports the result and says why it skipped the
  stamp.
- `tests/test_gates.sh` pins all of it (28 checks; three mutations — the HEAD key, the mid-run
  recheck, hashing through the real index — each turn it red).

## 0.8.2

### Fixed — the suite gates: `test_workers` is read, pre-flight runs alongside the suite, and once

- `rtc-ship.json`'s `test_workers` was documented in `--help` and never read: only
  `RTC_TEST_WORKERS` or a hardcoded 12 reached pytest. Workers now resolve
  `RTC_TEST_WORKERS` > `test_workers` > 12, and a set-but-invalid value fails the gate naming
  its source instead of falling through.
- `.rtc/pre-flight.sh` ran to completion before the main suite started, although the two cover
  disjoint files. It now runs concurrently and its log is shown when it fails. Measured on
  free-agents' full gate: ~350 s → 194 s.
- The ship path's standalone `hook pre-flight` looked for `.rtc/pre-flight` (no `.sh`), so it
  was a silent no-op and every `RTC_SKIP_TESTS=1` ship ran **no pre-flight at all**. It now
  runs exactly once in both modes.
- New `tests/test_gates.sh` (16 checks) and two rehearsal cases; each new assertion was
  watched failing against 0.8.1.

## 0.8.1

### Fixed — asset resolution is anchored to the worktree, not the canonical checkout

- The declared asset globs are matched by `compgen` in the worktree, but the `for` loop over
  `cfg_get assets` was unquoted — so each pattern PATHNAME-EXPANDED against the current
  directory first, which is the canonical checkout after the merge `cd`. A leftover build
  there (free-agents' `dist/free-agents-0.46.1.tar.gz`, measured 2026-10-26) expanded the
  pattern into literal filenames, `compgen` in the worktree then matched nothing, and the
  ship aborted AFTER the tag was pushed. The loop now runs under `set -f`: the shell splits
  the config value but never globs it.
- Assets are handed to `gh release create` as absolute, worktree-anchored paths. Relative
  paths resolve against gh's cwd ($MAIN), which would have uploaded the canonical checkout's
  stale build even with the glob fixed.
- Regression `tests/test_ship_rehearsal.sh` r4b plants a stale canonical-checkout build and
  pins all three directions: the ship succeeds, gh receives the worktree's absolute path,
  and the stale build never appears. Seen red 25/3 before the fix, green 28/0 after; full
  suite 227/0 across 7 suites.

## 0.8.0

### Added — `rtc-ship.sh` on PATH is a shim, so an update needs no re-wiring

- `install/link-shortcuts.sh` installs `~/.local/bin/rtc-ship.sh` as a **shim** instead
  of the symlink it was. A symlink freezes the version at install time, so every plugin
  update left the tool on PATH running the OLD copy until the wiring was re-run by hand —
  and this is the tool that drives every other repo's rebase/test/merge/tag/release
  loop, so a stale copy ships the wrong process everywhere.
- The shim body is `install/shim-template.sh`, the same contract cost-tracker and
  audit-loose-ends already ship: resolve per call in one documented order
  (`RUN_TO_COMPLETION_PLUGIN` → the `installPath` that `installed_plugins.json` records
  → the highest cache dir → exit 1), answer `--which` with the target it would exec, and
  forward every other argument untouched — intercepting `--help` would break any target
  that takes its own.
- The resolution cache is keyed on the registry's **content checksum**, not its mtime: a
  registry rewritten twice inside the same second has an identical mtime on macOS, so a
  mtime-keyed cache serves the stale answer. Measured in cost-tracker before it was
  specified here.
- Anything replaced is backed up with its mode preserved; a plain file this plugin did
  not write is **refused** (exit 1) unless `--force`.
- `tests/test_link_shortcuts.sh` (new, 24 cases), RED-verified (20 failures with the
  implementation removed) and mutation-checked three ways — an inert registry step, an
  installer that writes symlinks, and an installer that refuses nothing each turn the
  new assertions red.

### Fixed

- The entry point was a symlink into a workspace checkout, so a branch switch there
  silently changed which `rtc-ship.sh` every repo shipped with.

## 0.7.0

### Added — `writing-execution-plans`, an additive layer for plans someone else executes

A general plan-writing skill decides what gets built. A plan handed to a different executor — a
successor session, a delegated or smaller model, an unattended run — also needs what that reader
cannot ask for: an authority matrix (clearance for one boundary never implies the next), a forced
Phase 0 preflight (three strategy sentences, then read-only discovery; a new worktree does not carry
uncommitted work), receipts with a known-bad discriminant, side-effect classification (a `--dry-run`
is not presumed harmless) and an adversarial review. The skill adds only those and says it does not
restate decomposition or test steps; its template lives in `references/plan-template.md`.

- New tests (Case F) pin the additive contract, the six layer sections, the different-executor
  trigger, the template location and a 900-word body budget.

### Changed — autopilot asks the run's scope as one neutral question

Kickoff now asks for a **scoped run** (agreed items and the repositories they may touch) or a
**whole-queue run**. Both are equally legitimate — the fit depends on what the user intends that day —
so neither is labelled recommended and neither is assumed when the answer is missing. A scoped run
pulls nothing else and reports what it came across as "noticed, not touched". (Case G.)

### Added — execute-unattended: while a delegate runs long

One progress check, then prepare the next phase, reconcile stale records, or finish leftover work in
files the delegate will not touch — never idle-poll, never run suites against the tree it works in.
Generalised from a free-lane handover rule that applied to any long-running delegate. (Case H.)

## 0.6.12

### Fixed — `--help` documents the tag-visibility env vars it reads

0.6.11 shipped a live gate that reads three env vars and named none of them in its
own `--help`. The installed copy proved it: zero occurrences of `RTC_TAG_VISIBILITY`
in the help text, while the gate was gating its own release. A script that reads a
variable and does not say so is a lie by omission — the flag works and is invisible to
anyone probing the tool.

## 0.6.11

### Fixed — the tag must be VISIBLE, not merely pushed

`git push` returns **before the host serves the new state**, and the window is real
(measured 2026-10-14: raw + ls-remote served the pre-push state for about a minute).
The refresh step resolves the **published manifest** from that CDN, so a ship that
moved on immediately could print `done — v1.2.3 is live` while every installer still
resolved the previous version.

Measured on 0.6.7, in this repo, by this loop: the tag and the release were pushed and
the loop reported success, while `get-haiggoh apply` read the stale manifest, printed
`0.6.6 (current)` and copied **nothing**. Only a manual retry landed it.

This is the fifth silent-failure class in this loop — after `compgen … || true`
dropping an asset, a `post-release.sh` failure downgraded to a warning, an
unresolvable repo root read as `/`, and a refresh invoked but never verified. Every
one had the same shape: **a step that could fail without failing the ship.**

The loop now polls the published manifest, names what it actually declares, retries
once after a delay, and **refuses to create the release** while installers still see
the old version — so a failure leaves a pushed tag and no release, which is clean to
redo rather than a release nobody can install. `RTC_TAG_VISIBILITY=0` disables it for
a repo whose install path is not a published manifest; `RTC_TAG_VISIBILITY_TRIES` /
`RTC_TAG_VISIBILITY_DELAY` tune the poll.

25 rehearsal assertions. The rehearsal's origin now *presents* as a GitHub URL while
resolving to a local bare repo (`url.<local>.insteadOf`) — which is what the check
parses, and a closer model of the real thing than a local path.

## 0.6.10

### Added — version surfaces and version facts in the ship loop

execute-unattended's ship loop gains the version discipline step 3 needs to be honest,
migrated out of private notes: enumerate the repo's version surfaces rather than
recalling them (extension-less files such as a bare `VERSION` are invisible to
extension-filtered sweeps; a repo's own version-consistency test is the real gate);
check `git tag -l` before adding bullets to a CHANGELOG section, because a fast-forward
merge cannot conflict and a released section silently swallows new bullets; and how to
derive which commit shipped which version — read blobs (`git log --full-history -m`,
or walk `rev-list --first-parent`) instead of trusting a path-filtered log that drops
merge commits, group commits into the NEXT bump at or after them, and date a release
by its own bump commit.

## 0.6.9

### Added — every shippable repo is COVERED, durably

A repo reaches the version gate by one of two routes: its own
`tests/test_version_consistency.sh`, or the declared-surface fallback in
`rtc-ship.json`. The fallback was only ever exercised by two repos, and nothing
checked that a repo using it declared **every** version surface it actually has —
so a repo with a `VERSION` file and a `ROADMAP` that declares neither ships with
two of its four surfaces unchecked while the gate still prints "version surfaces
agree".

`tests/test_declared_surface.sh` audits every repo under `RTC_REPOS_ROOT`
(default `$HOME/ClaudeWorkspace`; absent ⇒ the test skips) and asserts, per repo,
that the gate passes, that it **read** every surface it printed (a `<none>` means
it compared nothing — the 0.6.7 defect shape), and that each surface existing on
disk is either declared or deliberately undeclared. Worktrees are excluded — a
worktree is the same repo as its parent and would double-count.

12 repos audited, 64 assertions. Mutation-checked: a scratch repo carrying an
undeclared `VERSION` file turns it red.

## 0.6.8

### Fixed — the refresh is VERIFIED, not just invoked

`get-haiggoh apply` exits **0 having copied nothing** whenever the manifest it
reads is still the old version — a raw.githubusercontent.com propagation window,
a stale marketplace cache, an unbumped manifest. A green exit code therefore says
nothing about whether the installed copy is now `$V`, and the loop was treating it
as proof. Measured on 0.6.7: the loop printed `done — v0.6.7 is live`, exited 0,
and the installed copy was still 0.6.6 — a release nobody could install until a
manual retry landed it.

The installed version is now read out of the cache and compared, and a mismatch
fails the ship naming both versions. `fa-ship.sh` had this check; generalizing it
into `rtc-ship.sh` dropped it, which is the same shape as the two defects fixed in
0.6.6 — a step that can fail silently, reported as success.

The cache root is overridable (`RTC_PLUGIN_CACHE`) so the rehearsal can point at a
scratch cache: a ship must never read, let alone write, tool-owned plugin state
except through the tool that owns it.

## 0.6.7

### Fixed — the version gate read "/" wherever there was no git repo

`version_gate` resolved its repo root with `git rev-parse --show-toplevel` and
did **not** fall back when that failed — while `cfg_get`, two functions above
it, did. In any directory with no `.git` above it the two therefore disagreed
about where the repo was, and `top` came back **empty**, so every surface was
read through `/`:

    .claude-plugin/plugin.json : <none>
    CHANGELOG.md (top entry)   : <none>
    ✖ no version in .claude-plugin/plugin.json

A perfectly consistent tree reported as disagreeing. This is not only the
installed plugin cache — it is every extracted release tarball, which is exactly
where a user checks a version. Caught by **dogfooding the installed 0.6.6**: its
own suites passed (18/18 rehearsal, 18/18 gate in the repo) while the installed
copy's gate called 0.6.6 split against itself.

Both call sites now share one `resolve_top()`, so they cannot drift apart again,
and the new assertion runs the gate in a scratch directory with no repo at all.
## 0.6.6

### Fixed — a release that looks complete but is not

Two steps in the ship loop could fail without failing the ship, and both of them
had already produced a release that read as successful:

**An asset glob matching nothing published a release missing that asset.**
`compgen -G` exits non-zero on a no-match glob and `|| true` swallowed it, so a
typo'd or never-built glob dropped out of the asset list and
`gh release create` ran without it. Nothing looks wrong until someone installs
from the release. The globs are now resolved in the **main shell** — an `exit`
inside a process substitution only leaves the subshell — and a glob matching
nothing aborts the ship naming the glob.

**A failing `.rtc/post-release.sh` only warned.** That hook is where a repo
verifies the refresh it just performed (the installed copy is at `$V`, the tap
formula points at this release). Warning and continuing let a release whose
refresh silently did nothing still print `done — v1.2.3 is live`, which is the
exact failure this loop exists to prevent: a success message over an unverified
outcome. It now fails the ship and says the release is published but **not
confirmed live**.

### Added — `tests/test_ship_rehearsal.sh`

The other ship test covered `--help` and the version gate, which left the
irreversible half of the loop — merge, tag, push, publish, refresh — with **no
coverage at all**, precisely where a silently skipped step cannot be undone. The
rehearsal builds a scratch repo with a **local bare origin** and stubs
`gh`/`get-haiggoh` to record what the loop asked of them, so every step runs for
real without publishing anything. 18 assertions, both directions: the happy path
proves the loop works, and each guard is planted with a defect to confirm it can
actually go red.

## 0.6.5

### Fixed — a repo with no changelog ships without an empty release

`rtc-ship.json`'s `changelog` may be empty, which is what a **web-app** repo
(echoprism: `package.json`, no `CHANGELOG.md`) needs. The version gate then
checks the manifest alone and says the changelog is unchecked rather than
failing on a file that was never promised, and the release notes fall back to
`gh --generate-notes` instead of being written from nothing.

An earlier version of this same script shipped an **empty** release body once
already (a `sed` failed silently and the notes file was zero bytes), so the
fallback is generated notes rather than an empty file — an empty release is a
release nobody reads. The empty-extraction-is-a-failure rule still holds for a
repo that *declares* a changelog; it is only an undeclared one that is skipped.

Also fixed while here: a leftover `[ -n "$notes" ]` guard from the previous
patch blocked the no-changelog path entirely.

### Verification

Gate verified on a throwaway repo whose only surface is `package.json`: with no
changelog declared it agrees and says so. With one surface there is nothing to
disagree with, which is the correct answer rather than a gap — a split needs at
least two surfaces. `tests/test_rtc_ship.sh` still 15/15.

## [0.6.4] — 2026-10-24 — rtc-ship.sh, the generalized ship loop

### Added — `bin/rtc-ship.sh`, the generalized ship loop

The ship loop lived in `~/.claude/scripts/fa-ship.sh`, hand-rolled for one repo and then copied by
memory into each repo shipped by hand. The costliest failure was never a wrong step — it was a
**skipped** one: the version bump lands *after* the test suite has run, so a split is introduced
between "tests green" and "PR opened", and only a re-check catches it. Measured 2026-10-24:
free-agents 0.43.2 shipped with `VERSION` at 0.43.1 while four other surfaces said 0.43.2.

`rtc-ship.sh <worktree> <version> "<title>"` runs the whole loop, and the gates cannot be skipped
by forgetting to run the script — they are *in* it:

- the version gate after the rebase and **before the merge** (the only place it is still
  meaningful), preferring the repo's own `tests/test_version_consistency.sh` and falling back to
  the surfaces declared in `rtc-ship.json`;
- an empty extraction is a **failure**, never a pass — the first run of this script let a planted
  split through precisely because an unreadable changelog silently skipped its comparison;
- `--test-only`, `--versions-only` (fast, pre-commit), `--which-config`;
- a tree stamp so a tree that already passed is not re-run;
- ff-merge into main, an annotated tag from the CHANGELOG entry, push, release with the repo's
  assets, installed-copy refresh, worktree cleanup.

**Per-repo specifics are data and hooks, not forks.** `rtc-ship.json` at the repo root carries the
tag prefix (most of our repos use `v`), which version surfaces exist, asset globs and the plugin
to refresh. `.rtc/{pre-flight,pre-package,post-release}.sh` carry the commands only that repo
has (free-agents' second-venv gates, its Homebrew tap trigger) and are **opt-in by presence** — a
repo with no `.rtc/` is fully supported.

`fa-ship.sh` stays in place for now: the concurrent session shipping free-agents still calls it.
Its removal is waypoint `remove-fa-ship-sh-once-the`.

### Fixed while building it, by running it

- the dirty-tree check was **inverted** (`[ -n "$(git status …)" ] || { dirty }`) and would have
  refused every valid ship;
- the CHANGELOG extractor assumed the bracketed `## [1.2.3]` heading; Keep-a-Changelog also permits
  `## 1.2.3`, which this repo uses;
- an orphaned duplicate block left a stray `fi` — caught by `bash -n` before anything ran;
- `changelog-prepend.py` had that same bracketed-only assumption and refused to add *this* entry
  until it accepted both forms: the tool built to remove one class of slip contained it.

### Verification

`tests/test_rtc_ship.sh` (12): `--help` prints help and writes nothing; a consistent tree passes;
a planted split fails and names the disagreeing surface; an unreadable changelog fails rather than
passing silently; both heading styles parse; a repo with its own consistency test still passes.
`--versions-only` also passes on free-agents and cost-tracker, each using its own test.
## 0.6.3

**The ship loop verifies tag visibility immediately after pushing the tag.** New step,
right between TAG and RELEASE: run `get-haiggoh plan` (or the repo's equivalent version
check) and confirm it reports the new version. get-haiggoh fetches the HEAD manifest, so a
manifest that disagrees with the tag — conflict markers, an unbumped version surface —
reads as NO update: a broken release hiding behind a successful-looking push. If the plan
does not see the update, stop and correct before continuing: align every version surface,
move the tag onto the corrected commit, and say plainly that it moved. A broken update is
worse than having shipped nothing at all. Measured 2026-10-14: free-agents 0.33.0 shipped
manifest was fixed and the tag re-pointed. Re-check ONCE after a short delay before
concluding a miss: a read seconds after the push sits inside the host's propagation window
(measured: raw + ls-remote served the pre-push state for about a minute), so a stale
negative is not a verdict.

- **No hard dependency on get-haiggoh**: the visibility check has a self-contained fallback,
  `hooks/check-tag-visibility.py <repo-url> <installed-version>` (extracted from get-haiggoh's
  diagnosis taxonomy, 0.9.0; keep in sync) — fetches the HEAD manifest, diagnoses conflict
  markers / invalid JSON / a missing version key, reads the highest v-tag, and prints a
  verbose VISIBLE / BROKEN-OR-HIDDEN verdict. Use it when get-haiggoh is not installed or
  transiently unresponsive; `--self-test` asserts the taxonomy network-free.

Versioning note: 0.6.2 belongs to the concurrent handoff-gating release from main; this
branch numbers itself past it.

## 0.6.2

**Gate handed-off steps on their async dependencies.** A step handed to the human because the
session can't run it (a permission-gated command, a manual `!` run) is sequenced against in-flight
work: wait for the dependency to land before showing the command, or label it "run after X
returns". Prefer in-session execution where permitted — only the session knows the async state.
(Observed 2026-10-13: a `gh release create` handed over while the tag-pushing subagent was still
in flight published a tag at the wrong commit.)

## 0.6.1

**A killed or timed-out test suite is UNKNOWN, never passing.** execute-unattended's verify
step had no rule for a suite that did not finish, so an unattended run could report "tests
pass" after a run that was killed partway, timed out, or was cut off by a tool limit. Step 1
now counts only a run that finished and exited 0; anything else is recorded as UNKNOWN and
gates the item instead of feeding a pass claim, a bump or a merge. (audit-loose-ends carries
the matching check since 0.9.0, `verify-state.py` T1; skill observation 21.)

## 0.6.0

**Pushed is not merged, and merging in order to test has the loop backwards.** The ship
loop went verify → bump → commit → push → tag, which silently assumed the push made the
change obtainable. It usually does not: an installer or update command resolves the
repository's **default branch**, so a pushed-but-unmerged change leaves every downstream
step — refresh, confirm-live, dogfood — verifying the *previous* version and reporting
success. A green "confirmed live" that proves nothing is worse than no check, because it
is indistinguishable from a real one.

- **New step 6: land it on the branch consumers actually resolve.** Establish which ref
  the consuming path fetches, and get the change onto it before checking anything
  downstream. If the version string did not change after a refresh, the likely reason is
  that nothing was published — not that the refresh was a no-op.
- **Merge is now its own ship-loop DEPTH**, alongside push, tag and release, in all three
  places the depth is asked (`autopilot` kickoff, the attended up-front pass, the
  always-on nudge) and the one place it is read. A merge to the default branch is a public
  action: it makes the change obtainable by every consumer. Clearing a run "through push"
  must not be readable as clearance to land it.
- **New step 2: dogfood PRE-merge.** Many delivery mechanisms can consume a local checkout
  — a local source, a path-based install, a link mode, an editable install. Where one
  exists, that is the cheaper and more honest place to find a broken feature: no bump or
  push is needed and nothing published changes. Merging to test makes the default branch
  where unverified work lands, and the pressure to merge fast is exactly when verification
  gets skipped.
- **But establish whether that route LINKS or COPIES the checkout first.** A copy is the
  case that costs an afternoon: the edit stays in the source, the installed copy stays
  stale, and the refresh is often version-gated so it reports "already up to date" and
  exits 0 having copied nothing — every command succeeds while you test the old behaviour.
  Verify with an observable change through the installed path, never with an exit code.
- **And do not edit the installed copy when it bites.** It is derived state the next update
  overwrites silently, so the change can neither ship nor be trusted while testing; a
  sandbox may also refuse writes there, which looks like a permissions fault and invites
  more workarounds. Editing a derived copy to make a test pass means the loop is wrong.
- **The two dogfoods answer different questions** and neither replaces the other: pre-merge
  asks *does the behaviour work*, post-distribution asks *does it work the way a consumer
  receives it* — through the real fetch, install path and packaging. Packaging-only failures
  appear nowhere else.
- **Routine ref-pinning is explicitly discouraged.** Where an installer can be pointed at a
  branch or commit, a pin written into a published catalog is mutable state where consumers
  read, it keeps succeeding silently after the branch stops mattering, and removing it
  depends on someone remembering. It earns its keep for holding consumers at a known-good
  version after a bad release — not for avoiding a merge.
- `close-out-the-run` now looks for the specific shape this misses: work that is committed
  and pushed and never landed, which reads as finished from the repository side while being
  unobtainable by anyone.
- Tests: 31 skill checks (was 23) and 21 nudge checks (was 17). Each of the 12 new
  assertions was mutation-tested — the wording was broken deliberately and the check
  confirmed to fail — since a doc assertion that cannot fail is decoration.

## 0.5.1

**A delegate is not one thing.** The skills spoke of "a local-execution capability" as
if local inference were the only delegate lane. It isn't: free or cheap remote APIs are
an equally valid lane, and a run can route to either — or split independent work across
both in parallel when both have spare capacity. `autopilot`, `execute-unattended`, and
the README now say so.

## 0.5.0

**Pushed is not shipped.** The ship loop used to end at "confirmed live in the installed
copy", which turns out to stop one step short of the thing that matters and two steps
short of leaving a usable record. It now runs: verify → bump → commit → push → **tag** →
**release, when appropriate** → refresh the installed copy → confirm it is live there →
**dogfood it**.

- **Tag every version bump.** A push without a tag leaves no immutable reference to what
  went out, so whoever bisects the next regression has a version number pointing at a
  moving branch. Tags are cheap, so this one is unconditional.
- **Cut a release when appropriate — and "appropriate" now carries a criterion**, because
  without one the phrase collapses into always-or-never at the reader's whim. A release is
  appropriate when it is how a consumer *learns about or obtains* the change: the artifact
  updates from the release surface, or the change is user-facing enough that its notes are
  the changelog anyone actually reads. Not for an internal refactor, a fixture, or a typo.
- **Dogfood the change through the installed copy, against real state.** This is a separate
  check from the one before it, and conflating them is the usual miss: confirming the
  version asks *did the new code arrive*, dogfooding asks *does it do the thing*. A change
  can be live and inert, or live and wrong, and both are indistinguishable from a correct
  version string. If you added a command, run it; if you changed a pass, perform the pass.
- **Bump the version in every place that states it**, not just the manifest — a version
  that disagrees with itself is worse than one that was never bumped.

### Authorization got narrower, not wider
The new steps *are* public actions: a pushed tag and a cut release are both visible and
awkward to retract, and a release notifies and indexes. So the standing confirm-before-
publishing rule now reaches them explicitly, and the up-front pass asks for the ship loop
as a **depth** — through push, through tag, or through release — rather than treating "you
may push" as clearance for everything downstream of the push. Both entry points ask it
that way: `autopilot` at kickoff (where nobody is present to widen it later) and
`run-to-completion` in the attended up-front pass. Where the depth stops, the loop stops:
the remaining steps become a recorded gate. Being unable to tag or release is a gate like
any other and never a reason to redefine the item as done at the push.

### Also
- `close-out-the-run` now verifies the ship loop reached its end, and asks a run that
  stopped early to name the step it stopped at. It *references* the loop rather than
  restating it — the existing test that keeps the procedure owned by exactly one skill
  still passes, and caught the first attempt at this edit.
- 16 new assertions across `tests/test_skills.sh` (Case D) and `tests/test_nudge.sh`
  (Case D), covering all three new steps, the release criterion, the depth rule, and the
  gate-not-done fallback. Mutation-tested 10/10.

## 0.4.0

**Blocks are not all one thing, and gating now anticipates instead of only reacting.**
Completes the `run-to-completion` half of a design pass agreed with the user; the
`waypoints` half shipped separately as that plugin's `0.6.0`. Written so a stranger's
queue benefits without needing that specific tracker.

- **Four kinds of block, distinguished by what RELEASES them**, because each needs a
  different mechanism and a different owner: a **person** (`G1`–`G4`, released by
  asking); a **queue item** (`WAIT`, new); a **recurring world condition** (`ENV`);
  and an **external party** (`EXT`, new).
- `WAIT` items are kept out of the human-gated pile entirely. Nobody is needed — they
  release themselves — so filing them with the questions tells the user they owe
  answers they do not owe. On a real queue **15 of 26** blocked items were this,
  cutting the apparent question-pile by more than half. Record the **milestone**, not
  just the target: "when that item is done" is frequently not the trigger.
- `ENV` is now **split by check cost**. A precondition readable from local state may
  be checked every run; one needing an outbound network call must never be, because
  that is real spend for an almost-always-negative answer. Stated explicitly: do not
  build a release-poller.
- `EXT` **must be earned.** "Blocked on a third party" is a conclusion rather than an
  observation, and it decays — so the marker now requires a recorded note of the
  options we control and why each fails. Unearned, `EXT` is where items go to die.
- Two distinctions that shrink the gated pile for free: **scheduled is not blocked**
  (a date is not a gate — model it as a future surface date), and **a bankable
  question can hide inside a `WAIT`** (ask that one, record it, leave the item
  waiting).
- **Anticipatory gating:** when an item can already be seen to end at a gate, do the
  part before the gate on purpose and stop there. Most gated items are ordinary work
  followed by one question, so skipping the whole item forfeits autonomous progress
  nobody else will make. This is now the standard move, not an exception.
- Items are **retiered in the store**, not merely annotated with a gate reason.

## 0.3.0

**`ungate-queue` is now gate-removal only.** It had drifted into doing the work it
unblocked, which defeats its purpose: this is the pass that spends *user attention*
rather than compute, and that is exactly what makes it the affordable pass when
compute is scarce or metered — but only while it stays cheap.

- `ungate-queue`: added an explicit **record-and-return** boundary. Ask the one
  question, write the answer onto the item, retier it, move on. Removed the old
  "Act immediately / convert answers into progress in the same sitting" section
  that licensed the drift.
- `ungate-queue`: it now handles **only the first gate** per item. A second blocker
  behind the first is recorded, not chased.
- `ungate-queue` + `triage-for-autonomy`: the gated pile is **no longer flat**. Items
  are sorted by how cheaply they can be released — **G1** (one permanent answer),
  **G2** (a setup step an existing script performs), **G3** (a custom installation
  needing real work), **G4** (needs a human throughout; attended work, not an
  ungating candidate) — plus **ENV** for recurring external preconditions that can
  never be permanently removed and must not be re-reasoned as if they could.
- An item that is not gated now but expects a gate later is **promoted into the
  actionable queue** with a note, rather than held back. Partial release is progress.
- The tier is **persisted as a short marker on the existing gate-reason field**, so
  triage reads it instead of re-deriving it every run, and there is exactly one
  record of gate state. No field was added to any queue's schema.
- Ordering: tier dominates, ordinary priority breaks ties **within** a tier. A
  high-priority G3 does not jump ahead of a G1.
- `autopilot`: says plainly that the attended pass hands back newly-actionable items
  rather than finished ones, and to re-triage after an ungating pass.
- `close-out-the-run`: the gated list is ordered cheapest-to-release and carries the
  tier; attended-only and recurring-condition items are called out as such, not as
  failures to unblock.
- SessionStart nudge: reflects the narrowed scope.
- Tests: new **Case E** guards the boundary wording, the first-gate limit, the
  absence of the old do-the-work instruction, tier-vocabulary agreement across both
  skills, and the single-record storage choice. All seven checks were mutation-tested.

## 0.2.0

Added the unattended-run phase skills: `autopilot`, `triage-for-autonomy`,
`execute-unattended`, `close-out-the-run`, `ungate-queue`.

## 0.1.0

Initial release: the `run-to-completion` skill and the stateless SessionStart nudge.
