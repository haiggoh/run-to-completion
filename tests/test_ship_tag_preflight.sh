#!/usr/bin/env bash
# tests/test_ship_tag_preflight.sh — the version is checked against the tags ORIGIN has published
# (a shared namespace: concurrent sessions ship the same repo), at every point that commits to it:
#   --bump-versions  before any surface is written
#   the ship door    before any gate runs
#   right before `git tag`, because another session can publish while the gates run
# Refused: the target tag already published, or a version LOWER than the newest published one.
# Incidents: free-agents v0.64.3 picked 2 min before v0.65.0 was published (2026-11-28); rtc v1.8.3
# published by another session between a fetch and a bump (2026-12-05). Without the check the
# non-atomic push lands the default branch and THEN rejects the tag: merged, never tagged.
#
# Each case names the production change that turns it red. Everything runs on scratch repos.
# Usage: bash tests/test_ship_tag_preflight.sh
set -uo pipefail
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

publish() {  # publish <dir> <tag> — another session publishes <tag> on origin (on origin's main)
  git -C "$1/origin.git" tag "$2" main
}
origin_main() { git -C "$1/origin.git" rev-parse main; }
origin_has_tag() { git -C "$1/origin.git" rev-parse -q --verify "refs/tags/$2" >/dev/null && echo yes || echo no; }

echo "== B1: --bump-versions refuses a version whose tag origin already published =="
# red if: bump_versions does not call the published-tag check
D="$TMP/b1"; rehearse "$D"; publish "$D" v0.3.0
before=$(cat "$D/wt/.claude-plugin/plugin.json")
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 "dup" >"$D/bump.out" 2>&1
is "bump to a published version exits non-zero" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
has "  and names the published tag" "$(cat "$D/bump.out")" "v0.3.0 is already published"
is "  and writes no surface" "$before" "$(cat "$D/wt/.claude-plugin/plugin.json")"

echo "== B2: --bump-versions refuses a version LOWER than the newest published =="
# red if: the check compares only for equality, not order
D="$TMP/b2"; rehearse "$D"; publish "$D" v0.5.0
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.4.0 "older" >"$D/bump.out" 2>&1
is "bump below the newest published exits non-zero" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
has "  and names the newest published tag" "$(cat "$D/bump.out")" "lower than the newest published tag v0.5.0"

echo "== B3: control — the next version is accepted =="
# red if: the check refuses a version above every published tag
D="$TMP/b3"; rehearse "$D"; publish "$D" v0.5.0
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.5.1 "next" >"$D/bump.out" 2>&1
is "bump above the newest published exits 0" "0" "$?"
has "  and the manifest carries it" "$(cat "$D/wt/.claude-plugin/plugin.json")" '"0.5.1"'

echo "== B4: a repo with NO origin has no shared namespace — the bump is not blocked =="
# red if: the check fails closed on a missing origin remote
D="$TMP/b4"; rehearse "$D"; git -C "$D/main" remote remove origin
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.2.1 "offline" >"$D/bump.out" 2>&1
is "bump without an origin exits 0" "0" "$?"

echo "== B5: an origin that cannot be listed fails CLOSED =="
# red if: an ls-remote failure is read as 'no tags published'
D="$TMP/b5"; rehearse "$D"; mv "$D/origin.git" "$D/origin.gone"
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.2.1 "unreachable" >"$D/bump.out" 2>&1
is "bump with an unreachable origin exits non-zero" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
has "  and says it could not list the tags" "$(cat "$D/bump.out")" "could not list the tags origin has published"

echo "== B6: an EMPTY tag_prefix still sees v-prefixed tags as the same versions =="
# red if: names are compared literally, so "0.3.0" never matches a published "v0.3.0"
D="$TMP/b6"; rehearse "$D"; publish "$D" v0.3.0
python3 - "$D/wt/rtc-ship.json" <<'PY'
import json, sys
p = sys.argv[1]; c = json.load(open(p)); c["tag_prefix"] = ""; json.dump(c, open(p, "w"), indent=2)
PY
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.3.0 "dup under empty prefix" >"$D/bump.out" 2>&1
is "bump to 0.3.0 with v0.3.0 published (empty prefix) exits non-zero" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
has "  and names the published tag" "$(cat "$D/bump.out")" "already published on origin as v0.3.0"

echo "== B7: a leading-zero spelling of a published version is the same version =="
# red if: the duplicate check matches tag NAMES instead of version values
D="$TMP/b7"; rehearse "$D"; publish "$D" v0.3.0
"$ROOT/bin/rtc-ship.sh" --bump-versions "$D/wt" 0.03.0 "zero-padded dup" >"$D/bump.out" 2>&1
is "bump to 0.03.0 with v0.3.0 published exits non-zero" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
has "  and names the published tag" "$(cat "$D/bump.out")" "already published on origin as v0.3.0"

echo "== S1: the ship refuses at the door when the tag was published after the bump =="
# red if: the door does not call the published-tag check
D="$TMP/s1"; rehearse "$D"; publish "$D" v0.2.0
# A pre-flight hook that leaves a marker: it runs inside the gates, so the marker exists only if
# the refusal came AFTER the gates (the late check alone would still refuse, but too late).
mkdir -p "$D/wt/.rtc"
printf '#!/usr/bin/env bash\ntouch "%s/gates-ran"\n' "$D" > "$D/wt/.rtc/pre-flight.sh"
chmod +x "$D/wt/.rtc/pre-flight.sh"
git -C "$D/wt" add .rtc/pre-flight.sh
git -C "$D/wt" -c user.email=t@t -c user.name=t commit -qm "pre-flight marks that the gates ran"
m0=$(origin_main "$D")
rc=$(ship "$D" 0.2.0 "second")
is "ship of an already-published version exits non-zero" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
has "  and names the published tag" "$(cat "$D/out")" "v0.2.0 is already published"
is "  origin's main is untouched" "$m0" "$(origin_main "$D")"
is "  refused at the door, before any gate ran" "no" "$([ -e "$D/gates-ran" ] && echo yes || echo no)"

echo "== S2: the ship refuses a version lower than the newest published =="
D="$TMP/s2"; rehearse "$D"; publish "$D" v0.9.0
m0=$(origin_main "$D")
rc=$(ship "$D" 0.2.0 "second")
is "ship below the newest published exits non-zero" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
has "  and names the newest published tag" "$(cat "$D/out")" "lower than the newest published tag v0.9.0"
is "  origin's main is untouched" "$m0" "$(origin_main "$D")"

echo "== S3: the race — another session publishes the tag WHILE the gates run =="
# red if: the check runs only at the door, not again right before `git tag`
D="$TMP/s3"; rehearse "$D"
mkdir -p "$D/wt/.rtc"
cat > "$D/wt/.rtc/pre-flight.sh" <<HOOK
#!/usr/bin/env bash
git -C "$D/origin.git" tag v0.2.0 main
HOOK
chmod +x "$D/wt/.rtc/pre-flight.sh"
git -C "$D/wt" add .rtc/pre-flight.sh
git -C "$D/wt" -c user.email=t@t -c user.name=t commit -qm "pre-flight publishes the tag mid-ship"
m0=$(origin_main "$D")
rc=$(ship "$D" 0.2.0 "second")
is "ship whose tag appeared mid-ship exits non-zero" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
has "  and names the published tag" "$(cat "$D/out")" "v0.2.0 is already published"
is "  origin's main is untouched (never merged-without-tag)" "$m0" "$(origin_main "$D")"

echo "== S4: control — an unpublished, newest version still ships =="
# red if: the check refuses a legitimate ship
D="$TMP/s4"; rehearse "$D"; publish "$D" v0.1.0
rc=$(ship "$D" 0.2.0 "second")
is "ship of the next version exits 0" "0" "$rc"
is "  and origin now has the tag" "yes" "$(origin_has_tag "$D" v0.2.0)"

summary
