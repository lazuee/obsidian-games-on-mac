#!/bin/bash
# The experimental ARM64 runtime: its artifact inventory, verification and readiness. Source lib.sh
# (with OG_RUNTIME=arm64) and lib-wine.sh first. Nothing here reads or writes the Intel runtime.
# Selecting this runtime never makes it runnable: launch needs every check below to pass.

# Upstream pins, as runtime/arm64/audit_sources.py records them.
ARM64_FEX_COMMIT=4f9c1f1e36443d22d7655477e34f51b95b685bf1
ARM64_WINE_COMMIT=6a4bd25bb98dd0a840bef4a5ee8e8f4e07f3a987

# Built by runtime/arm64/build_helpers.py. Helpers are Unix shared libraries only: they are not
# the Windows translator DLLs, and nothing else in this file treats them as a runtime.
: "${OG_ARM64_HELPERS:=$OG_ROOT/build/arm64-helpers}"
# A Wine tree laid out like an engine (bin/, lib/wine/...). This repository builds none yet, so the
# runtime only gets one from here, and every file in it is checked before it is installed.
: "${OG_ARM64_ENGINE_SOURCE:=}"
ARM64_NOTICE_DIR=share/obsidian-games/arm64-helpers

# Helper artifacts: file in OG_ARM64_HELPERS | destination in the engine | kind. Each SHA-256 is the
# one in the artifact's inventory.json. Both are Unix libraries, so both go under aarch64-unix.
ARM64_HELPERS=(
  "libarm64ecfex.so|lib/wine/aarch64-unix/libarm64ecfex.so|macho-library"
  "libwow64fex.so|lib/wine/aarch64-unix/libwow64fex.so|macho-library"
)

# Components beyond the helpers: destination in the engine | kind | role. None is built here.
# The Windows translator and WoW64 files follow the pinned tree's dlls/xtajit64, dlls/wow64 and
# dlls/wow64win. dlls/xtajit64/cpu.c is a stub that reports "x64 emulation not implemented".
ARM64_COMPONENTS=(
  "bin/wine|macho-executable|Wine loader"
  "bin/wineserver|macho-executable|Wine server"
  "lib/wine/aarch64-unix/ntdll.so|macho-library|Unix side of ntdll"
  "lib/wine/aarch64-unix/win32u.so|macho-library|Unix side of win32u"
  "lib/wine/aarch64-unix/winemac.so|macho-library|macOS driver, Unix side"
  "lib/wine/aarch64-windows/ntdll.dll|pe-arm64|Windows ntdll"
  "lib/wine/aarch64-windows/wow64.dll|pe-arm64|WoW64 core"
  "lib/wine/aarch64-windows/wow64win.dll|pe-arm64|WoW64 window thunks"
  "lib/wine/aarch64-windows/xtajit64.dll|pe-arm64|x86-64 translator (ARM64EC)"
)

# arm64_kind_matches <file> <kind>: the CPU and type file(1) reports. Mach-O and PE headers do not
# name the CPU alone, so this is the check that matters.
arm64_kind_matches() {
  local description
  [ -f "$1" ] || return 1
  description=$(LC_ALL=C file -Lb "$1") || return 1
  case "$2:$description" in
    macho-library:Mach-O\ 64-bit\ dynamically\ linked\ shared\ library\ arm64) return 0 ;;
    macho-executable:Mach-O\ 64-bit\ executable\ arm64) return 0 ;;
    pe-arm64:*PE32+*'(DLL)'*'Aarch64'*) return 0 ;;
    *) return 1 ;;
  esac
}

# arm64_inventory_hash <inventory.json> <helper name>: the SHA-256 the artifact records for it
arm64_inventory_hash() {
  python3 -I -c 'import json, sys
print(json.load(open(sys.argv[1]))["helper_sha256"][sys.argv[2]])' "$1" "$2"
}

# arm64_provenance_problems <directory>: the license and the inventory of the pinned FEX source
arm64_provenance_problems() {
  local commit
  [ -s "$1/LICENSE" ] || echo "no LICENSE in $1"
  commit=$(python3 -I -c 'import json, sys
print(json.load(open(sys.argv[1]))["sources"]["fex"]["commit"])' "$1/inventory.json" 2>/dev/null) || commit=
  [ "$commit" = "$ARM64_FEX_COMMIT" ] || echo "$1/inventory.json is not for the pinned FEX commit $ARM64_FEX_COMMIT"
}

# arm64_helper_problem <file> <name> <inventory.json>: prints why the file is not that helper
arm64_helper_problem() {
  local file=$1 name=$2 inventory=$3 want actual symbols
  [ -f "$file" ] || { echo "missing $file"; return; }
  arm64_kind_matches "$file" macho-library ||
    { echo "not an ARM64 shared library: $file ($(LC_ALL=C file -b "$file"))"; return; }
  symbols=$(nm -gjU "$file" 2>/dev/null) || symbols=
  case $'\n'"$symbols"$'\n' in
    *$'\n___wine_unix_call_funcs\n'*) ;;
    *) echo "no Wine Unix call table: $file"; return ;;
  esac
  want=$(arm64_inventory_hash "$inventory" "$name" 2>/dev/null) || want=
  [ -n "$want" ] || { echo "$name has no SHA-256 in $inventory"; return; }
  actual=$(sha256 "$file")
  [ "$actual" = "$want" ] || echo "SHA-256 of $file is $actual; $inventory says $want"
}

# arm64_artifact_problems <artifact directory>: the helper build's output, as built
arm64_artifact_problems() {
  local dir=$1 row name dest kind
  [ -d "$dir" ] || { echo "no helper directory at $dir"; return; }
  arm64_provenance_problems "$dir"
  for row in "${ARM64_HELPERS[@]}"; do
    IFS='|' read -r name dest kind <<<"$row"
    arm64_helper_problem "$dir/$name" "$name" "$dir/inventory.json"
  done
}

# arm64_component_problems <engine root>: each required component, present with the right CPU
arm64_component_problems() {
  local root=$1 row path kind role
  for row in "${ARM64_COMPONENTS[@]}"; do
    IFS='|' read -r path kind role <<<"$row"
    arm64_kind_matches "$root/$path" "$kind" ||
      echo "missing or not $kind: $path ($role)"
  done
}

# arm64_engine_problems <engine root>: the helpers, their notices and every component, as installed
arm64_engine_problems() {
  local root=$1 share="$1/$ARM64_NOTICE_DIR" row name dest kind
  arm64_provenance_problems "$share"
  for row in "${ARM64_HELPERS[@]}"; do
    IFS='|' read -r name dest kind <<<"$row"
    arm64_helper_problem "$root/$dest" "$name" "$share/inventory.json"
  done
  arm64_component_problems "$root"
}

# arm64_stage_helpers <artifact directory> <staged engine>: copies the helpers and their notices
arm64_stage_helpers() {
  local dir=$1 stage=$2 row name dest kind
  mkdir -p "$stage/$ARM64_NOTICE_DIR"
  copy_atomic "$dir/LICENSE" "$stage/$ARM64_NOTICE_DIR/LICENSE" 644 || die "Could not stage the license."
  copy_atomic "$dir/inventory.json" "$stage/$ARM64_NOTICE_DIR/inventory.json" 644 ||
    die "Could not stage inventory.json."
  for row in "${ARM64_HELPERS[@]}"; do
    IFS='|' read -r name dest kind <<<"$row"
    mkdir -p "$stage/${dest%/*}"
    copy_atomic "$dir/$name" "$stage/$dest" 755 || die "Could not stage $name."
  done
}

# arm64_check: fills ARM64_ENGINE, ARM64_PREFIX, ARM64_GAME and ARM64_PROBLEMS. Reads only.
arm64_check() {
  local line kernel="$OG_PREFIX/drive_c/windows/system32/kernel32.dll"
  ARM64_PROBLEMS=() ARM64_ENGINE=missing ARM64_PREFIX=missing ARM64_GAME=missing
  if [ -e "$OG_ENGINE" ]; then
    ARM64_ENGINE=complete
    while IFS= read -r line; do
      [ -z "$line" ] || { ARM64_PROBLEMS+=("$line"); ARM64_ENGINE=incomplete; }
    done < <(arm64_engine_problems "$OG_ENGINE")
  else
    ARM64_PROBLEMS+=("no ARM64 engine installed: $OG_ENGINE")
  fi
  if [ -e "$kernel" ]; then
    if arm64_kind_matches "$kernel" pe-arm64; then
      ARM64_PREFIX=ok
    else
      ARM64_PREFIX=incompatible
      ARM64_PROBLEMS+=("the prefix is not ARM64 (kernel32.dll is not an ARM64 DLL): $OG_PREFIX")
    fi
  else
    ARM64_PROBLEMS+=("no ARM64 prefix: $OG_PREFIX")
  fi
  if [ -f "$OG_READY" ] && [ "$ARM64_PREFIX" = ok ] && game_ready; then ARM64_GAME=ok
  else ARM64_PROBLEMS+=("ROS: Origin is not installed in the ARM64 bottle"); fi
}

# arm64_launchable: every check passed. The helpers alone never are.
arm64_launchable() {
  arm64_check
  [ "$ARM64_ENGINE" = complete ] && [ "$ARM64_PREFIX" = ok ] && [ "$ARM64_GAME" = ok ] &&
    [ "${#ARM64_PROBLEMS[@]}" -eq 0 ]
}

# arm64_require_launchable: stops before Wine starts, and says what is missing
arm64_require_launchable() {
  local summary
  if arm64_launchable; then return 0; fi
  summary=$(printf '%s; ' "${ARM64_PROBLEMS[@]}")
  die "The ARM64 runtime is not ready, so nothing was started: ${summary%; }. See build.sh --arm64 status."
}

# arm64_report: the read-only status. Each line names one prerequisite; no line says the Intel
# engine is selected or ready.
arm64_report() {
  local artifacts line
  arm64_check
  echo "runtime=arm64"
  if [ ! -d "$OG_ARM64_HELPERS" ]; then artifacts=missing
  elif [ -n "$(arm64_artifact_problems "$OG_ARM64_HELPERS")" ]; then artifacts=invalid
  else artifacts=ok; fi
  echo "artifacts=$artifacts"
  echo "engine=$ARM64_ENGINE"
  case "$ARM64_PREFIX" in
    ok) [ "$ARM64_GAME" = ok ] && echo "bottle=ready" || echo "bottle=missing" ;;
    incompatible) echo "bottle=incompatible" ;;
    *) echo "bottle=missing" ;;
  esac
  if [ "$artifacts" != ok ]; then
    while IFS= read -r line; do [ -z "$line" ] || echo "artifact_problem=$line"; done \
      < <(arm64_artifact_problems "$OG_ARM64_HELPERS")
  fi
  if [ "${#ARM64_PROBLEMS[@]}" -gt 0 ]; then
    for line in "${ARM64_PROBLEMS[@]}"; do echo "problem=$line"; done
  fi
  if arm64_launchable; then echo "launch=ready"; else echo "launch=blocked"; fi
  # Not checked by any command here; launch stays blocked on them until they are verified.
  echo "unverified=a Wine loader that runs under macOS with signing authorization"
  echo "unverified=the graphics and audio stack"
  echo "unverified=protected gameplay with AlphaGuard"
}

# arm64_preflight: Apple silicon, the supported macOS and space. Runs before any write.
arm64_preflight() {
  local major free
  [ "$(uname -m)" = arm64 ] || die "The ARM64 runtime needs an Apple silicon Mac (this is $(uname -m))."
  major=$(sw_vers -productVersion | cut -d. -f1)
  [ "$major" -ge "${MACOS_MIN%%.*}" ] || die "Needs macOS $MACOS_MIN or newer (this is $(sw_vers -productVersion))."
  mkdir -p "$OG_SUPPORT" "$OG_CACHE"
  free=$(df -k "$OG_SUPPORT" | awk 'NR==2 {print $4}')
  [ "$free" -ge "$ENGINE_SPACE_KB" ] || die "Not enough free disk space for the ARM64 engine."
}

# arm64_require_artifacts <directory>: every helper and its notices, verified before anything is copied
arm64_require_artifacts() {
  local problems
  problems=$(arm64_artifact_problems "$1")
  [ -z "$problems" ] || die "The ARM64 helper artifacts are not usable: ${problems//$'\n'/; }. Build them into a new directory with python3 -B runtime/arm64/build_helpers.py --output DIR, then set OG_ARM64_HELPERS to DIR."
}

# arm64_require_source <Wine tree>: a tree that names every component the runtime needs
arm64_require_source() {
  local problems
  if [ -z "$1" ] || [ ! -d "$1" ]; then
    die "No ARM64 Wine engine to install. Set OG_ARM64_ENGINE_SOURCE to a Wine tree with bin/ and lib/wine/. This repository builds none yet (see runtime/arm64/README.md)."
  fi
  problems=$(arm64_component_problems "$1")
  [ -z "$problems" ] || die "The ARM64 Wine tree is incomplete: ${problems//$'\n'/; }. Nothing was installed."
}

# arm64_install_engine <Wine tree> <artifact directory>: stage, verify, then publish. An existing
# engine is replaced only after the new one is complete; a failed publish keeps it.
arm64_install_engine() {
  local source=$1 artifacts=$2 problems kernel="$OG_PREFIX/drive_c/windows/system32/kernel32.dll"
  if [ -e "$kernel" ] && ! arm64_kind_matches "$kernel" pe-arm64; then
    die "The existing prefix is not an ARM64 prefix. Keep it and use a separate one; nothing was changed."
  fi
  stage_dir "$OG_ENGINE"
  cp -cpR "$source/." "$STAGE_DIR/"
  arm64_stage_helpers "$artifacts" "$STAGE_DIR"
  problems=$(arm64_engine_problems "$STAGE_DIR")
  [ -z "$problems" ] || die "The staged ARM64 engine failed verification: ${problems//$'\n'/; }. Nothing was published."
  publish_dir "$STAGE_DIR" "$OG_ENGINE" || die "Could not replace the ARM64 engine. The previous one is kept."
}
