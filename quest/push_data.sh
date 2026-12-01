#!/usr/bin/env bash
# Push the player's own bake (engine/assets_baked + engine/missions) to the Quest.
# Never put this data into the APK or into git.
#   quest/push_data.sh [adb serial]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PKG=com.bilko.openbfvr
DEST=/sdcard/Android/data/$PKG/files
ADB=(adb)
[[ -n "${1:-}" ]] && ADB=(adb -s "$1")
cd "$ROOT/engine"
# adb push cannot create nested folders under Android/data: make them all first.
dirs=$(find assets_baked missions -type d | sed "s|^|$DEST/|")
printf '%s\n' "$DEST/openbf_data/logs" $dirs | xargs -n 200 "${ADB[@]}" shell mkdir -p
for top in missions assets_baked; do
  for item in "$top"/*; do
    "${ADB[@]}" push --sync "$item" "$DEST/$top/" > /dev/null
  done
  host=$(du -sb "$top" | cut -f1)
  dev=$("${ADB[@]}" shell du -sk "$DEST/$top" | cut -f1)
  echo "$top: host $((host / 1024)) KiB, headset ${dev} KiB"
done
