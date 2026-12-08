#!/usr/bin/env bash
# tests/test_ship_policy_keys.sh — the three SHIP POLICY keys (design 2026-12-07): release_mode,
# release_marks, found_lint. They are POLICY keys: legal in the repo's rtc-ship.json AND in the
# user-level defaults template, shown by --which-config with their source, validated wherever they
# resolve (an invalid value exits 2 naming key, value and allowed list — never falls through to a
# default), and pre-release + release_marks "none" is rejected (a pre-release needs a tag).
# --policy-missing prints the policy keys absent from the REPO's rtc-ship.json only — template
# values do not count, so onboarding asks exactly the unchosen questions, once.
#
# Cases: repo value shown with source repo; template value inherited with source template;
# invalid repo value exits 2 naming key+value; invalid template value exits 2; the pre-release/none
# combination exits 2; --policy-missing lists only repo-absent keys; --help lists --policy-missing.
# Rig: tests/lib/rehearsal.sh (sourced; the same is/has/summary idiom as the sibling suites).
#
# Usage: bash tests/test_ship_policy_keys.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_policy_keys.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

mkplain() {  # mkplain <dir> [rtc-ship.json body] — a minimal repo, defaults to NO config keys
  local d=$1 body=${2:-'{}'}
  mkdir -p "$d/.claude-plugin" "$d/bin"
  printf '{"name":"g","version":"9.9.9"}\n' > "$d/.claude-plugin/plugin.json"
  printf '# Changelog\n\n## [9.9.9] — 2026-11-13 — probe\n\nx\n' > "$d/CHANGELOG.md"
  printf '%s\n' "$body" > "$d/rtc-ship.json"
  ( cd "$d" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
}

# The template location is pinned per case via CLAUDE_PLUGIN_DATA (see test_ship_defaults.sh).
DPD="$(mktemp -d)"
DFT="$DPD/defaults.json"

wc() {  # wc <dir> — run --which-config in the repo, capture combined output, echo the exit code
  ( cd "$1" && HOME="$TMP/bk" CLAUDE_PLUGIN_DATA="$DPD" bash "$ROOT/bin/rtc-ship.sh" --which-config ) >"$1/out" 2>&1
  echo $?
}

echo "== a repo policy key shows in --which-config with source repo =="
D="$TMP/p1"; mkplain "$D" '{"release_mode":"dev-push"}'; rm -f "$DFT"
is "which-config exits 0" "0" "$(wc "$D")"
has "  the table row shows the repo value and source" "$(cat "$D/out")" "$(printf 'release_mode\t"dev-push"\trepo')"

echo "== a template policy key is INHERITED (source: template) =="
D="$TMP/p2"; mkplain "$D"
printf '{"release_marks":"tags"}\n' > "$DFT"
is "which-config exits 0" "0" "$(wc "$D")"
has "  the inherited key shows source template" "$(cat "$D/out")" "$(printf 'release_marks\t"tags"\ttemplate')"

echo "== an invalid release_mode in the REPO exits 2 naming key and value =="
D="$TMP/p3"; mkplain "$D" '{"release_mode":"nightly"}'; rm -f "$DFT"
is "which-config exits 2 on the invalid repo value" "2" "$(wc "$D")"
has "  the error names the key and the bad value" "$(cat "$D/out")" '"release_mode": '"'"'nightly'"'"' is not one of'
has "  the error lists the allowed values" "$(cat "$D/out")" "branch-backup, dev-push, pre-release, full-ship"

echo "== an invalid value in the TEMPLATE also exits 2 (never falls through) =="
D="$TMP/p4"; mkplain "$D"
printf '{"found_lint":"maybe"}\n' > "$DFT"
is "which-config exits 2 on the invalid template value" "2" "$(wc "$D")"
has "  the error names the key" "$(cat "$D/out")" '"found_lint"'

echo "== pre-release + release_marks none is rejected (a pre-release needs a tag) =="
D="$TMP/p5"; mkplain "$D" '{"release_mode":"pre-release","release_marks":"none"}'; rm -f "$DFT"
is "which-config exits 2 on the invalid combination" "2" "$(wc "$D")"
has "  the error says why" "$(cat "$D/out")" "pre-release needs a tag"

echo "== --policy-missing prints only the keys absent from the REPO's rtc-ship.json =="
D="$TMP/p6"; mkplain "$D" '{"release_mode":"dev-push"}'
printf '{"release_marks":"tags","found_lint":"fix"}\n' > "$DFT"   # template values do not count
( cd "$D" && HOME="$TMP/bk" CLAUDE_PLUGIN_DATA="$DPD" bash "$ROOT/bin/rtc-ship.sh" --policy-missing ) >"$D/out" 2>&1
is "--policy-missing exits 0" "0" "$?"
has "  release_marks is listed" "$(cat "$D/out")" "release_marks"
has "  found_lint is listed" "$(cat "$D/out")" "found_lint"
is "  release_mode (set in the repo) is NOT listed" "0" "$(grep -c '^release_mode$' "$D/out")"

echo "== --help lists --policy-missing =="
bash "$ROOT/bin/rtc-ship.sh" --help >"$TMP/help" 2>&1
has "  the usage lists --policy-missing" "$(cat "$TMP/help")" "--policy-missing"

summary
