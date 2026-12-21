"""Suite-wide pytest registration.

load_sensitive (moved from free-agents 2026-12-13 with the watch kit): wall-clock tests —
real processes, polling — that flake under the gate's parallel load, each loaded run failing a
DIFFERENT one (test_watch_until.py header, 0.57.3). The gate's python-kit bridge
(test_python_kits.sh) deselects them (-m 'not load_sensitive'); a direct manual pytest still
runs everything.
"""


def pytest_configure(config):
    config.addinivalue_line(
        "markers",
        "load_sensitive: wall-clock sensitive (real processes / polling) — the ship gate's "
        "python-kit bridge deselects it; a direct manual pytest still runs everything",
    )
