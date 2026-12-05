#!/usr/bin/env bash
# AA lab runs on Grayson's Pixel. Only ever touches chat.fluffy.fluffychat.aalab.
# usage: phone.sh static LABEL | phone.sh bench VARIANT
set -uo pipefail
A=/mnt/c/Users/gray/AppData/Local/Android/Sdk/platform-tools/adb.exe
S=adb-57080DLCH0001M-381nsq._adb-tls-connect._tcp
PKG=chat.fluffy.fluffychat.aalab
D=/home/gray/.local/state/claude-code-tmp/claude-1000/-home-gray/164d5252-35a5-4caa-8321-d0d9d119152c/scratchpad/aa
ACT=$PKG/chat.fluffy.fluffychat.MainActivity

guard() {
  st=$($A -s $S get-state 2>&1 | tr -d '\r')
  [ "$st" = device ] || { echo "STOP: device state $st"; exit 2; }
  if $A -s $S shell dumpsys window | grep -q "isKeyguardShowing=true"; then
    echo "STOP: phone is locked"; exit 3
  fi
}

guard
$A -s $S logcat -c
case $1 in
  static)
    label=$2
    $A -s $S shell am start -S -W -n $ACT >/dev/null
    for i in $(seq 1 40); do
      $A -s $S logcat -d | grep -a -q "AA_CELLS" && break; sleep 1
    done
    sleep 1
    guard
    $A -s $S exec-out screencap -p > "$D/$label.png"
    $A -s $S logcat -d | grep -a -E "AA_CELLS|rendering backend" | cut -c1-300 > "$D/$label.log.txt"
    echo "saved $label"
    ;;
  bench)
    v=$2
    $A -s $S shell dumpsys gfxinfo $PKG reset >/dev/null
    $A -s $S shell am start -S -W -n $ACT --es aa_mode bench --es aa_variant $v >/dev/null
    $A -s $S shell dumpsys gfxinfo $PKG reset >/dev/null
    for i in $(seq 1 90); do
      line=$($A -s $S logcat -d | grep -a "AA_BENCH" | tail -1)
      [ -n "$line" ] && break; sleep 1
    done
    echo "${line#*AA_BENCH }" | tr -d '\r' > "$D/pixel_bench_$v.json"
    $A -s $S shell dumpsys gfxinfo $PKG > "$D/pixel_gfxinfo_$v.txt"
    echo "bench $v: $(cat "$D/pixel_bench_$v.json")"
    ;;
esac
