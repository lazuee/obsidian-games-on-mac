#!/bin/bash
# Remove only this installation. Never move account data out of support and back.
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select uninstall "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
require_no_args "$@"
. "$HERE/lib-wine.sh"

begin_install uninstall
phase "Removing"
if [ -e "$OG_BOTTLE" ] && [ "$OG_BOTTLE" != "$OG_SUPPORT/bottle.app" ]; then
  id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OG_BOTTLE/Contents/Info.plist" 2>/dev/null || true)
  [ "$id" = "$BOTTLE_ID" ] || die "Refusing to remove an unrecognized bottle: $OG_BOTTLE"
fi
if [ -x "$OG_ENGINE/bin/wineserver" ]; then flush_registry; fi
# A first launch may not have migrated this profile yet.
if [ -d "$OG_WIN_DATA" ] && [ ! -L "$OG_WIN_DATA" ]; then migrate_launcher_data; fi
step "Removing the bottle (engine, prefix and the game's files)"
remove_legacy_renderer_config
run rm -f "$OG_READY" "$OG_CONFIG"
run rm -rf "$OG_BOTTLE"
rmdir "$OG_SUPPORT" 2>/dev/null || true
say "Removed. The downloads in $OG_CACHE and launcher data in $OG_MAC_DATA are kept."
echo "@done"
