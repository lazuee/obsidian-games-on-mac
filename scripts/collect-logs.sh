#!/bin/bash
# Collect Logs: one zip on the Desktop with what is needed to see what went wrong.
# Nothing in it is secret (no account data); look inside before sending if in doubt.
set -uo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select collect-logs "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
stamp=$(date +%Y-%m-%d-%H%M%S)
OUT="$HOME/Desktop/$APP_NAME Logs $stamp.zip"
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
d="$tmp/$APP_NAME Logs $stamp"
mkdir -p "$d/our-files" "$d/crash-reports"

echo "@phase Collecting"
echo "@step Copying logs"
# the Wine log can be huge: its last 20 MB are enough
for f in "$OG_LOGS"/*; do
  [ -f "$f" ] && tail -c 20000000 "$f" >"$d/${f##*/}"
done
for f in "$OG_CONFIG" "$OG_READY"; do
  [ -f "$f" ] && cp "$f" "$d/our-files/"
done

echo "@step Describing the system"
{
  echo "== macOS";  sw_vers; uname -m
  echo "== Rosetta"; /usr/bin/arch -x86_64 /usr/bin/true 2>&1 && echo installed
  echo "== status"; /bin/bash "$OG_SCRIPTS/build.sh" status 2>&1
  echo "== engine";  cat "$OG_ENGINE/.eng-source" 2>&1
  echo "== game";    ls -l "$OG_GAME_DIR/Launcher/$LAUNCHER_NAME" 2>&1
  echo "== mtld3d in the engine"; ls -l "$OG_ENGINE/lib/wine/d3d9/mtld3d"/*/ 2>&1
  echo "== prebuilt"; cat "$OG_PREBUILT/"*/VERSION 2>&1
  echo "== processes"; ps -axo pid,etime,command | grep -Ei 'wine|ros64|obs_launcher' | grep -v grep
} >"$d/system.txt" 2>&1

echo "@step Looking for crash reports"
find "$OG_REPORTS" -maxdepth 1 -type f -mtime -14 \
  \( -iname '*wine*' -o -iname '*ros64*' -o -iname '*obs_launcher*' -o -iname '*obsidian*' \) \
  -exec cp {} "$d/crash-reports/" \; 2>/dev/null

echo "@step Zipping"
zip=$(mktemp "$OUT.new.XXXXXXXX") || exit 1
trap 'rm -rf "$tmp"; rm -f "$zip"' EXIT
ditto -c -k --keepParent "$d" "$zip" && mv -f "$zip" "$OUT" ||
  { echo "@error Could not write $OUT"; exit 1; }
open -R "$OUT" 2>/dev/null || true
echo "@done $OUT"
