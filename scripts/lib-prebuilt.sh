#!/bin/bash
# Rebuild recipes for the patched Wine components. The build_prebuilt entry point owns the
# work directory and gives the helpers below their component-specific state via its locals.

prebuilt_die() { printf '[%s] %s\n' "$component" "$*" >&2; exit 1; }

prebuilt_cache_hit() { # <dir> <archive sha256> <required files relative to dir> ...
  local dir=$1 sum=$2 f
  shift 2
  [ -f "$dir/.archive-sha256" ] && grep -qxF "$sum" "$dir/.archive-sha256" || return 1
  for f in "$@"; do [ -s "$dir/$f" ] || return 1; done
}

prebuilt_extract() { # <dir> <url> <sha256> <local-copy-or-empty> <tar option> [members...]
  local dir=$1 url=$2 sum=$3 copy=$4 option=$5
  shift 5
  fetch_archive "$url" "$sum" "$copy" || prebuilt_die "Could not fetch $url"
  printf '[%s] unpacking %s\n' "$component" "${dir##*/}"
  rm -rf "$dir"
  mkdir "$dir"
  tar "$option" "$FETCHED" -C "$dir" --strip-components 1 "$@"
  # No cache hit if tar failed or was interrupted.
  printf '%s\n' "$sum" >"$dir/.archive-sha256"
}

prebuilt_engine() { # <engine archive path relative to wine/>:<pin name or empty> ...
  local row f pin want actual missing=0
  local -a files members
  files=() members=()
  for row in "$@"; do
    files+=("${row%%:*}") members+=("wine/${row%%:*}")
  done
  if ! prebuilt_cache_hit "$engine_dir" "$ENGINE_SHA256" "${files[@]}"; then
    prebuilt_extract "$engine_dir" "$ENGINE_URL" "$ENGINE_SHA256" '' -xJf "${members[@]}"
  fi
  for row in "$@"; do
    pin=${row#*:}
    [ -n "$pin" ] || continue
    f="${row%%:*}"
    want=${!pin:-}
    actual=$(sha256 "$engine_dir/$f") || prebuilt_die "Could not hash the engine's $f"
    if [ -z "$want" ]; then
      printf 'config.sh has no %s; the engine archive gives %s=%s (%s)\n' "$pin" "$pin" "$actual" "$f" >&2
      missing=1
    elif [ "$actual" != "$want" ]; then
      prebuilt_die "The engine's $f does not match $pin in config.sh (expected $want, got $actual). To unpack again, remove $engine_dir."
    fi
  done
  [ "$missing" = 0 ] || prebuilt_die "Add the missing checksums to config.sh, then run this again."
}

prebuilt_inputs() {
  if ! prebuilt_cache_hit "$src" "$WINE_SRC_SHA256" VERSION configure COPYING.LIB LICENSE ||
     ! grep -qxF "Wine version $WINE_VERSION" "$src/VERSION"; then
    prebuilt_extract "$src" "$WINE_SRC_URL" "$WINE_SRC_SHA256" "$WINE_SRC_CACHE" -xzf
  fi
  grep -qxF "Wine version $WINE_VERSION" "$src/VERSION" || prebuilt_die "Expected Wine version $WINE_VERSION in $src/VERSION"
  if ! prebuilt_cache_hit "$mingw" "$MINGW_SHA256" bin/x86_64-w64-mingw32-clang bin/i686-w64-mingw32-clang ||
     [ ! -x "$mingw/bin/x86_64-w64-mingw32-clang" ] || [ ! -x "$mingw/bin/i686-w64-mingw32-clang" ]; then
    prebuilt_extract "$mingw" "$MINGW_URL" "$MINGW_SHA256" '' -xJf
  fi
  case "$component" in
    ntdll) prebuilt_engine "lib/wine/x86_64-unix/ntdll.so:ENGINE_NTDLL_SHA256" ;;
    win32u) prebuilt_engine "lib/wine/x86_64-unix/win32u.so:ENGINE_WIN32U_SHA256" "lib/external/libfreetype.6.dylib:" ;;
    winemac) prebuilt_engine "lib/wine/x86_64-unix/ntdll.so:ENGINE_NTDLL_SHA256" "lib/wine/x86_64-unix/win32u.so:ENGINE_WIN32U_SHA256" \
      "lib/wine/x86_64-unix/winemac.so:ENGINE_WINEMAC_SHA256" \
      "lib/wine/x86_64-windows/winemac.drv:ENGINE_WINEMAC_PE64_SHA256" \
      "lib/wine/i386-windows/winemac.drv:ENGINE_WINEMAC_PE32_SHA256" ;;
    winecoreaudio) prebuilt_engine "lib/wine/x86_64-unix/winecoreaudio.so:ENGINE_WINECOREAUDIO_SHA256" ;;
    advapi32|user32|d3dcompiler|ws2_32) prebuilt_engine "lib/wine/x86_64-windows/$pe_name:ENGINE_${component_upper}_PE64_SHA256" \
      "lib/wine/i386-windows/$pe_name:ENGINE_${component_upper}_PE32_SHA256" ;;
  esac
}

prebuilt_sources() {
  local variant patch_file rel digest applied='' copy="$work/apply.patch"
  # Make fresh APFS clones, so we never configure or patch the pristine tree.
  for variant in stock patched; do
    rm -rf "$work/src-$variant"
    cp -c -R "$src" "$work/src-$variant"
  done
  while IFS= read -r patch_file; do
    rel="patches/${patch_file##*/}"
    printf '[%s] applying %s\n' "$component" "$rel"
    # Hash the working copy that patch reads, not a checkout file an editor could change.
    rm -f "$copy"
    cp "$patch_file" "$copy"
    digest=$(sha256 "$copy")
    applied="$applied  $rel sha256 $digest"$'\n'
    patch -d "$work/src-patched" -p1 --quiet --posix -f <"$copy" ||
      prebuilt_die "patch did not apply cleanly: $rel"
  done <<<"$patches"
  rm -f "$copy"
  [ "${applied%$'\n'}" = "$manifest" ] || prebuilt_die "The patches changed while preparing the build; try again"
  if [ "$component" = winemac ]; then
    # The blank cursor image must not be replaced by disabling the cursor plane: toggling it
    # drops fullscreen Metal out of direct presentation. Check code, not athei's comment.
    if grep -nE '^[[:space:]]*[^/*[:space:]].*(\[NSCursor (hide|unhide)\]|CGDisplay(Hide|Show)Cursor)' \
         "$work/src-patched/dlls/winemac.drv/"*.m "$work/src-patched/dlls/winemac.drv/"*.c; then
      prebuilt_die "The patched Mac driver hides the cursor by turning the cursor plane off"
    else
      [ "$?" = 1 ] || prebuilt_die "Could not check the Mac driver's cursor code"
    fi
  fi
}

prebuilt_toolchain() {
  local t bison
  # Target tools first as shims into llvm-mingw; its own bin goes last so it cannot replace host clang.
  rm -rf "$work/cross-bin"
  mkdir "$work/cross-bin"
  for t in "$mingw/bin/"x86_64-w64-mingw32-* "$mingw/bin/"i686-w64-mingw32-*; do
    [ -e "$t" ] || continue
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$t" >"$work/cross-bin/${t##*/}"
    chmod 755 "$work/cross-bin/${t##*/}"
  done
  bison=$(brew --prefix bison) || prebuilt_die "Needs Homebrew bison: brew install bison"
  export PATH="$work/cross-bin:$bison/bin:$PATH:$mingw/bin"  # flex: /usr/bin's
  # No object file times in the debug map, and lld uses zero PE link timestamps.
  export ZERO_AR_DATE=1 SOURCE_DATE_EPOCH=0
  case "$component" in
    ntdll|win32u) export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN" SDKROOT="$WINE_SDK" ;;
    winemac|winecoreaudio) export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN" ;;
  esac
  if [ "$component" = win32u ]; then
    # The engine's FreeType dylib, with Homebrew's headers (configure probes with -lfreetype).
    ft_inc=$(brew --prefix freetype) || prebuilt_die "Needs Homebrew freetype: brew install freetype"
    ft_inc="$ft_inc/include/freetype2"
    [ -f "$ft_inc/ft2build.h" ] || prebuilt_die "Needs Homebrew freetype headers at $ft_inc"
    rm -rf "$work/ft-lib"
    mkdir "$work/ft-lib"
    ln -s "$engine_dir/lib/external/libfreetype.6.dylib" "$work/ft-lib/libfreetype.dylib"
  fi
}

prebuilt_configure() { # <source-directory> (run from the variant's build directory)
  local configure="$1/configure"
  local -a opts cross
  opts=(--host=x86_64-apple-darwin --enable-archs=i386,x86_64 --with-coreaudio --with-mingw
    --without-gnutls --without-sdl --without-alsa --without-capi --without-cups --without-dbus
    --without-ffmpeg --without-fontconfig --without-gettext --without-gphoto --without-gssapi
    --without-gstreamer --without-hwloc --without-inotify --without-krb5 --without-netapi
    --without-oss --without-pcap --without-pcsclite --without-pulse --without-sane --without-udev
    --without-usb --without-v4l2 --without-vulkan --without-wayland --without-x)
  cross=(CC="clang -arch x86_64" CFLAGS="" x86_64_CC="$mingw/bin/x86_64-w64-mingw32-clang"
    i386_CC="$mingw/bin/i686-w64-mingw32-clang")
  case "$component" in
    ntdll|win32u)
      # Match the engine's unoptimized host build. The SDK pin keeps pipe2 out of the build.
      opts+=(--with-opencl --with-unwind)
      if [ "$component" = win32u ]; then
        opts+=(--with-freetype FREETYPE_CFLAGS="-I$ft_inc" FREETYPE_LIBS="-L$work/ft-lib -lfreetype"
          ac_cv_lib_soname_freetype="$ft_soname")
      else
        opts+=(--without-freetype)
      fi
      arch -x86_64 "$configure" "${opts[@]}" "${cross[@]}" CROSSCC="clang -arch x86_64" &&
        grep -qx '#define HAVE_LIBUNWIND 1' include/config.h &&
        grep -qx '/\* #undef HAVE_PIPE2 \*/' include/config.h || return 1
      if [ "$component" = win32u ]; then
        grep -qxF "#define SONAME_LIBFREETYPE \"$ft_soname\"" include/config.h
      fi
      ;;
    winemac|winecoreaudio|advapi32|user32|d3dcompiler|ws2_32)
      # x86_64 Wine tools run under Rosetta. Keep the PE paths independent of the build directory.
      "$configure" --build=x86_64-apple-darwin "${opts[@]}" "${cross[@]}" \
        --without-freetype --without-opencl --without-unwind \
        x86_64_CFLAGS="-g -O2 -ffile-prefix-map=$work=/$component" \
        i386_CFLAGS="-g -O2 -ffile-prefix-map=$work=/$component"
      ;;
  esac
}

prebuilt_make() { # <variant>
  local variant=$1 dir="$work/build-$1"
  local -a targets
  targets=()
  if [ -n "$unix_name" ]; then targets+=("$dll_dir/$unix_name"); fi
  if [ -n "$pe_name" ]; then targets+=("$dll_dir/x86_64-windows/$pe_name" "$dll_dir/i386-windows/$pe_name"); fi
  printf '[%s] building %s (log: %s/make.log)\n' "$component" "$variant" "$dir"
  rm -rf "$dir"
  mkdir "$dir"
  ( cd "$dir" && prebuilt_configure "$work/src-$variant" >configure.log 2>&1 &&
    if [ "$component" = winemac ]; then
      # Link-only engine copies; their install names already match, and make must not rebuild them.
      mkdir -p dlls/ntdll dlls/win32u &&
        cp "$engine_lib/x86_64-unix/ntdll.so" dlls/ntdll/ntdll.so &&
        cp "$engine_lib/x86_64-unix/win32u.so" dlls/win32u/win32u.so &&
        make -j"$ncpu" -o dlls/ntdll/ntdll.so -o dlls/win32u/win32u.so "${targets[@]}" >make.log 2>&1
    else
      make -j"$ncpu" "${targets[@]}" >make.log 2>&1
    fi ) || {
      tail -30 "$dir/configure.log" "$dir/make.log" >&2 || true
      prebuilt_die "The $variant build failed"
    }
}

# Capture tool output in the current shell so a failing tool is not masked by a diff of two
# empty process substitutions. Only compare after both tools have completed successfully.
prebuilt_compare() { # <left file> <right file> <facts function> [extra arguments to facts function...]
  local left=$1 right=$2 l r
  shift 2
  l=$("$@" "$left") || prebuilt_die "Could not inspect $left"
  r=$("$@" "$right") || prebuilt_die "Could not inspect $right"
  diff -u <(printf '%s\n' "$l") <(printf '%s\n' "$r") >&2
}

prebuilt_link_names() { otool -L "$1" | awk 'NR > 1 { print $1 }'; }
prebuilt_links() { otool -L "$1" | tail -n +2; }
prebuilt_unix_exports() { nm -gU "$1" | awk '{print $3}' | LC_ALL=C sort; }
prebuilt_unix_imports() { nm -u "$1"; }

prebuilt_check_win32u() {
  local e="$engine_lib/x86_64-unix/win32u.so" s="$stock/win32u.so" p="$patched/win32u.so" found
  prebuilt_compare "$e" "$s" prebuilt_link_names || prebuilt_die "The stock win32u.so links other libraries than the engine's: check the configure options"
  prebuilt_compare "$e" "$s" prebuilt_unix_exports || prebuilt_die "The stock win32u.so rebuild exports other symbols than the engine's"
  prebuilt_compare "$s" "$p" prebuilt_links || prebuilt_die "The patch changes win32u.so's linked libraries"
  prebuilt_compare "$s" "$p" prebuilt_unix_imports || prebuilt_die "The patch changes win32u.so's undefined symbols"
  cmp -s "$s" "$p" && prebuilt_die "The patches did not change win32u.so"
  # A stub syscall is a local symbol (t); the function is global (T).
  found=$(nm "$p" | awk '/ T _NtUserGetWindowBand$/ { ++n } END { print n+0 }')
  [ "$found" = 1 ] || prebuilt_die "The patched win32u.so has no NtUserGetWindowBand function"
}

prebuilt_pe_imports() { "$mingw/bin/llvm-readobj" --coff-imports "$1" | awk '/^ *(Name|Symbol):/' | LC_ALL=C sort; }
prebuilt_pe_exports() { "$mingw/bin/llvm-readobj" --coff-exports "$1" | awk '/^ *Name:/' | LC_ALL=C sort; }
prebuilt_pe_sections() { "$mingw/bin/llvm-objdump" -h "$1" | awk '$1 ~ /^[0-9]+$/ && $2 !~ /^\.(debug_|buildid)/ { print "section", $2 }'; }
prebuilt_pe_facts() { prebuilt_pe_imports "$1" && prebuilt_pe_sections "$1"; }
prebuilt_pe_text() { "$mingw/bin/llvm-objdump" -h "$1" | awk '$2 == ".text" { print $3 }'; }

prebuilt_pe_dll_facts() {
  # SEH: llvm-mingw links its own __C_specific_handler (which imports ntdll's RtlUnwind).
  # The user32 i386 runtime also provides _aulldiv, which the stock engine imports.
  local exceptions='__C_specific_handler|RtlUnwind'
  if [ "$component" = user32 ]; then exceptions="$exceptions|_aulldiv"; fi
  # d3dcompiler: the engine imports __chkstk (i386: _chkstk), llvm-mingw links its own; llvm-mingw
  # imports ucrtbase's wcslen, which the engine's build inlines.
  if [ "$component" = d3dcompiler ]; then exceptions="$exceptions|__chkstk|_chkstk|wcslen"; fi
  # Only the engine's 64-bit ws2_32 inlines wcslen. Stock and patched must still match exactly.
  if [[ "$1" = */x86_64-windows/ws2_32.dll ]]; then exceptions="$exceptions|wcslen"; fi
  prebuilt_pe_facts "$1" | awk -v names="$exceptions" '$0 !~ "^ *Symbol: (" names ") \\("'
}

prebuilt_check_pe() {
  local a f e s p si pi added removed e_text s_text p_text
  for a in x86_64 i386; do
    f="$a-windows/$pe_name"
    e="$engine_lib/$f" s="$stock/$f" p="$patched/$f"
    if [ "$component" = winemac ]; then
      prebuilt_compare "$e" "$s" prebuilt_pe_facts || prebuilt_die "The stock $f rebuild differs from the engine's in imports or sections"
      si=$(prebuilt_pe_imports "$s")
      pi=$(prebuilt_pe_imports "$p")
      added=$(LC_ALL=C comm -13 <(printf '%s\n' "$si") <(printf '%s\n' "$pi") |
        awk '$1 == "Symbol:" { print $2; next } { print }' | tr '\n' ' ')
      removed=$(LC_ALL=C comm -23 <(printf '%s\n' "$si") <(printf '%s\n' "$pi"))
      # the raw input thread (patch 007): CloseHandle CreateThread SetThreadDescription;
      # a Quit that asks the windows to close (patch 019): GetWindow IsWindowEnabled IsWindowVisible PostMessageW
      [ -z "$removed" ] &&
        [ "$added" = 'CloseHandle CreateThread GetWindow IsWindowEnabled IsWindowVisible PostMessageW SetThreadDescription ' ] ||
        prebuilt_die "The patched $f does not have just the stock imports and the calls of patches 007 and 019 (added: $added; removed: $removed)"
    else
      prebuilt_compare "$e" "$s" prebuilt_pe_dll_facts || prebuilt_die "The stock $f rebuild differs from the engine's in imports or sections"
      prebuilt_compare "$e" "$s" prebuilt_pe_exports || prebuilt_die "The stock $f rebuild differs from the engine's in exports"
      prebuilt_compare "$s" "$p" prebuilt_pe_imports || prebuilt_die "The patched $f changes stock imports"
      prebuilt_compare "$s" "$p" prebuilt_pe_exports || prebuilt_die "The patched $f changes stock exports"
      cmp -s "$s" "$p" && prebuilt_die "The patches did not change $f"
    fi
    e_text=$(prebuilt_pe_text "$e")
    s_text=$(prebuilt_pe_text "$s")
    p_text=$(prebuilt_pe_text "$p")
    printf '[%s] %s: checked against the engine (.text engine 0x%s, stock 0x%s, patched 0x%s)\n' \
      "$component" "$f" "$e_text" "$s_text" "$p_text"
  done
}

prebuilt_stage() { # <adjacent stage directory>
  local stage=$1 a sdk_version="${WINE_SDK##*/}" unsigned_sha
  if [ -n "$unix_name" ]; then
    install -m 755 "$patched/$unix_name" "$stage/$unix_name"
    # Keep symbols in ntdll / win32u for crash reports; strip the Mac driver's debug map.
    if [ "$component" = winemac ]; then strip -S -x "$stage/$unix_name"; fi
    codesign --force --sign - "$stage/$unix_name"
  fi
  if [ -n "$pe_name" ]; then
    for a in x86_64 i386; do
      mkdir "$stage/$a-windows"
      "$mingw/bin/llvm-strip" --strip-debug -o "$stage/$a-windows/$pe_name" "$patched/$a-windows/$pe_name"
      chmod 644 "$stage/$a-windows/$pe_name"
    done
  fi
  cp "$src/COPYING.LIB" "$src/LICENSE" "$stage/"
  {
    case "$component" in
      ntdll|win32u) printf "%s: Wine's %s (x86_64 unix side) for the %s engine\n" "$unix_name" "$component" "$ENGINE_NAME" ;;
      winemac) printf "winemac.so: Wine's Mac driver (x86_64 unix side) for the %s engine\n" "$ENGINE_NAME" ;;
      winecoreaudio) printf "winecoreaudio.so: Wine's CoreAudio driver (x86_64 unix side) for the %s engine\n" "$ENGINE_NAME" ;;
      advapi32|user32|d3dcompiler|ws2_32) printf "%s: Wine's %s (x86_64-windows and i386-windows) for the %s engine\n" "$pe_name" "$component" "$ENGINE_NAME" ;;
    esac
    wine_source_line
    case "$component" in
      ntdll|win32u)
        sdk_version=${sdk_version#MacOSX}
        unsigned_sha=$(sha256 "$patched/$unix_name")
        printf 'configured as the engine (athei/wine-build build-wine.sh), macOS %s SDK, unsigned sha256 %s\n' \
          "${sdk_version%.sdk}" "$unsigned_sha"
        ;;
      winemac) printf '%s\n' 'x86_64-windows/winemac.drv, i386-windows/winemac.drv: its PE sides, from the same build' ;;
    esac
    printf 'patches, in this order:\n%s\n' "$manifest"
  } >"$stage/VERSION"
}

prebuilt_verify_stage() { # <adjacent stage directory>
  local stage=$1 f kind current
  for f in COPYING.LIB LICENSE VERSION "${outputs[@]}"; do
    [ -s "$stage/$f" ] || prebuilt_die "Staged $f is missing or empty"
  done
  for f in "${outputs[@]}"; do
    kind=$(LC_ALL=C file -b "$stage/$f")
    case "$f:$kind" in
      *.so:Mach-O*'shared library x86_64'*) codesign --verify "$stage/$f" ;;
      x86_64-windows/*:PE32+*'(DLL)'*'x86-64'*|i386-windows/*:PE32\ *'(DLL)'*'Intel 80386'*) ;;
      *) prebuilt_die "Unexpected binary type in staged $f: $kind" ;;
    esac
  done
  current=$(patch_manifest "$component") || prebuilt_die "Could not recheck the patch manifest"
  [ "$manifest" = "$current" ] &&
    [ "$(awk 'show; /^patches, in this order:$/ { show=1 }' "$stage/VERSION")" = "$current" ] ||
    prebuilt_die "The staged patch manifest does not match the current patches; rebuild"
}

build_prebuilt() { # <ntdll|win32u|winemac|winecoreaudio|advapi32|user32|d3dcompiler|ws2_32>
  local component=$1 dest="$OG_PREBUILT/$1" work="$OG_ENGINE_WORK/$1"
  local src mingw engine_dir engine_lib dll_dir="dlls/$1" unix_name='' pe_name='' component_upper=''
  local stock patched patches manifest ncpu ft_inc ft_soname='@loader_path/../../external/libfreetype.6.dylib'
  local f digest
  local -a outputs
  outputs=()
  case "$component" in
    ntdll|win32u)
      unix_name="$component.so"
      [ -d "$WINE_SDK" ] || prebuilt_die "Needs the SDK at $WINE_SDK (the engine's; Command Line Tools)"
      ;;
    winemac) dll_dir=dlls/winemac.drv unix_name=winemac.so pe_name=winemac.drv ;;
    winecoreaudio) dll_dir=dlls/winecoreaudio.drv unix_name=winecoreaudio.so ;;
    advapi32) pe_name=advapi32.dll component_upper=ADVAPI32 ;;
    user32) pe_name=user32.dll component_upper=USER32 ;;
    ws2_32) pe_name=ws2_32.dll component_upper=WS2_32 ;;
    # d3dcompiler_47 builds d3dcompiler_43's sources (PARENTSRC); its patches change those
    d3dcompiler) dll_dir=dlls/d3dcompiler_47 pe_name=d3dcompiler_47.dll component_upper=D3DCOMPILER ;;
    *) prebuilt_die "Unknown component $component" ;;
  esac
  case "$work" in *[[:space:]]*) prebuilt_die "OG_ENGINE_WORK must not contain whitespace (Wine's makefiles break on it)" ;; esac
  patches=$(patch_list "$component") || prebuilt_die "No patches for $component: nothing to build"
  manifest=$(patch_manifest "$component") || prebuilt_die "Could not read the patch manifest"
  if [ -n "$unix_name" ]; then outputs+=("$unix_name"); fi
  if [ -n "$pe_name" ]; then outputs+=("x86_64-windows/$pe_name" "i386-windows/$pe_name"); fi

  mkdir -p "$OG_ENGINE_WORK"
  acquire_lock "$OG_ENGINE_WORK/$component.lock" || prebuilt_die "Could not lock the work directory"
  mkdir -p "$work"
  work=$(cd "$work" && pwd -P)
  case "$work" in *[[:space:]]*) prebuilt_die "The resolved work path must not contain whitespace: $work" ;; esac
  src="$work/src-pristine" mingw="$work/mingw" engine_dir="$work/engine" engine_lib="$work/engine/lib/wine"
  stock="$work/build-stock/$dll_dir" patched="$work/build-patched/$dll_dir"

  prebuilt_inputs
  prebuilt_sources
  prebuilt_toolchain
  ncpu=$(sysctl -n hw.ncpu)
  prebuilt_make stock
  prebuilt_make patched
  # ntdll's stock rebuild is for manual comparison; the other recipes check ABI here.
  if [ "$component" = win32u ]; then prebuilt_check_win32u; fi
  if [ -n "$pe_name" ]; then prebuilt_check_pe; fi

  # Keep packaging free to read the old output while the expensive build and ABI checks run.
  acquire_lock "$OG_PREBUILT.lock" || prebuilt_die "Could not lock prebuilt for publication"
  stage_dir "$dest" || prebuilt_die "Could not stage $dest"
  prebuilt_stage "$STAGE_DIR"
  prebuilt_verify_stage "$STAGE_DIR"
  publish_dir "$STAGE_DIR" "$dest" || prebuilt_die "Could not publish $dest"
  printf '[%s] published %s\n' "$component" "$dest"
  for f in "${outputs[@]}"; do
    digest=$(sha256 "$dest/$f")
    printf '[%s] %s sha256 %s\n' "$component" "$f" "$digest"
  done
}
