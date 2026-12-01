#!/usr/bin/env python3
"""Copy your own Battlefront bake to the Quest (Windows, Linux, macOS).

    python quest/push_data.py [--serial <adb serial>]

Needs adb on PATH (Android platform-tools) and the bake from
`python scripts/pack.py --bake-only` in engine/assets_baked + engine/missions.
Never share these folders: they hold the games' own content.
"""
import argparse
import os
import shutil
import subprocess
import sys

PKG = "com.bilko.openbfvr"
DEST = f"/sdcard/Android/data/{PKG}/files"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE = os.path.join(ROOT, "engine")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--serial", help="adb serial (with several devices connected)")
    a = ap.parse_args()
    adb = shutil.which("adb")
    if not adb:
        sys.exit("adb not found: install Android platform-tools and put adb on PATH")
    base = [adb] + (["-s", a.serial] if a.serial else [])

    def run(*args, quiet=False):
        r = subprocess.run(base + list(args), capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"adb {' '.join(args)} failed:\n{r.stderr or r.stdout}")
        return r.stdout

    tops = ["missions", "assets_baked"]
    for top in tops:
        if not os.path.isfile(os.path.join(ENGINE, "assets_baked", "common_bf2", "hud", "1playerhud.ron")):
            sys.exit("no bake found: run `python scripts/pack.py --bake-only` with both games in iso/ first")
    if PKG not in run("shell", "pm", "list", "packages", PKG):
        sys.exit(f"{PKG} is not installed on the headset: install the APK first")
    # adb push cannot create nested folders under Android/data: make them first.
    dirs = []
    for top in tops:
        for d, _, _ in os.walk(os.path.join(ENGINE, top)):
            dirs.append(DEST + "/" + os.path.relpath(d, ENGINE).replace(os.sep, "/"))
    for i in range(0, len(dirs), 100):
        run("shell", "mkdir", "-p", *[f"'{d}'" for d in dirs[i:i + 100]])
    for top in tops:
        items = sorted(os.listdir(os.path.join(ENGINE, top)))
        for n, item in enumerate(items, 1):
            print(f"{top}: {n}/{len(items)} {item}", flush=True)
            run("push", "--sync", os.path.join(ENGINE, top, item), f"{DEST}/{top}/")
        # adb makes folders the app itself may not enter.
        run("shell", "chmod", "-R", "a+rX", f"{DEST}/{top}")
    print("done: start Battlefront 1+2 VR on the headset")


if __name__ == "__main__":
    main()
