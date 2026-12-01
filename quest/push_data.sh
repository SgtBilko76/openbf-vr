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
# Not openbf_data/: the app creates that itself (shell-owned folders are not
# writable for the app).
printf '%s\n' $dirs | xargs -n 200 "${ADB[@]}" shell mkdir -p
for top in missions assets_baked; do
  for item in "$top"/*; do
    "${ADB[@]}" push --sync "$item" "$DEST/$top/" > /dev/null
  done
  host=$(du -sb "$top" | cut -f1)
  dev=$("${ADB[@]}" shell du -sk "$DEST/$top" | cut -f1)
  # adb creates drwxrws--- shell:ext_data_rw folders the app cannot enter.
  "${ADB[@]}" shell chmod -R a+rX "$DEST/$top"
  echo "$top: host $((host / 1024)) KiB, headset ${dev} KiB"
done
