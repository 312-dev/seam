#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Builds Seam for macOS as a disk image for download outside the Mac App
# Store: archives the app with Sparkle in it (SEAM_DIRECT_DOWNLOAD=1, see
# macos/Runner/Configs/AppInfo.xcconfig and scripts/embed-sparkle.sh), exports
# it signed with the team's Developer ID Application certificate, has Apple
# notarize the app and the disk image, and staples both tickets.
#
# Run it from the repository root where codesign can reach a keychain that
# holds the certificate and its private key (on a Mac in use, a login
# session):
#
#   ASC_KEY_PATH=/path/AuthKey_XXXX.p8 ASC_KEY_ID=XXXX ASC_ISSUER_ID=<uuid> \
#     scripts/package-macos-dmg.sh [--build-number N] [--notary-timeout T] \
#       [--dmg-only APP]
#
# The three ASC_ variables name an App Store Connect API key; Xcode uses it to
# download the provisioning profiles when they are not installed, and
# notarytool to submit. --notary-timeout bounds each wait for Apple's verdict
# (notarytool's --timeout, such as 45m); without it the wait has no limit.
# --dmg-only skips
# the build and signing and wraps an existing APP in a disk image, unsigned
# and not notarized, to check the image's layout.
#
# Output: build/macos-dmg/Seam-<version>.dmg and its SHA-256 beside it.

set -euo pipefail

build_number=""
notary_timeout=""
dmg_only=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-number) build_number="$2"; shift 2 ;;
    --notary-timeout) notary_timeout="$2"; shift 2 ;;
    --dmg-only) dmg_only="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

out=build/macos-dmg
archive="$out/Seam.xcarchive"
export_dir="$out/export"
rm -rf "$out"
mkdir -p "$out"

# Wraps the app at $1 in a compressed disk image at $2, beside a link to
# /Applications to drag it onto.
make_dmg() {
  local app="$1" dmg="$2" stage
  stage="$(mktemp -d)"
  cp -R "$app" "$stage/"
  ln -s /Applications "$stage/Applications"
  hdiutil create -volname Seam -srcfolder "$stage" -fs HFS+ -format UDZO \
    -ov "$dmg"
  rm -rf "$stage"
}

app_version() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$1/Contents/Info.plist"
}

if [[ -n "$dmg_only" ]]; then
  dmg="$out/Seam-$(app_version "$dmg_only").dmg"
  make_dmg "$dmg_only" "$dmg"
  shasum -a 256 "$dmg" | tee "$dmg.sha256"
  exit 0
fi

: "${ASC_KEY_PATH:?the path of the App Store Connect API key}"
: "${ASC_KEY_ID:?the id of the App Store Connect API key}"
: "${ASC_ISSUER_ID:?the issuer id of the App Store Connect API key}"
xcode_auth=(-allowProvisioningUpdates
  -authenticationKeyPath "$ASC_KEY_PATH"
  -authenticationKeyID "$ASC_KEY_ID"
  -authenticationKeyIssuerID "$ASC_ISSUER_ID")
notary_auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID"
  --issuer "$ASC_ISSUER_ID" --wait
  ${notary_timeout:+--timeout "$notary_timeout"})

# Sparkle's release archive, checked against the SHA-256 its GitHub release
# publishes. It holds Sparkle.framework, which the build links and embeds.
sparkle_version=2.10.1
sparkle_sha256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
sparkle_dir=build/sparkle
if [[ "$(cat "$sparkle_dir/VERSION" 2>/dev/null)" != "$sparkle_version" ]]; then
  rm -rf "$sparkle_dir"
  mkdir -p "$sparkle_dir"
  curl -fsSL -o "$sparkle_dir/Sparkle.tar.xz" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
  echo "$sparkle_sha256  $sparkle_dir/Sparkle.tar.xz" | shasum -a 256 -c -
  tar -xf "$sparkle_dir/Sparkle.tar.xz" -C "$sparkle_dir"
  rm "$sparkle_dir/Sparkle.tar.xz"
  echo "$sparkle_version" > "$sparkle_dir/VERSION"
fi

# Apple notarizes only code built with the hardened runtime, which the Mac App
# Store build does not need, so it is switched on for this archive alone.
#
# The archive is signed by hand with the Developer ID identity and the two
# Developer ID provisioning profiles that the export options name, so that a
# machine holding only that identity, such as a CI runner, can build it. The
# app claims keychain-access-groups, which Xcode signs only with a profile;
# SEAM_RUNNER_PROFILE and SEAM_SHARE_PROFILE are each target's
# PROVISIONING_PROFILE_SPECIFIER in the project.
identity="Developer ID Application: 312.dev LLC (8MRX27GBLK)"
fvm flutter build macos --config-only --release \
  ${build_number:+--build-number="$build_number"}
xcodebuild archive -workspace macos/Runner.xcworkspace -scheme Runner \
  -configuration Release -destination 'generic/platform=macOS' \
  -archivePath "$archive" -derivedDataPath build/macos-signed-dd \
  SEAM_DIRECT_DOWNLOAD=1 ENABLE_HARDENED_RUNTIME=YES \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" \
  SEAM_RUNNER_PROFILE="Seam Developer ID" \
  SEAM_SHARE_PROFILE="Seam Share Developer ID" \
  OTHER_CODE_SIGN_FLAGS=--timestamp "${xcode_auth[@]}"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" \
  -exportOptionsPlist macos/packaging/ExportOptions-developer-id.plist \
  "${xcode_auth[@]}"

app="$export_dir/Seam.app"
codesign --verify --deep --strict --verbose=2 "$app"

# notarytool takes an archive, not a bundle.
ditto -c -k --keepParent "$app" "$out/Seam.zip"
xcrun notarytool submit "$out/Seam.zip" "${notary_auth[@]}"
xcrun stapler staple "$app"
rm "$out/Seam.zip"

dmg="$out/Seam-$(app_version "$app").dmg"
make_dmg "$app" "$dmg"
codesign --sign "$identity" --timestamp "$dmg"
xcrun notarytool submit "$dmg" "${notary_auth[@]}"
xcrun stapler staple "$dmg"

spctl --assess --type execute -vv "$app"
spctl --assess --type open --context context:primary-signature -vv "$dmg"
lipo -archs "$app/Contents/MacOS/Seam"
shasum -a 256 "$dmg" | tee "$dmg.sha256"
