# PSBBN on PCSX2

Run Sony's PlayStation Broadband Navigator (**PSBBN**) on a PC using [PCSX2](https://pcsx2.net/) and [WhiteRhino](https://github.com/Arawn-Davies/whiterhino), with a raw PS2 HDD image instead of a physical console and drive.

This project is built on [CosmicScale's PSBBN Definitive Project](https://github.com/CosmicScale/PSBBN-Definitive-Project). It keeps the existing installer and adds everything needed to install and boot PSBBN and HOSDMenu from a PCSX2 HDD image.

## Status

- **PSBBN** boots and runs in **WhiteRhino** with the EE interpreter and the included patches, reaching ~60 FPS instead of the interpreter's original ~15 FPS.
- **HOSDMenu** runs in **stock PCSX2 2.8.2**.
- Stock PCSX2 cannot boot PSBBN because it lacks the full EE TLB/MMU emulation that PSBBN's Linux kernel needs, and PCSX2's BIOS boot does not execute the OSDMenu MBR from the HDD. Both are handled here by booting the installed ELFs directly.
- PSBBN's menus, online channels, media playback, and suspend/resume have not been exhaustively tested under emulation.
- Physical PS2 installation workflows are unchanged.

## Requirements

- **Linux x86_64** with `sudo`, loop-device support, and the dependencies used by PSBBN Definitive Project (the installer can install missing packages via its Setup script).
- **PCSX2 2.8.2** for HOSDMenu.
- **WhiteRhino** (`whiterhino` branch) with the patches in this repository for PSBBN.
- A PS2 BIOS dump from a console you own.
- Disk space for a **32 GiB sparse HDD image**. The file is sparse, so it only uses space as data is written.
- Tested on Ubuntu 26.10 x86_64 with PCSX2 2.8.2 and a locally built WhiteRhino.

## 1. Build WhiteRhino with the patches

PSBBN needs a WhiteRhino build containing these patches:

- [`patches/whiterhino-dev9-large-dma.patch`](patches/whiterhino-dev9-large-dma.patch) fixes the DEV9 large-DMA FIFO so ATA transfers larger than the 8 KB SPEED FIFO complete instead of stalling during boot.
- [`patches/whiterhino-ee-interpreter.patch`](patches/whiterhino-ee-interpreter.patch) optimizes the EE interpreter paths used by PSBBN and PS2 Linux, raising emulation from roughly 15 FPS to ~60 FPS without changing instruction semantics.

```bash
git clone --branch whiterhino https://github.com/Arawn-Davies/whiterhino.git
cd whiterhino
git apply /path/to/psbbn-pcsx2/patches/whiterhino-dev9-large-dma.patch
git apply /path/to/psbbn-pcsx2/patches/whiterhino-ee-interpreter.patch
```

Then build WhiteRhino the same way as PCSX2. See [PCSX2's build documentation](https://pcsx2.net/docs/contributing/) for the required system packages; a typical Ninja build is:

```bash
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_SETCAP=OFF
cmake --build build -j"$(nproc)"
```

The launcher expects the resulting binary at `~/Applications/whiterhino/build/bin/pcsx2-qt`. If it is elsewhere, set `PSBBN_WHITERHINO_BIN` to its path.

## 2. Prepare PCSX2

1. Install PCSX2 2.8.2 and complete its first-run Setup Wizard so that `~/.config/PCSX2/inis/PCSX2.ini` exists.
2. For PSBBN, set WhiteRhino to use the **EE interpreter**. Edit `PCSX2.ini`:

```ini
[EmuCore/CPU/Recompiler]
EnableEE = false
```

The same `PCSX2.ini` is used by stock PCSX2 2.8.2 and WhiteRhino. The installer will add the `[DEV9/Hdd]` settings for the raw HDD image.

## 3. Install PSBBN and HOSDMenu to a HDD image

Clone this repository and start the installer in PCSX2 mode:

```bash
git clone https://github.com/mschiller890/psbbn-pcsx2.git
cd psbbn-pcsx2
./PSBBN-Definitive-Patch.sh -pcsx2
```

This creates a sparse 32 GiB image at `~/.config/PCSX2/DEV9hdd.raw`, attaches it to a loop device, writes `HddEnable = true` and `HddFile = ...` to `PCSX2.ini`, and detaches the loop device when you quit the Main Menu. To use a different image path:

```bash
./PSBBN-Definitive-Patch.sh -pcsx2 /path/to/hdd.raw
```

From the Main Menu:

- **1) Install PSBBN and HOSDMenu** — installs PSBBN plus HOSDMenu. Required for booting PSBBN.
- **2) Install HOSDMenu only** — installs HOSDMenu only; works in stock PCSX2.

In PCSX2 mode the installer prepares a PCSX2-compatible `OSDSYS_A.XLF` with the MagicGate bit table already decrypted, which PCSX2's KELF loader requires. This file is generated at install time from the original downloaded file and is not stored in this repository.

## 4. Boot

From the Main Menu, or directly after quitting the installer:

```bash
# Boot PSBBN in WhiteRhino with the EE interpreter and osdboot.elf
scripts/pcsx2-boot.sh --psbbn

# Boot HOSDMenu in stock PCSX2 2.8.2
scripts/pcsx2-boot.sh
```

The Main Menu also exposes these as:

- **7) Boot HOSDMenu in PCSX2 (direct ELF)**
- **8) Boot PSBBN in WhiteRhino (direct ELF)**

`--psbbn` extracts `osdboot.elf` from the HDD image automatically before launching:

```bash
pcsx2-qt -elf osdboot.elf -gameargs "-dev9=NICHDD"
```

The **EE Recompiler is not enabled** notification and the missing `patches.zip` warning are expected when booting PSBBN this way and can be ignored. If PSBBN shows “An error has occurred.” during startup, dismiss it with Circle/Back; the dialog comes from its boot-time network check when no online connection is available.

## Configuration and environment variables

| Variable | Purpose |
| --- | --- |
| `PSBBN_WHITERHINO_BIN` | WhiteRhino `pcsx2-qt` binary for `--psbbn` (default: `~/Applications/whiterhino/build/bin/pcsx2-qt`) |
| `PSBBN_PCSX2_BIN` | Stock PCSX2 binary or AppImage `AppRun` for HOSDMenu |
| `PSBBN_PCSX2_IMAGE` | HDD image path (otherwise read from `[DEV9/Hdd] HddFile` in `PCSX2.ini`) |
| `PSBBN_PCSX2_PSBBN_ELF` | Use an already-extracted `osdboot.elf` instead of extracting it from the image |
| `PCSX2_QPA_PLATFORM` | Qt platform override; set to `xcb` if the window fails to render under Wayland |

Examples:

```bash
PSBBN_WHITERHINO_BIN=/opt/whiterhino/pcsx2-qt scripts/pcsx2-boot.sh --psbbn
PSBBN_PCSX2_BIN=/opt/PCSX2.AppImage scripts/pcsx2-boot.sh
PCSX2_QPA_PLATFORM=xcb scripts/pcsx2-boot.sh --psbbn
scripts/pcsx2-boot.sh --image /path/to/hdd.raw
```

Use **q** in the Main Menu to exit and detach the loop device before copying or moving the HDD image.

## What this repository adds to PSBBN Definitive Project

- `-pcsx2` installer mode that creates/attaches a 32 GiB sparse raw HDD image, configures `PCSX2.ini`, and detaches the loop device on exit.
- Main Menu options **7)** and **8)** for direct ELF booting from the HDD image.
- `scripts/pcsx2-boot.sh` launcher for HOSDMenu in stock PCSX2 and PSBBN in WhiteRhino.
- `scripts/helper/device.sh` and installer updates for loop/NVMe/MMC partition naming and `PSBBN_DEVICE` targeting.
- On-the-fly generation of the PCSX2-compatible `OSDSYS_A.XLF`.
- `patches/whiterhino-dev9-large-dma.patch`: fixes `DEV9runFIFO()` in WhiteRhino so DMA8 transfers larger than the 8 KB SPEED FIFO complete and raise their DMA interrupt.
- `patches/whiterhino-ee-interpreter.patch`: optimizes the WhiteRhino EE interpreter so PSBBN and PS2 Linux run at ~60 FPS instead of ~15 FPS.

## Credits and license

- **[PSBBN Definitive Project](https://github.com/CosmicScale/PSBBN-Definitive-Project)** by CosmicScale — installer, HOSDMenu integration, assets, and documentation base. All original copyrights and license notices remain in the source files.
- **[WhiteRhino](https://github.com/Arawn-Davies/whiterhino)** by Arawn-Davies and **[PCSX2](https://github.com/PCSX2/pcsx2)** contributors — the emulator and EE TLB/MMU fixes.
- **Sony** — PlayStation 2, PSBBN, and HDD-OSD.

This project is licensed under the **GNU General Public License v3.0 or later** (`GPL-3.0-or-later`). See [`LICENSE`](LICENSE).
