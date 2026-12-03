#!/usr/bin/env bash
# scripts/vendor-watch-until.sh — vendor free-agents' bin/watch-until into this repo's bin/,
# byte-identical, with bin/watch-until.provenance recording source URL + commit + sha256.
# A dirty source file is refused: vendoring it would pin an unreviewed state.
# Fixes to watch-until go to free-agents first (it owns the tests), then re-run this script.
#
# Usage: vendor-watch-until.sh <free-agents-checkout-dir> [--help]
# Env: none.
set -euo pipefail
usage() { awk 'NR==1 {next} !/^#/ {exit} {sub(/^# ?/, ""); print}' "$0"; }
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") usage >&2; exit 2 ;;
  -*) echo "vendor-watch-until.sh: unrecognised option $1" >&2; usage >&2; exit 2 ;;
esac
SRC_DIR=$1
[ -d "$SRC_DIR" ] || { echo "✖ not a directory: $SRC_DIR" >&2; exit 2; }
git -C "$SRC_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "✖ not a git checkout: $SRC_DIR" >&2; exit 2; }
SRC="$SRC_DIR/bin/watch-until"
[ -f "$SRC" ] || { echo "✖ no bin/watch-until in $SRC_DIR" >&2; exit 2; }
if [ -n "$(git -C "$SRC_DIR" status --porcelain -- bin/watch-until)" ]; then
  echo "✖ $SRC is dirty in $SRC_DIR — commit or revert there first" >&2
  exit 2
fi
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DST="$HERE/../bin/watch-until"
cp "$SRC" "$DST"
chmod +x "$DST"
commit=$(git -C "$SRC_DIR" rev-parse HEAD)
sha=$(shasum -a 256 "$DST" | cut -d' ' -f1)
{
  echo "source: https://github.com/haiggoh/free-agents bin/watch-until"
  echo "commit: $commit"
  echo "sha256: $sha"
} > "$HERE/../bin/watch-until.provenance"
printf '✓ vendored bin/watch-until @ %s (sha256 %s)\n' "${commit:0:10}" "$sha"
