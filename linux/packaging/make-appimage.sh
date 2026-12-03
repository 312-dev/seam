#!/bin/sh
# Builds build/dist/Seam-VERSION-x86_64.AppImage and its .zsync.
#
# 1. `flutter build linux --release` with SEAM_DISTRIBUTION=appimage, so the
#    app offers its AppImage updater (lib/utils/self_update/). Arguments are
#    passed on to flutter, e.g. --build-name=2.12.0.
# 2. The bundle goes to AppDir/usr/bin (Flutter finds lib/ and data/ next to
#    its executable), with share/ from install-data.sh.
# 3. linuxdeploy copies in the libraries the bundle needs (libmpv and its
#    codecs, the indicator and secret libraries), except the ones every
#    desktop that runs Seam already has: glibc, graphics and X11 (its own
#    excludelist) and GTK 3 and WebKitGTK 4.1 with everything they link,
#    which must come from the system for theming, input methods and WebKit's
#    helper processes to work. It points each copied library's runpath at
#    the others, so no LD_LIBRARY_PATH leaks into programs Seam starts.
# 4. appimagetool packs it with the update information below and writes the
#    .zsync file that AppImageUpdate reads.
#
# Update information (https://github.com/AppImage/AppImageSpec/blob/master/draft.md#update-information):
# by default the latest GitHub release of Seam's repository, any asset named
# Seam-*x86_64.AppImage.zsync. SEAM_APPIMAGE_UPDATE_INFO replaces it, for a
# test feed (docs/linux.md).
#
# Needs: linuxdeploy and appimagetool (AppImages, from their GitHub releases;
# LINUXDEPLOY and APPIMAGETOOL name them, else they are looked up on PATH),
# zsyncmake (the zsync package), patchelf, and GTK 3 and WebKitGTK 4.1
# installed (their libraries decide what stays out).
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
linuxdeploy=${LINUXDEPLOY:-linuxdeploy-x86_64.AppImage}
appimagetool=${APPIMAGETOOL:-appimagetool-x86_64.AppImage}
update_info=${SEAM_APPIMAGE_UPDATE_INFO:-"gh-releases-zsync|GraysonCAdams|fluffychat|latest|Seam-*x86_64.AppImage.zsync"}
id=dev._312.seam.Seam
command -v zsyncmake >/dev/null || { echo "zsyncmake is missing (apt install zsync)" >&2; exit 1; }

cd "$repo"
flutter build linux --release --dart-define=SEAM_DISTRIBUTION=appimage "$@"
bundle=$repo/build/linux/x64/release/bundle
version=$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' "$bundle/data/flutter_assets/version.json")
dist=$repo/build/dist
appdir=$dist/AppDir
name=Seam-$version-x86_64.AppImage

rm -rf "$appdir"
mkdir -p "$appdir/usr/bin"
cp -a "$bundle/." "$appdir/usr/bin/"
"$repo/linux/packaging/install-data.sh" "$appdir/usr"

# GTK 3 and WebKitGTK 4.1, and every library they link: from the system.
set --
for root in libgtk-3.so.0 libwebkit2gtk-4.1.so.0; do
  path=$(ldconfig -p | awk -v l="$root" '$1 == l { print $NF; exit }')
  [ -n "$path" ] || { echo "$root is missing on this machine" >&2; exit 1; }
  for lib in "$path" $(ldd "$path" | awk '/=>/ { print $3 }'); do
    set -- "$@" --exclude-library="$(basename "$lib")"
  done
done

# NO_STRIP: the copied system libraries are stripped already.
NO_STRIP=1 "$linuxdeploy" --appdir "$appdir" \
  --executable "$appdir/usr/bin/seam" \
  --deploy-deps-only "$appdir/usr/bin/lib" \
  --desktop-file "$appdir/usr/share/applications/$id.desktop" \
  --icon-file "$appdir/usr/share/icons/hicolor/256x256/apps/$id.png" \
  "$@"

# linuxdeploy also copies the bundle's own plugin libraries to usr/lib and
# points the executable there alone; keep one copy, in the bundle.
for lib in "$appdir"/usr/bin/lib/*.so; do
  rm -f "$appdir/usr/lib/$(basename "$lib")"
done
patchelf --set-rpath '$ORIGIN/lib:$ORIGIN/../lib' "$appdir/usr/bin/seam"
# appimagetool checks AppStream data under this older name, and makes the
# AppImage's own icon (.DirIcon) from a PNG at the top.
ln -s "$id.metainfo.xml" "$appdir/usr/share/metainfo/$id.appdata.xml"
cp "$appdir/usr/share/icons/hicolor/256x256/apps/$id.png" "$appdir/$id.png"

cd "$dist"
rm -f "$name" "$name.zsync"
ARCH=x86_64 "$appimagetool" --updateinformation "$update_info" "$appdir" "$name"
rm -rf "$appdir"
echo "$dist/$name"
echo "$dist/$name.zsync"
