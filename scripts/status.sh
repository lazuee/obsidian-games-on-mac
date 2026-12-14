#!/bin/bash
# Read-only. Keep the key=value contract of build.sh status.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select status "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
if [ "$OG_RUNTIME" = arm64 ]; then exec /bin/bash "$HERE/arm64-status.sh"; fi
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"
. "$HERE/configure.sh"

bad=$(unpatched_files)
settings=$(unconfigured_settings)
engine=missing patched=missing patches=engine game=missing ready=no
if engine_current && prefix_is_x86_64; then
  if [ -z "$bad" ]; then
    engine=ok patched=ok
    if [ -z "$settings" ]; then patches=ok; else patches=update; fi
  elif engine_stock_ok "$OG_ENGINE"; then
    patches=update
  fi
fi
game_ready && game=ok
if [ "$engine" = ok ] && [ "$game" = ok ]; then ready=yes; fi

echo "runtime=intel"
echo "engine_title=$ENGINE_TITLE"
echo "engine_name=$ENGINE_NAME"
echo "engine=$engine"
echo "patched=$patched"
echo "patches=$patches"
while IFS= read -r file; do
  [ -n "$file" ] || continue
  file=${file#"$OG_RESOURCES/"}
  echo "unpatched_file=${file#"$OG_ROOT/"}"
done <<<"$bad"
while IFS= read -r setting; do
  [ -z "$setting" ] || echo "unpatched_file=$setting"
done <<<"$settings"
echo "game=$game"
echo "ready=$ready"
