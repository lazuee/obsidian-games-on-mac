#!/bin/bash
# Offline integration checks. Never inherit a real bottle or build directory.
set -euo pipefail
trap 'printf "  FAIL line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
unset "${!OG_@}" VERSION BUILD_NUMBER WINE_SRC_CACHE WINEPREFIX WINE_MAC_QUIT_SERVER WINE_MAC_LAUNCHER_PID
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P)
export HOME="$T/home" OG_SUPPORT="$T/support space" OG_LOGS="$T/logs" OG_CACHE="$T/cache space"
repo="$T/checkout with spaces"
mkdir -p "$HOME" "$repo"
cp -cR "$ROOT/scripts" "$ROOT/patches" "$ROOT/prebuilt" "$repo/"
cd "$T"
. "$repo/scripts/lib.sh"
. "$HERE/lib-download.sh"
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"
. "$HERE/configure.sh"

ok() { printf '  ok   %s\n' "$*"; }
fail() { printf '  FAIL %s\n' "$*" >&2; exit 1; }
reject() { if ( "$@" ) >"$T/error" 2>&1; then fail "unexpected success: $*"; fi; }
build() { /bin/bash "$HERE/build.sh" "$@"; }
bad_args() {
  local rc=0
  "$@" </dev/null >"$T/out" 2>"$T/error" || rc=$?
  [ "$rc" = 2 ] && [ ! -s "$T/out" ] && [ -s "$T/error" ] || fail "expected usage error: $*"
}
unsupported_runtime() {
  bad_args "$@"
  grep -Fq -- '--arm64 is not available for' "$T/error" || fail "missing unsupported-runtime diagnostic: $*"
}

for f in "$HERE"/*.sh; do /bin/bash -n "$f"; done
for f in "${APP_COMMANDS[@]}"; do [ -x "$HERE/$f" ] || fail "missing executable $f"; done
for f in "${APP_LIBRARIES[@]}"; do [ -f "$HERE/$f" ] || fail "missing library $f"; done
[ "$OG_ROOT" = "$repo" ] && [ "$OG_PREFIX" = "$OG_SUPPORT/bottle.app/Contents/Resources/prefix" ] || fail paths
[ "$OG_LAUNCHER_APP" = "$OG_RESOURCES/Obsidian Games.app" ] || fail 'launcher bundle name'
build >"$T/status"
grep -qx 'patches=engine' "$T/status"
[ ! -e "$OG_SUPPORT" ] && [ ! -e "$OG_LOGS" ] || fail 'status must be read-only'
mkdir -p "$HOME/Downloads"
touch "$HOME/Downloads/ROSOrigin-Full-Setup 1.exe"
[ "$(build find-download)" = "$HOME/Downloads/ROSOrigin-Full-Setup 1.exe" ] || fail find-download
ok 'Bash syntax, flat package inventory, paths with spaces and read-only status'

grep -qxF "engine_name=$ENGINE_NAME" "$T/status"
[[ $ENGINE_URL == *-macos-x86_64.tar.xz ]] || fail 'wrong default engine'
build --arm64 status >"$T/status-arm64"
grep -qx 'runtime=arm64' "$T/status-arm64" && grep -qx 'launch=blocked' "$T/status-arm64" || fail 'ARM64 status'
build status --arm64 >"$T/status-arm64"
grep -qx 'launch=blocked' "$T/status-arm64" || fail 'ARM64 flag position'
[ ! -e "$OG_SUPPORT" ] && [ ! -e "$OG_CACHE" ] && [ ! -e "$OG_LOGS" ] || fail 'ARM64 status changed state'
reject "$HERE/launch.sh" --arm64
grep -q 'nothing was started' "$T/error" || fail 'ARM64 launch gate'
[ ! -e "$OG_BOTTLE" ] && [ ! -e "$OG_LOCK" ] && [ ! -e "$OG_LOGFILE" ] || fail 'ARM64 request touched the Intel bottle'
ok 'Intel status unchanged; ARM64 status is read-only and its launch refuses before Wine'

python3 -B -m unittest discover -s "$ROOT/runtime/arm64" -p 'test_*.py'
[ ! -e "$OG_BOTTLE" ] && [ ! -e "$OG_CACHE" ] && [ ! -e "$OG_LOGFILE" ] || fail 'source audit touched app data'
ok 'pinned source, licenses and helper build checks with local fixtures'

check_version_keys() {
  local plist=$1
  [ "$(plutil -extract CFBundleDevelopmentRegion raw -expect string "$plist")" = en ] || fail "region in $plist"
  [ "$(plutil -extract CFBundleShortVersionString raw -expect string "$plist")" = "$APP_VERSION" ] || fail "version in $plist"
  [ "$(plutil -extract CFBundleVersion raw -expect string "$plist")" = "$APP_BUILD" ] || fail "build in $plist"
}
# A packaged config pins both values after the defaults have been sourced.
(
  APP_VERSION=2.4.1 APP_BUILD=37
  plist="$T/installer.plist"
  plutil -create xml1 "$plist"
  plist_metadata set "$OG_APP/Contents/Info.plist" "$plist"
  check_version_keys "$plist"
  [ "$(plutil -extract LSApplicationCategoryType raw -expect string "$plist")" = public.app-category.utilities ] || fail 'installer category'
  [ "$(plutil -extract NSDownloadsFolderUsageDescription raw -expect string "$plist")" = "$DOWNLOADS_USAGE" ] || fail 'Downloads description'
  [ "$(plutil -extract NSDesktopFolderUsageDescription raw -expect string "$plist")" = "$DESKTOP_USAGE" ] || fail 'Desktop description'
  [ "$(plutil -extract NSMicrophoneUsageDescription raw -expect string "$plist")" = "$MIC_USAGE" ] || fail 'installer microphone'
  if plutil -type LSSupportsGameMode "$plist" >/dev/null 2>&1; then fail 'unexpected Game Mode in installer'; fi
)
ok 'installer version, build number, development region and privacy descriptions'

[[ "$WINE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail 'Wine source must be a full commit SHA'
[ "$WINE_SRC_URL" = "https://codeload.github.com/athei/wine/tar.gz/$WINE_COMMIT" ] || fail 'Wine source URL'
verify_prebuilt
WINE_REPO=other/wine reject verify_prebuilt
grep -q 'ntdll is out of date' "$T/error" || fail 'Wine source provenance'
mv "$OG_PATCHES/001-winemac-app-icon.patch" "$T/removed"
reject verify_prebuilt
mv "$T/removed" "$OG_PATCHES/001-winemac-app-icon.patch"
driver="$OG_PREBUILT/winemac/i386-windows/winemac.drv"
mv "$driver" "$T/driver"
reject verify_prebuilt
# The packaged app has no patch sources. A valid library for the wrong CPU
# must still be rejected before it can replace anything in a bottle.
cp "$OG_PREBUILT/winemac/x86_64-windows/winemac.drv" "$driver"
OG_PATCHES="$T/no-patches" reject verify_prebuilt
grep -Fq "i386-windows: $driver" "$T/error"
mv "$T/driver" "$driver"
module="$OG_PREBUILT/ntdll/ntdll.so"
mv "$module" "$T/ntdll.so"
printf 'int fixture;\n' | xcrun clang -arch arm64 -dynamiclib -x c - -o "$module"
OG_PATCHES="$T/no-patches" reject verify_prebuilt
grep -Fq "x86_64-unix: $module" "$T/error"
mv "$T/ntdll.so" "$module"
ok 'packaged Wine libraries match their Unix and Windows target architectures'

# A valid DLL of the right architecture must still match the renderer manifest.
bridge="$OG_PREBUILT/mtld3d/i386-windows/mtld3d.dll"
mv "$bridge" "$T/bridge"
cp "$OG_PREBUILT/mtld3d/i386-windows/d3d9.dll" "$bridge"
OG_PATCHES="$T/no-patches" reject verify_prebuilt
grep -q 'mismatched mtld3d' "$T/error"
mv "$T/bridge" "$bridge"
for component in "${WINE_COMPONENTS[@]}"; do
  # Each entry point must load its own dependencies and fail before any download.
  reject env OG_PATCHES="$T/empty" "$HERE/build-$component.sh"
  grep -Eq 'No patches|Needs the SDK' "$T/error" || fail "startup for $component"
done
ok 'every builder entry point, ordered patch manifests and complete binary inventory'

# A failed producer must not win just because a subsequent command succeeds.
printf good >"$T/seed"
sum=$(sha256 "$T/seed")
url=https://example.invalid/source.tar.gz
(
  curl() { printf corrupt >"$4"; } # curl -fL --progress-bar -o <file> <url>
  if fetch_archive "$url" "$sum" 2>/dev/null; then fail checksum; fi
  [ -z "$FETCHED" ] && [ ! -f "$OG_DOWNLOADS/$sum/source.tar.gz" ] || fail 'bad cache entry'
  fetch_archive "$url" "$sum" "$T/seed"
  printf corrupt >"$FETCHED"
  fetch_archive "$url" "$sum" "$T/seed"
  cmp "$T/seed" "$FETCHED"
)
failed_write() { echo partial; return 1; }
reject write_atomic "$T/seed" 644 failed_write
[ "$(<"$T/seed")" = good ] || fail 'truncated file'
(
  acquire_lock "$OG_LOCK"
  reject build copy-scripts
  grep -q 'busy' "$T/error"
  mkdir "$T/old"
  touch "$T/old/live"
  stage_dir "$T/old"
  touch "$STAGE_DIR/new"
  # Inject failure *after* moving the old tree aside.
  mv() { if [ "$1" = "$STAGE_DIR" ]; then return 1; fi; command mv "$@"; }
  if publish_dir "$STAGE_DIR" "$T/old"; then fail 'expected a failed publication'; fi
  [ -f "$T/old/live" ] || fail 'failed directory replacement did not roll back'
)
mv "$T/old" "$T/old.og-previous"
recover_dir "$T/old"
[ -f "$T/old/live" ] || fail recovery
ok 'bad downloads, corrupt cache repair, contention, failed writes and directory recovery'

# A tiny tarball with fake Wine programs lets us exercise the real CLI, not a
# sed-extracted copy of the installer. Only hardware checks and pins are mocked.
engine="$T/wine"
mkdir -p "$engine/bin" "$engine/lib/wine/x86_64-unix" "$OG_DOWNLOADS"
cat >"$engine/bin/wine" <<'STUB'
#!/bin/bash
set -eu
case "$1" in
  wineboot)
    mkdir -p "$WINEPREFIX/drive_c/windows/system32" "$WINEPREFIX/dosdevices"
    ln -sfn ../drive_c "$WINEPREFIX/dosdevices/c:"
    # Use a real x86_64 PE header for the prefix architecture check.
    cp "$OG_ENGINE/lib/wine/x86_64-windows/advapi32.dll" "$WINEPREFIX/drive_c/windows/system32/kernel32.dll"
    # Like wineboot, leave existing native overrides alone on an update.
    for dll in d3d9.dll winemetal.dll; do
      dest="$WINEPREFIX/drive_c/windows/system32/$dll"
      [ -e "$dest" ] || cp "$OG_ENGINE/lib/wine/x86_64-windows/$dll" "$dest"
    done
    [ -z "${FAIL_BOOT:-}" ] || exit 1
    touch "$WINEPREFIX/user.reg" ;;
  reg)
    [ -z "${FAIL_REG:-}" ] || exit 1
    key=${3#HKCU\\}
    printf '[%s] 1\n"%s"="%s"\n' "${key//\\/\\\\}" "$5" "$9" >>"$WINEPREFIX/user.reg" ;;
  *.exe)
    mkdir -p "$OG_GAME_DIR/RosOrigin/x64" "$OG_GAME_DIR/Launcher Folder" "$WINEPREFIX/drive_c/users/crossover/AppData/Roaming"
    touch "$OG_GAME_DIR/RosOrigin/x64/ros64.exe" "$OG_GAME_DIR/Launcher Folder/obs_launcher.exe"
    # The full client can register the game's uninstaller before the launcher.
    touch "$OG_GAME_DIR/RosOrigin/unins000.exe"
    cat >>"$WINEPREFIX/user.reg" <<'REG'
[Software\\Obsidian Games\\Games\\ros-origin] 1
"InstallPath"="C:\\ObsidianGames\\RosOrigin"
"Version"="1.32"
[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Game] 1
"DisplayIcon"="C:\\ObsidianGames\\RosOrigin\\unins000.exe"
"InstallLocation"="C:\\ObsidianGames\\RosOrigin\\"
[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Launcher] 1
"DisplayIcon"="C:\\ObsidianGames\\Launcher Folder\\obs_launcher.exe,0"
"InstallLocation"="C:\\ObsidianGames\\Launcher Folder"
REG
    ;;
esac
STUB
printf '#!/bin/bash\nexit 0\n' >"$engine/bin/wineserver"
cat >"$engine/lib/wine/x86_64-unix/wine" <<'STUB'
#!/bin/bash
echo "launch $WINE_MAC_APP_BUNDLE $PWD $1"
echo "settings $WINE_MAC_LAUNCHER_CONFIG ${WINE_MAC_CUSTOM_MTLD3D:-0} $WINEMSYNC $WINEDEBUG"
echo "writer $WINE_MAC_MTLD3D_WRITER"
echo "app version $WINE_MAC_LAUNCHER_VERSION"
echo "quit $WINE_MAC_FORCE_QUIT $WINE_MAC_QUIT_SERVER"
STUB
chmod 755 "$engine/bin/"* "$engine/lib/wine/x86_64-unix/wine"
for i in "${!PATCH_FILES[@]}"; do
  IFS='|' read -r src rel kind mode stock <<<"${PATCH_FILES[$i]}"
  file="$engine/lib/wine/$rel"
  mkdir -p "${file%/*}"
  printf 'stock %s' "$rel" >"$file"
  PATCH_FILES[$i]="${PATCH_FILES[$i]%|*}|$(sha256 "$file")"
done
printf stub >"$engine/lib/wine/x86_64-windows/d3d9.dll"
printf placeholder >"$engine/lib/wine/x86_64-windows/winemetal.dll"
printf original >"$engine/lib/wine/x86_64-unix/winemetal.so"
printf override >"$T/override"
printf template >"$T/template"
legacy_sum=$(sha256 "$T/override")
LEGACY_RENDERER_DLLS=("d3d9.dll|$legacy_sum|unused" "winemetal.dll|unused|$legacy_sum")
LEGACY_RENDERER_CONFIG_SHA256=$(sha256 "$T/template")
archive="$OG_DOWNLOADS/${ENGINE_URL##*/}"
tar -cJf "$archive" -C "$T" wine
ENGINE_SHA256=$(sha256 "$archive")
ENGINE_LOADER_SHA256=$(sha256 "$engine/lib/wine/x86_64-unix/wine")
declare -p ENGINE_SHA256 ENGINE_LOADER_SHA256 PATCH_FILES LEGACY_RENDERER_DLLS LEGACY_RENDERER_CONFIG_SHA256 >>"$HERE/config.sh"
cat >>"$HERE/lib-wine.sh" <<'STUB'
preflight() { mkdir -p "$OG_SUPPORT" "$OG_CACHE"; }
wine_running() { return 1; }
STUB
# A fixture mistake must never start a real download.
printf '\ncurl() { return 1; }\n' >>"$HERE/lib-download.sh"
# A killed builder may have renamed a component without publishing its replacement.
mv "$OG_PREBUILT/ntdll" "$OG_PREBUILT/ntdll.og-previous"
build engine >"$T/progress"
grep -qx '@done' "$T/progress"
engine_ready || fail 'fresh engine'
# Like the real loader, the stub is nested code in each signed process app.
codesign --sign - "$OG_ENGINE/lib/wine/x86_64-unix/wine"
sys="$OG_PREFIX/drive_c/windows/system32"
check_stock_renderer() {
  local dll
  for dll in d3d9.dll winemetal.dll; do
    cmp "$engine/lib/wine/x86_64-windows/$dll" "$OG_ENGINE/lib/wine/x86_64-windows/$dll"
    cmp "$engine/lib/wine/x86_64-windows/$dll" "$sys/$dll"
  done
  cmp "$engine/lib/wine/x86_64-unix/winemetal.so" "$OG_ENGINE/lib/wine/x86_64-unix/winemetal.so"
  [ ! -e "$sys/d3d9.dll.stock" ] && [ ! -e "$OG_SUPPORT/dxvk.conf" ] || fail 'obsolete renderer files'
}
check_stock_renderer
[ -n "$(unconfigured_settings)" ] || fail 'expected missing settings'
mkdir "$T/installer"
# The game command must also recover prebuilt inputs before checking the engine.
mv "$OG_PREBUILT/ntdll" "$OG_PREBUILT/ntdll.og-previous"
reject build game installer
[ -f "$OG_PREBUILT/ntdll/ntdll.so" ] || fail 'game did not recover the interrupted build'
grep -Fq "$DOWNLOAD_URL" "$T/error"
touch "$T/installer/ROSOrigin-Full-Setup-1.exe" "$T/installer/ROSOrigin-Full-Setup-1-1.bin"
reject env FAIL_REG=1 "$HERE/build.sh" game installer
grep -q '@error Could not configure' "$T/error"
[ ! -f "$OG_READY" ] || fail 'failed setup marked ready'
build game installer >"$T/progress"
launcher="$OG_GAME_DIR/Launcher Folder/$LAUNCHER_NAME"
[ "$(launcher_exe)" = "$launcher" ] || fail 'selected the wrong launcher executable'
[ -z "$(unconfigured_settings)" ] || fail 'settings did not round-trip'
grep -qF '"GrabPointer"="n"' "$OG_PREFIX/user.reg"
# Only the game may turn a borderless window into a native macOS Space.
[ "$(grep -c '^"NativeFullscreen"=' "$OG_PREFIX/user.reg")" = 1 ] || fail 'fullscreen scope'
grep -B1 -Fx '"NativeFullscreen"="y"' "$OG_PREFIX/user.reg" |
  grep -Fq '[Software\\Wine\\AppDefaults\\ros64.exe\\Mac Driver]' || fail 'game fullscreen'
# The launcher watches both apps; only the game gets a graceful close on launcher exit.
driver_setting() { reg_value "Software\\\\Wine\\\\AppDefaults\\\\$1\\\\Mac Driver" "$2"; }
restore_after=$(driver_setting "$LAUNCHER_NAME" RestoreAfter)
[ "$restore_after" = "$GAME_EXE;$AGC_EXE" ] && [ "$(grep -c '^"RestoreAfter"=' "$OG_PREFIX/user.reg")" = 1 ] ||
  fail 'launcher restore scope'
[ "$(driver_setting "$GAME_EXE" QuitWithLauncher)" = y ] && [ "$(grep -c '^"QuitWithLauncher"=' "$OG_PREFIX/user.reg")" = 1 ] ||
  fail 'game close scope'
installed_version=$(game_version)
[ -n "$installed_version" ] || fail 'missing game version in registry'
[ -s "$OG_CACHE/installs-$installed_version.json" ] || fail "game cache for version $installed_version"
build status >"$T/status"
grep -qx 'patches=ok' "$T/status"
grep -qx 'ready=yes' "$T/status"
ok 'engine, prefix, setup failure and retry, registry, plists, installs.json and ready'

# An existing install had neither Mac Driver setting. Sync must add both.
grep -Ev '^"(RestoreAfter|QuitWithLauncher)"=' "$OG_PREFIX/user.reg" >"$T/old.reg"
mv "$T/old.reg" "$OG_PREFIX/user.reg"
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
build patches >"$T/progress"
[ "$(driver_setting "$LAUNCHER_NAME" RestoreAfter)" = "$restore_after" ] || fail 'Sync launcher restore'
[ "$(driver_setting "$GAME_EXE" QuitWithLauncher)" = y ] || fail 'Sync game close'
ok 'Sync migrates launcher restore and game quit settings'

check_game_plists() {
  local app key plist="$OG_GAME_APP/Contents/Info.plist"
  [ "$(plutil -extract LSApplicationCategoryType raw -expect string "$plist")" = public.app-category.action-games ] || fail 'ROS category'
  for app in "$OG_LAUNCHER_APP" "$OG_AGC_APP"; do
    [ "$(plutil -extract LSApplicationCategoryType raw -expect string "$app/Contents/Info.plist")" = public.app-category.utilities ] || fail "category of $app"
  done
  [ "$(plutil -extract NSMicrophoneUsageDescription raw -expect string "$plist")" = "$MIC_USAGE" ] || fail 'game microphone'
  [ "$(plutil -extract LSSupportsGameMode raw -expect bool "$plist")" = true ] || fail 'game mode'
  for app in "$OG_BOTTLE" "$OG_GAME_APP" "$OG_LAUNCHER_APP" "$OG_AGC_APP"; do
    plist="$app/Contents/Info.plist"
    plutil -lint -s "$plist"
    check_version_keys "$plist"
    for key in NSDownloadsFolderUsageDescription NSDesktopFolderUsageDescription; do
      if plutil -type "$key" "$plist" >/dev/null 2>&1; then fail "unexpected $key in $app"; fi
    done
    [ "$app" != "$OG_GAME_APP" ] || continue
    for key in NSMicrophoneUsageDescription LSSupportsGameMode; do
      if plutil -type "$key" "$plist" >/dev/null 2>&1; then fail "unexpected $key in $app"; fi
    done
  done
}
check_game_plists
# Older bottles marked all three apps as generic games. Category drift alone
# must trigger Sync, even when all scripts and engine files already match.
for app in "$OG_GAME_APP" "$OG_LAUNCHER_APP" "$OG_AGC_APP"; do
  plutil -replace LSApplicationCategoryType -string public.app-category.games "$app/Contents/Info.plist"
done
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
[ "$(grep -c '^unpatched_file=.* LSApplicationCategoryType$' "$T/status")" = 3 ] || fail 'old categories'
build patches >"$T/progress"
check_game_plists
# A new build alone must trigger an update for all four generated bundles.
BUILD_NUMBER=37 build status >"$T/status"
grep -qx 'patches=update' "$T/status"
[ "$(grep -c '^unpatched_file=.* CFBundleVersion$' "$T/status")" = 4 ] || fail 'build-only update'
# Previous bottles declared microphone usage everywhere and lacked Game Mode.
plutil -remove LSSupportsGameMode "$OG_GAME_APP/Contents/Info.plist"
plutil -remove CFBundleDevelopmentRegion "$OG_LAUNCHER_APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string 1.0 "$OG_AGC_APP/Contents/Info.plist"
plutil -insert NSDesktopFolderUsageDescription -string stale "$OG_BOTTLE/Contents/Info.plist"
for app in "$OG_BOTTLE" "$OG_LAUNCHER_APP" "$OG_AGC_APP"; do
  plutil -insert NSMicrophoneUsageDescription -string "$MIC_USAGE" "$app/Contents/Info.plist"
done
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
[ "$(grep -c '^unpatched_file=App metadata:' "$T/status")" = 4 ] || fail 'report each stale plist once'
[ "$(grep -c '^unpatched_file=.* NSMicrophoneUsageDescription' "$T/status")" = 3 ] || fail 'old microphone descriptions'
for key in LSSupportsGameMode CFBundleDevelopmentRegion CFBundleShortVersionString NSDesktopFolderUsageDescription; do
  grep -q "^unpatched_file=.* $key" "$T/status" || fail "missing drift report for $key"
done
build patches >"$T/progress"
check_game_plists
build status >"$T/status"
grep -qx 'patches=ok' "$T/status"
# A string "true" isn't a Boolean. Configure must repair the signed bundle,
# even from a checkout without compiled icons.
printf icon >"$OG_GAME_APP/Contents/Resources/ros.icns"
plutil -replace LSSupportsGameMode -string true "$OG_GAME_APP/Contents/Info.plist"
plutil -insert LSSupportsGameMode -bool true "$OG_LAUNCHER_APP/Contents/Info.plist"
plutil -remove LSApplicationCategoryType "$OG_AGC_APP/Contents/Info.plist"
plutil -insert NSDownloadsFolderUsageDescription -string stale "$OG_GAME_APP/Contents/Info.plist"
plutil -replace CFBundleVersion -integer 37 "$OG_BOTTLE/Contents/Info.plist"
build configure >"$T/progress"
check_game_plists
[ "$(<"$OG_GAME_APP/Contents/Resources/ros.icns")" = icon ] || fail 'lost game icon'
codesign --verify "$OG_GAME_APP"
codesign --verify "$OG_LAUNCHER_APP"
codesign --verify "$OG_AGC_APP"
ok 'bundle metadata, categories and scoped permissions on install, Sync and configure'

# Before patch 031, both Winsock DLLs were stock and had no backups.
# Such a bottle must be upgradable with Sync, without downloading the engine.
for arch in x86_64 i386; do
  dll="$OG_ENGINE/lib/wine/$arch-windows/ws2_32.dll"
  mv "$dll.stock" "$dll"
done
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
for arch in x86_64 i386; do
  grep -qxF "unpatched_file=wine/lib/wine/$arch-windows/ws2_32.dll" "$T/status"
done
build patches >"$T/progress"
for arch in x86_64 i386; do
  rel="$arch-windows/ws2_32.dll"
  cmp "$OG_PREBUILT/ws2_32/$rel" "$OG_ENGINE/lib/wine/$rel"
  cmp "$engine/lib/wine/$rel" "$OG_ENGINE/lib/wine/$rel.stock"
done
ok 'offline Winsock upgrade preserves the original 32-bit and 64-bit DLLs'

# An older bottle has the stock renderer with no .stock backups. It must
# be eligible for an offline Sync, not an engine download or prefix reset.
renderer="$OG_ENGINE/lib/wine/d3d9/mtld3d"
for file in "$renderer"/*/*.stock; do mv "$file" "${file%.stock}"; done
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
[ "$(grep -c '^unpatched_file=wine/lib/wine/d3d9/mtld3d/' "$T/status")" = 5 ] || fail 'mtld3d drift'
build patches >"$T/progress"
engine_ready && engine_stock_ok "$OG_ENGINE" || fail 'mtld3d sync and backups'
cmp "$OG_PREBUILT/mtld3d/x86_64-unix/mtld3d.so" "$renderer/x86_64-unix/mtld3d.so"
check_stock_renderer
ok 'mtld3d upgrade in the engine only, with verified originals'

# Old engines lost the original Metal bridge. Sync must not clone it, and
# failed prefix migration must not leave a current installation marker.
echo "$ENGINE_SHA256" >"$OG_ENGINE/.eng-source"
cp "$sys/d3d9.dll" "$sys/d3d9.dll.stock"
for file in "$sys/d3d9.dll" "$sys/winemetal.dll" "$OG_ENGINE/lib/wine/x86_64-windows/winemetal.dll" \
            "$OG_ENGINE/lib/wine/x86_64-unix/winemetal.so"; do
  cp "$T/override" "$file"
done
cp "$T/template" "$OG_SUPPORT/dxvk.conf"
build status >"$T/status"
grep -qx 'patched=missing' "$T/status"
grep -qx 'patches=engine' "$T/status"
grep -qx 'ready=no' "$T/status"
reject build patches
cmp "$T/override" "$sys/d3d9.dll"
reject env FAIL_BOOT=1 "$HERE/build.sh" engine
if engine_current; then fail 'failed migration marked current'; fi
build engine >"$T/progress"
check_stock_renderer
engine_ready && game_ready || fail 'lost game during migration'
ok 'stock bridge and Wine stubs restored after an interrupted engine upgrade'

# Both ARM64 and x86_64 prefixes say win64. Change just the test DLL's PE Machine field.
kernel="$OG_PREFIX/drive_c/windows/system32/kernel32.dll"
cp "$kernel" "$T/intel.dll"
python3 - "$kernel" <<'PY'
import struct, sys
with open(sys.argv[1], 'r+b') as dll:
    dll.seek(0x3c)
    dll.seek(struct.unpack('<I', dll.read(4))[0] + 4)
    dll.write(struct.pack('<H', 0xaa64))  # IMAGE_FILE_MACHINE_ARM64
PY
build status >"$T/status"
grep -qx 'patches=engine' "$T/status"
grep -qx 'ready=no' "$T/status"
reject build patches
grep -q 'x86_64 Wine prefix' "$T/error"
cp "$OG_PREFIX/user.reg" "$T/before.reg"
for entry in configure launch set-retina-scale; do
  reject "$HERE/$entry.sh"
  grep -q 'x86_64 Wine prefix' "$T/error" || fail "incompatible prefix: $entry"
done
cmp "$OG_PREFIX/user.reg" "$T/before.reg"
[ ! -e "$OG_WINE_LOG" ] || fail 'launched an incompatible prefix'
ok 'launch and settings reject a non-Intel prefix without running Wine'
# A recovered prefix must be checked before publishing a replacement engine.
printf 'old engine\n' >"$OG_ENGINE/.eng-source"
printf custom >"$sys/d3d9.dll"
printf backup >"$sys/d3d9.dll.stock"
printf settings >"$OG_SUPPORT/dxvk.conf"
mv "$OG_PREFIX" "$OG_PREFIX.og-previous"
reject build engine
grep -q 'x86_64 Wine prefix' "$T/error"
grep -qx 'old engine' "$OG_ENGINE/.eng-source"
[ -f "$kernel" ] && [ -f "$OG_GAME_DIR/RosOrigin/x64/ros64.exe" ] || fail 'lost existing prefix'
mv "$T/intel.dll" "$kernel"
build engine >"$T/progress"
engine_ready && game_ready || fail 'compatible prefix update'
[ "$(<"$sys/d3d9.dll")" = custom ] && [ "$(<"$sys/d3d9.dll.stock")" = backup ] || fail 'custom DLL overwritten'
[ "$(<"$OG_SUPPORT/dxvk.conf")" = settings ] || fail 'custom settings lost'
ok 'incompatible prefix rejected before engine replacement; compatible update still works'

# Sync an existing bottle with the previous launcher filename and no other drift.
old_launcher="$OG_LEGACY_LAUNCHER_APP"
mv "$OG_LAUNCHER_APP" "$old_launcher"
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
build patches >"$T/progress"
[ ! -e "$old_launcher" ] && [ -x "$OG_LAUNCHER_APP/Contents/MacOS/$LAUNCHER_NAME" ] || fail 'launcher migration'
for key in CFBundleName CFBundleDisplayName; do
  [ "$(/usr/libexec/PlistBuddy -c "Print :$key" "$OG_LAUNCHER_APP/Contents/Info.plist")" = "$APP_NAME" ] || fail "$key"
done
# A different app at the old path is not ours to remove.
mkdir -p "$old_launcher/Contents/MacOS"
cp "$OG_LAUNCHER_APP/Contents/MacOS/$LAUNCHER_NAME" "$old_launcher/Contents/MacOS/"
cp "$OG_GAME_APP/Contents/Info.plist" "$old_launcher/Contents/Info.plist"

printf changed >"$OG_ENGINE/lib/wine/x86_64-unix/ntdll.so"
chmod 600 "$OG_ENGINE/lib/wine/x86_64-unix/win32u.so"
build status >"$T/status"
grep -qx 'patches=update' "$T/status"
grep -qxF 'unpatched_file=wine/lib/wine/x86_64-unix/ntdll.so' "$T/status"
grep -qxF 'unpatched_file=wine/lib/wine/x86_64-unix/win32u.so' "$T/status"
build patches >"$T/progress"
[ "$(<"$sys/d3d9.dll")" = custom ] || fail 'Sync touched a user DLL'
engine_ready && game_ready || fail 'patched bottle'
[ -f "$old_launcher/Contents/Info.plist" ] || fail 'unrelated app removed'
ok 'launcher bundle name and migration'
printf 'MAX_FPS=42\nGAME_HDR=1\n' >"$OG_CONFIG"
build configure >"$T/progress"
grep -qx 'MAX_FPS=42' "$OG_CONFIG"
printf '%s\n' "$HERE"/{config,lib,runtime,lib-wine,lib-patches,mtld3d,launch}.sh | build copy-scripts
[ -x "$OG_RESOURCES/scripts/launch.sh" ] && [ ! -x "$OG_RESOURCES/scripts/lib.sh" ] || fail 'script modes'
mkdir "$T/changed"
echo broken >"$T/changed/launch.sh"
printf '%s\n' "$T/changed/launch.sh" "$T/missing.sh" | reject build copy-scripts
cmp "$HERE/launch.sh" "$OG_RESOURCES/scripts/launch.sh"
ok 'drift repair, settings, executable modes and all-or-nothing script sync'

# Commands without an ARM64 runtime reject --arm64 before they touch the Intel bottle.
cp "$OG_CONFIG" "$T/before.conf"
cp "$OG_LOGFILE" "$T/before.log"
for cmd in patches configure game find-download list-zip check-zip copy-scripts; do
  unsupported_runtime build "$cmd" --arm64
done
unsupported_runtime build game "installer path" --arm64
bad_args build list-zip
bad_args "$HERE/uninstall.sh" --typo
if grep -Fq 'ARM64' "$T/error"; then fail 'unrelated option misreported as a runtime'; fi
unsupported_runtime "$HERE/configure.sh" --arm64
unsupported_runtime "$HERE/install-game.sh" --arm64
unsupported_runtime "$HERE/set-retina-scale.sh" --arm64
unsupported_runtime "$HERE/set-retina-scale.sh" 1.5 --arm64
unsupported_runtime "$HERE/collect-logs.sh" --arm64
unsupported_runtime "$HERE/mtld3d.sh" --arm64 1
unsupported_runtime "$HERE/mtld3d.sh" 60 --arm64
unsupported_runtime env OG_PATCHES="$T/no-patches" "$HERE/make-app.sh" --install --arm64
reject build --arm64 --arm64 status
grep -q 'given more than once' "$T/error" || fail 'repeated runtime flag'
[ ! -e "$OG_GAME_DIR/RosOrigin/x64/mtld3d.conf" ] || fail 'unsupported runtime changed renderer settings'
cmp "$OG_CONFIG" "$T/before.conf"
cmp "$OG_LOGFILE" "$T/before.log"
[ -f "$launcher" ] && [ ! -e "$OG_WINE_LOG" ] || fail 'invalid arguments changed or launched the bottle'
ok 'unsupported and repeated runtime arguments cannot select, launch or change the default bottle'

# An existing uninstaller must not make a missing launcher look ready or run instead.
mv "$launcher" "$T/missing-launcher"
if game_ready; then fail 'game ready without launcher'; fi
reject "$HERE/launch.sh"
grep -q 'launcher installation is missing' "$T/error"
mv "$T/missing-launcher" "$launcher"

mkdir -p "$OG_MAC_DATA" "$OG_WIN_DATA"
touch "$OG_WIN_DATA/prefix-only" "$OG_MAC_DATA/mac-only"
reject "$HERE/launch.sh"
[ -f "$OG_WIN_DATA/prefix-only" ] && [ -f "$OG_MAC_DATA/mac-only" ] || fail 'conflicting profile lost'
rm "$OG_MAC_DATA/mac-only"
"$HERE/launch.sh"
[ -L "$OG_WIN_DATA" ] && [ -f "$OG_MAC_DATA/prefix-only" ] || fail migration
conf="$OG_GAME_DIR/RosOrigin/x64/mtld3d.conf"
grep -qxF 'present.maxFps = 42' "$conf"
grep -qxF 'color.hdr.enable = true' "$conf"
grep -Fxq "settings $OG_CONFIG 0 1 -all" "$OG_WINE_LOG"
export WINE_MAC_MTLD3D_WRITER="$HERE/mtld3d.sh"
grep -Fxq "writer $WINE_MAC_MTLD3D_WRITER" "$OG_WINE_LOG"

# Only the launcher gets Check for Updates… and Settings…
grep -Fxq "app version $APP_VERSION" "$OG_WINE_LOG"
xcrun clang -arch x86_64 -framework AppKit -Wl,-rpath,"$OG_PREBUILT/ntdll" -Wl,-rpath,"$OG_PREBUILT/win32u" \
  "$HERE/test-launcher-settings.m" "$HERE/test-launcher-updates.m" -o "$T/$LAUNCHER_NAME"
cat >"$OG_CONFIG" <<'CONF'
MAX_FPS=30
export MAX_FPS="42" # custom cap
GAME_HDR=yes
WINEDEBUG=-all,ros64.exe:+seh
RUST_LOG=warn
CONF
for other in "$GAME_EXE" "$AGC_EXE"; do
  cp "$T/$LAUNCHER_NAME" "$T/$other"
  "$T/$other" "$OG_PREBUILT/winemac/winemac.so" "$OG_CONFIG" no-menu
done
"$T/$LAUNCHER_NAME" "$OG_PREBUILT/winemac/winemac.so" "$restore_after" restore
ok 'game and AlphaGuard each restore the launcher independently, including background exits'
grep -Fxq "quit 1 $OG_ENGINE/bin/wineserver" "$OG_WINE_LOG"
(
  export WINE_MAC_FORCE_QUIT="$FORCE_QUIT"
  export WINE_MAC_QUIT_SERVER="$T/mock wineserver"
  cat >"$WINE_MAC_QUIT_SERVER" <<'STUB'
#!/bin/bash
echo "$* $WINEPREFIX" >>"$WINEPREFIX/server.log"
STUB
  chmod +x "$WINE_MAC_QUIT_SERVER"
  check_exit() {
    local i
    export WINEPREFIX="$T/prefix $1 $2"
    mkdir "$WINEPREFIX"
    "$T/$1" "$OG_PREBUILT/winemac/winemac.so" "$OG_CONFIG" "$2"
    for ((i=0; i<100; i++)); do
      [ ! -s "$WINEPREFIX/server.log" ] || break
      sleep 0.03
    done
    [ -s "$WINEPREFIX/server.log" ] && [ "$(<"$WINEPREFIX/server.log")" = "-k $WINEPREFIX" ] ||
      fail "Wine shutdown: $1 $2"
  }
  check_exit "$LAUNCHER_NAME" exit-normal
  check_exit "$AGC_EXE" exit-normal
  check_exit "$GAME_EXE" exit-normal
  check_exit "$GAME_EXE" exit-abrupt
  check_exit "$GAME_EXE" exit-early
)
ok 'launcher exit closes the game and stops its own Wine prefix, including helpers and abrupt exits'
WINE_MAC_APP_BUNDLE="$OG_LAUNCHER_APP" "$T/$LAUNCHER_NAME" "$OG_PREBUILT/winemac/winemac.so" "$OG_CONFIG" updates
ok 'launcher update dialogs, cancellation, version comparison and release links'
# Check what the next Play will read *before* launch.sh runs again.
"$T/$LAUNCHER_NAME" "$OG_PREBUILT/winemac/winemac.so" "$OG_CONFIG" display
grep -Fxq 'present.maxFps = 117' "$conf"
grep -Fxq 'color.hdr.enable = false' "$conf"
grep -Fxq 'export MAX_FPS="117" # custom cap' "$OG_CONFIG"
"$T/$LAUNCHER_NAME" "$OG_PREBUILT/winemac/winemac.so" "$OG_CONFIG"
if grep -q 'present.maxFps' "$conf"; then fail 'uncapping required a launcher restart'; fi
grep -Fxq 'MAX_FPS=30' "$OG_CONFIG"
grep -Fxq 'export MAX_FPS="0" # custom cap' "$OG_CONFIG"
grep -Fxq 'RUST_LOG=warn' "$OG_CONFIG"
"$HERE/launch.sh"
grep -Fxq "settings $OG_CONFIG 0 0 -all,ros64.exe:+seh" "$OG_WINE_LOG"
"$T/$LAUNCHER_NAME" "$OG_PREBUILT/winemac/winemac.so" "$OG_CONFIG" reopen
grep -qxF 'color.hdr.enable = false' "$conf"
if grep -q 'present.maxFps' "$conf"; then fail 'uncapped frame rate'; fi
ok 'launcher-only Settings, immediate FPS/HDR saves, Wine restart and config round-trip'

# Re-check ownership on Save even if the custom file appeared after launch.
printf 'user file\n' >"$conf"
reject "$WINE_MAC_MTLD3D_WRITER" 120 1
grep -qx 'user file' "$conf"
"$OG_LAUNCHER_APP/Contents/MacOS/run"
grep -Fxq "settings $OG_CONFIG 1 0 -all,ros64.exe:+seh" "$OG_WINE_LOG"
grep -qx 'user file' "$conf"
"$HERE/set-retina-scale.sh" >"$T/progress"
grep -qx 'RetinaScale=1.5  LogPixels=144' "$T/progress"
grep -Fxq "launch $OG_LAUNCHER_APP ${launcher%/*} $launcher" "$OG_LOGS/wine.log" || fail 'launcher directory or executable'
touch "$OG_SUPPORT/unrelated"
build uninstall >"$T/progress"
[ "$(<"$OG_SUPPORT/dxvk.conf")" = settings ] || fail 'uninstall removed custom settings'
[ ! -e "$OG_BOTTLE" ] && [ -f "$OG_SUPPORT/unrelated" ] && [ -f "$OG_MAC_DATA/prefix-only" ] || fail uninstall
ok 'launcher profiles, user-owned renderer config and uninstall data preservation'

"$ROOT/scripts/test-arm64.sh" >"$T/arm64.log" 2>&1 || { cat "$T/arm64.log" >&2; fail 'experimental ARM64 runtime checks'; }
ok 'experimental ARM64 runtime checks (fixtures, no Windows translation)'
