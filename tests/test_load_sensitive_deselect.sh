#!/usr/bin/env bash
# tests/test_load_sensitive_deselect.sh — the load_sensitive mark must have a consumer in THIS repo.
# The whole test_watch_until.py module is wall-clock under the gate's parallel load and each loaded
# gate run failed a DIFFERENT test in it (its own header, 0.57.3); the 1.20.0 ship gate died on
# RefsChange::test_refs_change_detects_push under the suite's 12-way parallel + a concurrent ship.
# The mark travelled here from free-agents 2026-12-13 but its consumer did not: the python-kit
# bridge (test_python_kits.sh) ran it unfiltered, and the mark was not even registered. The gate
# deselects it; a direct manual pytest still runs everything.
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/rehearsal.sh"

WU="$ROOT/tests/test_watch_until.py"
export PYTHONDONTWRITEBYTECODE=1

# --- the bridge suite must deselect the marked kits -------------------------------------------
D="$TMP/lsm"; mkdir -p "$D/bin"
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\n" "$*" >> "$CALLS"' 'exit 0' > "$D/bin/pytest"
chmod +x "$D/bin/pytest"

out=$(CALLS="$D/calls" RTC_PYTEST="$D/bin/pytest" bash "$ROOT/tests/test_python_kits.sh" 2>&1)
rc=$?
is "the bridge suite exits 0" "0" "$rc"
if [ -s "$D/calls" ]; then ok "  and really invoked the pytest shim"; else bad "  and really invoked the pytest shim" "non-empty calls file" "empty — the shim never ran"; fi
has "  and deselects the load_sensitive kits (-m not load_sensitive)" "$(cat "$D/calls")" "-m not load_sensitive"

# --- the deselect provably bites on THIS tree --------------------------------------------------
# The filtered --collect-only exits 5 when everything is deselected (EXIT_NOTESTSCOLLECTED) — the
# verdict is read from its OUTPUT ("N deselected"), never from the exit code.
if command -v pytest >/dev/null 2>&1; then PT=(pytest); else PT=(python3 -m pytest); fi

n_all=$("${PT[@]}" -q -p no:cacheprovider --collect-only "$WU" 2>/dev/null | grep -c "::")
if [ "${n_all:-0}" -gt 0 ]; then ok "control: the marked module collects tests ($n_all)"; else bad "control: the marked module collects tests" "> 0" "${n_all:-0} — the filter below would be vacuous"; fi

"${PT[@]}" -q -p no:cacheprovider --collect-only -m "not load_sensitive" "$WU" >"$TMP/filt.out" 2>"$TMP/filt.err"; frc=$?
n_filt=$(grep -c "::" "$TMP/filt.out" 2>/dev/null)
is "collect-only with the filter: clean exit (tests still gate)" "0" "$frc"
if [ "${n_filt:-0}" -gt 0 ]; then ok "the unmarked tests gate again ($n_filt of $n_all)"; else bad "the unmarked tests gate again" "> 0 collected" "${n_filt:-0} — the module is still fully marked"; fi
if grep -q "test_refs_change_detects_push\|test_self_test_exit0" "$TMP/filt.out" 2>/dev/null; then bad "the marked wall-clock tests stay out of the gate" "absent from the filtered collect" "present"; else ok "the marked wall-clock tests stay out of the gate (refs-change, self-test)"; fi
is "  and the mark is registered (no unknown-mark warning)" "0" "$(cat "$TMP/filt.out" "$TMP/filt.err" 2>/dev/null | grep -c UnknownMark)"

summary
