#!/bin/bash
# Builds "Obsidian Games.app" ($OG_BUILD/Obsidian Games.app): the window (app/) with the bottle scripts,
# their pins and the prebuilt files. No Wine and no game files in it: the engine and the game are
# installed on the user's Mac on first open.
#
#   scripts/make-app.sh [--install]     --install copies it to /Applications
set -euo pipefail
. "$(dirname "$0")/runtime.sh"
runtime_select make-app "$@"
set -- ${RUNTIME_ARGS[@]+"${RUNTIME_ARGS[@]}"}
. "$(dirname "$0")/lib.sh"
. "$HERE/lib-patches.sh"
install=0
if [ "${1:-}" = --install ]; then install=1; shift; fi
require_no_args "$@"
cd "$OG_ROOT"
# full Xcode when it is there (actool, for the Assets.car icons); else the Command Line Tools, which
# compile the window but have no actool, so the icons are made as plain .icns (see compile_icon)
if [ -z "${DEVELOPER_DIR:-}" ]; then
  if [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    DEVELOPER_DIR=$(xcode-select -p 2>/dev/null) || DEVELOPER_DIR=/Library/Developer/CommandLineTools
    export DEVELOPER_DIR
  fi
fi

die() { echo "make-app.sh: $*" >&2; exit 1; }
[ -d "$OG_PATCHES" ] || die "No patch source directory at $OG_PATCHES."
acquire_lock "$OG_APP.lock" || die "Another app build is running."
prepare_prebuilt
stage_dir "$OG_APP"
APP=$STAGE_DIR
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/scripts"

echo "==> compiling the window"
xcrun swiftc -O -parse-as-library -swift-version 5 -target "arm64-apple-macos$MACOS_MIN" \
  app/*.swift -o "$APP/Contents/MacOS/$APP_EXECUTABLE"

# icns_from_png <source .icon> <out dir> <name>: without actool, a plain <name>.icns of the .icon
# drawn full bleed by icon-compose.swift (its fill and its image at the .icon's scale), so macOS
# masks it to the icon shape as it does ROS Origin's instead of putting it on a grey plate (sips
# and iconutil ship with macOS). No Assets.car: the app and build.sh copy it only when it is
# there, and CFBundleIconFile names the .icns either way.
ICON_COMPOSE="$OG_ICON_WORK/icon-compose"
icns_from_png() {
  local png="$2/$3-1024.png" set="$2/$3.iconset" s
  if [ ! -x "$ICON_COMPOSE" ] || [ scripts/icon-compose.swift -nt "$ICON_COMPOSE" ]; then
    mkdir -p "${ICON_COMPOSE%/*}"
    xcrun swiftc -O -target "arm64-apple-macos$MACOS_MIN" scripts/icon-compose.swift -o "$ICON_COMPOSE" ||
      die "could not compile icon-compose.swift"
  fi
  "$ICON_COMPOSE" "$1" "$png" || die "could not draw the $3 icon from $1"
  mkdir -p "$set"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$png" --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) "$png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o "$2/$3.icns" || die "iconutil could not make $3.icns"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict><key>CFBundleIconFile</key><string>%s</string></dict></plist>\n' "$3" >"$2/partial.plist"
}

compile_icon() { # <source .icon> <dest dir> <name>
  local out="$OG_ICON_WORK/$3"
  rm -rf "$out"; mkdir -p "$out"; cp -R "$1" "$out/$3.icon"
  if ! xcrun --find actool >/dev/null 2>&1; then
    echo "    (no actool: Xcode is not installed; making a plain $3.icns, no Assets.car)"
    icns_from_png "$1" "$out" "$3"
    mkdir -p "$2"; cp "$out/$3.icns" "$out/partial.plist" "$2/"
    return
  fi
  # actool leaves its ibtoold helper running for a while: close the lock's descriptor for it,
  # or the helper keeps the build lock and the next build refuses to start
  xcrun actool "$out/$3.icon" --compile "$out" --platform macosx --minimum-deployment-target "$MACOS_MIN" \
    --app-icon "$3" --output-partial-info-plist "$out/partial.plist" >"$out/actool.log" 2>&1 9>&- 8>&- 7>&- ||
    { cat "$out/actool.log" >&2; die "icon compilation failed"; }
  [ -f "$out/Assets.car" ] && [ -f "$out/$3.icns" ] || die "actool made no $3 icon"
  mkdir -p "$2"; cp "$out/Assets.car" "$out/$3.icns" "$out/partial.plist" "$2/"
}

echo "==> icons"
rm -rf "$OG_ICON_WORK/app-out"
compile_icon "$OG_ICONS/obsidian-games.icon" "$OG_ICON_WORK/app-out" obsidian-games
cp "$OG_ICON_WORK/app-out/obsidian-games.icns" "$APP/Contents/Resources/"
[ ! -f "$OG_ICON_WORK/app-out/Assets.car" ] || cp "$OG_ICON_WORK/app-out/Assets.car" "$APP/Contents/Resources/"
# ROS Origin.app and AlphaGuard.app (made on the user's Mac by build.sh) take their icons from
# here; the launcher's app takes obsidian-games.icns, as bottle.app does
compile_icon "$OG_ICONS/ros.icon" "$APP/Contents/Resources/ros" ros
compile_icon "$OG_ICONS/agc.icon" "$APP/Contents/Resources/agc" agc

echo "==> resources"
scripts="$APP/Contents/Resources/scripts"
for f in "${APP_LIBRARIES[@]}"; do install -m 644 "$HERE/$f" "$scripts/"; done
# The generated bundles must match the installer, even when Finder starts it
# outside the build environment or the calling shell sets its own VERSION.
printf '\nAPP_VERSION=%q\nAPP_BUILD=%q\n' "$APP_VERSION" "$APP_BUILD" >>"$scripts/config.sh"
for f in "${APP_COMMANDS[@]}"; do install -m 755 "$HERE/$f" "$scripts/"; done
for component in "${WINE_COMPONENTS[@]}"; do install -m 755 "$HERE/build-$component.sh" "$scripts/"; done

mkdir -p "$APP/Contents/Resources/prebuilt"
for component in "${PREBUILT_COMPONENTS[@]}"; do
  rsync -a --exclude .DS_Store "$OG_PREBUILT/$component" "$APP/Contents/Resources/prebuilt/"
done
verify_prebuilt "$APP/Contents/Resources/prebuilt"

cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$APP_EXECUTABLE</string>
<key>CFBundleIdentifier</key><string>$APP_ID</string>
<key>CFBundleName</key><string>$APP_NAME</string>
<key>CFBundleDisplayName</key><string>$APP_NAME</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSArchitecturePriority</key><array><string>arm64</string></array>
<key>LSMinimumSystemVersion</key><string>$MACOS_MIN</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Unofficial. Not made, endorsed or supported by Obsidian Games.</string>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Merge '$OG_ICON_WORK/app-out/partial.plist'" "$APP/Contents/Info.plist"
plist_metadata set "$OG_APP/Contents/Info.plist" "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"
printf 'APPL????' >"$APP/Contents/PkgInfo"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
codesign --verify --deep "$APP"
publish_dir "$APP" "$OG_APP" || die "Could not publish $OG_APP"

if [ "$install" = 1 ]; then
  stage_dir "$OG_APP_INSTALL"
  cp -cpR "$OG_APP/." "$STAGE_DIR/"
  codesign --verify --deep "$STAGE_DIR"
  publish_dir "$STAGE_DIR" "$OG_APP_INSTALL" || die "Could not install $OG_APP_INSTALL"
  echo "==> installed to $OG_APP_INSTALL"
else
  echo "==> done: $OG_APP"
fi
