"""A run premortem at autopilot kickoff (inversion-C).

autopilot's Kickoff gains step 4 (Premortem the run) in the four-label format;
the checklist stays exactly three phases; execute-unattended re-reads the
run's Do-not lines per item; close-out-the-run reports each DETECT's outcome.
Pins assert the STRUCTURED template (arrow-ordered labels, procedural verbs),
not keyword soup — milestone-QC finding 2026-12-05.
Format source: lasting-plans plan-airtight item 10, restated self-contained.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
AP = (ROOT / "skills" / "autopilot" / "SKILL.md").read_text(encoding="utf-8")
EU = (ROOT / "skills" / "execute-unattended" / "SKILL.md").read_text(encoding="utf-8")
CO = (ROOT / "skills" / "close-out-the-run" / "SKILL.md").read_text(encoding="utf-8")

# the four-label line, labels in arrow order
LABEL_LINE = re.compile(
    r"\*\*DON'T\*\* .+ → \*\*INSTEAD\*\* .+ → \*\*DETECT\*\* .+ → \*\*AT\*\* .+")


def section(text, heading):
    start = text.index(heading)
    rest = text[start + len(heading):]
    m = re.search(r"\n## ", rest)
    return rest[: m.start()] if m else rest


class RunPremortemTests(unittest.TestCase):
    def test_kickoff_step4_premortem_format(self):
        kickoff = section(AP, "## Kickoff")
        step4 = kickoff[kickoff.index("4. **Premortem the run.**"):]
        self.assertRegex(step4, LABEL_LINE)
        for needle in ("certainly failed", "false success",
                       "A line without INSTEAD or DETECT is not done",
                       "where the run's goal lives"):
            self.assertIn(needle, step4)

    def test_checklist_still_three_phases(self):
        checklist = section(AP, "## The checklist")
        items = re.findall(r"^\d+\. ", checklist, re.M)
        self.assertEqual(len(items), 3, "checklist must stay exactly three phases")
        order = [checklist.index(n) for n in
                 ("triage-for-autonomy", "execute-unattended", "close-out-the-run")]
        self.assertEqual(order, sorted(order), "phase order changed")

    def test_execute_unattended_rereads_do_not_lines(self):
        for needle in ("At each item's start", "re-read", "**Do-not**",
                       "**AT** names that item", "run their **DETECT** in the item's receipt"):
            self.assertIn(needle, EU)

    def test_closeout_reports_each_detect(self):
        wrap = section(CO, "## The final wrap")
        for needle in ("**The run's Do-not list:**", "each line",
                       "**DETECT** ran? fired? what was done"):
            self.assertIn(needle, wrap)


if __name__ == "__main__":
    unittest.main()
