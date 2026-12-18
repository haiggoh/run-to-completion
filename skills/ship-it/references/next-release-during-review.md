# Preparing the next release while its predecessor is still in review

Worked example moved out of SKILL.md (SKILL-BUDGET) — the rule's pointer lives in
"Rules that still apply".

If release B must contain release A and B's branch is already pushed:

1. Merge A's branch into B — never rebase B: it is published.
2. Run B's gate and review in parallel with A's ship.
3. Gate B's ship on A's TAG existing (`git ls-remote --tags`), never on A's branch —
   a pushed branch is not yet obtainable by installers.
4. After A ships, merge the default branch into B once more and re-gate if A's tip moved.
   The ship's own rebase onto the default branch then drops the merge commit and the
   already-shipped commits by itself.
