#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Writes the signed Sparkle feed (appcast) for one release of the macOS disk
# image that scripts/package-macos-dmg.sh built.
#
# The EdDSA private key comes in on standard input, base64 encoded as Sparkle
# keeps it, and is held in a shell variable for the run; it is never a file
# or an argument:
#
#   <command that prints the key> | scripts/sign-macos-update.sh \
#     --dmg build/macos-dmg/Seam-2.11.6.dmg \
#     --url https://example.org/Seam-2.11.6.dmg \
#     --out build/macos-dmg/appcast.xml [--notes-html notes.html]
#
# --url is where the disk image will be downloaded from. --notes-html names a
# file of release notes as an HTML fragment; it goes into the item's
# <description>, inside the signature, so the notes need no file of their
# own.
#
# The build number, version and minimum macOS are read from the app inside
# the disk image. Sparkle's sign_update signs the image and then the feed; it
# comes from build/sparkle, which package-macos-dmg.sh downloads.
#
# The build requires a signed feed (SURequireSignedFeed), and the signature
# covers every byte of the file: publish the output unchanged.

set -euo pipefail

dmg="" url="" out="" notes=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dmg) dmg="$2"; shift 2 ;;
    --url) url="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --notes-html) notes="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
: "${dmg:?--dmg, the disk image to publish}"
: "${url:?--url, where the disk image will be downloaded from}"
: "${out:?--out, the feed file to write}"

sign_update=build/sparkle/bin/sign_update
[[ -x "$sign_update" ]] || {
  echo "no $sign_update; scripts/package-macos-dmg.sh downloads Sparkle" >&2
  exit 1
}

IFS= read -r key || true
[[ -n "$key" ]] || { echo "no key on standard input" >&2; exit 1; }

mount="$(mktemp -d)"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg" >/dev/null
trap 'hdiutil detach "$mount" >/dev/null 2>&1 || true; rmdir "$mount" 2>/dev/null || true' EXIT
plist="$mount/Seam.app/Contents/Info.plist"
read_key() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist"; }
build="$(read_key CFBundleVersion)"
version="$(read_key CFBundleShortVersionString)"
minimum="$(read_key LSMinimumSystemVersion)"
hdiutil detach "$mount" >/dev/null

# sign_update prints: sparkle:edSignature="..." length="..."
enclosure="$(printf '%s' "$key" | "$sign_update" --ed-key-file - "$dmg")"
[[ "$enclosure" == sparkle:edSignature=* ]] || {
  echo "sign_update did not sign $dmg" >&2
  exit 1
}

description=""
if [[ -n "$notes" ]]; then
  # A CDATA section ends at "]]>", so one inside the notes is split in two.
  body="$(sed 's/]]>/]]]]><![CDATA[>/g' "$notes")"
  description="      <description><![CDATA[$body]]></description>
"
fi

cat > "$out" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Seam</title>
    <item>
      <title>$version ($build)</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
$description      <enclosure url="$url" $enclosure type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

printf '%s' "$key" | "$sign_update" --ed-key-file - "$out" >/dev/null
key=""
grep -q 'sparkle-signatures' "$out" || { echo "sign_update did not sign $out" >&2; exit 1; }
echo "$out: $version ($build), macOS $minimum or later"
