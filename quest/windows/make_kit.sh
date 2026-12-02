#!/usr/bin/env bash
# Build the Windows kit for the one-click installer:
#   quest/out/BattlefrontVR-Windows-Kit-<version>.zip
# = the committed source (git archive HEAD, no game data) + bake/bake.exe
# cross-compiled from the same source (cargo-xwin, x86_64-pc-windows-msvc).
# The APK of the same release must come from the same commit: the bake's
# output has to match the game that reads it.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
if ! git diff --quiet HEAD -- engine scripts quest; then
  echo "commit first: the kit is made from HEAD" >&2; exit 1
fi
VERSION=$(sed -n 's/.*android:versionName="\([^"]*\)".*/\1/p' quest/android/AndroidManifest.xml)
OUT=$ROOT/quest/out
KIT=$OUT/BattlefrontVR-Windows-Kit-v$VERSION.zip
NDKBIN=$HOME/workspace/android-sdk/ndk/27.2.12479018/toolchains/llvm/prebuilt/linux-x86_64/bin

# bake.exe from this exact source, with the C runtime linked in (no VC++ redistributable needed).
(cd engine && PATH="$NDKBIN:$PATH" XWIN_ACCEPT_LICENSE=1 \
  CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_RUSTFLAGS="-C target-feature=+crt-static" \
  XWIN_CACHE_DIR=$ROOT/local/xwin-cache CARGO_TARGET_DIR=$ROOT/engine/target-win \
  nice cargo xwin build --release -p bake --target x86_64-pc-windows-msvc -j "${JOBS:-4}")
BAKE=$ROOT/engine/target-win/x86_64-pc-windows-msvc/release/bake.exe
if "$NDKBIN/llvm-readobj" --coff-imports "$BAKE" | grep -qi 'vcruntime\|msvcp'; then
  echo "bake.exe still needs the VC++ runtime" >&2; exit 1
fi

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/bfvr-kit.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
git archive --format=tar HEAD | tar -x -C "$STAGE"
mkdir -p "$STAGE/bake"
cp "$BAKE" "$STAGE/bake/bake.exe"
git rev-parse HEAD > "$STAGE/KIT_COMMIT.txt"
mkdir -p "$OUT"
rm -f "$KIT"
(cd "$STAGE" && /usr/bin/python3 - "$KIT" <<'PY'
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for here, dirs, files in os.walk("."):
        dirs.sort()
        for name in sorted(files):
            path = os.path.join(here, name)
            z.write(path, os.path.relpath(path, ".").replace(os.sep, "/"))
PY
)
ls -la "$KIT"
