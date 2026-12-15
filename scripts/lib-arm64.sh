#!/bin/bash
# The experimental ARM64 runtime's artifact inventory and component checks. Source lib.sh (with
# OG_RUNTIME=arm64) and lib-wine.sh first. Readiness is in lib-arm64-status.sh; installation is in
# lib-arm64-install.sh. Nothing here reads or writes the Intel runtime.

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
# dlls/wow64win. dlls/xtajit64 is configured for arm64ec, so its object is an ARM64EC module
# (COFF machine 0xa641). Its cpu.c is a stub that reports "x64 emulation not implemented".
ARM64_COMPONENTS=(
  "bin/wine|macho-executable|Wine loader"
  "bin/wineserver|macho-executable|Wine server"
  "lib/wine/aarch64-unix/ntdll.so|macho-library|Unix side of ntdll"
  "lib/wine/aarch64-unix/win32u.so|macho-library|Unix side of win32u"
  "lib/wine/aarch64-unix/winemac.so|macho-library|macOS driver, Unix side"
  "lib/wine/aarch64-windows/ntdll.dll|pe-arm64|Windows ntdll"
  "lib/wine/aarch64-windows/wow64.dll|pe-arm64|WoW64 core"
  "lib/wine/aarch64-windows/wow64win.dll|pe-arm64|WoW64 window thunks"
  "lib/wine/aarch64-windows/xtajit64.dll|pe-arm64ec|x86-64 translator (ARM64EC)"
)

# pe_machine_is <file> <machine as 0x-prefixed lowercase hex>: the COFF machine in a PE header.
# file(1) does not name ARM64EC reliably, so the header is read directly.
pe_machine_is() {
  local machine
  machine=$(python3 -I -c 'import struct, sys
d = open(sys.argv[1], "rb").read(4096)
off = struct.unpack_from("<I", d, 0x3c)[0]
print(hex(struct.unpack_from("<H", d, off + 4)[0]))' "$1" 2>/dev/null) || return 1
  [ "$machine" = "$2" ]
}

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
    pe-arm64ec:*) pe_machine_is "$1" 0xa641; return ;;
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
