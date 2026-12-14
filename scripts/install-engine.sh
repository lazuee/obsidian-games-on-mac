#!/bin/bash
# Install a verified, fully patched engine; then initialize or update the prefix.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select engine "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
if [ "$OG_RUNTIME" = arm64 ]; then exec /bin/bash "$HERE/arm64-install-engine.sh"; fi
. "$HERE/lib-download.sh"
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"
. "$HERE/configure.sh"

# Older installs wrote a renderer to system32, and wineboot also copied its
# bridge there. Restore only our overrides from the freshly unpacked engine;
# leave user DLLs and any non-stock backup alone. Safe to retry after a stop.
restore_wine_stubs() {
  local row name first second file original hash
  for row in "${LEGACY_RENDERER_DLLS[@]}"; do
    IFS='|' read -r name first second <<<"$row"
    file="$OG_PREFIX/drive_c/windows/system32/$name"
    original="$OG_ENGINE/lib/wine/x86_64-windows/$name"
    [ -f "$file" ] && [ ! -L "$file" ] || continue
    hash=$(sha256 "$file")
    if [ "$hash" = "$first" ] || [ "$hash" = "$second" ]; then
      copy_atomic "$original" "$file" 644 || die "Could not restore Wine's $name."
    fi
    if [ "$name" = d3d9.dll ] && [ ! -L "$file.stock" ] && [ -f "$file.stock" ] &&
       cmp -s "$original" "$file" && cmp -s "$original" "$file.stock"; then
      rm -f "$file.stock"
    fi
  done
}

install_engine() {
  if engine_current && engine_stock_ok "$OG_ENGINE"; then
    say "Wine engine $ENGINE_TITLE ($ENGINE_NAME) is already in place"
    update_engine_files
    return
  fi
  fetch_engine "$ENGINE_URL" "$ENGINE_SHA256" "$ENGINE_SIZE" "Wine engine" "$ENGINE_API_URL"
  step "Unpacking the Wine engine ($ENGINE_TITLE)"
  stage_dir "$OG_ENGINE"
  run tar -xJf "$FETCHED" -C "$STAGE_DIR" --strip-components 1 wine
  # The SDK is not needed to run the game.
  rm -rf "$STAGE_DIR/include" "$STAGE_DIR/lib/wine/tests" "$STAGE_DIR/share/man"
  step "Installing the patched Wine files and mtld3d $MTLD3D_VERSION"
  publish_engine
  if [ -d "$OG_PREFIX/drive_c" ]; then restore_wine_stubs; fi
  remove_legacy_renderer_config
}

create_prefix() {
  write_bottle_plist
  if [ ! -d "$OG_PREFIX/drive_c" ]; then
    step "Creating the Wine prefix (a minute)"
    stage_dir "$OG_PREFIX"
    OG_PREFIX="$STAGE_DIR" WINEARCH=win64 engine_wine wineboot --init ||
      { OG_PREFIX="$STAGE_DIR" flush_registry; die "Could not create the Wine prefix. See $OG_LOGFILE."; }
    OG_PREFIX="$STAGE_DIR" flush_registry
    OG_PREFIX="$STAGE_DIR" prefix_is_x86_64 || die "Wine did not create an x86_64 prefix."
    publish_dir "$STAGE_DIR" "$OG_PREFIX"
  else
    # Existing prefixes contain the user's game. Wine updates them in place;
    # never remove or replace the prefix when the update fails.
    step "Bringing the Wine prefix up to the engine"
    engine_wine wineboot -u || { flush_registry; die "Could not update the Wine prefix. See $OG_LOGFILE."; }
    flush_registry
  fi
}

begin_install engine
phase "Engine"
step "Checking this Mac"
preflight "$ENGINE_SPACE_KB"
recover_and_check_bottle
prepare_prebuilt
install_engine
create_prefix
write_support_files
# Don't mark a new layout current until prefix migration and wineboot succeed.
# Sync clones an existing engine, including this marker, and never downloads.
write_atomic "$OG_ENGINE/.eng-source" 644 echo "$ENGINE_SHA256:$ENGINE_LAYOUT"
step "Checking the Wine engine and prefix"
engine_ready || die "The engine or prefix did not pass verification. See $OG_LOGFILE."
# The stand-in bundles have hard links to the old loader.
if [ -d "$OG_GAME_APP" ] || [ -f "$OG_READY" ]; then
  make_game_apps
  configure_settings
fi
say "The engine is installed."
echo "@done"
