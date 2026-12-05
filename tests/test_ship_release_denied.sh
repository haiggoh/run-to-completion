#!/usr/bin/env bash
# tests/test_ship_release_denied.sh — LA_GH_RELEASE_DENIED=1 stops the loop after the TAG.
#
# User 2026-12-01: free-agents' "Always block Github releases in blind-trust mode" setting only put
# `Bash(gh release create:*)` on the blind-trust deny list — which matches the command typed into the
# Bash tool, never the same command run INSIDE this script. So a blind-trust session with the setting
# ON could still publish a release by running the normal ship loop. The launchers now export
# LA_GH_RELEASE_DENIED=1 exactly where that deny entry is installed, and the loop honours it: merge,
# tag and push still happen; the GitHub release and the asset-dependent post-release hook do not.
#
# Usage: bash tests/test_ship_release_denied.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/rehearsal.sh"

with_marker_hook() {  # a committed post-release hook that leaves a marker when it runs
  local d=$1
  mkdir -p "$d/wt/.rtc"
  printf '#!/usr/bin/env bash\n: > "%s/post-release-ran"\n' "$d" > "$d/wt/.rtc/post-release.sh"
  chmod +x "$d/wt/.rtc/post-release.sh"
  ( cd "$d/wt" && git add -A && git commit -qm 'add post-release hook' )
}

D="$TMP/denied"; rehearse "$D"; with_marker_hook "$D"
rc=$(LA_GH_RELEASE_DENIED=1 ship "$D" 0.2.0 'second')
is "a denied-release ship still succeeds (exit 0)" "0" "$rc"
is "the tag was created and PUSHED" "v0.2.0" "$(git -C "$D/origin.git" tag -l v0.2.0)"
is "gh release create was NOT called" "0" "$(grep -c 'gh release create' "$D/calls" 2>/dev/null || true)"
is "the asset-dependent post-release hook did NOT run" "no" "$([ -e "$D/post-release-ran" ] && echo yes || echo no)"
has "the skip is announced, naming the setting" "$(cat "$D/out")" "release skipped"
has "and the variable behind it" "$(cat "$D/out")" "LA_GH_RELEASE_DENIED=1"
is "no line claims a published release" "0" "$(grep -c 'release published' "$D/out")"

# Control: the same rig WITHOUT the variable publishes — proves the case above can tell them apart.
D="$TMP/allowed"; rehearse "$D"; with_marker_hook "$D"
rc=$(LA_GH_RELEASE_DENIED=0 ship "$D" 0.2.0 'second')
is "an allowed ship succeeds" "0" "$rc"
has "and calls gh release create" "$(cat "$D/calls")" "gh release create v0.2.0"
is "and runs the post-release hook" "yes" "$([ -e "$D/post-release-ran" ] && echo yes || echo no)"

summary
