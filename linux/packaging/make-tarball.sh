#!/bin/sh
# Builds build/dist/seam-VERSION-linux-x86_64.tar.gz: `flutter build linux
# --release` with SEAM_DISTRIBUTION=tarball (the app then checks GitHub
# Releases for a newer tarball and says so; lib/utils/self_update/), packed
# as a seam-VERSION/ folder holding the bundle (the seam executable with its
# lib/ and data/) and share/ with the desktop entry, metainfo and icons. It
# uses the machine's own GTK, libmpv and other libraries; docs/linux.md
# lists them. Arguments are passed on to flutter, e.g. --build-name=2.12.0.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo"
flutter build linux --release --dart-define=SEAM_DISTRIBUTION=tarball "$@"
bundle=$repo/build/linux/x64/release/bundle
version=$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' "$bundle/data/flutter_assets/version.json")
dist=$repo/build/dist
name=seam-$version-linux-x86_64

stage=$dist/tarball/seam-$version
rm -rf "$dist/tarball"
mkdir -p "$stage"
cp -a "$bundle/." "$stage/"
"$repo/linux/packaging/install-data.sh" "$stage"

# Fixed owner, order and times, so the same bundle packs to the same bytes.
tar -C "$dist/tarball" --sort=name --owner=0 --group=0 --numeric-owner \
  --mtime="@$(git -C "$repo" log -1 --format=%ct)" \
  -cf - "seam-$version" | gzip -9n >"$dist/$name.tar.gz"
rm -rf "$dist/tarball"
echo "$dist/$name.tar.gz"
