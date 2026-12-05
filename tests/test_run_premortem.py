"""A run premortem at autopilot kickoff (inversion-C).

autopilot's Kickoff gains step 4 (Premortem the run) in the four-label format;
the checklist stays exactly three phases; execute-unattended re-reads the
run's Do-not lines per item; close-out-the-run reports each DETECT's outcome.
Format source: lasting-plans plan-airtight item 10, restated self-contained.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
AP = (ROOT / "skills" / "autopilot" / "SKILL.md").read_text(encoding="utf-8")
EU = (ROOT / "skills" / "execute-unattended" / "SKILL.md").read_text(encoding="utf-8")
CO = (ROOT / "skills" / "close-out-the-run" / "SKILL.md").read_text(encoding="utf-8")


def section(text, heading):
    start = text.index(heading)
    rest = text[start + len(heading):]
    m = re.search(r"\n## ", rest)
    return rest[: m.start()] if m else rest


class RunPremortemTests(unittest.TestCase):
    def test_kickoff_step4_premortem(self):
        kickoff = section(AP, "## Kickoff")
        self.assertIn("4. **Premortem the run.**", kickoff)
        for needle in ("certainly failed", "DON'T", "**INSTEAD**", "DETECT", "AT",
                       "false success", "where the run's goal lives"):
            self.assertIn(needle, kickoff)

    def test_checklist_still_three_phases(self):
        checklist = section(AP, "## The checklist")
        items = re.findall(r"^\d+\. ", checklist, re.M)
        self.assertEqual(len(items), 3, "checklist must stay exactly three phases")

    def test_execute_unattended_rereads_do_not_lines(self):
        self.assertRegex(EU, r"Do-not[^\n]{0,120}AT[^\n]{0,120}(item|names)")

    def test_closeout_reports_each_detect(self):
        self.assertRegex(CO, r"DETECT[^\n]{0,80}(ran|fired|outcome)")


if __name__ == "__main__":
    unittest.main()
