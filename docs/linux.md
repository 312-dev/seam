# Seam on Linux

Four packages, all x86_64, all from one `flutter build linux --release`:

| Package | Made by | Updated by | `SEAM_DISTRIBUTION` |
|---|---|---|---|
| `.tar.gz` | `linux/packaging/make-tarball.sh` | Seam tells, the user downloads (Settings > Updates) | `tarball` |
| AppImage | `linux/packaging/make-appimage.sh` | AppImageUpdate, from Seam (Settings > Updates) | `appimage` |
| Snap | `snap/snapcraft.yaml` | the Snap Store | `snap` |
| Flatpak | `flatpak/flatpak-flutter.yml` | Flathub | `flatpak` |

The executable is `seam`. The application ID, `dev._312.seam.Seam`, is the GTK application ID
(`linux/CMakeLists.txt`), the Flathub ID, the name of the desktop entry, metainfo and icons in
`linux/packaging/`, and so the Wayland app ID that ties the window to its icon. It maps to
seam.312.dev: Flathub IDs turn a domain component that starts with a digit into `_312`
([Flathub requirements](https://docs.flathub.org/docs/for-app-authors/requirements), "Application
ID"). Seam's data lives in `~/.local/share/dev._312.seam.Seam`.

`linux/packaging/install-data.sh PREFIX` installs the desktop entry, the AppStream metainfo and the
hicolor icons (`brand/png/seam-app-icon-*.png` and `brand/svg/seam-app-icon.svg`); every package
calls it. The metainfo's screenshots are `linux/packaging/screenshots/`, linked by their
raw.githubusercontent.com URL on this branch: point them at the release tag before publishing.

## Title bar

Where the desktop expects windows to decorate themselves, Seam's own header is the title bar, as
on Windows: the window has no GTK title bar, and the app draws the window buttons in its header
(`WindowsChrome` with `LinuxTitleBar`, `lib/utils/linux_title_bar.dart`). That is GNOME Shell on
X11, and on Wayland any compositor that does not offer server-side decorations (Mutter does not,
KWin does), the same test GTK makes for a window without a title bar of its own
(`title_bar_use_client_side` in `linux/title_bar.cc`). Everywhere else, and whenever `GTK_CSD` is
set to anything but `1`, the window manager draws its usual title bar and the app draws no buttons.

In the self-decorated case:

- The buttons are GNOME's (libadwaita's `windowcontrols`: 24 round, faint fill, 16 symbolic
  glyph) and follow `gtk-decoration-layout`: which of minimize, maximize and close show, and at
  which end. Buttons at the left end sit in the window's top left corner, before the chat list's
  title; with the spaces rail showing they sit over its column, centred while they fit in it, and
  its tiles start below the header. A change of the setting applies at once.
- Dragging an empty part of the header moves the window; a double, middle or right click does what
  `gtk-titlebar-double-click`, `-middle-click` and `-right-click` say (by default maximize or
  restore, nothing, and GNOME's window menu).
- The handy_window plugin turns the window into a libhandy `HdyWindow`: rounded corners, the
  shadow, and GTK's resize borders around the window.

The runner reads the settings and opens the window menu over the `dev.seam/title_bar` channel.
`test/mockups/linux_title_bar_built_test.dart` renders the header for three layouts.

## Building

Ubuntu 24.04 packages for the build:

    sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev \
      libsecret-1-dev libjsoncpp-dev libmpv-dev libjack-jackd2-dev libhandy-1-dev \
      libayatana-appindicator3-dev libwebkit2gtk-4.1-dev

(`libjack-jackd2-dev` only stops `libmpv-dev` from swapping JACK 2 for JACK 1.) Rust for
`flutter_vodozemac`: `rustup` with the minimal profile is enough. Flutter is the release in
`.fvmrc`. Then `flutter pub get`, `flutter gen-l10n` and the package script.

The build does not look for a JDK (`CMAKE_DISABLE_FIND_PACKAGE_JNI` in `linux/CMakeLists.txt`):
otherwise the `jni` plugin builds `libdartjni.so` against the build machine's `libjvm.so`.

## What the machine needs

The tarball uses the system's libraries: GTK 3, WebKitGTK 4.1, libmpv 2, libsecret, libhandy 1
and libayatana-appindicator3 (on Ubuntu and Debian: `libgtk-3-0 libwebkit2gtk-4.1-0 libmpv2
libsecret-1-0 libhandy-1-0 libayatana-appindicator3-1`). The AppImage carries everything except
GTK 3 and WebKitGTK 4.1 and what they link (`make-appimage.sh` says why). Both need:

- a Secret Service (GNOME Keyring, KWallet 5.97 or later) for the database key; without one, or
  with the keyring locked, Seam keeps its database unencrypted and says so in a notification;
- xdg-desktop-portal for saving a file (file_picker asks the portal);
- FUSE 2 (`libfuse2`) to run the AppImage, or `--appimage-extract-and-run`.

## Updates of the direct downloads

`lib/utils/self_update/` decides per build: `SelfUpdater.instance` is the AppImage, tarball,
Windows direct download or macOS Developer ID backend, or `UnavailableUpdater` for every store
build. The snap and Flatpak are built with `SEAM_DISTRIBUTION=snap` and `flatpak`, constants under
which both Linux backends are compiled out; a Linux build without the define counts as a store
build too. Settings > Updates (shown only when `isAvailable`) has "Check for updates
automatically" (`AppSettings.checkForUpdates`) and "Check now". With automatic checks on, the
chat list checks once a day at start and shows a banner for a new version.

Both Linux backends ask GitHub for the latest release of Seam's repository and offer it when its
version differs from the running one and it carries the package's file (`seam-*-linux-x86_64.tar.gz`
or `Seam-*x86_64.AppImage`). The tarball only opens the release page. The AppImage carries the
update information `gh-releases-zsync|312-dev|seam|latest|Seam-*x86_64.AppImage.zsync`
([AppImage update information](https://docs.appimage.org/packaging-guide/optional/updates.html),
[spec](https://github.com/AppImage/AppImageSpec/blob/master/draft.md#update-information)), and the
release must carry the `.zsync` file `make-appimage.sh` writes next to it. To update, Seam runs
`appimageupdatetool -O` on its own file (found on PATH, or as an AppImage in ~/Applications or
next to Seam's file): zsync downloads only the changed blocks, checks every block and the whole
file against the `.zsync`, and writes the result over the old file, keeping the previous one as
`<file>.zs-old`. A mismatch leaves the old file alone (Seam deletes the partial download).
Seam then offers to restart into it. Without `appimageupdatetool` it starts the
AppImageUpdate window if it finds one, or opens AppImageUpdate's download page.

The AppImage is not signed. Signing (`appimagetool --sign`) makes AppImageUpdate refuse an update
signed by another key; that needs a GPG key kept for releases.

### Testing updates

Two defines point a build at a local feed instead of GitHub: `SEAM_UPDATE_FEED_URL` (a copy of the
release JSON) and, for the AppImage, `SEAM_APPIMAGE_UPDATE_INFO` in `make-appimage.sh`'s
environment (a `zsync|http://...` URL). Build version N and version N+1 (`--build-name`), serve
N+1's AppImage, its `.zsync` and a `releases/latest.json` naming it with
`python3 -m http.server`, start N and take the update.

## Snap

    sudo snap install snapcraft --classic
    sudo snap install gnome-46-2404-sdk   # destructive mode as a normal user cannot install it
    snapcraft pack --destructive-mode   # on Ubuntu 24.04; otherwise `snapcraft pack` in an LXD or Multipass VM
    sudo snap install --dangerous seam_*.snap
    snap connect seam:password-manager-service

The part clones the Flutter release in `.fvmrc` unless `SEAM_FLUTTER_SDK` points at an existing
SDK, and installs Rust into the part unless `cargo` is on snapcraft's own PATH (it does not pass
the caller's through). GTK, WebKitGTK and most libraries come from the gnome-46-2404 content snap
(the `gnome` extension); libmpv is staged, with links for the libblas and liblapack it pulls in.

The snap opens on Wayland whenever a Wayland socket exists; `DISABLE_WAYLAND=1` makes it use X11.
Without `password-manager-service` connected, Seam cannot reach the Secret Service and keeps its
database unencrypted (it says so on start).

Publishing: the snap is registered as `seam` (https://snapcraft.io/seam) to the 312dev Snapcraft
account (Ubuntu One; credentials in 1Password). `snapcraft upload --release=stable seam_*.snap`
publishes a build. The listing's icon, banner and screenshots are set in the store, not in the
snap. Automatic connection of `password-manager-service` is requested in the Snapcraft forum.

## Flathub

Flathub builds from source with no network ([requirements](https://docs.flathub.org/docs/for-app-authors/requirements)),
so every pub package, crate and the Flutter SDK must be a manifest source. flatpak-flutter
([repository](https://github.com/TheAppgineer/flatpak-flutter), listed in
[Flutter's Linux deployment guide](https://docs.flutter.dev/deployment/linux)) writes them:

    cp flatpak/flatpak-flutter.yml flatpak/foreign.json <work dir>/
    git clone --depth 1 https://github.com/flathub/shared-modules.git <work dir>/shared-modules
    cd <work dir> && flatpak-flutter.py --app-module seam flatpak-flutter.yml
    flatpak-builder --user --force-clean --repo=repo build-dir dev._312.seam.Seam.yml

It produces `dev._312.seam.Seam.yml` and `generated/`: pub and cargo sources (vodozemac through
cargokit), the Flutter SDK and rustup modules, and patches for the downloads it knows about. It
clones the source at the `commit` (or `tag`) the input names; a `branch` key is ignored and it
takes the default branch, so the input pins a commit. On Flathub, `shared-modules` is a git
submodule of the app's repository. The build needs org.gnome.Sdk//51 and
org.freedesktop.Sdk.Extension.llvm22//26.08 (clang for Flutter's Linux runner).

SQLite: Seam's own module builds SQLCipher from source as `/app/lib/libsqlcipher.so` (no soname,
linked with `-Bsymbolic`, so it never stands in for the runtime's libsqlite3 that GTK loads), and
the app module points the sqlite3 build hook at that path (`source: system`). `foreign.json` names
sqlite3 with no sources, so flatpak-flutter does not add the hook's prebuilt library.

The database key: flutter_secure_storage opens the Secret Service over D-Bus, not the Secret
portal, so the manifest has `--talk-name=org.freedesktop.secrets`; without it the keyring reads as
locked and the database stays unencrypted.

Publishing: the generated manifest and its source files go to a pull request against
flathub/flathub (new-pr branch), with `flathub.json`. After it is accepted, verify the app in the
Flathub developer portal: seam.312.dev serves the token at
`https://seam.312.dev/.well-known/org.flathub.VerifiedApps.txt`
([verification](https://docs.flathub.org/docs/for-app-authors/verification)).

## Linux gaps

- No inline video player: `PlatformInfos.supportsVideoPlayer` is false on Linux, so a video shows
  its poster and a download button.
- No voice recording (`platformCanRecord` is mobile and macOS only), no app lock, no push: like
  Windows, notifications come only while Seam runs.
- Several copies can run at once (`G_APPLICATION_NON_UNIQUE` in `linux/my_application.cc`); the
  Windows build has a single-instance lock.
- The tray (`tray_manager`) is Windows-only, but its library links libayatana-appindicator3, so
  that library must be present.
