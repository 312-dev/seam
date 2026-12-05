#!/usr/bin/env bash
# Launch the AA lab static page on emulator-5580 and screenshot it.
# usage: edges.sh LABEL [sdf]
set -euo pipefail
A=/mnt/c/Users/gray/AppData/Local/Android/Sdk/platform-tools/adb.exe
S=emulator-5580
PKG=chat.fluffy.fluffychat.aalab
D=/home/gray/.local/state/claude-code-tmp/claude-1000/-home-gray/164d5252-35a5-4caa-8321-d0d9d119152c/scratchpad/aa
label=$1
extra=()
[ "${2:-}" = sdf ] && extra=(--ez aa_sdf true)
$A -s $S logcat -c
$A -s $S shell am start -S -W -n $PKG/chat.fluffy.fluffychat.MainActivity "${extra[@]}" >/dev/null
for i in $(seq 1 60); do
  line=$($A -s $S logcat -d | grep -a "AA_CELLS" | tail -1 || true)
  [ -n "$line" ] && break
  sleep 1
done
[ -n "$line" ] || { echo "no AA_CELLS"; exit 1; }
echo "${line#*AA_CELLS }" | tr -d '\r' > "$D/$label.cells.json"
sleep 1
$A -s $S exec-out screencap -p > "$D/$label.png"
$A -s $S logcat -d | grep -a -E "Impeller|rendering backend" | tail -3 > "$D/$label.backend.txt" || true
echo "saved $label"
