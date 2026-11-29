#!/usr/bin/env bash
# tests/test_c2_bump_subtitle.sh — C2: the new CHANGELOG heading's subtitle is the TITLE argument
# (or nothing) — never the previous entry's subtitle, and the title never lands as a bullet.
# Seen on cost-tracker 0.25.1: the heading copied 0.25.0's subtitle and the title became a bullet.
#
# Everything runs on the rehearsal rig's scratch repo ($D/wt) — never on this repo's own files.
#
# Usage: bash tests/test_c2_bump_subtitle.sh
set -uo pipefail
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

echo "== C2: the title becomes the heading's subtitle, not the old subtitle or a bullet =="

D="$TMP/c2"; rehearse "$D"

# A top entry with a DISTINCTIVE subtitle (the cost-tracker 0.25.1 shape: bracketed, dated, subtitled).
printf '# Changelog\n\n## [0.2.0] — 2026-11-28 — Old distinctive subtitle\n\n- second\n\n## [0.1.0] — 2026-11-27\n\n- first\n' \
  > "$D/wt/CHANGELOG.md"
git -C "$D/wt" add CHANGELOG.md
git -C "$D/wt" -c user.email=t@t -c user.name=t commit -qm "distinctive subtitle"

"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 "New release title" >"$D/bump.out" 2>&1
is "bump with a title exits 0" "0" "$?"
head1=$(awk '/^## \[0\.3\.0\]/{print; exit}' "$D/wt/CHANGELOG.md")
has "new heading carries the title as subtitle" "$head1" "— New release title"
is "new heading does NOT carry the old subtitle" "0" "$(printf '%s' "$head1" | grep -c 'Old distinctive subtitle')"
is "the title appears exactly once (heading, never a bullet)" "1" "$(grep -c 'New release title' "$D/wt/CHANGELOG.md")"
is "the body keeps the placeholder the door refuses to publish" "1" \
   "$(sed -n '/^## \[0\.3\.0\]/,/^## \[0\.2\.0\]/p' "$D/wt/CHANGELOG.md" | grep -c 'release notes go here')"
is "the old entry keeps its own subtitle" "1" "$(grep -c '^## \[0\.2\.0\] — 2026-11-28 — Old distinctive subtitle$' "$D/wt/CHANGELOG.md")"

echo "== C2b: without a title the next heading inherits NO subtitle =="
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.4.0 >"$D/bump2.out" 2>&1
is "bump without a title exits 0" "0" "$?"
head2=$(awk '/^## \[0\.4\.0\]/{print; exit}' "$D/wt/CHANGELOG.md")
is "heading is exactly '## [0.4.0] — <today>'" "## [0.4.0] — $(date +%F)" "$head2"

summary
[ "$fail" -eq 0 ]
