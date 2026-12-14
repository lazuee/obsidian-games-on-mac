#!/bin/bash
# Sync an installed bottle without downloading anything or reinstalling the game.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select patches "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"
. "$HERE/configure.sh"

begin_install patches
phase "Update patches"
step "Checking this Mac"
preflight "$PATCH_SPACE_KB"
step "Checking the app's prebuilt files"
prepare_prebuilt
recover_and_check_bottle
if ! engine_current || [ ! -d "$OG_PREFIX/drive_c/windows/system32" ] || ! engine_stock_ok "$OG_ENGINE"; then
  die "The engine is missing or its original files do not match. Choose Install Engine."
fi
step "Patching the Wine engine"
update_engine_files
if game_ready || [ -d "$OG_GAME_APP" ]; then
  step "Making the game's apps"
  make_game_apps
fi
step "Configuring the bottle"
configure_settings
step "Checking the engine and the prefix again"
engine_ready || die "The patches did not take. See $OG_LOGFILE."
write_atomic "$OG_PATCH_VERSION" 644 echo "$APP_VERSION"
[ ! -f "$OG_READY" ] || write_atomic "$OG_READY" 644 echo "$APP_VERSION"
say "The engine is patched and the bottle is configured."
echo "@done The engine is patched."
