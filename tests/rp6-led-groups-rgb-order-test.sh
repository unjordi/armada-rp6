#!/usr/bin/env bash
# The kernel's multicolor triggers (battery-charging-orange-full-green) fill a
# group's intensities by position as red, green, blue, so every RP6 multi-led
# group must list its channels in that order by their color property. Checks
# the RP6 DTS as the build produces it: vendored file plus its dts patches.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
KDIR="$ROOT/packages/kernel/dts"
work="$(mktemp -d)"; trap 'rm -rf -- "$work"' EXIT
qcom="$work/arch/arm64/boot/dts/qcom"; mkdir -p "$qcom"
cp "$KDIR/qcs8550-retroidpocket-rp6.dts" "$qcom/"
for p in "$KDIR"/qcs8550-retroidpocket-rp6*.patch; do
    patch -p1 -d "$work" -F0 -s --no-backup-if-mismatch <"$p"
done
awk '
  /^[[:space:]]*[a-z0-9_]+: led@/ { h=$1; sub(":", "", h) }
  h != "" && /color = <LED_COLOR_ID_/ { c=$0; sub(/.*LED_COLOR_ID_/, "", c); sub(/>.*/, "", c); color[h]=c; h="" }
  /leds = <&/ { groups[++n]=$0 }
  END {
    bad=0
    for (i=1; i<=n; i++) {
      line=groups[i]; got=""
      while (match(line, /&[a-z0-9_]+/)) { k=substr(line, RSTART+1, RLENGTH-1); got=got (got==""?"":",") color[k]; line=substr(line, RSTART+RLENGTH) }
      if (got != "RED,GREEN,BLUE") { print "FAIL: group " i " is " got ": " groups[i]; bad=1 }
    }
    if (n != 8) { print "FAIL: expected 8 multi-led groups, found " n; bad=1 }
    if (!bad) print "OK rp6 led groups: 8 groups in red,green,blue order"
    exit bad
  }' "$qcom/qcs8550-retroidpocket-rp6.dts"
