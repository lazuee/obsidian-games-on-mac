#!/bin/bash
# PATCH_FILES in config.sh is the inventory for packaging, installation and status.
# Store relative paths there: the exact same checks run against staged trees.

# Only checkouts are writable; never create lock files inside a signed app.
lock_prebuilt() {
  local component
  acquire_lock "$OG_PREBUILT.lock" || die "A component build is publishing prebuilt files."
  for component in "${PREBUILT_COMPONENTS[@]}"; do
    recover_dir "$OG_PREBUILT/$component"
  done
}

prepare_prebuilt() {
  if [ -d "$OG_PATCHES" ]; then lock_prebuilt; fi
  verify_prebuilt
}

# Neither the Mach-O magic nor the MZ header identifies the CPU. Check the
# library against its Wine destination, not the Mac running the installer.
wine_binary_matches() { # <file> <kind> <Wine directory>
  local description
  [ -f "$1" ] || return 1
  description=$(LC_ALL=C file -Lb "$1") || return 1
  case "$2:$3:$description" in
    macho:x86_64-unix:Mach-O*'shared library x86_64'*) return 0 ;;
    pe:x86_64-windows:PE32+*'(DLL)'*'x86-64'*) return 0 ;;
    pe:i386-windows:PE32\ *'(DLL)'*'Intel 80386'*) return 0 ;;
    *) return 1 ;;
  esac
}

verify_prebuilt() {
  local root=${1:-$OG_PREBUILT} row src rel kind mode stock target component expected actual version
  for row in "${PATCH_FILES[@]}"; do
    IFS='|' read -r src rel kind mode stock <<<"$row"
    target=${rel%/*}
    target=${target##*/}
    wine_binary_matches "$root/$src" "$kind" "$target" ||
      die "Missing or incompatible library for $target: $root/$src."
  done
  # An otherwise valid PE or Mach-O from a different mtld3d release can
  # disagree with its peers on the renderer protocol. Check packaged apps too.
  (cd "$root/mtld3d" && [ "$(head -n 1 VERSION)" = "$MTLD3D_VERSION" ] &&
    [ "$(sha256 SHA256SUMS)" = "$MTLD3D_MANIFEST_SHA256" ] &&
    shasum -a 256 -c -s SHA256SUMS) || die "Missing or mismatched mtld3d $MTLD3D_VERSION files."
  # Only a checkout ships the patch sources. Compare the entire ordered series,
  # including removals: checking each file with grep would accept stale extras.
  [ -d "$OG_PATCHES" ] || return 0
  for component in "${WINE_COMPONENTS[@]}"; do
    version="$root/$component/VERSION"
    expected=$(patch_manifest "$component") || die "Missing patches for $component."
    actual=$(awk '/^patches, in this order:$/ { list=1; next } list' "$version") || die "Cannot read $version."
    if [ "$expected" != "$actual" ] || ! grep -qF "for the $ENGINE_NAME engine" "$version" ||
       ! grep -qxF "$(wine_source_line)" "$version"; then
      die "$component is out of date; run scripts/build-$component.sh."
    fi
  done
}

# Wine marks both ARM64 and x86_64 prefixes as win64. An Intel wineboot
# cannot load an ARM64 kernel32.dll, even to update the prefix.
prefix_is_x86_64() {
  wine_binary_matches "$OG_PREFIX/drive_c/windows/system32/kernel32.dll" pe x86_64-windows
}

require_x86_64_prefix() {
  prefix_is_x86_64 || die "This engine needs an x86_64 Wine prefix. Keep the existing bottle and use a separate one."
}

# Under the bottle lock, before replacing the engine or patching either tree.
recover_and_check_bottle() {
  recover_dir "$OG_ENGINE"
  recover_dir "$OG_PREFIX"
  if [ -d "$OG_PREFIX/drive_c" ]; then
    require_x86_64_prefix
  elif [ -d "$OG_PREFIX" ] && [ -n "$(ls -A "$OG_PREFIX")" ]; then
    die "The existing prefix has no drive_c. Back up and move $OG_PREFIX before trying again."
  fi
}

engine_current() {
  [ -x "$OG_ENGINE/bin/wine" ] && [ -f "$OG_ENGINE/.eng-source" ] &&
    [ "$(<"$OG_ENGINE/.eng-source")" = "$ENGINE_SHA256:$ENGINE_LAYOUT" ]
}

patch_matches() {
  cmp -s "$1" "$2" && [ "$(stat -f %Lp "$2")" = "$3" ]
}

# unpatched_files [engine directory]
unpatched_files() {
  local row src rel kind mode stock dest engine=${1:-$OG_ENGINE}
  for row in "${PATCH_FILES[@]}"; do
    IFS='|' read -r src rel kind mode stock <<<"$row"
    dest="$engine/lib/wine/$rel"
    if ! patch_matches "$OG_PREBUILT/$src" "$dest" "$mode" || [ ! -f "$dest.stock" ]; then
      printf '%s\n' "$dest"
    fi
  done
}

engine_ready() { engine_current && prefix_is_x86_64 && [ -z "$(unpatched_files)" ]; }

# Check all originals before changing any file. Existing installs keep them
# beside the patched files. Do not mistake an unknown Wine build for our own.
engine_stock_ok() {
  local root=$1 row src rel kind mode stock file loader="$1/lib/wine/x86_64-unix/wine"
  [ -x "$root/bin/wine" ] && [ -x "$loader" ] && [ "$(sha256 "$loader")" = "$ENGINE_LOADER_SHA256" ] || return 1
  for row in "${PATCH_FILES[@]}"; do
    IFS='|' read -r src rel kind mode stock <<<"$row"
    file="$root/lib/wine/$rel"
    [ ! -f "$file.stock" ] || file=$file.stock
    [ -n "$stock" ] && [ -f "$file" ] && [ "$(sha256 "$file")" = "$stock" ] || return 1
  done
}

# Only patch the staged engine, after verifying every original.
apply_patches() {
  local root=$1 row src rel kind mode stock dest
  for row in "${PATCH_FILES[@]}"; do
    IFS='|' read -r src rel kind mode stock <<<"$row"
    dest="$root/$rel"
    if [ ! -f "$dest.stock" ]; then
      copy_atomic "$dest" "$dest.stock" "$mode" || die "Could not preserve $dest."
    fi
    patch_matches "$OG_PREBUILT/$src" "$dest" "$mode" || copy_atomic "$OG_PREBUILT/$src" "$dest" "$mode" ||
      die "Could not install $rel."
  done
}

publish_engine() {
  local staged=$STAGE_DIR
  engine_stock_ok "$staged" || die "The Wine engine does not match the expected build. Choose Install Engine."
  apply_patches "$staged/lib/wine"
  [ -z "$(unpatched_files "$staged")" ] || die "The staged Wine engine did not pass verification."
  publish_dir "$staged" "$OG_ENGINE" || die "Could not replace the Wine engine."
}

update_engine_files() {
  [ -n "$(unpatched_files)" ] || return 0
  # APFS clones are cheap; a failed copy/patch never modifies the working engine.
  stage_dir "$OG_ENGINE"
  cp -cpR "$OG_ENGINE/." "$STAGE_DIR/"
  publish_engine
}
