#!/usr/bin/env bash
# tests/test_ship_hold_lift.sh — setting, dogfooding and lifting a release HOLD (design
# 2026-12-07): --set-hold commits .rtc/HOLD and backup-pushes (never on the default branch);
# --record-dogfood writes a receipt naming the branch's CURRENT HEAD into the git dir (never
# committed), running .rtc/pre-package.sh when present; --lift-hold refuses without a receipt
# for the current HEAD, then removes .rtc/HOLD in a commit carrying the Rtc-Dogfood-Receipt
# trailer. A HOLD removed by hand (no trailer / wrong parent) is refused at the merge.
#
# Cases: set-hold commits+pushes, a following full-ship exits 1; set-hold on default -> exit 2;
# record-dogfood empty evidence -> exit 1 no receipt; slash branch -> feat__nicegui.receipt with
# commit <HEAD>; failing pre-package -> exit 1 no receipt; lift without receipt -> exit 1; stale
# receipt (commit after dogfood) -> exit 1 "receipt is for"; record+lift -> HOLD gone, trailer
# present, following full-ship exit 0; hand removal -> full-ship exit 1 "removed by hand".
# Rig: tests/lib/rehearsal.sh (rehearse/ship; file:// origin, stubbed gh).
#
# Usage: bash tests/test_ship_hold_lift.sh [--help]
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  "") ;;
  *) echo "test_ship_hold_lift.sh: unknown argument $1" >&2; exit 2 ;;
esac
export LC_ALL=C
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd -P "$HERE/.." && pwd)"
. "$HERE/lib/rehearsal.sh"

run() {  # run <mode> <wt> [extra] — invoke rtc-ship.sh's hold subcommands from the canonical checkout
  local d=$1 mode=$2 wt=$3; shift 3
  ( cd "$d/main" && CALLS="$d/calls" PATH="$d/bin:$PATH" HOME="$TMP/bk" \
      bash "$ROOT/bin/rtc-ship.sh" "$mode" "$wt" "$@" ) >"$d/out" 2>&1
  echo $?
}
receipt_of() {  # receipt_of <dir> <branch> — the receipt path inside the shared git dir
  local br; br=$(printf '%s' "$2" | sed 's#/#__#g')
  printf '%s/rtc/dogfood/%s.receipt\n' "$(git -C "$1/wt" rev-parse --git-common-dir)" "$br"
}

echo "== set-hold commits .rtc/HOLD, pushes the branch; a following full-ship exits 1 =="
D="$TMP/l1"; rehearse "$D"
is "set-hold exits 0" "0" "$(run "$D" --set-hold "$D/wt" 'waiting for release approval')"
is "  .rtc/HOLD is committed" "0" "$(git -C "$D/wt" cat-file -e HEAD:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"
has "  the HOLD's first line is the reason" "$(git -C "$D/wt" show HEAD:.rtc/HOLD)" "waiting for release approval"
is "  the branch is on origin" "$(git -C "$D/wt" rev-parse HEAD)" "$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)"
is "  a following full-ship exits 1" "1" "$(ship "$D" 0.2.0 'second')"
has "  naming the hold" "$(cat "$D/out")" "is HELD for release approval"

echo "== set-hold on the default branch refuses (exit 2) =="
D="$TMP/l2"; rehearse "$D"
is "exit 2" "2" "$(run "$D" --set-hold "$D/main" 'nope')"
is "  no HOLD committed" "1" "$(git -C "$D/main" cat-file -e HEAD:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"

echo "== record-dogfood with an empty evidence file: exit 1, no receipt =="
D="$TMP/l3"; rehearse "$D"; : > "$D/empty-ev"
is "exit 1" "1" "$(run "$D" --record-dogfood "$D/wt" "$D/empty-ev")"
is "  no receipt written" "1" "$([ -f "$(receipt_of "$D" feat/ship)" ] && echo 0 || echo 1)"

echo "== record-dogfood on a slash branch writes feat__nicegui-frontend.receipt with commit <HEAD> =="
D="$TMP/l4"; rehearse "$D"
( cd "$D/main" && git worktree add -q "$D/wt2" -b feat/nicegui-frontend )
printf 'dogfood notes\n' > "$D/ev"
WT2_HEAD=$(git -C "$D/wt2" rev-parse HEAD)
is "exit 0" "0" "$(run "$D" --record-dogfood "$D/wt2" "$D/ev")"
R=$(receipt_of "$D" feat/nicegui-frontend)
is "  the receipt file exists at the slash-sanitised path" "0" "$([ -f "$R" ] && echo 0 || echo 1)"
has "  it names the branch HEAD" "$(cat "$R")" "commit $WT2_HEAD"

echo "== record-dogfood with a failing pre-package: exit 1, no receipt =="
D="$TMP/l5"; rehearse "$D"
mkdir -p "$D/wt/.rtc"; printf '#!/usr/bin/env bash\nexit 1\n' > "$D/wt/.rtc/pre-package.sh"; chmod +x "$D/wt/.rtc/pre-package.sh"
( cd "$D/wt" && git add .rtc && git commit -qm prepackage )
printf 'dogfood notes\n' > "$D/ev"
is "exit 1" "1" "$(run "$D" --record-dogfood "$D/wt" "$D/ev")"
is "  no receipt written" "1" "$([ -f "$(receipt_of "$D" feat/ship)" ] && echo 0 || echo 1)"

echo "== lift-hold without a receipt: exit 1, HOLD still committed =="
D="$TMP/l6"; rehearse "$D"; run "$D" --set-hold "$D/wt" 'waiting' >/dev/null
is "exit 1" "1" "$(run "$D" --lift-hold "$D/wt")"
is "  HOLD still committed" "0" "$(git -C "$D/wt" cat-file -e HEAD:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"

echo "== stale receipt (a commit after the dogfood): lift refuses, names both shas =="
D="$TMP/l7"; rehearse "$D"
run "$D" --set-hold "$D/wt" 'waiting' >/dev/null
printf 'notes\n' > "$D/ev"; run "$D" --record-dogfood "$D/wt" "$D/ev" >/dev/null
( cd "$D/wt" && echo more >> CHANGELOG.md && git commit -qam more )
is "exit 1" "1" "$(run "$D" --lift-hold "$D/wt")"
has "  the refusal names the staleness" "$(cat "$D/out")" "receipt is for"

echo "== record then lift: HOLD gone, trailer present, a following full-ship exits 0 =="
D="$TMP/l8"; rehearse "$D"; run "$D" --set-hold "$D/wt" 'waiting' >/dev/null
printf 'notes\n' > "$D/ev"
HEAD_BEFORE=$(git -C "$D/wt" rev-parse HEAD)
is "record exits 0" "0" "$(run "$D" --record-dogfood "$D/wt" "$D/ev")"
is "lift exits 0" "0" "$(run "$D" --lift-hold "$D/wt")"
is "  HOLD is gone from HEAD" "1" "$(git -C "$D/wt" cat-file -e HEAD:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"
has "  the lift commit carries the receipt trailer" "$(git -C "$D/wt" log -1 --format=%B)" "Rtc-Dogfood-Receipt: $HEAD_BEFORE"
is "  a following full-ship exits 0" "0" "$(ship "$D" 0.2.0 'second')"

echo "== a hand-removed HOLD with a trailer but the WRONG parent is refused (M2 F4) =="
D="$TMP/l10"; rehearse "$D"; run "$D" --set-hold "$D/wt" 'waiting' >/dev/null
( cd "$D/wt" && git rm -q .rtc/HOLD \
    && git commit -qm 'remove hold by hand' -m "Rtc-Dogfood-Receipt: 0000000000000000000000000000000000000000" )
is "full-ship exits 1" "1" "$(ship "$D" 0.2.0 'second')"
has "  the refusal names the hand removal" "$(cat "$D/out")" "removed by hand"

echo "== record-dogfood on a dirty worktree: exit 1, no receipt (M2 F4) =="
D="$TMP/l11"; rehearse "$D"
printf 'uncommitted\n' >> "$D/wt/CHANGELOG.md"
printf 'notes\n' > "$D/ev"
is "exit 1" "1" "$(run "$D" --record-dogfood "$D/wt" "$D/ev")"
is "  no receipt written" "1" "$([ -f "$(receipt_of "$D" feat/ship)" ] && echo 0 || echo 1)"

echo "== set-hold with a diverged origin/<br>: exit 1, never forced (M2 F4) =="
D="$TMP/l12"; rehearse "$D"
( cd "$D/main" && git checkout -q -b tmpdiv && echo div >> CHANGELOG.md \
    && git commit -qam div && git push -q origin tmpdiv:feat/ship \
    && git checkout -q main && git branch -qD tmpdiv )
DIVERGED=$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)
is "exit 1" "1" "$(run "$D" --set-hold "$D/wt" 'waiting')"
is "  origin/feat/ship sha unchanged (nothing forced)" "$DIVERGED" "$(git -C "$D/origin.git" rev-parse refs/heads/feat/ship)"
is "  the hold IS committed locally" "0" "$(git -C "$D/wt" cat-file -e HEAD:.rtc/HOLD 2>/dev/null && echo 0 || echo 1)"

echo "== a hand-removed HOLD (no trailer) is refused at the merge =="
D="$TMP/l9"; rehearse "$D"; run "$D" --set-hold "$D/wt" 'waiting' >/dev/null
( cd "$D/wt" && git rm -q .rtc/HOLD && git commit -qm 'remove hold by hand' )
MAIN_BEFORE=$(git -C "$D/origin.git" rev-parse refs/heads/main)
is "full-ship exits 1" "1" "$(ship "$D" 0.2.0 'second')"
has "  the refusal names the hand removal" "$(cat "$D/out")" "removed by hand"
is "  the default branch is unchanged" "$MAIN_BEFORE" "$(git -C "$D/origin.git" rev-parse refs/heads/main)"

summary
