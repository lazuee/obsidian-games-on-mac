#!/bin/bash
# Prints the Wine components whose prebuilt/<component>/VERSION no longer matches the
# checkout: another patch series (by name, order or sha256), engine or Wine source.
# These are the components that scripts/build-<component>.sh must rebuild.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
. "$HERE/lib.sh"
for component in "${WINE_COMPONENTS[@]}"; do
  version="$OG_PREBUILT/$component/VERSION"
  expected=$(patch_manifest "$component") || { echo "$component"; continue; }
  if [ ! -f "$version" ] ||
     [ "$expected" != "$(awk '/^patches, in this order:$/ { list=1; next } list' "$version")" ] ||
     ! grep -qF "for the $ENGINE_NAME engine" "$version" ||
     ! grep -qxF "$(wine_source_line)" "$version"; then
    echo "$component"
  fi
done
