#!/usr/bin/env bash
# Launch the Quest build headless-safe and follow its log.
#   quest/run.sh [adb serial]      (Ctrl-C stops following, not the app)
set -uo pipefail
PKG=com.bilko.openbfvr
ADB=(adb)
[[ -n "${1:-}" ]] && ADB=(adb -s "$1")
"${ADB[@]}" logcat -G 16M >/dev/null 2>&1
"${ADB[@]}" logcat -c
"${ADB[@]}" shell am broadcast -a com.oculus.vrpowermanager.prox_close >/dev/null
"${ADB[@]}" shell input keyevent KEYCODE_WAKEUP
"${ADB[@]}" shell am force-stop $PKG
"${ADB[@]}" shell am start -n $PKG/android.app.NativeActivity
sleep 2
echo "pid: $("${ADB[@]}" shell pidof $PKG)"
"${ADB[@]}" logcat -v threadtime -s openbf:V OpenXR:V OpenXR_SessionImpl:V AndroidRuntime:E DEBUG:F libc:F vulkan:W
