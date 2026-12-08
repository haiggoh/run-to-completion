# Handoff — ship policy 1.11.0 (free executor)

## 1. Why this exists

The paid session that brainstormed, designed and planned this work (2026-12-07, Opus 5.5 on the
paid gateway) is handing over because the daily paid budget is nearly spent. **No paid executor:**
every step, including QC reviews, runs on free lanes. Nothing failed; nothing needs re-diagnosing.

## 2. State (all on branch `docs/ship-policy-design`, pushed)

Worktree: `~/ClaudeWorkspace/.wt/rtc-ship-policy-design` (repo: run-to-completion, base
`origin/main` = `e5b79cf`, version 1.10.0).

| Commit | Delivered |
|---|---|
| `2635376` | design doc, first draft |
| `a671824` | builder-check resolutions (push floor first, marks, onboarding, holds) |
| `581ff42` | hold lifts at END of run, gated on a release-shaped dogfood |
| `fbea469` | implementation plan, 9 tasks |
| `a756ad8` | plan: airtight layer (authority, Phase 0, Do-not list) |
| `1f03453` | plan: delegated steps + end-of-life |

- Design (approved by the user): `docs/superpowers/specs/2026-12-07-ship-policy-and-found-bugs-design.md`
- Plan: `docs/superpowers/plans/2026-12-07-ship-policy.md` — **no task started.** Phase 0 not run.
- Gates: not run on this branch yet (Phase 0 runs the baseline).
- Deferred items: none.
- **Shipping depth: FULL LOOP (merge, tag v1.11.0, release, refresh, dogfood)** — decided at Task 9 per rule 3(c): asked once in plain text at 03:10, 5-minute timer bglveyzmm fired with no answer at 03:15 → full loop. Onboarding of this repo itself (rule 12, no answer) → release_mode: full-ship, release_marks: tags-and-releases, found_lint: umbrella written to rtc-ship.json.

## 3. The goal, verbatim (the user's words, 2026-12-07)

> run to completion should not only ask for shipping depth but more importantly: should bugs found
> along the way be deferred as an open task or folded in as a fix? with maybe a third compromise
> setting that defers pre-existing linter complaints but always addresses actual bugs that could
> cause issues. and for the shipping depth I would also like to adjust the options that are offered.

Everything the user decided after that is recorded in the design doc's "Decided by the user" and
"Resolved after the builder check" sections. **Those sections and the plan are the spec.**

## 4. Standing rules (adopt for the whole session)

1. Autonomous: decide and record instead of asking; stop only for forks that cannot be weighed.
2. Work only in `~/ClaudeWorkspace/.wt/rtc-ship-policy-design`. Never switch the branch of the
   canonical checkout `~/ClaudeWorkspace/run-to-completion` (tooling resolves through it); Task 9
   only `cd`s there to launch the ship.
3. Commit milestones staged **by path** (never `git add -A`), with the RUNNING model's co-author
   trailer (look it up in memory `commit-attribution-by-model`, below the Claude line), and push
   (unforced). **Shipping depth, first match wins:** (a) this doc states a depth → adopt it, never
   re-ask; (b) `LA_GH_RELEASE_DENIED=1` → ship through the tag, rtc-ship skips the release itself;
   (c) otherwise, at Task 9 Step 3, ask ONCE as plain text plus a push notification (never
   AskUserQuestion), start a 5-minute `run_in_background` timer and end the turn; no answer when
   it fires → the full loop (merge, tag, release, refresh, dogfood). Record the decided depth in §2.
   This replaces the plan's "STOP until answered" for Task 9 Step 3.
4. TDD every change (fails for the right reason, then passes); mutation-check each new guard
   (count the anchor first: `grep -c` must print 1); never weaken a test to get green.
5. Review each QC milestone (M1–M4 in the plan) with an independent dispatch
   (`~/ClaudeWorkspace/free-agents/bin/free-agent-tool.py --background <run-dir>`), planted
   positive included, and check every finding against the real code: reviewers hallucinate.
6. Resolve model and roster facts when you need them (`free-agent-tool.py --list`,
   `remote-session.sh --list`), never from memory or this doc.
7. Never run `remote-session.sh --stop`, never start another remote session, never kill anything
   on ports 4141–4190: one of them is the proxy you run on.
8. Record progress in §6 of this doc at each receipt/gate, in the same commit as the work.
9. You ARE the successor. Continue this handoff directly; never launch another session to pass it on.
10. **No paid fallback.** If every free route for a QC dispatch fails, record "QC not run: <attempts>"
    in §6 and continue; never set `paid_fallback_allowed`, never use the Agent tool.
11. Full rehearsal suites take 2–4 min each: always `run_in_background`, end with
    `rc=$?; echo EXIT:$rc; exit $rc`, and read the log's `EXIT:` line — never the notice.
12. Task 9 Step 2 (onboarding run-to-completion itself): ask per rule 3(c); no answer → write
    `release_mode: full-ship`, `release_marks: tags-and-releases`, `found_lint: umbrella`.
13. Do-not lines D1–D7 in the plan are hard rules; each task repeats the ones that apply.

## 5. Next action

Run **Phase 0** of `docs/superpowers/plans/2026-12-07-ship-policy.md` (three sentences, read-only
checks, baseline full suite in the background), then Task 1. Set the plan's `**Status:**` to
`in-progress` in your first commit.

## 6. Progress log (append one line per receipt: date, task, commit, gate line)

- 2026-12-07 handoff written by the planning session; nothing executed.
- 2026-12-07 Phase 0 + Task 1 in this commit: baseline full suite (52 files) EXIT:0; policy keys landed — tests/test_ship_policy_keys.sh 16/16 PASS (was 4/16 RED before the fix), test_ship_defaults.sh 19/19 PASS, unknown flag exits 2 verified.
- 2026-12-07 Task 2 in this commit: hold_check on the gate branch refuses a committed .rtc/HOLD before any gate; uncommitted HOLD warns and does not block. tests/test_ship_hold.sh 9/9 PASS (was 0/9 RED); mutation (call removed, anchor count 1) → 6 RED → restored → 9/9. Door/rehearsal suites still green (28/28, 19/19). Mode-specific hold cases deferred to Task 3's suite where --mode exists.
- 2026-12-07 Task 3 in this commit: --mode in any position, branch-backup/dev-push/pre-release/full-ship, unforced backup push before the rebase (floor held on a red gate), no-remote exit 2, pre-release gh flags, held branch refuses every merging mode but allows branch-backup. tests/test_ship_modes.sh 36/36 PASS (was 13/36 RED). Branding rule caught 3 new 🚢 phase lines (test_branding) — reworded without the mark, ALL PASS. Full suite green at commit (see EXIT line in the commit body log). Task 4's test parked aside until its implementation so this commit stays green.
- 2026-12-07 Task 4 in this commit: release_marks tags/none take the LA_GH_RELEASE_DENIED skip path announced with the cause; none skips tag_gate/published_tag_check/git tag and still confirms live via the default-branch manifest. tests/test_ship_marks.sh 17/17 PASS (7 RED before), mutation (marks guard removed, anchor 1) → 2 RED → restored → 17/17; test_ship_release_denied.sh 10/10. Full suite EXIT:0 at this commit.
- 2026-12-07 M1 QC (dispatch nvidia-glm-5.3-flash, gemini-3.8-flash attempt failed first; tree unchanged verified): planted positive DETECTED. Findings: (1) payload truncation — verified locally instead: hold_check call sites = 1, D1 force-push DETECT empty; (2) MEDIUM --mode pre-release × release_marks none was not rejected → FIXED at the door + test m12, mutation RED→green 45/45; (3) no ship-level invalid-value test → added m13 (exit 2, no push, default unchanged); (4) default release_marks unpinned → added k4; (5) unparseable rtc-ship.json silently {} — PRE-EXISTING pattern (cfg_resolve load()), out of scope, recorded here; (6)/(7) cosmetic, noted only.
- 2026-12-08 Task 5 in this commit: --set-hold / --record-dogfood / --lift-hold; receipt in the git dir (slash-sanitised branch name), current-HEAD comparison, trailer+parent hand-removal check in hold_check. tests/test_ship_hold_lift.sh 27/27 PASS (21 RED before); mutations (a) stale check and (b) hand-removal each RED → restored → 27/27; test_ship_hold.sh 9/9. Full suite EXIT:0 at this commit.
- 2026-12-08 M2 QC re-run (nvidia-glm-5.3-flash, planted positive DETECTED, all 4 reqs PASS on the committed diff after regenerating the payload — first attempt reviewed a stale pre-Task-5 diff). Follow-ups committed (6072856): wrong-parent, dirty-dogfood, diverged-set-hold cases; mutation (parent check off) → l10 RED → 34/34. F2 (duplicate wrap numbering) fixed; F3 (duplicate "Case D" header) pre-existing, left. F2-forgery note: trailer+parent check verifies form; the receipt itself is only creatable via --record-dogfood, and user approval is enforced by the skills, per plan.
- 2026-12-08 M3 QC (gemini-3.8-flash, planted positive DETECTED, all 5 reqs PASS). Task 6 wording cross-check (nvidia-glm-5.3-flash) found 9 missing decisions in policy.md; all added; re-check clean.
- 2026-12-08 Task 8 in this commit: nudge + README carry the release-mode wording and link the policy reference (old depth list dead; word-diff checked); version 1.11.0 bumped via --bump-versions (portable/ rebuilt); real CHANGELOG body; --versions-only green. test_nudge 27/27, test_skills 74/74.
- 2026-12-08 M4 QC (nvidia-glm-5.3-flash): all PASS, planted positive (old depth list restored in nudge) DETECTED; tally caveat is a distillation artifact of the summarizer, not the suites.
- 2026-12-08 Task 9 SHIPPED: depth question asked once (rule 3c), 5-min timer fired unanswered -> full loop. Ship log /tmp/rtc-ship-1.11.0.log: gates green, "🚢 merged, tagged v1.11.0, pushed" [191s], "tag v1.11.0 is VISIBLE" [192s], "🚢 release published" [194s], "🏃🚢 done — v1.11.0 is live EXIT:0" [205s]. Verified: ls-remote origin refs/tags/v1.11.0 = ce617895, refs/heads/main = 2557217; installed cache 1.11.0 manifest = 1.11.0 and installed bin/rtc-ship.sh byte-equal to git show v1.11.0:bin/rtc-ship.sh (D3 DETECT clean). Dogfood through the INSTALLED copy on a mktemp scratch repo (file:// origin): set-hold -> full-ship rc=1 "is HELD for release approval: dogfood hold", default unchanged; record-dogfood rc=0 (receipt: commit <HEAD> + sha256), lift rc=0 with Rtc-Dogfood-Receipt trailer, following full-ship rc=0 "done — v0.2.0 is live"; --mode branch-backup rc=0 "branch backup: feat/ship pushed", origin/feat/ship == HEAD, default unchanged, no tag; release_marks none rc=0, no tag, "VISIBLE to installers", "no tag (release_marks: none)". Plan Status flipped to completed on docs/plan-ship-policy-complete for the user to fast-forward merge.
