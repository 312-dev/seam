#!/bin/sh

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# The Runner target's "Embed Sparkle" build phase on macOS. In the build
# downloaded from the site as a disk image (SEAM_DIRECT_DOWNLOAD=1) it copies
# Sparkle.framework into the app, signs it, and writes Sparkle's keys into
# the built Info.plist. In every other build it only removes a
# Sparkle.framework found in the app, so the Mac App Store build holds no
# Sparkle and no update feed.

set -eu

# A build folder is reused from one build to the next, so a copy an earlier
# direct build left behind is removed before anything else.
dst="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/Sparkle.framework"
rm -rf "$dst"

[ "${SEAM_DIRECT_DOWNLOAD:-}" = 1 ] || exit 0

src="${SEAM_SPARKLE_DIR}/Sparkle.framework"
if [ ! -d "$src" ]; then
  echo "error: no Sparkle.framework in ${SEAM_SPARKLE_DIR};" \
    "scripts/package-macos-dmg.sh downloads it" >&2
  exit 1
fi

mkdir -p "${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
ditto "$src" "$dst"

plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
set_key() {
  /usr/libexec/PlistBuddy -c "Delete :$1" "$plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :$1 $2 $3" "$plist"
}
set_key SUFeedURL string "${SEAM_UPDATE_FEED_URL}"
set_key SUPublicEDKey string "${SEAM_UPDATE_PUBLIC_KEY}"
# A sandboxed app installs its updates through Sparkle's Installer XPC
# service (https://sparkle-project.org/documentation/sandboxing/).
set_key SUEnableInstallerLauncherService bool true
# Scheduled checks are on from the first launch, without Sparkle asking; the
# switch in Settings turns them off.
set_key SUEnableAutomaticChecks bool true
# The EdDSA key is what an update is trusted by, so the feed has to be signed
# with it as well, and a download is checked against it before it is unpacked
# (https://sparkle-project.org/documentation/#signing-feeds-optional).
set_key SUVerifyUpdateBeforeExtraction bool true
set_key SURequireSignedFeed bool true

# Sparkle's helpers are signed inside out with the app's identity, as its
# documentation lays out for a framework that Xcode does not embed itself
# (https://sparkle-project.org/documentation/sandboxing/#code-signing).
if [ "${CODE_SIGNING_ALLOWED:-NO}" = YES ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  sign() { codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --options runtime ${OTHER_CODE_SIGN_FLAGS:-} "$@"; }
  v="$dst/Versions/B"
  sign "$v/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$v/XPCServices/Downloader.xpc"
  sign "$v/Autoupdate"
  sign "$v/Updater.app"
  sign "$dst"
fi
