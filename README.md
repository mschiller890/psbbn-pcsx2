# PSBBN on PCSX2

Run Sony's PlayStation Broadband Navigator (**PSBBN**) on a PC using [PCSX2](https://pcsx2.net/), [WhiteRhino](https://github.com/Arawn-Davies/whiterhino) and a raw PS2 HDD image.

Based on [PSBBN Definitive Project](https://github.com/CosmicScale/PSBBN-Definitive-Project), with additional PCSX2 integration, installer changes and patches for WhiteRhino.

<img width="1920" height="1200" alt="image" src="https://github.com/user-attachments/assets/dbef1fd4-c214-4634-a18f-68174bef9dd4" />

## Status

| Component | Status |
|---|---|
| PSBBN (WhiteRhino) | Working, ~60 FPS |
| HOSDMenu (PCSX2 2.8.2) | Working |
| PSBBN (stock PCSX2) | Unsupported |
| Physical PS2 installation | Unchanged |

> [!NOTE]
> PSBBN requires WhiteRhino's EE interpreter and additional TLB/MMU support. Stock PCSX2 currently doesn't provide everything its Linux kernel needs.

## Requirements

- Linux x86_64
- PCSX2 2.8.2
- Patched WhiteRhino (`whiterhino` branch)
- PS2 BIOS dump
- `sudo` and loop-device support
- Dependencies from PSBBN Definitive Project

Tested on Ubuntu 26.10 x86_64.

## Installation

### 1. Build WhiteRhino

Two patches are required:

| Patch | Purpose |
|---|---|
| `whiterhino-dev9-large-dma.patch` | Fixes DEV9 large-DMA transfers exceeding the 8 KB SPEED FIFO. |
| `whiterhino-ee-interpreter.patch` | Optimizes EE interpreter execution without changing instruction semantics. |

```bash
git clone --branch whiterhino https://github.com/Arawn-Davies/whiterhino.git
cd whiterhino

git apply /path/to/psbbn-pcsx2/patches/whiterhino-dev9-large-dma.patch
git apply /path/to/psbbn-pcsx2/patches/whiterhino-ee-interpreter.patch

cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_SETCAP=OFF
cmake --build build -j"$(nproc)"
```

The interpreter optimizations improve performance from approximately 15 FPS to 60 FPS.

Default binary location:

`~/Applications/whiterhino/build/bin/pcsx2-qt`

Override with `PSBBN_WHITERHINO_BIN`.

### 2. Configure PCSX2

Complete the first-run setup to generate `~/.config/PCSX2/inis/PCSX2.ini`.

For PSBBN, disable the EE recompiler:

```ini
[EmuCore/CPU/Recompiler]
EnableEE = false
```

### 3. Install PSBBN

```bash
git clone https://github.com/mschiller890/psbbn-pcsx2.git
cd psbbn-pcsx2
./PSBBN-Definitive-Patch.sh -pcsx2
```

The installer creates a sparse 32 GiB HDD image at `~/.config/PCSX2/DEV9hdd.raw`, attaches it using a loop device and configures PCSX2 automatically.

To use another location:

```bash
./PSBBN-Definitive-Patch.sh -pcsx2 /path/to/hdd.raw
```

Choose one of the following from the Main Menu:

- **1) Install PSBBN and HOSDMenu**
- **2) Install HOSDMenu only**

The PCSX2 installation mode also generates a compatible `OSDSYS_A.XLF` with its MagicGate bit table decrypted. This is generated during installation rather than distributed with the repository.

### 4. Boot

```bash
# HOSDMenu (stock PCSX2)
scripts/pcsx2-boot.sh

# PSBBN (WhiteRhino)
scripts/pcsx2-boot.sh --psbbn
```

PSBBN's `osdboot.elf` is extracted from the HDD image automatically.

The Main Menu also provides options **7** and **8** for these launch methods.

> [!TIP]
> The PSBBN startup message "An error has occurred." can be dismissed with Circle/Back. It comes from the boot-time network check when no online connection is available.

## Configuration

| Variable | Description |
|---|---|
| `PSBBN_WHITERHINO_BIN` | WhiteRhino executable |
| `PSBBN_PCSX2_BIN` | PCSX2 executable or AppImage |
| `PSBBN_PCSX2_IMAGE` | HDD image path |
| `PSBBN_PCSX2_PSBBN_ELF` | Existing `osdboot.elf` path |
| `PCSX2_QPA_PLATFORM` | Qt platform override (e.g. `xcb`) |

```bash
PSBBN_WHITERHINO_BIN=/opt/whiterhino/pcsx2-qt scripts/pcsx2-boot.sh --psbbn
PSBBN_PCSX2_BIN=/opt/PCSX2.AppImage scripts/pcsx2-boot.sh
PCSX2_QPA_PLATFORM=xcb scripts/pcsx2-boot.sh --psbbn
scripts/pcsx2-boot.sh --image /path/to/hdd.raw
```

> [!IMPORTANT]
> Exit the installer using `q` before moving or copying the HDD image. This detaches the loop device cleanly.

## Changes

- PCSX2-specific installer mode and HDD image management.
- Automatic PCSX2 configuration and loop-device cleanup.
- Updated loop, NVMe and MMC partition handling.
- Direct ELF boot support for PSBBN and HOSDMenu.
- PCSX2-compatible `OSDSYS_A.XLF` generation.
- WhiteRhino DEV9 DMA and EE interpreter patches.

## Credits and license

Based on [PSBBN Definitive Project](https://github.com/CosmicScale/PSBBN-Definitive-Project) by CosmicScale.

Also using [WhiteRhino](https://github.com/Arawn-Davies/whiterhino) by Arawn-Davies and [PCSX2](https://github.com/PCSX2/pcsx2).

Original copyrights and license notices are preserved.

Licensed under **GPL-3.0-or-later**. See [`LICENSE`](LICENSE).
