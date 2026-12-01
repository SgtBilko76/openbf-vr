#!/usr/bin/env bash
# Build the Meta Quest APK: the Rust `openbf_quest` cdylib (NativeActivity),
# the Khronos OpenXR loader, packed with aapt2 and signed with the debug key.
#   quest/build_apk.sh [--install]
# Output: quest/out/openbf-quest.apk. Game data is NOT in the APK; push the
# bake with quest/push_data.sh.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/local/android-env.sh"
SDK=${ANDROID_HOME:-$HOME/workspace/android-sdk}
BT=$SDK/build-tools/35.0.0
PLATFORM=$SDK/platforms/android-32/android.jar
OUT=$ROOT/quest/out
STAGE=$OUT/stage
PROFILE=${PROFILE:-release}
JOBS=${JOBS:-4}
XR_AAR=${XR_AAR:-$(ls ~/.gradle/caches/modules-2/files-2.1/org.khronos.openxr/openxr_loader_for_android/1.1.63/*/openxr_loader_for_android-1.1.63.aar | head -1)}

cd "$ROOT/engine"
nice cargo build --profile "$PROFILE" --target aarch64-linux-android -p openbf_quest -j "$JOBS"
SO=$CARGO_TARGET_DIR/aarch64-linux-android/$PROFILE/libopenbf_quest.so

rm -rf "$STAGE" && mkdir -p "$STAGE/lib/arm64-v8a" "$OUT"
"$TC/llvm-strip" --strip-debug -o "$STAGE/lib/arm64-v8a/libopenbf_quest.so" "$SO"
unzip -p "$XR_AAR" jni/arm64-v8a/libopenxr_loader.so > "$STAGE/lib/arm64-v8a/libopenxr_loader.so"
# The C++ runtime, when a dependency (oboe) links it dynamically.
if "$TC/llvm-readelf" -d "$SO" | grep -q 'libc++_shared.so'; then
  cp "$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$STAGE/lib/arm64-v8a/"
fi
echo "NEEDED:"; "$TC/llvm-readelf" -d "$SO" | grep NEEDED

# Resources (launcher icon) and manifest.
rm -rf "$OUT/res.zip" && "$BT/aapt2" compile --dir "$ROOT/quest/android/res" -o "$OUT/res.zip"
"$BT/aapt2" link -o "$OUT/base.apk" --manifest "$ROOT/quest/android/AndroidManifest.xml" \
  -I "$PLATFORM" "$OUT/res.zip" --auto-add-overlay
/usr/bin/python3 - "$OUT/base.apk" "$STAGE" <<'PY'
import sys, zipfile, pathlib
apk, stage = sys.argv[1], pathlib.Path(sys.argv[2])
with zipfile.ZipFile(apk, "a", zipfile.ZIP_STORED) as z:
    for f in sorted((stage / "lib").rglob("*.so")):
        z.write(f, f.relative_to(stage).as_posix())
PY
"$BT/zipalign" -f -p 4 "$OUT/base.apk" "$OUT/aligned.apk"
"$BT/apksigner" sign --ks ~/.android/debug.keystore --ks-pass pass:android --key-pass pass:android \
  --out "$OUT/openbf-quest.apk" "$OUT/aligned.apk"
rm -f "$OUT/base.apk" "$OUT/aligned.apk"
ls -la "$OUT/openbf-quest.apk"
if [[ "${1:-}" == "--install" ]]; then
  ${ADB:-adb} install -r "$OUT/openbf-quest.apk"
fi
