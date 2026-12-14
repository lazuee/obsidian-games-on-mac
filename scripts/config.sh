#!/bin/bash
# Source only. Project defaults and pins, not the user's config.conf. No I/O on
# import except resolving this file's location. Keep compatible with macOS Bash 3.2.

# Application and installer
APP_NAME="Obsidian Games"
APP_ID=dev.lazuee.ObsidianGamesInstaller
APP_EXECUTABLE=ObsidianGames
APP_VERSION=${VERSION:-0.0.1}
APP_BUILD=${BUILD_NUMBER:-$APP_VERSION}
APP_REGION=en
MACOS_MIN=26.0
GAME_APP_NAME="ROS Origin"
GAME_NAME="ROS: Origin"
GAME_EXE=ros64.exe
GAME_FOLDER=RosOrigin
GAME_ID=ros-origin
AGC_NAME=AlphaGuard
AGC_EXE=agc.exe
LAUNCHER_NAME=obs_launcher.exe
BOTTLE_ID=dev.lazuee.ObsidianGames.bottle
MIC_USAGE="Voice chat in ROS: Origin (CCMini) uses the microphone."
DOWNLOADS_USAGE="Obsidian Games looks in Downloads for the ROS: Origin installer."
DESKTOP_USAGE="Obsidian Games saves a diagnostic ZIP to your Desktop when you choose Collect Logs."

DOWNLOAD_URL=https://dl.rosorigin.com/mediafire
SETUP_ZIP='ros_origin_*.zip'
# The installer zip with the full client is over 9 GB (ros_origin_open_beta_dec_5_2026.zip: 9.6 GB).
# A smaller zip has no full client: the launcher then downloads it inside Wine, which is slower.
SETUP_ZIP_MIN_BYTES=9000000000
SETUP_PATTERN='ROSOrigin-Full-Setup*.exe'
GAME_DEST="C:\\ObsidianGames\\$GAME_FOLDER"
GAME_REG="Software\\\\Obsidian Games\\\\Games\\\\$GAME_ID"
SETUP_OPTIONS=(/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /NOCANCEL /SP- "/DIR=$GAME_DEST")
UNINSTALL_REG='[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\'
ENGINE_SPACE_KB=3145728
PATCH_SPACE_KB=262144
FETCH_TRIES=4
FETCH_SECOND_TRIES=2
GAME_WAIT_SECONDS=1800

# Paths. AppPaths.swift passes the same roots and app paths to child scripts.
: "${OG_SUPPORT:=$HOME/Library/Application Support/$APP_NAME}"
: "${OG_LOGS:=$HOME/Library/Logs/$APP_NAME}"
: "${OG_CACHE:=$HOME/Library/Caches/$APP_NAME}"

# The ARM64 runtime keeps everything in a folder of its own under each root. It also drops the
# Intel bottle's paths that the app passes in the environment, so it cannot reach that bottle.
# runtime.sh sets OG_RUNTIME before this file is read; an unknown value is never guessed.
# Exported roots reach the child scripts, which read this file again: add the folder only once.
case "${OG_RUNTIME:-intel}" in
  intel) OG_RUNTIME=intel ;;
  arm64)
    OG_RUNTIME=arm64
    case "$OG_SUPPORT" in */arm64) ;; *) OG_SUPPORT=$OG_SUPPORT/arm64 ;; esac
    case "$OG_LOGS" in */arm64) ;; *) OG_LOGS=$OG_LOGS/arm64 ;; esac
    case "$OG_CACHE" in */arm64) ;; *) OG_CACHE=$OG_CACHE/arm64 ;; esac
    unset OG_BOTTLE OG_RESOURCES OG_ENGINE OG_PREFIX OG_GAME_APP OG_AGC_APP OG_LAUNCHER_APP \
      OG_GAME_DIR OG_DOWNLOADS OG_BUILD OG_ENGINE_WORK ;;
  *) echo "config.sh: unknown runtime $OG_RUNTIME" >&2; exit 2 ;;
esac

# the bottle
: "${OG_BOTTLE:=$OG_SUPPORT/bottle.app}"
: "${OG_RESOURCES:=$OG_BOTTLE/Contents/Resources}"
: "${OG_ENGINE:=$OG_RESOURCES/wine}"
: "${OG_PREFIX:=$OG_RESOURCES/prefix}"
: "${OG_GAME_APP:=$OG_RESOURCES/$GAME_APP_NAME.app}"
: "${OG_AGC_APP:=$OG_RESOURCES/$AGC_NAME.app}"       # agc.exe's, as ROS Origin.app is ros64.exe's
DEFAULT_LAUNCHER_APP="$OG_RESOURCES/$APP_NAME.app"  # obs_launcher.exe's, not the installer
: "${OG_LAUNCHER_APP:=$DEFAULT_LAUNCHER_APP}"
OG_LEGACY_LAUNCHER_APP="$OG_RESOURCES/$APP_NAME Launcher.app"
: "${OG_GAME_DIR:=$OG_PREFIX/drive_c/ObsidianGames}"

# The checkout or the packaged Resources directory, not the destination bottle.
: "${OG_SCRIPTS:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)}"
case "$OG_SCRIPTS" in */scripts) : "${OG_ROOT:=${OG_SCRIPTS%/scripts}}" ;; *) : "${OG_ROOT:=$OG_SCRIPTS}" ;; esac
: "${OG_PREBUILT:=$OG_ROOT/prebuilt}"
: "${OG_PATCHES:=$OG_ROOT/patches}"
: "${OG_ICONS:=$OG_ROOT/app/icons}"

# the build's own downloads, unpacking and scratch files
: "${OG_DOWNLOADS:=$OG_CACHE/downloads}"
: "${OG_BUILD:=$OG_CACHE/build}"
# D3DCompile results the patched d3dcompiler_47 keeps (patches/026), one folder per engine
OG_SHADER_CACHE="$OG_CACHE/d3dcompiler"
: "${OG_ENGINE_WORK:=$OG_BUILD/engine}"     # Wine make needs a space-free build directory
: "${OG_GAME_SETUP:=$OG_BUILD/game-setup}"
: "${OG_LOGFILE:=$OG_LOGS/install.log}"
OG_WINE_LOG="$OG_LOGS/wine.log"
OG_SETUP_LOG="$OG_BUILD/game-setup.log"

# Wine's makefiles break on a space in the build dir, and every path above holds "Obsidian Games".
# Only the engine builds are affected, only there: they get a root of their own. (Set
# OG_ENGINE_WORK yourself for a stable one, space-free too; the sources are kept in it.)
case "$OG_ENGINE_WORK" in
  *" "*) OG_ENGINE_WORK="${TMPDIR:-/tmp}/obsidian-games-build" ;;
esac

export OG_SUPPORT OG_LOGS OG_CACHE OG_BOTTLE OG_RESOURCES OG_ENGINE OG_PREFIX OG_GAME_APP OG_AGC_APP OG_LAUNCHER_APP \
  OG_LEGACY_LAUNCHER_APP OG_GAME_DIR OG_DOWNLOADS OG_BUILD OG_ENGINE_WORK

OG_CONFIG="$OG_SUPPORT/config.conf"
OG_READY="$OG_SUPPORT/ready"
OG_PATCH_VERSION="$OG_BOTTLE/.stale"
OG_LOCK="${OG_SUPPORT%/}.lock"
OG_MAC_DATA="$OG_SUPPORT/obs_launcher"
OG_WIN_DATA="$OG_PREFIX/drive_c/users/crossover/AppData/Roaming/com.obsidiangames/obs_launcher"
OG_APP="$OG_BUILD/$APP_NAME.app"
OG_APP_INSTALL="/Applications/$APP_NAME.app"
OG_ICON_WORK="$OG_BUILD/icons"
OG_USER_DOWNLOADS="$HOME/Downloads"
OG_REPORTS="$HOME/Library/Logs/DiagnosticReports"

# The stand-in bundles: path | loader name | menu title | bundle id | icon folder | icon
EXE_APPS=(
  "$OG_GAME_APP|$GAME_EXE|$GAME_NAME|dev.lazuee.ROSOrigin|ros|ros"
  "$OG_AGC_APP|$AGC_EXE|$AGC_NAME|dev.lazuee.ObsidianGames.AlphaGuard|agc|agc"
  "$OG_LAUNCHER_APP|$LAUNCHER_NAME|$APP_NAME|dev.lazuee.ObsidianGames.launcher|.|obsidian-games"
)

# Resolve at use time: packaged scripts pin the version and build at the end
# of this file. Each row is key | plist type | value. Empty means absent.
app_plist_keys() {
  local category= microphone= game_mode= downloads= desktop=
  case "$1" in
    "$OG_APP/Contents/Info.plist")
      category=public.app-category.utilities
      # This app execs the launcher, so macOS attributes CCMini's mic request to it.
      microphone=$MIC_USAGE
      downloads=$DOWNLOADS_USAGE
      desktop=$DESKTOP_USAGE ;;
    "$OG_GAME_APP/Contents/Info.plist")
      category=public.app-category.action-games
      microphone=$MIC_USAGE
      game_mode=true ;;
    "$OG_LAUNCHER_APP/Contents/Info.plist"|"$OG_AGC_APP/Contents/Info.plist")
      category=public.app-category.utilities ;;
  esac
  APP_PLIST_KEYS=(
    "CFBundleDevelopmentRegion|string|$APP_REGION"
    "CFBundleShortVersionString|string|$APP_VERSION"
    "CFBundleVersion|string|$APP_BUILD"
    "LSApplicationCategoryType|string|$category"
    "NSDownloadsFolderUsageDescription|string|$downloads"
    "NSDesktopFolderUsageDescription|string|$desktop"
    "NSMicrophoneUsageDescription|string|$microphone"
    "LSSupportsGameMode|bool|$game_mode"
  )
}

# Build inputs shared by every component. These match the engine release below.
WINE_REPO=athei/wine
WINE_VERSION=11.0
WINE_COMMIT=d23b39774528237cafe49f9a073286f854b779c0
WINE_SRC_URL=https://codeload.github.com/$WINE_REPO/tar.gz/$WINE_COMMIT
WINE_SRC_SHA256=7002111d61bbf28e88cc2504080747d27d074907a7e278f6c78cf6cefe09746e
: "${WINE_SRC_CACHE:=$OG_ENGINE_WORK/${WINE_REPO/\//-}-${WINE_COMMIT:0:12}.tar.gz}"
WINE_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
MINGW_URL=https://github.com/mstorsjo/llvm-mingw/releases/download/20261006/llvm-mingw-20261006-ucrt-macos-universal.tar.xz
MINGW_SHA256=a7a19b11048e89372637d26279cdb7c430ed3cf8c1e224310421312bf986ebf6
WINE_COMPONENTS=(ntdll win32u winemac advapi32 user32 d3dcompiler ws2_32 winecoreaudio)
PREBUILT_COMPONENTS=("${WINE_COMPONENTS[@]}" mtld3d)
# make-app.sh bundles the checked-in prebuilt/mtld3d/ files. No separate download is needed.
# Pin the matching Unix and PE files (plus VERSION and LICENSE) as one set.
# v0.13 fixed frame pacing for covered windows. v0.16 dropped x86_64 Wine.
MTLD3D_VERSION=v0.15.5
MTLD3D_MANIFEST_SHA256=93e47d024938ca4d35ef96745aee1856270ad8c5ffcc13d79c7734b51bd7302b
# Inputs of scripts/build-mtld3d.sh, which rebuilds those files from source. The Rust toolchain,
# xwin and the MSVC CRT and Windows SDK pins are the ones upstream's Makefile and CI use.
MTLD3D_COMMIT=3cbdd7f7b0ec8401db5d308b37a447b8ca8fe214
MTLD3D_SRC_URL=https://codeload.github.com/athei/mtld3d/tar.gz/$MTLD3D_COMMIT
MTLD3D_SRC_SHA256=d8bca5b9acf1d0e0fad042b8fd05617ead3f6ea3b0542bad707486f40c0f73b0
MTLD3D_RUST=1.100.0
MTLD3D_XWIN_VERSION=0.10.0
MTLD3D_XWIN_CRT_VERSION=14.44.17.14
MTLD3D_XWIN_SDK_VERSION=10.0.26100

# Flat in the checkout and the bundle: Swift syncs executable permissions too.
APP_COMMANDS=(build.sh status.sh install-engine.sh install-game.sh install-patches.sh
  configure.sh uninstall.sh launch.sh mtld3d.sh set-retina-scale.sh collect-logs.sh
  arm64-status.sh arm64-install-engine.sh arm64-launch.sh)
APP_LIBRARIES=(config.sh lib.sh runtime.sh lib-wine.sh lib-download.sh lib-patches.sh lib-prebuilt.sh
  lib-arm64.sh lib-arm64-status.sh lib-arm64-install.sh)

# Engine release, unpacked loader and stock file checksums
ENGINE_ID=cx26
ENGINE_NAME=cx-26.3.0-8
ENGINE_TITLE="CrossOver 26.3 (Wine $WINE_VERSION)"
# athei/wine-build deleted its cx-26.3.0-8 release (the tag stays, the assets 404); jdrly/wine-engine
# mirrors the same file (size and sha256 below unchanged)
ENGINE_URL=https://github.com/jdrly/wine-engine/releases/download/$ENGINE_NAME/wine-$ENGINE_NAME-macos-x86_64.tar.xz
# the same file through GitHub's API (the release asset's id): another signed URL on GitHub's
# asset servers, the download's second way (fetch)
ENGINE_API_URL=https://api.github.com/repos/jdrly/wine-engine/releases/assets/734819803
ENGINE_SIZE=234978748
ENGINE_SHA256=1976c3310a1f8be2f8e9a46fcb524f77b4316df3d281d94af2c8542bef60456d
# Older installs replaced Wine's Metal bridge without backing it up. A new layout
# forces one verified engine extraction instead of cloning that modified tree.
ENGINE_LAYOUT=2
# Only restore the two prefix DLLs if they match a previously shipped override.
# system32 filename | SHA-256 of 1d33ea4 | SHA-256 of 2b73bb9
LEGACY_RENDERER_DLLS=(
  'd3d9.dll|4331fcdbd3fe850e2986c090d5d698b5b8211d67b7dcd4002d4c9e1bd208d33b|d2eaa59c9f8ed5452eca1badfb0a535253a55aec4b13547c280aefe2d18912ed'
  'winemetal.dll|60c7c54d7bc39e5afdaee983b16c2471ce9605e74e2e8d25edfd373ccc79e860|4604174e0ae30f8f4dd8aca2cc362e7c7d54d971fd1a3e2edb5fe94ba2b624db'
)
LEGACY_RENDERER_CONFIG_SHA256=68bc7bdc7b03c39fa70a9a889a84ce2b5beca2e746381f20dc2542bffc31645a

# Engine files checked after unpacking (the known-good engine); all but the loader are replaced by
# the app's builds (build-ntdll.sh, build-win32u.sh, build-winemac.sh, build-advapi32.sh,
# build-user32.sh, build-d3dcompiler.sh, build-ws2_32.sh, build-winecoreaudio.sh)
ENGINE_LOADER_SHA256=2100dea802b2c560ba5d719c20ba1fcc1c8a09daf66580a4da6dd48e552d5a05
ENGINE_NTDLL_SHA256=f1ca0f092c9435299bb06f2e6e9c92b52b4b0ab5016a42c1a4ce01ccc18c9f4a
ENGINE_WIN32U_SHA256=3f58b3fdd196fc6e04211a5009fe3ab078b435e2915641d237c084f737e09837
ENGINE_WINEMAC_SHA256=e0ed7ac7405c21ae5644370aec778ff333c8ef6c27e45e6dd739ee83ad422001
ENGINE_WINEMAC_PE64_SHA256=eff4337246760e5752fe4bd19d729c860e8be0763f73f8787bb6543fcee9b43d
ENGINE_WINEMAC_PE32_SHA256=2de18f69739238fa5c6e1c4e9def2c153a7d96dd8502019d39778dc47a103054
ENGINE_ADVAPI32_PE64_SHA256=8aba9381d3504bab11deb46a245936e330154c2cdd9a5f457ab7ce14bc803fe1
ENGINE_ADVAPI32_PE32_SHA256=89b3d93fbeabcd338650267aa1875b9221843802242c7d5045248dd1263fcc1f
ENGINE_USER32_PE64_SHA256=efdcc694e55bea0746ac10e851d6a3b27d7a24862e432cd6c2cabb2a0477d969
ENGINE_USER32_PE32_SHA256=4d1df3b381edebd9a1038cad4a9da915b004dd878132561f5d39f501e402c3bd
ENGINE_D3DCOMPILER_PE64_SHA256=e58f2ec9e2796978724cd262537369b55471beb64d41ba294f20809cce8746ba
ENGINE_D3DCOMPILER_PE32_SHA256=78c5dd004e02140d9f8ca05778dd10b7b55cda99b66c7873e85c0e91e068bdff
ENGINE_WS2_32_PE64_SHA256=5e527a18ab2c314ab7ea2b0f34e579bac42c3027a6f4b223874ee982bdf9fc88
ENGINE_WS2_32_PE32_SHA256=215f368aac78ad5a33a045995868fcdd8584307aad506217bc106427f20186ae
ENGINE_WINECOREAUDIO_SHA256=ddbfdded179fa09c15e38f245d1d5b71b5089231d0a4798fc040d4cf3c80d9ee

# These hashes verify only the engine's original mtld3d v0.12.0 files in d3d9/mtld3d.
# Install and Sync keep them as .stock backups and replace them with the bundled $MTLD3D_VERSION.
ENGINE_STOCK_MTLD3D_SO_SHA256=8c3e5064f19795b5edb63449dfe6d1a7dbb1bad870ae42ae7d75cbd1b7cc95be
ENGINE_STOCK_MTLD3D_PE64_SHA256=463aa8fe28d3252c6cb26238eaeb52f2a60789f18772aba8cb82465ab9cc2660
ENGINE_STOCK_MTLD3D_PE32_SHA256=f1252fff1cf4a1d3aab4f328027ec2a8386a1ae081415b8d36e36a84e62df019
ENGINE_STOCK_MTLD3D_D3D9_PE64_SHA256=3cc60045f242761d5d1c5866b81c02a102bba87ab93891518e6cac1d6343b979
ENGINE_STOCK_MTLD3D_D3D9_PE32_SHA256=dc52583e34f5191f4a3a9ce55b386c4b1cac55abc5c8a6f517d11b757929266e

# Source relative to prebuilt | target relative to lib/wine | kind | mode | stock SHA-256.
# PE drivers precede their Unix side. All replacements are staged in the engine.
PATCH_FILES=(
  # Both PE architectures share one Unix library. Upgrade all five together.
  "mtld3d/x86_64-windows/d3d9.dll|d3d9/mtld3d/x86_64-windows/d3d9.dll|pe|644|$ENGINE_STOCK_MTLD3D_D3D9_PE64_SHA256"
  "mtld3d/i386-windows/d3d9.dll|d3d9/mtld3d/i386-windows/d3d9.dll|pe|644|$ENGINE_STOCK_MTLD3D_D3D9_PE32_SHA256"
  "mtld3d/x86_64-windows/mtld3d.dll|d3d9/mtld3d/x86_64-windows/mtld3d.dll|pe|644|$ENGINE_STOCK_MTLD3D_PE64_SHA256"
  "mtld3d/i386-windows/mtld3d.dll|d3d9/mtld3d/i386-windows/mtld3d.dll|pe|644|$ENGINE_STOCK_MTLD3D_PE32_SHA256"
  "mtld3d/x86_64-unix/mtld3d.so|d3d9/mtld3d/x86_64-unix/mtld3d.so|macho|755|$ENGINE_STOCK_MTLD3D_SO_SHA256"
  "ntdll/ntdll.so|x86_64-unix/ntdll.so|macho|755|$ENGINE_NTDLL_SHA256"
  "win32u/win32u.so|x86_64-unix/win32u.so|macho|755|$ENGINE_WIN32U_SHA256"
  "winemac/x86_64-windows/winemac.drv|x86_64-windows/winemac.drv|pe|644|$ENGINE_WINEMAC_PE64_SHA256"
  "winemac/i386-windows/winemac.drv|i386-windows/winemac.drv|pe|644|$ENGINE_WINEMAC_PE32_SHA256"
  "winemac/winemac.so|x86_64-unix/winemac.so|macho|755|$ENGINE_WINEMAC_SHA256"
  "advapi32/x86_64-windows/advapi32.dll|x86_64-windows/advapi32.dll|pe|644|${ENGINE_ADVAPI32_PE64_SHA256:-}"
  "advapi32/i386-windows/advapi32.dll|i386-windows/advapi32.dll|pe|644|${ENGINE_ADVAPI32_PE32_SHA256:-}"
  "user32/x86_64-windows/user32.dll|x86_64-windows/user32.dll|pe|644|${ENGINE_USER32_PE64_SHA256:-}"
  "user32/i386-windows/user32.dll|i386-windows/user32.dll|pe|644|${ENGINE_USER32_PE32_SHA256:-}"
  "d3dcompiler/x86_64-windows/d3dcompiler_47.dll|x86_64-windows/d3dcompiler_47.dll|pe|644|${ENGINE_D3DCOMPILER_PE64_SHA256:-}"
  "d3dcompiler/i386-windows/d3dcompiler_47.dll|i386-windows/d3dcompiler_47.dll|pe|644|${ENGINE_D3DCOMPILER_PE32_SHA256:-}"
  "ws2_32/x86_64-windows/ws2_32.dll|x86_64-windows/ws2_32.dll|pe|644|${ENGINE_WS2_32_PE64_SHA256:-}"
  "ws2_32/i386-windows/ws2_32.dll|i386-windows/ws2_32.dll|pe|644|${ENGINE_WS2_32_PE32_SHA256:-}"
  "winecoreaudio/winecoreaudio.so|x86_64-unix/winecoreaudio.so|macho|755|$ENGINE_WINECOREAUDIO_SHA256"
)

# Runtime defaults. Only launch.sh reads user overrides.
DEFAULT_WINEMSYNC=1
DEFAULT_WINEDEBUG=-all
DEFAULT_MAX_FPS=60
DEFAULT_GAME_HDR=0
DEFAULT_RUST_LOG=error
DEFAULT_RETINA_SCALE=1.5
FORCE_QUIT=1
DLL_OVERRIDES='mscoree,mshtml='
QUIT_PROMPT="Are you sure you want to quit the game?"
# Keep DXGI on wined3d for the launcher, AlphaGuard and the game.
COMPATDB='v=5
name=obsidian-games;exe=*;dxgi=wined3d'

# ---------------------------------------------------------------------------------------------
# the settings the launcher and the app need, written out as rows:
#
#   <kind>|<report>|<where>|<what>|<key>|<value>|<icon>
#   am   per-machine:   the Plist <where> holds <what>: <key> = <value>, plus CFBundleIconName and
#                       -File = the basename of <icon>, if there is one
#   reg  in the prefix: <where>\<key> = <value>
#
# <report> = n: applied, but never reported and so never makes anything "unconfigured".
# macOS bash 3.2 has no associative arrays: pipes, one row per line.

SETTINGS=(
  "am|y|$OG_BOTTLE/Contents/Info.plist|app name|CFBundleName|$APP_NAME|$OG_ICONS/obsidian-games.icns"
  "am|y|$OG_GAME_APP/Contents/Info.plist|game app name|CFBundleName|$GAME_NAME|$OG_ICONS/ros.icns"
  "am|y|$OG_AGC_APP/Contents/Info.plist|anti-cheat app name|CFBundleName|$AGC_NAME|$OG_ICONS/agc.icns"
  "am|y|$OG_LAUNCHER_APP/Contents/Info.plist|launcher app name|CFBundleName|$APP_NAME|$OG_ICONS/obsidian-games.icns"
  # wined3d (the launcher's and AlphaGuard's DXGI, the game's too) reads the display's gamma table
  # and writes it back through CGSetDisplayTransferByTable, which replaces the display profile's
  # own curve while that app is in front: the game's window looked far too bright when focused.
  "reg|y|Software\\Wine\\Mac Driver|display gamma left alone|AllowSetGamma|n|"
  "reg|y|Software\\Wine\\AppDefaults\\$LAUNCHER_NAME\\Mac Driver|no title bar|BorderLess|y|"
  "reg|y|Software\\Wine\\AppDefaults\\$LAUNCHER_NAME\\Mac Driver|window width limit|MaxWidth|0.76|"
  "reg|y|Software\\Wine\\AppDefaults\\$LAUNCHER_NAME\\Mac Driver|window height limit|MaxHeight|0.73|"
  "reg|y|Software\\Wine\\AppDefaults\\$LAUNCHER_NAME\\Mac Driver|restore launcher after game or AlphaGuard exits|RestoreAfter|$GAME_EXE;$AGC_EXE|"
  # the game's x64\version.dll (the launcher's, since patch 2.07) loads ros_origin_sdk.dll, which
  # opens the game's data packs (origin\*.opk); Wine's own version.dll would take its place and
  # the game would find no shaders and crash as its window opens
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\DllOverrides|the game's own version.dll|version|native,builtin|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|close game before Wine shuts down|QuitWithLauncher|y|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|game window may resize|AllowResize|y|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|game fullscreen in its own Space|NativeFullscreen|y|"
  # the game shows its window centred on the screen, then moves it 10 points up (patch 025)
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|game window stays where it opens|KeepFirstWindowPosition|y|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|keyboard on the game window|PhysicalKeyboard|y|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|mouse scale|RawMouseGameControllerScale|1.5|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|mouse with hidden cursor|RawMouseWhenCursorHidden|y|"
  "reg|y|Software\\Wine\\AppDefaults\\$GAME_EXE\\Mac Driver|button polling|ThreadCpuStats|n|"
  "reg|n|Software\\Wine\\AppDefaults\\$GAME_EXE\\X11 Driver|no pointer grab|GrabPointer|n|"
)
