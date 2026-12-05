#!/bin/sh
# Installs Seam's desktop entry, AppStream metainfo and hicolor icons under
# PREFIX/share, as every Linux package wants them: the tarball, the AppImage,
# the snap and the Flatpak all call this, so the files and icon sizes are
# listed once. The icons are the app icon from brand/ (brand/BRAND.md).
# Usage: linux/packaging/install-data.sh PREFIX   (run from anywhere)
set -eu
prefix=${1:?usage: install-data.sh PREFIX}
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
id=dev._312.seam.Seam

install -Dm644 "$here/$id.desktop" "$prefix/share/applications/$id.desktop"
install -Dm644 "$here/$id.metainfo.xml" "$prefix/share/metainfo/$id.metainfo.xml"
for px in 16 24 32 48 64 128 256 512; do
  install -Dm644 "$repo/brand/png/seam-app-icon-$px.png" \
    "$prefix/share/icons/hicolor/${px}x$px/apps/$id.png"
done
install -Dm644 "$repo/brand/svg/seam-app-icon.svg" \
  "$prefix/share/icons/hicolor/scalable/apps/$id.svg"
