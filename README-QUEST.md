# Star Wars Battlefront 1 + 2 VR for Meta Quest

Standalone VR port of [openbf](https://github.com/sprucey149/openbf), the open-source
reimplementation of Star Wars: Battlefront (2004) and Battlefront II (2005), for the
Meta Quest 3 / 3S / Pro / 2. Both games in one app: all 34 ground maps of BF1 and BF2
in Instant Action, BF2's menus and HUD, in stereo VR with tracked weapons.

VR port by Sgt.Bilko - [portroyale.online](https://portroyale.online)

**Unofficial fan project.** Not affiliated with or endorsed by Lucasfilm, Disney,
Electronic Arts, LucasArts or Pandemic Studios. The app contains no game content:
you build the game data from **your own copies of both games** on a PC.

## What you need

- A Meta Quest with developer mode (for installing the APK)
- Your own copies of **both** games: Star Wars Battlefront and Star Wars Battlefront II
  (PS2 discs, Xbox discs or PC installs; any mix). One game alone is refused.
- A PC (Windows, Linux or macOS) with about 30 GB free, to build the game data once
- On the PC: Rust (https://rustup.rs), Python 3, ffmpeg with Vorbis, and adb
  (Android platform-tools). Windows also needs Git for Windows.

## Installation

1. Build the game data on the PC (about 15-30 minutes, about 9 GB):
   ```
   git clone <this repository>
   cd openbf-vr
   mkdir iso            # put your disc images / PC install folders here
   python scripts/pack.py --bake-only
   ```
2. Install the APK: `adb install -r openbf-quest.apk`
3. Connect the headset with USB and copy the data to it:
   ```
   python quest/push_data.py
   ```
   It goes to `/sdcard/Android/data/com.bilko.openbfvr/files/`.
4. Start **Star Wars Battlefront VR** from the app library (Unknown Sources).

Never share the baked data: it holds the games' own content.

## Controls (Touch controllers)

| Input | Menus | On foot |
|---|---|---|
| Right controller | Laser pointer on the menu panel | Aim the weapon (in your hand) |
| Right trigger | Select | Fire |
| A | Start (title) / confirm | Jump |
| B | Back | Next weapon |
| Left trigger | | Secondary weapon; hold, swing and release to throw a grenade |
| Left grip near the barrel | | Two-handed grip |
| Left stick | | Move (relative to your head) |
| Left stick click | | Sprint |
| Right stick left/right | | 30 degree snap turn |
| Right stick down | | Reload |
| X | | Enter / leave vehicles |
| Y | | Next secondary weapon |
| Left menu button, or B + Y together | | Pause menu |
| Long press of the Meta button | Recenter | Recenter |

In vehicles the left stick drives and the right stick aims; triggers fire, B / Y switch
seats, X leaves. Menus, the death screen and the command post selection are shown on a
flat panel that stays fixed in the room.

## Credits

- openbf by sprucey149 and contributors (MIT license), including its PC VR extension
- Quest port: Sgt.Bilko
- OpenXR loader: Khronos Group (Apache 2.0)
