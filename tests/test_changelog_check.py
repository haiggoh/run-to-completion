"""obs 0208: rtc_changelog.py check — a populated [Unreleased] above the top versioned entry,
or a placeholder-only top body, must FAIL (exit 1); a normal changelog, an empty [Unreleased],
an [Unreleased] BELOW the top entry, and a fenced example all pass."""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCAN = ROOT / "bin" / "rtc_changelog.py"

NORMAL = "# Changelog\n\n## [1.2.3] — 2026-12-11 — title\n\n- real notes\n\n## [1.2.2]\n\n- old\n"
UNRELEASED_POPULATED_ABOVE = ("# Changelog\n\n## [Unreleased]\n\n- the real fix notes\n\n"
                              "## [1.2.3]\n\n- (release notes go here)\n")
UNRELEASED_EMPTY_ABOVE = "# Changelog\n\n## [Unreleased]\n\n## [1.2.3]\n\n- real notes\n"
UNRELEASED_BELOW = "# Changelog\n\n## [1.2.3]\n\n- real notes\n\n## [Unreleased]\n\n- next\n"
PLACEHOLDER_TOP = "# Changelog\n\n## [1.2.3]\n\n- (release notes go here)\n"
FENCED_EXAMPLE = ("# Changelog\n\n```\n## [Unreleased]\n- fenced, not real\n```\n\n"
                  "## [1.2.3]\n\n- real notes\n")


def _check(tmp_path, text, *extra):
    f = tmp_path / "CHANGELOG.md"
    f.write_text(text, encoding="utf-8")
    return subprocess.run([sys.executable, str(SCAN), "check", *extra, str(f)],
                          capture_output=True, text=True)


def test_normal_changelog_passes(tmp_path):
    assert _check(tmp_path, NORMAL).returncode == 0


def test_populated_unreleased_above_top_fails(tmp_path):
    r = _check(tmp_path, UNRELEASED_POPULATED_ABOVE)
    assert r.returncode == 1 and "Unreleased" in r.stderr, (r.returncode, r.stderr)


def test_empty_unreleased_above_top_passes(tmp_path):
    assert _check(tmp_path, UNRELEASED_EMPTY_ABOVE).returncode == 0


def test_unreleased_below_top_passes(tmp_path):
    assert _check(tmp_path, UNRELEASED_BELOW).returncode == 0


def test_placeholder_top_body_fails(tmp_path):
    r = _check(tmp_path, PLACEHOLDER_TOP)
    assert r.returncode == 1 and "placeholder" in r.stderr, (r.returncode, r.stderr)


def test_placeholder_allowed_in_version_gate_mode(tmp_path):
    # version_gate runs right after a bump, when the placeholder is expected (the publish
    # door refuses it separately) — --allow-placeholder must pass it.
    assert _check(tmp_path, PLACEHOLDER_TOP, "--allow-placeholder").returncode == 0
    assert _check(tmp_path, UNRELEASED_POPULATED_ABOVE, "--allow-placeholder").returncode == 1


def test_fenced_unreleased_example_passes(tmp_path):
    assert _check(tmp_path, FENCED_EXAMPLE).returncode == 0
