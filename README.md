# VirtualDJ Flatpak (unofficial)

Runs the Windows version of [VirtualDJ](https://www.virtualdj.com/) in a Flatpak
sandbox. Nothing proprietary is bundled: the official installer is downloaded
from virtualdj.com on first launch.

## Install

Download **[com.virtualdj.VirtualDJ.flatpakref](https://vdjflatpak.chrismin13.com/com.virtualdj.VirtualDJ.flatpakref)**
to install via GNOME Software / KDE Discover, or run:

```sh
flatpak install --user https://vdjflatpak.chrismin13.com/com.virtualdj.VirtualDJ.flatpakref
```

This subscribes you to automatic Flatpak updates (`flatpak update` / your software
center) for the Wine wrapper. Start VirtualDJ from your app menu; the first launch
downloads the official installer (~560 MB) and runs it. VirtualDJ's own updater
works afterwards.

Standalone `.flatpak` bundles (without wrapper auto-updates) are also attached to
[GitHub Releases](https://github.com/chrismin13/VirtualDJFlatpak/releases/latest).

### Controllers & audio

- **MIDI controllers** work out of the box.
- **HID controllers and jog wheel displays** need a one-time host udev rule
  (Flatpaks can't write to `/etc/udev/rules.d`), then replug:

  ```sh
  sudo curl -fsSL https://raw.githubusercontent.com/chrismin13/VirtualDJFlatpak/main/udev/70-dj-controllers.rules \
    -o /etc/udev/rules.d/70-dj-controllers.rules
  sudo udevadm control --reload && sudo udevadm trigger
  ```

  Add your USB vendor ID (from `lsusb`) if it's missing.
- **Low-latency audio:** pick **ASIO → WineASIO** in VirtualDJ's audio settings
  (preconfigured at `PIPEWIRE_QUANTUM=256/48000`).

## What's inside

| Component | Why |
|---|---|
| Wine 11.20 (development), 64-bit, with [patches](patches/wine) | Its Wayland driver does per-monitor fractional scaling |
| DXVK 3.1.1 | D3D11 skin and video rendering on Vulkan |
| VKD3D-Proton 3.0.1 | D3D12, used by GPU stem separation (ONNX Runtime + DirectML) |
| WineASIO 1.3.0 | Low-latency ASIO output through PipeWire's JACK API |

## What it fixes, and why

**Wayland, not X11.** Under XWayland, VirtualDJ's popups flicker constantly and
it can hold on to mouse and keyboard input so the rest of the desktop is
unusable. Wine's native Wayland driver has neither problem, and with Wine 11.20
it scales each window to the monitor it's on, so mixed-scale multi-monitor
setups and a video window on a second screen work. `VDJ_WINE_DRIVER=x11` is
still available.

**Experimental skin engine off.** It flickers and drops clicks under Wine. The
launcher turns the default (`auto`) off; choosing "yes" in VirtualDJ's settings
is respected.

**MIDI freeze (Flatpak + Wine 11.0 only, gone in 11.20).** In Wine 11.0 the
`winealsa.drv` and `winepulse.drv` PE stubs are byte-identical, so OSTree stores
them as one hardlinked file. Wine's loader then hands out the already-loaded
`winepulse.drv` when asked for `winealsa.drv`, every MIDI call hits a no-op, and
the MIDI notification thread busy-loops while the UI thread waits on it.
Flathub's Wine 11.0 has this bug. Wine 11.20 loads the audio drivers' Unix
libraries directly (no PE stubs), so it can't happen; no workaround is needed.

Wine patches:

- `0001` adds `IsEnclaveTypeSupported`, which VirtualDJ imports. Without it Wine
  aborts when it's called.
- `0002` hides ALSA's "Midi Through" loopback and PipeWire's internal sequencer
  clients. VirtualDJ probes every MIDI port; on a loopback it receives its own
  messages back as controller input and floods itself. Set
  `WINEALSA_SHOW_ALL_MIDI_PORTS=1` to show them anyway.

## Stems

"Prepare stems" works on the CPU. VirtualDJ decides by itself whether to use the
GPU (`stemsFix` = "Don't use GPU" in its settings) and turns GPU stems off on
integrated graphics.

Forcing GPU stems on an integrated Radeon (Vega) hangs the GPU: DirectML runs
its generic compute shaders (VKD3D-Proton doesn't provide AMD's tuned
"metacommands"), a single inference step takes longer than the amdgpu driver's
2-second job timeout (`amdgpu.lockup_timeout`), and the kernel resets the GPU.
The DirectML → VKD3D-Proton → Vulkan path itself initialises fine, so a
dedicated GPU may work; that is untested.

## Files

The sandbox exposes `~/Music`, `~/Documents`, `~/Downloads`, `~/Videos`, and
removable drives (`/run/media`, `/media`, `/mnt`). Override `PIPEWIRE_QUANTUM`
or add another folder with `flatpak override --user` if needed.

## Build from source

```sh
sudo dnf install flatpak-builder   # or your distro's equivalent
flatpak install flathub org.freedesktop.Sdk//25.08 org.freedesktop.Platform//25.08 \
    org.freedesktop.Sdk.Extension.mingw-w64//25.08
./build.sh
```

Building Wine from scratch takes ~20 minutes; subsequent rebuilds reuse `ccache`
in `.flatpak-builder/`. Run `./uninstall.sh` to remove the local install along
with its app data (`~/.var/app/com.virtualdj.VirtualDJ`) for a clean reinstall.

## Troubleshooting

```sh
flatpak run com.virtualdj.VirtualDJ --winecfg        # Wine settings
flatpak run com.virtualdj.VirtualDJ --install x.msi  # reinstall / install a specific build
flatpak kill com.virtualdj.VirtualDJ                 # force quit everything
flatpak run --env=VDJ_NO_DXVK=1 com.virtualdj.VirtualDJ   # Wine's own D3D instead of DXVK/VKD3D
```

`wineserver -k` from a second `flatpak run` can't reach the first instance
(separate PID namespaces); use `flatpak kill`.

Logs: `~/.var/app/com.virtualdj.VirtualDJ/cache/logs/virtualdj.log`. For Wine
debug output add e.g. `--env=WINEDEBUG=err+all`.

The Wine prefix lives in `~/.var/app/com.virtualdj.VirtualDJ/data/wine`;
VirtualDJ's own data (database, settings) is in its
`drive_c/users/<you>/AppData/Local/VirtualDJ`.

`ref/` (upstream sources, debugging helpers) and `logs/` are scratch space and
not part of the project.
