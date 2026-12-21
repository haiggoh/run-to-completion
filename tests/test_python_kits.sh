#!/usr/bin/env bash
# tests/test_python_kits.sh — run the kits' Python tests (tests/test_pretrust.py for the spawn kit,
# tests/test_watch_until.py for the watch kit) inside the ship gate, which only runs tests/test_*.sh.
# FAILS (never skips) when no pytest can be found: a kit test that cannot run proves nothing.
# Usage: bash tests/test_python_kits.sh [--help]
# Env: RTC_PYTEST — pytest command to use (default: pytest on PATH, else python3 -m pytest).
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_python_kits.sh: unknown argument $1" >&2; exit 2 ;;
esac
export PYTHONDONTWRITEBYTECODE=1   # no __pycache__ inside lib/ (the shipped-paths scan reads it)
ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -n "${RTC_PYTEST:-}" ]; then
  read -r -a PYTEST <<<"$RTC_PYTEST"
elif command -v pytest >/dev/null 2>&1; then
  PYTEST=(pytest)
elif python3 -m pytest --version >/dev/null 2>&1; then
  PYTEST=(python3 -m pytest)
else
  echo "  FAIL no pytest (set RTC_PYTEST, or install pytest: pipx install pytest)" >&2
  exit 1
fi
# -m: the load_sensitive kits flake under the gate's own parallel load (test_watch_until.py
# header, 0.57.3; the 1.20.0 ship gate died on it) — a direct manual pytest without -m runs all.
# -m: the load_sensitive kits flake under the gate's own parallel load (test_watch_until.py
# header, 0.57.3; the 1.20.0 ship gate died on it) — a direct manual pytest without -m runs all.
"${PYTEST[@]}" -q -p no:cacheprovider -m "not load_sensitive" "$ROOT/tests/test_pretrust.py" "$ROOT/tests/test_watch_until.py"
