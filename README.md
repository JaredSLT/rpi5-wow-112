# WoW 1.12.1 on a Raspberry Pi 5

Builds [Box86](https://github.com/ptitSeb/box86) and [Box64](https://github.com/ptitSeb/box64) from source on a Raspberry Pi 5, installs the libraries they call into, and sets up Wine so a **World of Warcraft 1.12.1 client you already have** can start.

This repo does **not** contain the game, a download link for it, or server addresses. Copy your own client onto the Pi.

## Stack

```
WoW.exe  (32-bit, build 1.12.1)
  -> Wine 10.0 x86          /opt/wine-x86
    -> Box86                built with -DRPI4ARM64=1
      -> Pi 5, 64-bit Pi OS, Mesa V3D
```

`wow112 --box64` is an alternate path: 64-bit Wine WOW64 under Box64, built with `-DRPI5ARM64=1`. The default path is Box86, because 1.12.1 is a 32-bit program and that route is the stable one.

Box64 is intentionally built **without** `BOX32`. That mode registers the same i386 ELF handler as Box86, and the two would fight over `WoW.exe`'s loader.

## What you need

- Raspberry Pi 5
- **64-bit** Raspberry Pi OS (Bookworm or Trixie), desktop session
- About 4 GB free disk, and time. A 4 GB Pi gets a 2 GB swap file if it doesn't already have swap. An 8 GB Pi is more comfortable.
- A 1.12.1 client directory that contains `WoW.exe` and `Data/`

32-bit Pi OS will be refused. Box64 cannot run there, and this Box86 build is the armhf-on-aarch64 one.

## Install

On the Pi, as your desktop user (not root):

```bash
git clone https://github.com/JaredSLT/rpi5-wow-112.git
cd rpi5-wow-112
bash install.sh --client "$HOME/Games/WoW1.12.1"
```

`--client` is optional at install time. You can point at the game later.

What `install.sh` does:

1. Enables `armhf` multiarch and installs the 32-bit and 64-bit graphics, X11, and audio libraries Wine touches.
2. Clones and compiles Box86 (`master`, `-DRPI4ARM64=1`). Upstream has no Pi 5 cmake flag for Box86; `-DRPI4ARM64` emits ARMv8 + NEON, which the Pi 5 runs. If the time64 toolchain breaks the build, it retries with `-D_FILE_OFFSET_BITS=64`.
3. Clones and compiles Box64 (`main`, `-DRPI5ARM64=1`).
4. Installs [Kron4ek Wine 10.0](https://github.com/Kron4ek/Wine-Builds/releases/tag/10.0) x86 and amd64-wow64 builds and checks the published SHA256. Wine is not compiled on the Pi: a native build would be AArch64 Wine, which cannot execute `WoW.exe`. Building i686 Wine on the Pi means a cross toolchain or a qemu chroot and a multi-hour build for the same binaries.
5. Installs `wow112`, a menu entry, and a Windows XP Wine prefix with core fonts.

Recompile later with `bash install.sh --rebuild`.

## Play

```bash
wow112 --client "$HOME/Games/WoW1.12.1"
wow112
```

The launcher:

- `cd`s into the client directory
- passes `-opengl -uptodate` (`-uptodate` stops the client from trying to patch itself against the defunct official patch server)
- starts maximized (`gxWindow` 1, `gxMaximize` 1) with no Wine virtual desktop, at `RESOLUTION`
- Wine hides `GL_ARB_vertex_buffer_object` from the client (`DisabledExtensions`) so the 1.12.1 scene background draws
- pins x87 dynarec settings toward accuracy. This client is touchy about floating point.
- forces Mesa down to OpenGL 2.1 compatibility, which matches the 2006 renderer

If `WTF/Config.wtf` or `realmlist.wtf` is missing, the first launch writes them. `realmlist.wtf` is set to `127.0.0.1` so it does not point at anyone. Edit that file yourself before you log in.

### Useful commands

| Command | What it does |
| --- | --- |
| `wow112 --doctor` | Shows the emulator, binfmt, armhf `libGL`, and client path |
| `wow112 --winecfg` | Wine configuration for this prefix |
| `wow112 --resolution 1920x1080` | One-off window size |
| `wow112 --box64` | Try the Wine WOW64 backend instead |
| `wow112 --debug` | `WINEDEBUG=+all` and Box logs under `~/.local/state/wow112/launch.log` |
| `wow112 --winetricks vcrun6` | Extra prefix components, if you want them |

Overrides live in `~/.config/wow112/config` (sourced after `/etc/wow112/defaults.env`). Set `RENDERER=d3d` to drop `-opengl` and pass `-d3d` instead. Set `VIRTUAL_DESKTOP=1` to bring the virtual desktop back. Clear a Mesa override with an empty value:

```bash
MESA_GL_VERSION_OVERRIDE=
MESA_GLSL_VERSION_OVERRIDE=
```

## If it doesn't start

- **wineserver / bad interpreter.** Reboot once so `systemd-binfmt` reloads the Box86 and Box64 handlers, then `wow112 --doctor`.
- **Black screen.** Try `wow112 --resolution 1280x720`, then the other renderer (`RENDERER=d3d` or back to `opengl`). Then try clearing `MESA_GL_VERSION_OVERRIDE`.
- **Missing `libGL.so.1`.** The armhf copy is required. Re-run `bash install.sh`. A third-party apt source that has no armhf packages will make `apt update` fail after multiarch is enabled; add `[arch=arm64]` to that source's line.
- **Sound crackle.** `PULSE_LATENCY_MSEC=60` is already set. Pi OS uses PipeWire's Pulse compatibility (`pipewire-pulse`).
- **Login or patcher window and then exit.** Confirm the client is 1.12.1 and that you are launching via `wow112`, which adds `-uptodate`.
- **Page size.** A page size of 16384 makes Box86 fail to map wineserver. `install.sh` writes `kernel=kernel8.img` (installing `linux-image-rpi-v8` when `kernel8.img` is absent) and stops until reboot. Don't copy a Box64 binary built on a different page size over `/usr/local/bin/box64`.

Vanilla under Box86 is CPU-bound. 720p is the sensible starting point. Expect it to be playable, not native.

## Why Wine is downloaded instead of compiled

Box86 and Box64 translate x86 instructions. They need an **x86** Wine. `gcc` on the Pi produces AArch64 (or armhf) binaries. `install.sh` therefore compiles the emulators, which are ARM programs, and installs Wine builds published from the Wine sources. Override the version with `--wine-version` if you want to experiment; only 10.0 has a checksum pinned in the script.

## Uninstall

```bash
sudo rm -f /usr/local/bin/wow112 /usr/local/bin/winetricks
sudo rm -rf /opt/wine-x86 /opt/wine-wow64 /etc/wow112
rm -rf ~/.wine-wow112 ~/.wine-wow112-box64 ~/.config/wow112
rm -f ~/.local/share/applications/wow112.desktop
```

Box86 and Box64 stay installed, because you may be using them for something else. Remove `/usr/local/bin/box86`, `/usr/local/bin/box64`, and their files under `/etc/binfmt.d` or `/usr/share/binfmt.d` only if you want them gone, then `sudo systemctl restart systemd-binfmt`.

The build trees are in `~/src/wow112-build`. The swap file, if this script created one, is `/swapfile-wow112`.

## Credits

- [ptitSeb/box86](https://github.com/ptitSeb/box86) and [ptitSeb/box64](https://github.com/ptitSeb/box64)
- [Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds)
- [Winetricks](https://github.com/Winetricks/winetricks)

World of Warcraft is a trademark of Blizzard Entertainment. This project is not affiliated with Blizzard.
