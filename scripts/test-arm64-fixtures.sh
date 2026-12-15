#!/bin/bash
# Disposable fixtures for test-arm64.sh, sourced there. They exercise selection, dispatch and
# verification only. A fixture is a tiny program or a PE header, never Wine or Windows code, so no
# result built on one is evidence of translation or gameplay. Needs FIXTURE_DIR (a temporary folder).

# fixture_macho <file> <arch> <library|executable>
fixture_macho() {
  local file=$1 arch=$2 kind=$3
  if [ "$kind" = library ]; then
    printf 'void *__wine_unix_call_funcs[1];\n' | xcrun clang -arch "$arch" -dynamiclib -x c - -o "$file"
  else
    xcrun clang -arch "$arch" -o "$file" "$FIXTURE_DIR/loader.c"
  fi
}

# fixture_pe <file> <machine as hex>: a DLL header with just the fields the checks read
fixture_pe() {
  python3 -I -c '
import struct, sys
dos = bytearray(64)
dos[0:2] = b"MZ"
struct.pack_into("<I", dos, 0x3c, 64)
coff = struct.pack("<HHIIIHH", int(sys.argv[2], 16), 1, 0, 0, 0, 112, 0x2022)
opt = bytearray(112)
struct.pack_into("<H", opt, 0, 0x20b)
open(sys.argv[1], "wb").write(bytes(dos) + b"PE\0\0" + coff + bytes(opt))' "$1" "$2"
}

# fixture_artifacts <directory>: helpers, license and an inventory.json that matches them
fixture_artifacts() {
  local dir=$1
  mkdir -p "$dir"
  printf 'Fixture notice. Not the FEX license.\n' >"$dir/LICENSE"
  fixture_macho "$dir/libarm64ecfex.so" arm64 library
  fixture_macho "$dir/libwow64fex.so" arm64 library
  python3 -I -c '
import hashlib, json, os, sys
dir, commit = sys.argv[1], sys.argv[2]
names = ["libarm64ecfex.so", "libwow64fex.so"]
sums = {n: hashlib.sha256(open(os.path.join(dir, n), "rb").read()).hexdigest() for n in names}
json.dump({"sources": {"fex": {"commit": commit}}, "helper_sha256": sums},
          open(os.path.join(dir, "inventory.json"), "w"), indent=2)' "$dir" "$ARM64_FEX_COMMIT"
}

# fixture_wine_tree <directory>: every component the runtime requires, each of its declared type
fixture_wine_tree() {
  local dir=$1 row path kind role
  for row in "${ARM64_COMPONENTS[@]}"; do
    IFS='|' read -r path kind role <<<"$row"
    mkdir -p "$dir/${path%/*}"
    case "$kind" in
      macho-executable) fixture_macho "$dir/$path" arm64 executable ;;
      macho-library) fixture_macho "$dir/$path" arm64 library ;;
      pe-arm64) fixture_pe "$dir/$path" aa64 ;;
      pe-arm64ec) fixture_pe "$dir/$path" a641 ;;
    esac
  done
}

# fixture_prefix <prefix> <kernel32 machine as hex>: a prefix Wine would have made, with the launcher
fixture_prefix() {
  local prefix=$1
  mkdir -p "$prefix/drive_c/windows/system32" "$prefix/drive_c/ObsidianGames/Launcher" "$prefix/dosdevices"
  ln -sfn ../drive_c "$prefix/dosdevices/c:"
  fixture_pe "$prefix/drive_c/windows/system32/kernel32.dll" "$2"
  touch "$prefix/drive_c/ObsidianGames/Launcher/obs_launcher.exe"
  cat >"$prefix/user.reg" <<'REG'
[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Launcher] 1
"DisplayIcon"="C:\\ObsidianGames\\Launcher\\obs_launcher.exe,0"
"InstallLocation"="C:\\ObsidianGames\\Launcher"
REG
}
