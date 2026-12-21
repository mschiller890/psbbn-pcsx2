#!/usr/bin/env bash
#
# PSBBN Definitive Project
# Copyright (C) 2024-2026 CosmicScale
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Launch HOSDMenu in PCSX2, or PSBBN in WhiteRhino, using a direct ELF boot.
# Stock PCSX2 2.8.2 does not implement full EE TLB emulation for PSBBN and
# does not run the PS2 OSDMenu MBR from the HDD during BIOS boot. HOSDMenu
# works in stock PCSX2; PSBBN requires WhiteRhino with the EE interpreter.

set -u

TOOLKIT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ELF="${TOOLKIT_PATH}/scripts/assets/osdmenu/hosdmenu.elf"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/PCSX2"
INI="${CONFIG_DIR}/inis/PCSX2.ini"

die() {
    echo "[X] Error: $*" >&2
    exit 1
}

usage() {
    cat <<EOF
Usage: $(basename "$0") [--psbbn] [--image <hdd-image>] [PCSX2 options...]

Without --psbbn, launches HOSDMenu in PCSX2 with -elf (stock PCSX2 2.8.2).
With --psbbn, launches PSBBN via osdboot.elf using WhiteRhino and the EE
interpreter. The HDD image is read from PSBBN_PCSX2_IMAGE, --image, or
[DEV9/Hdd] HddFile in:
  ${INI}

Environment:
  PSBBN_PCSX2_BIN        Path to the PCSX2 binary or AppImage AppRun
  PSBBN_WHITERHINO_BIN   Path to the WhiteRhino pcsx2-qt binary (--psbbn)
  PSBBN_PCSX2_PSBBN_ELF  Optional path to osdboot.elf (--psbbn)
  PCSX2_QPA_PLATFORM     Optional Qt platform override (for example xcb)
EOF
}

boot_mode="hosdmenu"
tmp_dir=""
cleanup() {
    if [[ -n "$tmp_dir" ]]; then
        rm -rf "$tmp_dir"
    fi
}
trap cleanup EXIT

image="${PSBBN_PCSX2_IMAGE:-}"
pcsx2_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --psbbn)
            boot_mode="psbbn"
            shift
            ;;
        --image)
            [[ $# -ge 2 ]] || die "--image requires a path"
            image="$2"
            shift 2
            ;;
        --image=*)
            image="${1#*=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            pcsx2_args+=("$1")
            shift
            ;;
    esac
done

configured_image=""
if [[ -f "$INI" ]]; then
    configured_image=$(awk -F= '
        /^[[:space:]]*\[/ { section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section) }
        section == "[DEV9/Hdd]" && /^[[:space:]]*HddFile[[:space:]]*=/ {
            value=$2
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
            print value
            exit
        }
    ' "$INI")
fi

if [[ -z "$image" ]]; then
    image="${configured_image:-${CONFIG_DIR}/DEV9hdd.raw}"
fi
case "$image" in
    "~") image="$HOME" ;;
    "~/"*) image="$HOME/${image#\~/}" ;;
esac

if [[ -f "$INI" && -n "$configured_image" ]]; then
    configured_path="$configured_image"
    case "$configured_path" in
        "~") configured_path="$HOME" ;;
        "~/"*) configured_path="$HOME/${configured_path#\~/}" ;;
    esac
    if [[ "$configured_path" != "$image" ]]; then
        die "PCSX2 [DEV9/Hdd] HddFile is $configured_path, not $image. Run ./PSBBN-Definitive-Patch.sh -pcsx2 $image first."
    fi
fi

[[ -f "$image" ]] || die "PCSX2 HDD image not found: $image. Run ./PSBBN-Definitive-Patch.sh -pcsx2 and install HOSDMenu or PSBBN first."

find_pcsx2() {
    local candidate

    if [[ -n "${PSBBN_PCSX2_BIN:-}" ]]; then
        [[ -x "$PSBBN_PCSX2_BIN" ]] || die "PSBBN_PCSX2_BIN is not executable: $PSBBN_PCSX2_BIN"
        printf '%s\n' "$PSBBN_PCSX2_BIN"
        return 0
    fi

    for candidate in \
        "$HOME/Applications/pcsx2-2.8.2/squashfs-root/AppRun" \
        "$HOME/Applications/pcsx2-2.8.2/squashfs-root/usr/bin/pcsx2-qt" \
        "$HOME/Applications/PCSX2.AppImage" \
        "$HOME/Applications/pcsx2.AppImage"; do
        if [[ -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done

    for candidate in pcsx2-qt pcsx2; do
        if command -v "$candidate" >/dev/null 2>&1; then
            command -v "$candidate"
            return 0
        fi
    done

    return 1
}

find_whiterhino() {
    local candidate

    if [[ -n "${PSBBN_WHITERHINO_BIN:-}" ]]; then
        [[ -x "$PSBBN_WHITERHINO_BIN" ]] || die "PSBBN_WHITERHINO_BIN is not executable: $PSBBN_WHITERHINO_BIN"
        printf '%s\n' "$PSBBN_WHITERHINO_BIN"
        return 0
    fi

    if [[ -n "${PSBBN_PCSX2_BIN:-}" ]]; then
        [[ -x "$PSBBN_PCSX2_BIN" ]] || die "PSBBN_PCSX2_BIN is not executable: $PSBBN_PCSX2_BIN"
        printf '%s\n' "$PSBBN_PCSX2_BIN"
        return 0
    fi

    candidate="$HOME/Applications/whiterhino/build/bin/pcsx2-qt"
    if [[ -x "$candidate" ]]; then
        printf '%s\n' "$candidate"
        return 0
    fi

    return 1
}

find_pfs_shell() {
    local helper_dir="${TOOLKIT_PATH}/scripts/helper"
    local candidate=""

    if [[ "$(uname -s)" == "Darwin" ]]; then
        candidate="${helper_dir}/darwin-arm64/PFS Shell.elf"
    else
        case "$(uname -m)" in
            x86_64|amd64) candidate="${helper_dir}/PFS Shell.elf" ;;
            aarch64|arm64) candidate="${helper_dir}/aarch64/PFS Shell.elf" ;;
            *) return 1 ;;
        esac
    fi

    [[ -x "$candidate" ]] || return 1
    printf '%s\n' "$candidate"
}

extract_psbbn_elf() {
    local outdir="$1" helper out
    helper=$(find_pfs_shell) || die "PFS Shell helper not found for this platform. Set PSBBN_PCSX2_PSBBN_ELF to an extracted osdboot.elf."
    out="${outdir}/osdboot.elf"

    printf 'device %s\nmount __system\ncd p2lboot\nlcd %s\nget osdboot.elf\numount\nexit\n' "$image" "$outdir" |
        "$helper" >/dev/null 2>&1 || true

    if [[ ! -s "$out" ]]; then
        die "PSBBN osdboot.elf was not found in $image. Install PSBBN first, or set PSBBN_PCSX2_PSBBN_ELF to an extracted osdboot.elf."
    fi

    printf '%s\n' "$out"
}

if [[ "$boot_mode" == "psbbn" ]]; then
    pcsx2_bin=$(find_whiterhino) || die "WhiteRhino executable not found. Set PSBBN_WHITERHINO_BIN to the WhiteRhino pcsx2-qt binary (default: $HOME/Applications/whiterhino/build/bin/pcsx2-qt)."

    ee_interpreter=$(awk -F= '
        /^[[:space:]]*\[/ { section=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section) }
        section == "[EmuCore/CPU/Recompiler]" && /^[[:space:]]*EnableEE[[:space:]]*=/ {
            value=$2
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
            print tolower(value)
            exit
        }
    ' "$INI" 2>/dev/null)
    if [[ "$ee_interpreter" != "false" ]]; then
        die "PSBBN requires the EE interpreter. Set EnableEE = false under [EmuCore/CPU/Recompiler] in $INI, then try again."
    fi

    psbbn_elf="${PSBBN_PCSX2_PSBBN_ELF:-}"
    if [[ -z "$psbbn_elf" ]]; then
        tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/psbbn-pcsx2.XXXXXX") || die "Failed to create a temporary directory."
        psbbn_elf=$(extract_psbbn_elf "$tmp_dir")
    fi
    [[ -f "$psbbn_elf" ]] || die "PSBBN osdboot.elf not found: $psbbn_elf"
else
    [[ -f "$ELF" ]] || die "HOSDMenu ELF not found: $ELF"
    pcsx2_bin=$(find_pcsx2) || die "PCSX2 executable not found. Set PSBBN_PCSX2_BIN to the PCSX2 binary or AppRun path."
fi

if [[ -n "${PCSX2_QPA_PLATFORM:-}" ]]; then
    export QT_QPA_PLATFORM="$PCSX2_QPA_PLATFORM"
fi

if [[ "$boot_mode" == "psbbn" ]]; then
    echo "Launching PSBBN in WhiteRhino (direct ELF boot)..."
    echo "  WhiteRhino: $pcsx2_bin"
    echo "  Image:      $image"
    echo "  ELF:        $psbbn_elf"
    "$pcsx2_bin" -elf "$psbbn_elf" -gameargs "-dev9=NICHDD" ${pcsx2_args[@]+"${pcsx2_args[@]}"}
else
    echo "Launching HOSDMenu in PCSX2 (direct ELF boot)..."
    echo "  PCSX2: $pcsx2_bin"
    echo "  Image: $image"
    echo "  ELF:   $ELF"
    "$pcsx2_bin" -elf "$ELF" ${pcsx2_args[@]+"${pcsx2_args[@]}"}
fi

exit $?
