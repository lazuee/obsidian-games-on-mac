#!/bin/bash
# Rebuilds mtld3d (athei/mtld3d, Rust) for the x86_64 engine from source: x86_64-unix/mtld3d.so
# plus d3d9.dll and mtld3d.dll for x86_64-windows and i386-windows. Patches named
# patches/0NN-mtld3d-*.patch apply to the mtld3d tree, in order. Without any, this is the
# upstream release code at MTLD3D_COMMIT.
# The first run needs MTLD3D_ACCEPT_MSVC_LICENSE=1: the Windows SDK and MSVC CRT that xwin
# downloads are Microsoft's, under Microsoft's license (only what the linker copies into the
# DLLs is redistributed).
set -euo pipefail
# --perf builds with mtld3d's frame telemetry (RUST_LOG=mtld3d::perf=info prints a report every 2 s)
# into $OG_ENGINE_WORK/mtld3d/stage and publishes nothing: prebuilt/ stays the shipped build.
perf=0
case "${1:-}" in
  --perf) perf=1 ;;
  '') ;;
  *) echo "usage: $0 [--perf]" >&2; exit 2 ;;
esac
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
cd "$HERE/.."
. "$HERE/lib.sh"
. "$HERE/lib-download.sh"
. "$HERE/lib-prebuilt.sh"

component=mtld3d
dest="$OG_PREBUILT/mtld3d" work="$OG_ENGINE_WORK/mtld3d"
case "$work" in *[[:space:]]*) prebuilt_die "OG_ENGINE_WORK must not contain whitespace (the MSVC include paths break on it)" ;; esac
command -v rustup >/dev/null || prebuilt_die "Needs rustup: brew install rustup"
patches=$(patch_list mtld3d || true)
manifest=$(patch_manifest mtld3d || true)

mkdir -p "$OG_ENGINE_WORK"
acquire_lock "$OG_ENGINE_WORK/mtld3d.lock" || prebuilt_die "Could not lock the work directory"
mkdir -p "$work"
work=$(cd "$work" && pwd -P)
src="$work/src-pristine" mingw="$work/mingw" engine_dir="$work/engine"
xwin="$work/xwin" xwin_tool="$work/xwin-tool" tree="$work/src-build"
sdk="$engine_dir"

# winebuild stamps the PEs as Wine builtins, and the shim's build script links unix_lib.o out
# of libwinecrt0.a. The rest of the engine is not needed.
prebuilt_engine "bin/winebuild:" "lib/wine/i386-windows/libwinecrt0.a:" "lib/wine/x86_64-windows/libwinecrt0.a:"
if ! prebuilt_cache_hit "$src" "$MTLD3D_SRC_SHA256" Makefile windows/Cargo.toml unix/Cargo.toml LICENSE; then
  prebuilt_extract "$src" "$MTLD3D_SRC_URL" "$MTLD3D_SRC_SHA256" '' -xzf
fi
# lld-link and llvm-lib: the MSVC-style linker and librarian the PE targets name.
if ! prebuilt_cache_hit "$mingw" "$MINGW_SHA256" bin/lld-link bin/llvm-lib; then
  prebuilt_extract "$mingw" "$MINGW_URL" "$MINGW_SHA256" '' -xJf
fi

rustup_targets=(i686-pc-windows-msvc x86_64-pc-windows-msvc x86_64-apple-darwin)
installed=$(rustup target list --installed --toolchain "$MTLD3D_RUST" 2>/dev/null || true)
need=0
for t in "${rustup_targets[@]}"; do grep -qx "$t" <<<"$installed" || need=1; done
# llvm-tools carries the llvm-readobj the export check below reads.
components=$(rustup component list --installed --toolchain "$MTLD3D_RUST" 2>/dev/null || true)
grep -q '^llvm-tools' <<<"$components" || need=1
if [ "$need" = 1 ]; then
  printf '[%s] installing Rust %s\n' "$component" "$MTLD3D_RUST"
  rustup toolchain install "$MTLD3D_RUST" --profile minimal --component llvm-tools \
    "${rustup_targets[@]/#/--target=}" || prebuilt_die "Could not install Rust $MTLD3D_RUST"
fi

if [ ! -f "$xwin/crt/lib/x86/msvcrt.lib" ] || [ ! -f "$xwin/sdk/lib/um/x86_64/kernel32.lib" ]; then
  [ "${MTLD3D_ACCEPT_MSVC_LICENSE:-}" = 1 ] ||
    prebuilt_die "The PE build needs the MSVC CRT and Windows SDK. Rerun with MTLD3D_ACCEPT_MSVC_LICENSE=1 to accept Microsoft's license and download them with xwin."
  if [ ! -x "$xwin_tool/bin/xwin" ]; then
    printf '[%s] installing xwin %s\n' "$component" "$MTLD3D_XWIN_VERSION"
    cargo "+$MTLD3D_RUST" install --locked "xwin@$MTLD3D_XWIN_VERSION" --root "$xwin_tool" ||
      prebuilt_die "Could not install xwin"
  fi
  printf '[%s] downloading the MSVC CRT %s and Windows SDK %s\n' "$component" "$MTLD3D_XWIN_CRT_VERSION" "$MTLD3D_XWIN_SDK_VERSION"
  rm -rf "$xwin" "$work/xwin-cache"
  "$xwin_tool/bin/xwin" --accept-license --arch x86,x86_64 --crt-version "$MTLD3D_XWIN_CRT_VERSION" \
    --sdk-version "$MTLD3D_XWIN_SDK_VERSION" --cache-dir "$work/xwin-cache" splat --output "$xwin" ||
    prebuilt_die "Could not download the MSVC CRT and Windows SDK"
  rm -rf "$work/xwin-cache"
fi

# Build a clone, so the pristine tree stays pristine.
rm -rf "$tree"
cp -c -R "$src" "$tree"
if [ -n "$patches" ]; then
  while IFS= read -r patch_file; do
    printf '[%s] applying patches/%s\n' "$component" "${patch_file##*/}"
    patch -d "$tree" -p1 --quiet --posix -f <"$patch_file" ||
      prebuilt_die "patch did not apply cleanly: patches/${patch_file##*/}"
  done <<<"$patches"
fi
# Upstream's cargo config names the SDK at /opt/xwin, which needs root. Point it at ours.
sed -i '' "s|/opt/xwin|$xwin|g" "$tree/windows/.cargo/config.toml"
! grep -q /opt/xwin "$tree/windows/.cargo/config.toml" || prebuilt_die "Could not point the cargo config at the SDK"

export PATH="$mingw/bin:$PATH" WINE_SDK="$sdk"
export CFLAGS=-DNDEBUG CXXFLAGS=-DNDEBUG  # production: no C/C++ assertions in snmalloc and zstd
if [ "$perf" = 1 ]; then export MTLD3D_PERF=1; fi
pe_out="$tree/windows/target" unix_out="$tree/unix/target/x86_64-apple-darwin/production"
printf '[%s] building the PE DLLs\n' "$component"
(
  cd "$tree/windows"
  for target in i686-pc-windows-msvc x86_64-pc-windows-msvc; do
    cargo "+$MTLD3D_RUST" build --profile production --target "$target" >"$work/build-$target.log" 2>&1 || {
      tail -30 "$work/build-$target.log" >&2
      exit 1
    }
  done
) || prebuilt_die "The PE build failed (logs: $work/build-*.log)"
printf '[%s] building mtld3d.so\n' "$component"
(
  cd "$tree/unix"
  cargo "+$MTLD3D_RUST" rustc --profile production --target x86_64-apple-darwin -p mtld3d-unix \
    --crate-type cdylib -- -C link-arg=-Wl,-install_name,@rpath/mtld3d.so >"$work/build-unix.log" 2>&1 || {
    tail -30 "$work/build-unix.log" >&2
    exit 1
  }
) || prebuilt_die "The unix build failed (log: $work/build-unix.log)"

stage_out="$work/stage"
rm -rf "$stage_out"
mkdir -p "$stage_out/x86_64-unix" "$stage_out/x86_64-windows" "$stage_out/i386-windows"
cp -c "$unix_out/libmtld3d_unix.dylib" "$stage_out/x86_64-unix/mtld3d.so"
for pair in x86_64-windows:x86_64-pc-windows-msvc i386-windows:i686-pc-windows-msvc; do
  for dll in d3d9 mtld3d; do
    cp "$pe_out/${pair#*:}/production/$dll.dll" "$stage_out/${pair%%:*}/$dll.dll"
  done
  # Wine resolves both through its builtin lookup: an unstamped d3d9.dll is "not found", and only
  # a builtin mtld3d.dll can reach the unix library.
  for dll in d3d9 mtld3d; do
    "$engine_dir/bin/winebuild" --builtin "$stage_out/${pair%%:*}/$dll.dll"
  done
done

# A DLL that lost an export, or a build that kept a C assertion, still links and then fails in
# the game. Check what the Makefile's gates check without running make.
readobj=$(find "$(rustc "+$MTLD3D_RUST" --print sysroot)/lib/rustlib" -name llvm-readobj -type f | head -n 1)
[ -x "$readobj" ] || prebuilt_die "No llvm-readobj in the Rust $MTLD3D_RUST toolchain"
for arch in x86_64 i386; do
  exports=$("$readobj" --coff-exports "$stage_out/$arch-windows/d3d9.dll" | awk '/Name:/ { print $2 }')
  grep -Eq '^_?Direct3DCreate9(@4)?$' <<<"$exports" || prebuilt_die "$arch-windows/d3d9.dll does not export Direct3DCreate9"
  for f in d3d9 mtld3d; do
    imports=$("$readobj" --coff-imports "$stage_out/$arch-windows/$f.dll")
    if grep -Eq 'Symbol: _w?assert \(' <<<"$imports"; then
      prebuilt_die "$arch-windows/$f.dll imports the C assertion handler: a C object was built without NDEBUG"
    fi
  done
done
imports=$(nm -u "$stage_out/x86_64-unix/mtld3d.so")
if grep -Eq '^_+assert_rtn$' <<<"$imports"; then
  prebuilt_die "x86_64-unix/mtld3d.so imports the C assertion handler: a C object was built without NDEBUG"
fi

if [ "$perf" = 1 ]; then
  printf '[%s] perf build staged in %s (not published)\n' "$component" "$stage_out"
  exit 0
fi

acquire_lock "$OG_PREBUILT.lock" || prebuilt_die "Could not lock prebuilt for publication"
stage_dir "$dest" || prebuilt_die "Could not stage $dest"
mkdir "$STAGE_DIR/x86_64-unix" "$STAGE_DIR/x86_64-windows" "$STAGE_DIR/i386-windows"
install -m 755 "$stage_out/x86_64-unix/mtld3d.so" "$STAGE_DIR/x86_64-unix/mtld3d.so"
codesign --force --sign - "$STAGE_DIR/x86_64-unix/mtld3d.so"
for arch in x86_64-windows i386-windows; do
  for dll in d3d9 mtld3d; do install -m 644 "$stage_out/$arch/$dll.dll" "$STAGE_DIR/$arch/$dll.dll"; done
done
cp "$src/LICENSE" "$STAGE_DIR/LICENSE"
{
  printf '%s\n' "$MTLD3D_VERSION"
  printf 'sources: athei/mtld3d %s (codeload tar.gz sha256 %s)\n' "$MTLD3D_COMMIT" "$MTLD3D_SRC_SHA256"
  printf 'built with Rust %s, production profile\n' "$MTLD3D_RUST"
  printf 'patches, in this order:\n%s\n' "${manifest:-  (none)}"
} >"$STAGE_DIR/VERSION"
(cd "$STAGE_DIR" && shasum -a 256 LICENSE VERSION i386-windows/* x86_64-unix/* x86_64-windows/* >SHA256SUMS)
manifest_sha=$(sha256 "$STAGE_DIR/SHA256SUMS")
publish_dir "$STAGE_DIR" "$dest" || prebuilt_die "Could not publish $dest"
printf '[%s] published %s\n' "$component" "$dest"
(cd "$dest" && cat SHA256SUMS)
if [ "$manifest_sha" != "$MTLD3D_MANIFEST_SHA256" ]; then
  printf 'Set MTLD3D_MANIFEST_SHA256=%s in scripts/config.sh.\n' "$manifest_sha" >&2
  exit 1
fi
