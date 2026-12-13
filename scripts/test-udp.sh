#!/bin/bash
# Optional offline test with a real engine. Use only the pinned archives cached by a Wine build.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
. "$HERE/lib-patches.sh"

work=$(mktemp -d)
work=$(cd "$work" && pwd -P)
wine="$work/wine/bin"
sandbox=(env -i HOME="$work/home" TMPDIR="$work/tmp/" PATH="$wine:/usr/bin:/bin"
  WINEPREFIX="$work/prefix" WINEDEBUG=-all WINEMSYNC=1
  WINEDLLOVERRIDES="winemac.drv,winemenubuilder.exe,mscoree,mshtml=")
finish() {
  if [ -d "$work/prefix" ]; then
    "${sandbox[@]}" "$wine/wineserver" -k 2>/dev/null || true
    "${sandbox[@]}" "$wine/wineserver" -w || true
  fi
  rm -rf "$work"
}
trap finish EXIT

unpack() {
  local archive="$OG_DOWNLOADS/$2/${1##*/}"
  if [ ! -f "$archive" ] || [ "$(sha256 "$archive")" != "$2" ]; then
    echo "Missing or damaged $archive. Run scripts/build-ws2_32.sh first." >&2
    exit 1
  fi
  mkdir "$work/$3"
  tar -xJf "$archive" -C "$work/$3" --strip-components 1
}

OG_LOGS="$work/logs"
verify_prebuilt
unpack "$ENGINE_URL" "$ENGINE_SHA256" wine
unpack "$MINGW_URL" "$MINGW_SHA256" mingw
engine_stock_ok "$work/wine" || die 'Unexpected Wine engine.'
apply_patches "$work/wine/lib/wine"
mkdir "$work/home" "$work/tmp" "$work/prefix"
cd "$work"
for arch in x86_64 i686; do
  "$work/mingw/bin/$arch-w64-mingw32-clang" -Wall -Wextra -Werror -O2 "$HERE/test-udp.c" -lws2_32 -o "$arch.exe"
  "${sandbox[@]}" "$wine/wine" "$work/$arch.exe" 2>wine.log || { tail -30 wine.log >&2; exit 1; }
  echo "  ok   $arch dual-stack UDP, reset ioctl, loopback and socket scope"
done
