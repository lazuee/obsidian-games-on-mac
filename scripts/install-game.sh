#!/bin/bash
# Run the user's installer. Only clean up the scratch directory we created.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
. "$HERE/lib-wine.sh"
. "$HERE/lib-patches.sh"
. "$HERE/configure.sh"

# game_root <seconds>: the folder installs.json lists, as the launcher recorded it (InstallPath
# is the client folder ros64.exe is in). The launcher downloads the game there after the setup
# (into .partial) and unpacks it from there, so wait while that download is still moving (a
# .chunks file written in the last two minutes) or while none of the game is unpacked yet.
# Gives up after <seconds>.
game_root() {
  local install waited=0 limit=$1
  install=$(game_install)
  [ -n "$install" ] || { printf '\n'; return 0; }
  game_files() { find "$install" -type f -not -path "$install/.partial/*" -print -quit 2>/dev/null; }
  download_live() { find "$install/.partial" -type f -name '*.chunks' -newermt '-2 minutes' -print -quit 2>/dev/null; }
  while [ "$waited" -lt "$limit" ]; do
    if [ -n "$(download_live)" ]; then
      [ "$waited" -gt 0 ] || say "The game is still downloading (.partial); waiting for it to finish" >&2
    elif [ -z "$(game_files)" ] && [ -n "$(ls -A "$install/.partial" 2>/dev/null)" ]; then
      [ "$waited" -gt 0 ] || say "Only the launcher's download is there so far; waiting for the game" >&2
    else
      break
    fi
    sleep 5; waited=$((waited + 5))
  done
  printf '%s\n' "$install"
}

# make_installs_cache: installs.json for the launcher: every game file with its sha256 and the
# game's version (Software\Obsidian Games\Games\ros-origin -> Version), in the cache and copied to
# the user's AppData. The .partial folder is the launcher's download, not the game, so it is left
# out; a game that is still being unpacked would give an incomplete list.
make_installs_cache() {
  local version installs_cache root profile installs_dest
  version=$(game_version)
  [ -n "$version" ] || { warn "The launcher's registry entry has no Version (Software\\Obsidian Games\\Games\\ros-origin), so there is no installs.json."; return 0; }
  [[ "$version" != */* ]] || die "Invalid version in the game registry."
  mkdir -p "$OG_CACHE"
  installs_cache="$OG_CACHE/installs-$version.json"
  root=$(game_root "$GAME_WAIT_SECONDS")
  [ -n "$root" ] || { warn "The launcher's registry entry has no usable InstallPath (Software\\Obsidian Games\\Games\\ros-origin), so there is no installs.json."; return 0; }
  [ -d "$root" ] || { warn "The launcher's InstallPath ($root) is not there, so there is no installs.json."; return 0; }
  [ -n "$(find "$root" -type f -not -path "*/.partial/*" -print -quit 2>/dev/null)" ] ||
    { warn "$root holds no game files yet (only the launcher's download), so there is no installs.json."; return 0; }
  say "Hashing the game's files for installs.json (a minute)"
  write_atomic "$installs_cache" 644 python3 - "$root" "$version" "$GAME_ID" "$GAME_EXE" <<'PY'
import hashlib, json, os, sys
root, version, game, exe = sys.argv[1:]
files, total = {}, 0
for directory, dirs, names in os.walk(root):
    dirs[:] = [d for d in dirs if d != ".partial"]
    for name in names:
        if name in ("unins000.exe", "unins000.dat"):
            continue
        path = os.path.join(directory, name)
        with open(path, "rb") as file:
            files[os.path.relpath(path, root).replace(os.sep, "/")] = hashlib.sha256(file.read()).hexdigest()
        total += os.path.getsize(path)
json.dump({game: {"version": version, "files": files,
                  "executable": "x64/" + exe, "bytes": total}}, sys.stdout)
PY
  # The user's Roaming profile isn't necessarily named after their macOS user.
  for profile in "$OG_PREFIX"/drive_c/users/*/AppData/Roaming; do
    [ -d "$profile" ] || continue
    installs_dest="$profile/ObsidianGames/installs.json"
    mkdir -p "${installs_dest%/*}"
    copy_atomic "$installs_cache" "$installs_dest" 644
    return
  done
  warn "No Wine user profile found; installs.json remains in the cache."
}

# resolve_setup <zip|exe|folder>: sets SETUP_EXE (a zip is unpacked into the cache first)
resolve_setup() {
  local src=$1 why
  [[ "$src" = /* ]] || src="$PWD/$src"
  [ -e "$src" ] || die "$src is not there."
  if [ -d "$src" ]; then
    SETUP_EXE=$(find "$src" -maxdepth 3 -iname "$SETUP_PATTERN" -print -quit)
  else
    case "$(printf '%s' "$src" | tr '[:upper:]' '[:lower:]')" in
      *.zip)
        why=$(zip_problem "$src")
        [ -z "$why" ] || die "$why"
        step "Extracting $(basename "$src")"
        mkdir -p "$(dirname "$OG_GAME_SETUP")"
        GAME_WORK=$(mktemp -d "$OG_GAME_SETUP.XXXXXXXX")
        run ditto -x -k "$src" "$GAME_WORK" || die "The zip could not be extracted."
        SETUP_EXE=$(find "$GAME_WORK" -iname "$SETUP_PATTERN" -print -quit) ;;
      *.exe) SETUP_EXE=$src ;;
      *) die "Choose the downloaded zip (ros_origin_full_installer_….zip) or ROSOrigin-Full-Setup-….exe." ;;
    esac
  fi
  [ -n "${SETUP_EXE:-}" ] && [ -f "$SETUP_EXE" ] ||
    die "No ROSOrigin-Full-Setup….exe in $src. Download the installer zip from $DOWNLOAD_URL"
}

# check_setup: the setup is an Inno Setup disk-spanning one: the .exe names its data files, which
# sit next to it and carry its name (ROSOrigin-Full-Setup-1.32.exe -> ROSOrigin-Full-Setup-1.32-1.bin,
# -2.bin, …). Without them it starts and then asks for the next disk that is not there.
check_setup() {
  local exe=$1 dir prefix n part i
  dir=$(dirname "$exe")
  prefix=$(basename "$exe" .exe)
  # the last span present: the highest number, so a gap in the middle is seen below
  n=$(cd "$dir" && find . -maxdepth 1 -name "$prefix-[0-9]*.bin" -print 2>/dev/null |
      sed -n "s|^\./$prefix-\([0-9]*\)\.bin$|\1|p" | sort -n | tail -1)
  [ -n "$n" ] || die "Not an installer: its .bin files are not next to it. Choose the zip or its whole folder."
  # the spans are numbered without a gap (Inno names them 1, 2, 3, …)
  for i in $(seq 1 "$n"); do
    part="$dir/$prefix-$i.bin"
    [ -f "$part" ] || die "Not an installer: ${prefix}-$i.bin is missing. Extract the zip again."
  done
  log "$(basename "$exe") with $n data file(s) in $dir"
}

do_game() {
  phase "$APP_NAME"
  [ -n "${1:-}" ] || die "Which file? build.sh game <the downloaded zip or ROSOrigin-Full-Setup….exe>"
  wine_running && die "The launcher or a game is running. Quit it, then try again."
  # Readiness compares against prebuilt files, so recover interrupted builds first.
  prepare_prebuilt
  engine_ready || die "The Wine engine is not installed yet."
  resolve_setup "$1"
  step "Checking the setup's files"
  check_setup "$SETUP_EXE"
  step "Running the Obsidian Games setup"
  # /DIR is the game's folder, C:\ObsidianGames\RosOrigin (the setup's own default), fixed: no
  # wizard, so nobody changes it. The launcher's setup, which this one runs, takes no /DIR and
  # always goes into C:\ObsidianGames\Launcher (AppPaths.launcher, launch.sh). /LOG keeps
  # the reason a silent run only puts on disk ("source file corrupted" is how bad .bin show), in
  # the build cache, because a rollback deletes everything the setup made under drive_c. Its
  # directory must exist (Inno does not make one) and Z: is the Mac's /.
  local slog=$OG_SETUP_LOG
  run mkdir -p "$OG_BUILD"; run rm -f "$slog"
  # The setup's windows go under Obsidian Games.app's own Dock icon (no Dock icon of its own) and
  # cannot be minimized: patches/007. Each switch is an argument of its own: Wine quotes an
  # argument with spaces as one, and the setup then saw one unknown switch, showed its wizard and
  # let the user change the folder on its Destination Location page. /DIR has no
  # spaces, so it needs no quotes; /VERYSILENT shows no pages, /NOCANCEL leaves nothing to cancel.
  WINE_MAC_NO_DOCK=1 WINE_MAC_NO_MINIMIZE=1 WINE_MAC_ALWAYS_TOP=1 engine_wine "$SETUP_EXE" \
    "${SETUP_OPTIONS[@]}" "/LOG=Z:$slog" ||
    warn "The setup reported an error; checking what it installed."
  if [ -s "$slog" ]; then log "== setup log"; sed 's/^/  /' "$slog" >>"$OG_LOGFILE"; fi
  WINEPREFIX="$OG_PREFIX" "$OG_ENGINE/bin/wineserver" -w >/dev/null 2>&1 || true
  # both halves, by the paths the setup itself wrote (InstallPath for the game client, the
  # uninstall entry's DisplayIcon for the launcher), and on disk, not trusted: the setup exits 0
  # and writes both even when it never got there. The launcher is in a Launcher folder of its own,
  # or beside the game when the setup made no such folder.
  local install launcher; install=$(game_install); launcher=$(launcher_exe)
  [ -n "$install" ] && [ -d "$install" ] || { stop_wineserver; die "The setup did not finish: the game client is not on disk."; }
  [ -n "$launcher" ] && [ -f "$launcher" ] || {
    stop_wineserver
    die "The setup did not finish: there is no ${LAUNCHER_NAME}."
  }

  step "writing the bottle's Info.plist (for the launcher and the app)"
  write_bottle_plist
  step "Making the game's apps (ROS Origin, AlphaGuard, the launcher)"
  make_game_apps
  step "Writing installs.json for the launcher"
  make_installs_cache
  step "Configuring the registry for the launcher and the app"
  configure_settings
  engine_ready || die "The engine changed during setup. Run Update patches."
  write_atomic "$OG_READY" 644 echo "$APP_VERSION"
  step "The Obsidian Games setup is done"
  say "Done. Open Obsidian Games again to start the launcher."
  echo "@done"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  begin_install game
  do_game "${1:-}"
fi
