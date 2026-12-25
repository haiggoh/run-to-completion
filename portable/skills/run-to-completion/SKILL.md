---
name: run-to-completion
description: Use when the work already in view in THIS conversation is an elaborate multi-step plan or spans several open projects AND most of the needed information is gathered, or when the user signals "autonomous" / "continuous" / "full auto" / "run to completion" / "keep going without stopping". Proactively offer to execute that plan continuously, without pausing between steps, resolving routine decisions yourself instead of asking. Do not trigger for a single straightforward task or when requirements are still unclear — offer this mode, don't force it. For a whole standing QUEUE of open items to be cleared unattended, start at autopilot instead.
---

# Run to Completion

## When to offer this

Offer continuous, autonomous execution when **both** are true:

1. The work ahead is an elaborate multi-step plan, or spans several open projects/tasks.
2. You've reached a point where you have all — or most — of the information you need to proceed (requirements are clear enough that further step-by-step check-ins would mostly just slow things down).

Also offer it whenever the user explicitly signals it: "autonomous", "continuous", "full auto", "run to completion", "keep going", "don't stop to ask me".

This is an **offer**, not something to silently start doing. Say what you're proposing and let the user opt in — they may prefer to review each step.

## If the user takes the mode

1. **Ask blocking questions up front.** (Attended runs differ from unattended ones here: because the user is *present*, prefer surfacing and clearing gates as early as possible — an answer is cheap now and unblocks work immediately. An unattended `autopilot` run does the opposite, asking only about the run itself and turning per-item questions into gates. Same plugin, opposite instinct, decided by whether anyone is there to answer.) Before starting, surface any genuinely blocking, matter-of-taste question you can already foresee (naming, structural choices, scope boundaries) — get those resolved once, before execution begins. If the plan will end in a ship: detect the repo's config first (`bin/rtc-ship.sh --policy-missing`) — a missing or partial config goes to `ship-config` Onboard BEFORE the run starts — then offer the repo's **release mode** first when asking (the modes and the found-bug rules live in `ship-config/references/policy.md`; point at it, never restate it). Announce any hold in one line ("held for release approval — running as Branch backup") and work as Branch backup; at the END of the run a held branch may go to `ship-config` Lift, after a release-shaped dogfood. Bugs found along the way follow `ship-config/references/policy.md`: lint vs real, and a real bug is fixed unless you explicitly approve deferring it. If the plan has independent pieces that should run as their own sessions in Claude Desktop, ask the **child-session grant** now (“may this run start child sessions without asking each time?”; this run only, never stored) and follow `execute-unattended` (“Starting child sessions”): a desktop child is otherwise held on a start card nobody clicks.
2. **Run the plan to completion without stopping between steps.** Don't pause after each task to report progress and wait; keep moving through the plan.
3. **Fold in interruptions at task seams.** If the user sends a mid-run message, or you discover something that would normally prompt a check-in, don't break stride mid-task — resolve it at the next natural seam between tasks.
4. **Reserve stops for truly unweighable decisions.** Most forks in the road have a reasonable default with clear pros/cons — decide and note your reasoning in the response rather than stopping to ask. Only stop for a decision that genuinely cannot be weighed without the user's input (e.g. a subjective preference with no "better" answer, or something irreversible and consequential).
5. **Gate handed-off steps on their async dependencies.** When a step must go to the human because the session can't run it (a permission-gated command, a manual `!` run), sequence it against in-flight work: wait until the dependency has landed before showing the command, or label it explicitly ("run this after X returns"). Prefer executing the step in-session when permitted — the session is the only party that knows the async state, so a handed-off command whose dependency is still in flight is a trap for the human. (Observed 2026-10-13: a `gh release create` handed over while the tag-pushing subagent was still in flight published a tag at the wrong commit.)

## What this does NOT relax

Autonomy under this skill covers **routine step-by-step continuation** — it is not a license to skip the separate, standing rule about confirming destructive or hard-to-reverse actions (deleting data, force-pushing, dropping tables, publishing/pushing to shared or public destinations, modifying shared infrastructure). Those confirmations still apply at full strength inside a run-to-completion session, unless the user has explicitly authorized that specific action's scope.

## When NOT to apply

- A single, straightforward task — there's nothing to "run through."
- Requirements are still unclear or exploratory ("what could we do about X?") — clarify first; offering autonomy on an underspecified task just means confidently building the wrong thing faster.
- The user has not opted in and hasn't signaled they want this mode — keep checking in as normal.

## Branding (🏃)

When you begin working under this skill, lead your first substantive reply with "🏃 run-to-completion:" so the user can see which plugin just became active — whichever of the plugin's skills loaded.
