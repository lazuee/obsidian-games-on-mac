#!/bin/bash
# Shared by the installer and status. Run directly to reapply bottle settings.
# a row is ok when its value is what the row says: a Plist's string, or a value in user.reg
wanted_setting() {
  local kind=$1 where=$2 key=$3 want=$4 have icon=
  if [ "$kind" = am ]; then
    [ -f "$where" ] || return 1
    have=$(/usr/libexec/PlistBuddy -c "Print :$key" "$where" 2>/dev/null)
    [ "$have" = "$want" ] || return 1
    icon="${5##*/}"; icon="${icon%.icns}"
    [ -z "$5" ] || {
      [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$where" 2>/dev/null)" = "$icon" ] &&
      [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$where" 2>/dev/null)" = "$icon" ]
    }
  else
    # user.reg spells the separators doubled (regedit's escaping), the table singly
    [ "$(reg_value "${where//\\/\\\\}" "$key")" = "$want" ]
  fi
}

unconfigured_settings() {
  local row kind report where what key want icon
  for row in "${SETTINGS[@]}"; do
    IFS='|' read -r kind report where what key want icon <<<"$row"
    [ "$report" = y ] || continue
    wanted_setting "$kind" "$where" "$key" "$want" "$icon" || echo "$what: ${where#"$OG_SUPPORT/"} $key"
    if [ "$kind" = am ] && [ -f "$where" ]; then
      plist_metadata check "$where" || :
    fi
  done
}

# With just a destination, read a fresh bottle plist from stdin. Otherwise
# repair a setting in a copy. Never expose a half-configured plist.
put_plist() (
  local dest=$1 tmp icon
  mkdir -p "$(dirname "$dest")"
  tmp=$(mktemp "$dest.new.XXXXXXXX")
  trap 'rm -f "$tmp"' EXIT
  if [ "$#" = 1 ]; then
    cat >"$tmp"
  else
    if [ -f "$dest" ]; then cp "$dest" "$tmp"; else plutil -create xml1 "$tmp"; fi
    plutil -replace "$2" -string "$3" "$tmp"
    icon=${4##*/}
    if [ -n "$icon" ]; then
      plutil -replace CFBundleIconName -string "${icon%.icns}" "$tmp"
      plutil -replace CFBundleIconFile -string "${icon%.icns}" "$tmp"
    fi
  fi
  plist_metadata set "$dest" "$tmp"
  plutil -lint -s "$tmp"
  chmod 644 "$tmp"
  mv -f "$tmp" "$dest"
)

configure_settings() {
  local row kind report where what key want icon wrote_reg=0 bad
  for row in "${SETTINGS[@]}"; do
    IFS='|' read -r kind report where what key want icon <<<"$row"
    if wanted_setting "$kind" "$where" "$key" "$want" "$icon"; then
      if [ "$kind" != am ] || plist_metadata check "$where" >/dev/null; then continue; fi
    fi
    log "set $what"
    if [ "$kind" = am ]; then
      # Standalone configure can encounter a signed app from a previous install.
      # Changing its plist in place would invalidate the signature.
      if [ "$where" != "$OG_BOTTLE/Contents/Info.plist" ] && [ -x "${where%/*}/MacOS/run" ]; then
        make_game_apps "$where"
      else
        put_plist "$where" "$key" "$want" "$icon"
      fi
    else
      if ! engine_wine reg add "HKCU\\$where" /v "$key" /t REG_SZ /d "$want" /f; then
        flush_registry
        die "Could not configure $what. See $OG_LOGFILE."
      fi
      wrote_reg=1
    fi
  done
  [ "$wrote_reg" = 0 ] || flush_registry
  bad=$(unconfigured_settings)
  [ -z "$bad" ] || die "Settings did not take: ${bad//$'\n'/, }."
}

# write_bottle_plist: bottle.app's Info.plist, fresh, and its icon (winemac gives the Dock what this
# bundle names, patches/001). Whatever it held is replaced: an older app left "bottle"
# in it and never rewrote it, so it is stale by definition; the settings table adds the name and
# the icon keys again.
write_bottle_plist() {
  mkdir -p "$OG_BOTTLE/Contents/MacOS" "$OG_RESOURCES"
  put_plist "$OG_BOTTLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>bottle</string><key>CFBundleIdentifier</key><string>$BOTTLE_ID</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSArchitecturePriority</key><array><string>arm64</string></array><key>LSMinimumSystemVersion</key><string>$MACOS_MIN</string>
<key>CFBundleName</key><string>$APP_NAME</string><key>CFBundleDisplayName</key><string>$APP_NAME</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
  # An app bundle without its executable is shown with a "prohibited" badge, icon and all. Nothing
  # runs this one: the processes are Obsidian Games.app's and ROS Origin.app's.
  write_atomic "$OG_BOTTLE/Contents/MacOS/bottle" 755 printf '#!/bin/bash\nexit 0\n'
  # the icon is Obsidian Games.app's own (its Resources; not there when this runs from the repository)
  # (Assets.car only from an Xcode build; a Command Line Tools build has the .icns alone)
  if [ -f "$OG_ROOT/obsidian-games.icns" ]; then
    copy_atomic "$OG_ROOT/obsidian-games.icns" "$OG_RESOURCES/obsidian-games.icns" 644
    [ ! -f "$OG_ROOT/Assets.car" ] || copy_atomic "$OG_ROOT/Assets.car" "$OG_RESOURCES/Assets.car" 644
  fi
  touch "$OG_BOTTLE"
}

# make_exe_app <app> <exe> <name> <bundle id> <icon dir> <icon>: an app next to the prefix that
# names and icons the process of one exe. ntdll (patches/002) starts <exe> through the loader in
# its Contents/MacOS, so macOS names the process and gives it the icon of this app (and patch 001
# puts the same icon on the Dock). The loader is a hard link to the engine's (same volume), with an
# ntdll.so link beside it. The icon is the one Obsidian Games.app ships (its Resources/<icon dir>;
# compiled, so not in a checkout; the app's sync puts it in then).
make_exe_app() {
  local dest=$1 app exe=$2 name=$3 id=$4 icon_dir=$5 icon=$6 f
  [ -x "$OG_ENGINE/lib/wine/x86_64-unix/wine" ] || die "The Wine loader is missing."
  stage_dir "$dest"
  app=$STAGE_DIR
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>run</string><key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>$name</string><key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSArchitecturePriority</key><array><string>arm64</string></array>
<key>LSMinimumSystemVersion</key><string>$MACOS_MIN</string>
<key>CFBundleIconName</key><string>$icon</string><key>CFBundleIconFile</key><string>$icon</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by Obsidian Games.</string>
</dict></plist>
PLIST
  plist_metadata set "$dest/Contents/Info.plist" "$app/Contents/Info.plist"
  printf 'APPL????' >"$app/Contents/PkgInfo"
  # the bundle's executable hands over to launch.sh with exec (Obsidian Games.app starts the
  # launcher through it), so it stays the process
  # An ARM64 bundle's shim keeps its runtime, so launch.sh does not fall back to the Intel one.
  local runtime_flag=
  [ "$OG_RUNTIME" = intel ] || runtime_flag=' --arm64'
  cat >"$app/Contents/MacOS/run" <<RUN
#!/bin/bash
# MacOS -> three levels up is the bottle's Resources, where the scripts are
exec "\$(cd "\$(dirname "\$0")/../../.." && pwd)/scripts/launch.sh"$runtime_flag "\$@"
RUN
  chmod 755 "$app/Contents/MacOS/run"
  # A checkout has no compiled icons. Keep the existing ones on a plist repair.
  local assets="$OG_ROOT/$icon_dir"
  if [ ! -f "$assets/$icon.icns" ]; then assets="$dest/Contents/Resources"; fi
  for f in Assets.car "$icon.icns"; do
    if [ -f "$assets/$f" ]; then cp "$assets/$f" "$app/Contents/Resources/"; fi
  done
  xattr -cr "$app" 2>/dev/null || true  # only our files, before linking the prefix
  ln -s "$OG_PREFIX" "$app/Contents/Resources/prefix"
  ln -s "$OG_ENGINE" "$app/Contents/Resources/wine"
  ln -fn "$OG_ENGINE/lib/wine/x86_64-unix/wine" "$app/Contents/MacOS/$exe"
  ln -s "$OG_ENGINE/lib/wine/x86_64-unix/ntdll.so" "$app/Contents/MacOS/ntdll.so"
  codesign --force --sign - "$app" >/dev/null 2>&1 || true
  plutil -lint -s "$app/Contents/Info.plist"
  publish_dir "$app" "$dest"
}

make_game_apps() { # [only the app owning this Info.plist]
  local row app exe name id folder icon old=$OG_LEGACY_LAUNCHER_APP
  for row in "${EXE_APPS[@]}"; do
    IFS='|' read -r app exe name id folder icon <<<"$row"
    [ -z "${1:-}" ] || [ "$1" = "$app/Contents/Info.plist" ] || continue
    make_exe_app "$app" "$exe" "$name" "$id" "$folder" "$icon"
    # Wine scans all sibling .apps for the loader. Retire only our old default
    # bundle, and only once the new one has been published successfully.
    if [ "$exe" = "$LAUNCHER_NAME" ] && [ "$app" = "$DEFAULT_LAUNCHER_APP" ] &&
       [ ! -L "$old" ] && [ -x "$old/Contents/MacOS/$exe" ] &&
       [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$old/Contents/Info.plist" 2>/dev/null)" = "$id" ]; then
      rm -rf "$old"
    fi
  done
}

write_support_files() {
  [ -f "$OG_CONFIG" ] || write_atomic "$OG_CONFIG" 644 cat <<CONF
# $APP_NAME on Mac: settings. Edit, then quit and open the app again.
WINEMSYNC=$DEFAULT_WINEMSYNC
# Wine's log channels (-all = quiet)
WINEDEBUG=$DEFAULT_WINEDEBUG
# The game's frame cap (frames per second; 0 for none)
MAX_FPS=$DEFAULT_MAX_FPS
# 1 enables HDR boost; 0 keeps the game SDR.
GAME_HDR=$DEFAULT_GAME_HDR
CONF
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  . "$(dirname "$0")/runtime.sh"
  runtime_select configure "$@"
  set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
  . "$(dirname "$0")/lib.sh"
  require_no_args "$@"
  . "$HERE/lib-wine.sh"
  . "$HERE/lib-patches.sh"
  begin_install configure
  [ -f "$OG_PREFIX/user.reg" ] || die "Install the Wine engine first."
  require_x86_64_prefix
  wine_running && die "Quit the launcher and game before configuring the bottle."
  write_support_files
  configure_settings
  echo "@done"
fi
