#!/usr/bin/env bash
#
# PSBBN Definitive Project
# Copyright (C) 2024-2026 CosmicScale
#
# <https://github.com/CosmicScale/PSBBN-Definitive-Project>
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

# Check if the shell is bash
if [ -z "$BASH_VERSION" ]; then
    echo "Error: This script must be run using Bash. Try running it with: bash $0"
    exit 1
fi

# macOS /bin/bash is 3.2 and stops on ${var,,} and declare -A, so this
# block comes first and uses only bash 3.2 syntax.
if [[ "$(uname -s)" == Darwin && -z "${PSBBN_DARWIN_ENTERED:-}" ]]; then
    export PSBBN_DARWIN_ENTERED=1
    exec "$(cd "$(dirname "$0")" && pwd)/scripts/platform/darwin/enter.sh" "$@"
fi

[[ -t 0 && -t 1 ]] || exit 1

echo -e "\e[8;45;110t"
term_width=110

export LC_MESSAGES=C
export LC_ALL=C.UTF-8
export LAUNCHED_BY_MAIN=1

# Set paths
export PATH="$PATH:/sbin:/usr/sbin"
TOOLKIT_PATH="$(pwd)"
SCRIPTS_DIR="${TOOLKIT_PATH}/scripts"
ASSETS_DIR="${SCRIPTS_DIR}/assets"
HELPER_DIR="${SCRIPTS_DIR}/helper"
. "${HELPER_DIR}/device.sh"
STORAGE_DIR="${SCRIPTS_DIR}/storage"
LANG_DIR="${ASSETS_DIR}/lang"
OPL="${SCRIPTS_DIR}/OPL"
LOG_FILE="${TOOLKIT_PATH}/logs/setup.log"
arch="$(uname -m)"

URL="https://archive.org/download/psbbn-definitive-patch-v5"

if [[ "$arch" = "x86_64" ]]; then
    # x86-64
    POPS2CUE="${HELPER_DIR}/pops2cue"
    HDL_DUMP="${HELPER_DIR}/HDL Dump.elf"
    MKFS_EXFAT="${HELPER_DIR}/mkfs.exfat"
    PFS_FUSE="${HELPER_DIR}/PFS Fuse.elf"
    PFS_SHELL="${HELPER_DIR}/PFS Shell.elf"
    APA_FIXER="${HELPER_DIR}/PS2 APA Header Checksum Fixer.elf"
    PSU_EXTRACT="${HELPER_DIR}/PSU Extractor.elf"
    SQLITE="${HELPER_DIR}/sqlite"
elif [[ "$arch" = "aarch64" ]]; then
    # ARM64
    POPS2CUE="${HELPER_DIR}/aarch64/pops2cue"
    HDL_DUMP="${HELPER_DIR}/aarch64/HDL Dump.elf"
    MKFS_EXFAT="${HELPER_DIR}/aarch64/mkfs.exfat"
    PFS_FUSE="${HELPER_DIR}/aarch64/PFS Fuse.elf"
    PFS_SHELL="${HELPER_DIR}/aarch64/PFS Shell.elf"
    APA_FIXER="${HELPER_DIR}/aarch64/PS2 APA Header Checksum Fixer.elf"
    PSU_EXTRACT="${HELPER_DIR}/aarch64/PSU Extractor.elf"
    SQLITE="${HELPER_DIR}/aarch64/sqlite"
fi

mkdir -p "${TOOLKIT_PATH}/logs" >/dev/null 2>&1

if [ -f "$LOG_FILE" ]; then
    size=$(stat -c%s "$LOG_FILE" 2>/dev/null || stat -f%z "$LOG_FILE")

    if [ "$size" -gt 4194304 ]; then
        : > "$LOG_FILE"
    fi
fi

# Initialize variables
wsl=false
pcsx2_mode=false
pcsx2_image=""

# Parse options and optional positional arguments:
#   -wsl                 WSL compatibility mode
#   -pcsx2 [image]       attach/create a PCSX2 raw HDD image and configure PCSX2
#   /path/to/log         copy the log there on exit
#   <serial>             select the PS2 drive by serial number
args=("$@")
i=0
while [[ $i -lt ${#args[@]} ]]; do
    arg="${args[$i]}"
    case "$arg" in
        -wsl)
            wsl=true
            ;;
        -pcsx2)
            pcsx2_mode=true
            if [[ $((i + 1)) -lt ${#args[@]} && -n "${args[$((i + 1))]}" && "${args[$((i + 1))]}" != -* ]]; then
                pcsx2_image="${args[$((i + 1))]}"
                i=$((i + 1))
            fi
            ;;
        "")
            ;;
        /*)
            path_arg="${arg%/}"
            ;;
        *)
            if [[ -z "$serialnumber" ]]; then
                serialnumber="$arg"
            fi
            ;;
    esac
    i=$((i + 1))
done

# Get system locale if $SYS_LANG is not already set
if [[ -z "$SYS_LANG" ]]; then
    SYS_LANG="${LANG:-$(locale 2>/dev/null | awk -F= '/^LANG=/{print $2}')}"
fi

SYS_LANG="${SYS_LANG,,}"  # lowercase for easier matching

case "$SYS_LANG" in
    ja*|jp*)
        LANG_FILE="jpn"
        ;;
    fr*)
        LANG_FILE="fre"
        ;;
    es*|sp*)
        LANG_FILE="spa"
        ;;
    de*|ge*)
        LANG_FILE="ger"
        ;;
    it*)
        LANG_FILE="ita"
        ;;
    pt*|po*)
        LANG_FILE="por"
        ;;
    hu*)
        LANG_FILE="hun"
       ;;
    ru*)
        LANG_FILE="rus"
       ;;
    *)
        LANG_FILE="eng"
        ;;
esac

declare -A UI_TEXT

if [[ -f "${LANG_DIR}/$LANG_FILE.txt" ]]; then
    while IFS='=' read -r key value; do
        [[ -z "$key" ]] && continue
        UI_TEXT["$key"]="$value"
    done < "${LANG_DIR}/$LANG_FILE.txt"
else
    echo "[X] Error: Language file not found."
    sleep 3
    exit 1
fi

text_width() {
    python3 -c '
from wcwidth import wcswidth
import sys
print(wcswidth(sys.argv[1]))
' "$1"
}

center_title() {
    local text=" $1 "

    local text_len
    text_len=$(text_width "$text")

    local total_padding=$(( term_width - text_len ))

    # Prevent negative padding
    (( total_padding < 0 )) && total_padding=0

    local left_padding=$(( total_padding / 2 ))
    local right_padding=$(( total_padding - left_padding ))

    printf '%*s' "$left_padding" '' | tr ' ' '='
    printf '%s' "$text"
    printf '%*s\n' "$right_padding" '' | tr ' ' '='
}

center_menu() {
    local longest=0
    local MENU_KEYS=(
        MAIN_MENU_OPTION_1
        MAIN_MENU_OPTION_2
        MAIN_MENU_OPTION_3
        MAIN_MENU_OPTION_4
        MAIN_MENU_OPTION_5
        MAIN_MENU_OPTION_6
    )

    for key in "${MENU_KEYS[@]}"; do
        local text="${UI_TEXT[$key]}"
        local width=$(text_width "$text")

        (( width > longest )) && longest=$width
    done

    padding=$(( (term_width - longest + 3) / 2 ))
}

center_text() {
    local text="$1"

    local display_width=$(text_width "$text")

    local padding=$(( (term_width - display_width) / 2 ))

    (( padding < 0 )) && padding=0

    printf "%*s%s" "$padding" "" "$text"
}

print_centered_file() {
    local file="$1"

    python3 - "$term_width" "$file" <<'PY'
import sys
import re
from wcwidth import wcwidth

term_width = int(sys.argv[1])
file = sys.argv[2]

INDENT = "  "
INDENT_W = 2

_wcwidth = wcwidth

def w(s):
    total = 0
    for c in s:
        wc = _wcwidth(c)
        if wc > 0:
            total += wc
    return total


def wrap_english(text):
    words = text.split()
    lines = []
    cur = []
    cur_w = 0

    available_width = term_width

    for word in words:
        word_w = w(word)
        add_w = word_w + (1 if cur else 0)

        if cur_w + add_w <= available_width:
            cur.append(word)
            cur_w += add_w
        else:
            if cur:
                lines.append(" ".join(cur))
            cur = [word]
            cur_w = word_w
            available_width = term_width - INDENT_W

    if cur:
        lines.append(" ".join(cur))

    return lines


def wrap_japanese(text):
    lines = []
    cur = ""
    cur_w = 0

    available_width = term_width

    for ch in text:
        ch_w = _wcwidth(ch)
        if ch_w < 0:
            ch_w = 0

        if cur_w + ch_w <= available_width:
            cur += ch
            cur_w += ch_w
        else:
            lines.append(cur)
            cur = ch
            cur_w = ch_w
            available_width = term_width - INDENT_W

    if cur:
        lines.append(cur)

    return lines


def is_cjk(text):
    return any(
        '\u3040' <= c <= '\u30ff' or
        '\u3400' <= c <= '\u4dbf' or
        '\u4e00' <= c <= '\u9fff'
        for c in text
    )

def wrap(line):
    return wrap_japanese(line) if is_cjk(line) else wrap_english(line)

wrapped = []
max_w = 0

with open(file, encoding="utf-8") as f:
    for raw in f:
        line = raw.rstrip("\n")

        if not line:
            wrapped.append("")
            continue

        is_bullet = line.startswith("•")

        parts = wrap(line)

        for i, p in enumerate(parts):

            if is_bullet:
                if i > 0:
                    p = INDENT + p
            else:
                p = INDENT + p

            wrapped.append(p)
            max_w = max(max_w, w(p))


pad = max((term_width - max_w) // 2, 0)
prefix = " " * pad

for line in wrapped:
    print(prefix + line)

PY
}

error_msg() {
  error_1="$1"
  error_2="$2"
  error_3="$3"
  error_4="$4"

  echo
  echo "[X]" "$error_1"
  [ -n "$error_2" ] && echo && echo "$error_2"
  [ -n "$error_3" ] && echo "$error_3"
  [ -n "$error_4" ] && echo "$error_4"
  echo
  echo "${UI_TEXT[ERROR_TROUBLE]}"
  echo "${UI_TEXT[TROUBLE_URL]}"
  echo
  read -n 1 -s -r -p "${UI_TEXT[EXIT_KEY]}" </dev/tty
  echo
  exit 1
}

pcsx2_config_dir() {
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/PCSX2"
}

pcsx2_default_image() {
    printf '%s/DEV9hdd.raw\n' "$(pcsx2_config_dir)"
}

pcsx2_cleanup() {
    if [[ "${pcsx2_loop_attached:-0}" == "1" && -n "${pcsx2_loopdev:-}" ]]; then
        sudo losetup -d "$pcsx2_loopdev" >/dev/null 2>&1 || true
        pcsx2_loop_attached=0
    fi
}

pcsx2_write_ini() {
    local ini="$1" image="$2"
    python3 - "$ini" "$image" <<'PY'
import os
import re
import sys

ini, image = sys.argv[1], sys.argv[2]
os.makedirs(os.path.dirname(ini), exist_ok=True)
try:
    with open(ini, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()
    mode = os.stat(ini).st_mode & 0o777
except FileNotFoundError:
    lines = []
    mode = 0o644

sec_re = re.compile(r"^\s*\[([^\]]+)\]\s*$")
start = None
end = len(lines)
for idx, line in enumerate(lines):
    m = sec_re.match(line)
    if not m:
        continue
    if start is None:
        if m.group(1).strip() == "DEV9/Hdd":
            start = idx
    else:
        end = idx
        break

if start is None:
    while lines and lines[-1].strip() == "":
        lines.pop()
    if lines:
        lines.append("")
    lines.extend(["[DEV9/Hdd]", "HddEnable = true", "HddFile = " + image])
else:
    found_auto = False
    found_file = False
    for idx in range(start + 1, end):
        if re.match(r"^\s*HddEnable\s*=", lines[idx]):
            lines[idx] = "HddEnable = true"
            found_auto = True
        elif re.match(r"^\s*HddFile\s*=", lines[idx]):
            lines[idx] = "HddFile = " + image
            found_file = True
    missing = []
    if not found_auto:
        missing.append("HddEnable = true")
    if not found_file:
        missing.append("HddFile = " + image)
    if missing:
        pos = end
        while pos > start + 1 and lines[pos - 1].strip() == "":
            pos -= 1
        lines[pos:pos] = missing

tmp = ini + ".psbbn.tmp"
with open(tmp, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
os.chmod(tmp, mode)
os.replace(tmp, ini)
PY
}

pcsx2_setup() {
    local image cfg_dir image_dir existing raw_size ini tries=0

    image="${pcsx2_image:-$(pcsx2_default_image)}"
    case "$image" in
        "~") image="$HOME" ;;
        "~/"*) image="$HOME/${image#\~/}" ;;
    esac
    if [[ "$image" != /* ]]; then
        image="$PWD/$image"
    fi

    cfg_dir="$(pcsx2_config_dir)"
    image_dir=$(dirname "$image")
    if ! mkdir -p "$image_dir"; then
        echo "[X] Error: Failed to create $image_dir." >> "${LOG_FILE}"
        error_msg "${UI_TEXT[ERROR_CREATE]} $image_dir"
    fi
    image="$(cd "$image_dir" && pwd)/$(basename "$image")"

    echo "PCSX2 mode: using HDD image $image" >> "${LOG_FILE}"
    sudo modprobe loop >/dev/null 2>&1 || true

    if [[ ! -e "$image" ]]; then
        echo "Creating sparse 32 GiB PCSX2 HDD image at $image..." >> "${LOG_FILE}"
        if ! truncate -s 32G "$image"; then
            echo "[X] Error: Failed to create $image." >> "${LOG_FILE}"
            error_msg "${UI_TEXT[ERROR_CREATE]} $image"
        fi
    fi

    raw_size=$(stat -c%s "$image" 2>/dev/null || stat -f%z "$image")
    if (( raw_size < 34359738368 )); then
        echo "[X] Error: PCSX2 HDD image is smaller than 32 GiB: $image" >> "${LOG_FILE}"
        error_msg "Error" "PCSX2 HDD image must be at least 32 GiB: $image"
    fi
    pcsx2_image_path="$image"

    existing=$(sudo losetup -j "$image" 2>/dev/null | awk -F: 'NR == 1 {print $1}')
    if [[ -n "$existing" ]]; then
        pcsx2_loopdev="$existing"
        pcsx2_loop_attached=0
        sudo partprobe "$pcsx2_loopdev" >/dev/null 2>&1 || true
    else
        if ! pcsx2_loopdev=$(sudo losetup --find --show --partscan "$image" 2>>"${LOG_FILE}"); then
            echo "[X] Error: Failed to attach $image to a loop device." >> "${LOG_FILE}"
            error_msg "Error" "Failed to attach the PCSX2 HDD image. Is loop device support available?"
        fi
        pcsx2_loop_attached=1
        sudo partprobe "$pcsx2_loopdev" >/dev/null 2>&1 || true
    fi

    while [[ ! -b "$(psbbn_partition_node "$pcsx2_loopdev" 3)" && $tries -lt 10 ]]; do
        sleep 0.2
        sudo partprobe "$pcsx2_loopdev" >/dev/null 2>&1 || true
        tries=$((tries + 1))
    done

    export PSBBN_DEVICE="$pcsx2_loopdev"
    export PSBBN_PCSX2=1

    ini="${cfg_dir}/inis/PCSX2.ini"
    echo "Updating PCSX2 HDD configuration in $ini" >> "${LOG_FILE}"
    if ! pcsx2_write_ini "$ini" "$image" >> "${LOG_FILE}" 2>&1; then
        echo "[X] Error: Failed to update $ini." >> "${LOG_FILE}"
        error_msg "Error" "Failed to update PCSX2 configuration: $ini"
    fi
    echo "Attached $image as $PSBBN_DEVICE" >> "${LOG_FILE}"
    pcsx2_mode=true
}

copy_log() {
    pcsx2_cleanup
    if [[ -n "$path_arg" ]]; then
        cp "${LOG_FILE}" "$path_arg" > /dev/null 2>&1
    fi
}

git_update() {
    # Source archives downloaded from GitHub are not Git repositories. Keep
    # them usable; there is simply no automatic update to fetch.
    if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
        echo "Not a Git repository; skipping automatic update." >> "${LOG_FILE}"
        return 0
    fi
    # Fetch updates from the remote
    git fetch >> "${LOG_FILE}" 2>&1

        # Check the current status of the repository
        LOCAL=$(git rev-parse @)
        REMOTE=$(git rev-parse @{u})

        if [ "$LOCAL" = "$REMOTE" ]; then
            echo "No updates available — running the latest version of the PSBBN Definitive Project script." >> "${LOG_FILE}"
        else
            if [ "$wsl" = "true" ]; then
                echo "[X] Error: Git pull failed." >> "${LOG_FILE}"
                error_msg "${UI_TEXT[ERROR_GIT_1]}" " " "${UI_TEXT[ERROR_TROUBLE]}" " " "${UI_TEXT[TROUBLE_URL_2]}"
            else
                echo "Downloading updates..." >> "${LOG_FILE}"
                echo "${UI_TEXT[UPDATE_GIT_1]}"

                # Get a list of files that have changed remotely
                UPDATED_FILES=$(git diff --name-only "$LOCAL" "$REMOTE")

                if [ -n "$UPDATED_FILES" ]; then
                    echo "Files updated in the remote repository:" >> "${LOG_FILE}"
                    echo "${UI_TEXT[UPDATE_GIT_2]}"
                    echo "$UPDATED_FILES" | tee -a "${LOG_FILE}"

                    # Prepare the working tree for the update
                    while IFS= read -r file; do
                        [ -z "$file" ] && continue

                        # Does this path exist in the current LOCAL commit?
                        if git cat-file -e "${LOCAL}:${file}" 2>/dev/null; then
                            # Existing tracked file:
                            # discard local modifications so the remote version can be pulled.
                            git checkout "$LOCAL" -- "$file" >> "${LOG_FILE}" 2>&1
                        else
                            # New file in the remote:
                            # remove it if an untracked local file is occupying the path.
                            if [ -e "$file" ] || [ -L "$file" ]; then
                                if ! git ls-files --error-unmatch -- "$file" >/dev/null 2>&1; then
                                    echo "Removing conflicting untracked file: $file" >> "${LOG_FILE}"
                                    rm -rf -- "$file"
                                fi
                            fi
                        fi
                    done <<< "$UPDATED_FILES"

                    # Pull the latest changes
                    if ! git pull --ff-only >> "${LOG_FILE}" 2>&1; then
                        echo "[X] Error: Git pull failed." >> "${LOG_FILE}"
                        error_msg "${UI_TEXT[ERROR_GIT_1]}" " " "${UI_TEXT[ERROR_TROUBLE]}" " " "${UI_TEXT[TROUBLE_URL_2]}"
                    fi
                    echo
                    echo "[✓] The repository has been successfully updated." >> "${LOG_FILE}"
                    echo "[✓] ${UI_TEXT[UPDATE_GIT_3]}"
                    echo
                    read -n 1 -s -r -p "${UI_TEXT[UPDATE_GIT_4]}" </dev/tty
                    echo
                    exit 0
                fi
            fi
        fi
}

check_required_files() {
    local missing=false

    # List of required files
    local required_files=(
        "${SCRIPTS_DIR}/Setup.sh"
        "${SCRIPTS_DIR}/PSBBN-Installer.sh"
        "${SCRIPTS_DIR}/HOSDMenu-Installer.sh"
        "${SCRIPTS_DIR}/Game-Installer.sh"
        "${SCRIPTS_DIR}/Extras.sh"
        "${SCRIPTS_DIR}/Media-Installer.sh"
        "${HELPER_DIR}/art_downloader.py"
        "${HELPER_DIR}/binmerge.py"
        "${HELPER_DIR}/list-builder.py"
        "${HELPER_DIR}/list-sorter.py"
        "${HELPER_DIR}/music-installer.py"
        "${HELPER_DIR}/ps2iconmaker.sh"
        "${HELPER_DIR}/ziso.py"
        "${ASSETS_DIR}/database/AppDB.csv"
        "${ASSETS_DIR}/database/ArtDB.csv"
        "${ASSETS_DIR}/database/TitlesDB_PS1.csv"
        "${ASSETS_DIR}/database/TitlesDB_PS2.csv"
        "${ASSETS_DIR}/database/PS1DB.xml"
        "${ASSETS_DIR}/database/PS2DB.xml"
        "${ASSETS_DIR}/database/ps1_vmc_groups.list"
        "${ASSETS_DIR}/database/ps2_vmc_groups.list"
        "${HELPER_DIR}/genvmc.c"
        "${HELPER_DIR}/genvmc.h"
        "${HELPER_DIR}/psmbuild.py"
        "${POPS2CUE}"
        "${HDL_DUMP}"
        "${MKFS_EXFAT}"
        "${PFS_FUSE}"
        "${PFS_SHELL}"
        "${APA_FIXER}"
        "${PSU_EXTRACT}"
        "${SQLITE}"
        "${ASSETS_DIR}/Ember/ember.elf"
        "${ASSETS_DIR}/osdmenu/hosdmenu.elf"
        "${ASSETS_DIR}/osdmenu/OSDMBR.XLF"
        "${ASSETS_DIR}/neutrino/neutrino.elf"
        "${ASSETS_DIR}/OPL/RIPTOPL-RA-UNPAKT.ELF"
        "${ASSETS_DIR}/Icon-templates/PS1-Template.png"
        "${ASSETS_DIR}/music/bitrate"
        "${ASSETS_DIR}/music/music.db"
        "${ASSETS_DIR}/kernel/ps2-linux-ntsc"
        "${ASSETS_DIR}/kernel/ps2-linux-vga"
        "${ASSETS_DIR}/autorun.ico"
        "${TOOLKIT_PATH}/.envrc"
        "${SCRIPTS_DIR}/nix/flake.lock"
        "${SCRIPTS_DIR}/nix/flake.nix"
    )

    # List of required non-empty directories
    local required_dirs=(
        "${TOOLKIT_PATH}/icons/art"
        "${TOOLKIT_PATH}/icons/ico"
        "${TOOLKIT_PATH}/games"
        "${TOOLKIT_PATH}/media"
    )

    # Check each file
    for file in "${required_files[@]}"; do
        if [[ ! -f "$file" ]]; then
            echo "Missing file: $file" >> "$LOG_FILE"
            missing=true
        fi
    done

    # Check each directory
    for dir in "${required_dirs[@]}"; do
        if [[ ! -d "$dir" || -z "$(ls -A "$dir" 2>/dev/null)" ]]; then
            echo "Missing or empty directory: $dir" >> "$LOG_FILE"
            missing=true
        fi
    done

    # If any were missing, exit with error
    if [[ "$missing" == true ]]; then
        echo "[X] Error: Essential files not found." >> "$LOG_FILE"
        error_msg "${UI_TEXT[ERROR_MISSING_1]}" "${UI_TEXT[ERROR_MISSING_2]}"
    fi
}

check_cmd() {
    if ! command -v "$1" &> /dev/null; then
        echo "[X] Missing command: $1" >> "$LOG_FILE"
        MISSING=1
    else
        echo "[✓] $1 found" >> "$LOG_FILE"
    fi
}

check_python_pkg() {
    if ! scripts/venv/bin/python -c "import $1" &> /dev/null; then
        echo "[X] Missing Python package: $1" >> "$LOG_FILE"
        MISSING=1
    else
        echo "[✓] Python package '$1' found" >> "$LOG_FILE"
    fi
}

check_dep(){
    MISSING=0
    echo >> "$LOG_FILE"
    echo "Checking Dependences:" >> "$LOG_FILE"
    echo "--- System commands ---" >> "$LOG_FILE"
    check_cmd axel
    check_cmd convert       # from ImageMagick
    check_cmd xxd
    check_cmd python3
    check_cmd bc
    check_cmd rsync
    check_cmd curl
    check_cmd wget
    check_cmd ffmpeg
    check_cmd lvm
    check_cmd timeout
    check_cmd mkfs.vfat
    check_cmd mke2fs
    check_cmd ldconfig
    check_cmd sfdisk
    check_cmd partprobe
    check_cmd bchunk
    check_cmd pkg-config
    check_cmd ffmpegthumbnailer
    check_cmd bsdtar
    check_cmd dmsetup
    if [[ "$(uname -s)" == Darwin ]]; then
        # The shims answer for the Linux tool names; check the packages behind them.
        "${SCRIPTS_DIR}/platform/darwin/check-deps.sh" >> "$LOG_FILE" 2>&1 || MISSING=1
    fi

    if ! pkg-config --exists icu-i18n 2>/dev/null; then
        echo "[X] libicu-dev not found." >> "$LOG_FILE"
        MISSING=1
    fi

    if [ "$wsl" = "true" ]; then
        [[ -d /proc/sys/fs/binfmt_misc ]] && echo "[✓] binfmt support exists"  >> "$LOG_FILE" || MISSING=1
    fi

    if [[ "$arch" = "x86_64" ]] && [[ -z "$IN_NIX_SHELL" ]]; then
        if [ -x /lib/ld-linux.so.2 ]; then
            echo "[✓] 32-bit glibc runtime exists (ld-linux.so.2)" >> "$LOG_FILE"
        else
            echo "[X] 32-bit glibc runtime missing (ld-linux.so.2)" >> "$LOG_FILE"
            MISSING=1
        fi
    fi

    echo >> "$LOG_FILE"
    echo "--- exFAT support ---" >> "$LOG_FILE"

    if grep -qw exfat /proc/filesystems 2>/dev/null; then
        echo "[✓] Native kernel exFAT support detected." >> "$LOG_FILE"
    else
        sudo modprobe exfat 2>/dev/null
        if grep -qw exfat /proc/filesystems 2>/dev/null; then
            echo "[✓] Native kernel exFAT support detected (after modprobe)." >> "$LOG_FILE"
        elif command -v mount.exfat-fuse &>/dev/null; then
            echo "[✓] FUSE-based exFAT support detected (mount.exfat-fuse)." >> "$LOG_FILE"
        else
            echo "[X] No exFAT support found. Running setup..." >> "$LOG_FILE"
            MISSING=1
        fi
    fi

    echo >> "$LOG_FILE"
    echo "--- Python virtual environment ---" >> "$LOG_FILE"
    if [ ! -d "scripts/venv" ]; then
        echo "[X] Python venv not found in scripts/venv" >> "$LOG_FILE"
        MISSING=1
    else
        echo "[✓] Python venv found" >> "$LOG_FILE"
        check_python_pkg lz4
        check_python_pkg natsort
        check_python_pkg mutagen
        check_python_pkg tqdm
        check_python_pkg icu
        check_python_pkg pykakasi
        check_python_pkg PIL
        check_python_pkg unidecode
        check_python_pkg textual
        check_python_pkg wcwidth
    fi

    if { ldconfig -p 2>/dev/null | grep -q "libfuse.so.2"; } || pkg-config --exists fuse 2>/dev/null; then
        echo "[✓] FUSE2 (libfuse.so.2) is installed." >> "$LOG_FILE"
    else
        echo "[X] FUSE2 (libfuse.so.2) is missing." >> "$LOG_FILE"
        MISSING=1
    fi

    if [ "$MISSING" -ne 0 ]; then
        return 1
    fi
}

get_latest_file() {
    local prefix="$1"        # e.g., "psbbn-eng" or "psbbn-definitive-patch"
    local display="$2"       # e.g., "English language pack"
    local remote_list remote_versions remote_version

    # Reset globals
    LATEST_FILE=""

    # Extract .gz filenames from the HTML
    remote_list=$(grep -oP "${prefix}-v[0-9]+\.[0-9]+\.[0-9]+\.tar\.gz" "$HTML_FILE" 2>/dev/null)

    if [[ -n "$remote_list" ]]; then
    # Extract version numbers and sort them
        remote_versions=$(echo "$remote_list" | \
            grep -oP 'v[0-9]+\.[0-9]+\.[0-9]+' | \
            sed 's/v//' | \
            sort -V)
        remote_version=$(echo "$remote_versions" | tail -n1)
        echo "Found $display version $remote_version" >> "${LOG_FILE}"

        LATEST_FILE="${prefix}-v${remote_version}.tar.gz"

        if [[ "$prefix" == "psbbn-definitive-patch" ]]; then
            LATEST_VERSION="$remote_version"
        elif [[ "$prefix" == "language-pak-$lang" ]]; then
            LATEST_LANG="$remote_version"
        elif [[ "$prefix" == "channels-$lang" ]]; then
            LATEST_CHAN="$remote_version"
        fi
    else
        echo "Could not find the latest version of the $display." >> "${LOG_FILE}"
    fi
}

UNMOUNT_ALL() {
    while IFS= read -r mount_point; do
        [[ -z "$mount_point" ]] && continue

        echo "Unmounting $mount_point..." >> "${LOG_FILE}"

        sudo umount -- "$mount_point" \
            && echo "[✓] Successfully unmounted $mount_point." >> "${LOG_FILE}" || {
                echo "[X] Error: Failed to unmount: $mount_point"
                error_msg "${UI_TEXT[ERROR_UNMOUNT]} $mount_point"
            }
    done < <(lsblk -ln -o MOUNTPOINT "$DEVICE")

    findmnt -nr -o TARGET | sed 's/\\x20/ /g' | while IFS= read -r line; do
        case "$line" in
            "$STORAGE_DIR/"*)
                echo "Unmounting: <$line>" >> "$LOG_FILE"
                sudo umount "$line" || {
                    echo "[X] Error: Failed to unmount $line" >> "${LOG_FILE}"
                    error_msg "${UI_TEXT[ERROR_UNMOUNT]} $line"
                    }
                ;;
        esac
    done

    # Get the device basename
    DEVICE_CUT=$(basename "$DEVICE")

    # List all existing maps for this device
    existing_maps=$(sudo dmsetup ls 2>/dev/null | awk -v dev="$DEVICE_CUT" '$1 ~ "^"dev"-" {print $1}')

    # Force-remove each existing map
    for map_name in $existing_maps; do
        sudo dmsetup remove -f "$map_name" 2>/dev/null
    done
}

MOUNT_OPL() {
    local opl_part
    opl_part=$(psbbn_partition_node "$DEVICE" 3)
    mkdir -p "${OPL}" 2>>"${LOG_FILE}" || {
        echo "[X] Error: Failed to create ${OPL}." >> "${LOG_FILE}"
        error_msg "${UI_TEXT[ERROR_CREATE]} ${OPL}."
        }

    sudo mount -o uid=$UID,gid=$(id -g) "$opl_part" "${OPL}" >> "${LOG_FILE}" 2>&1

    # Handle possibility host system's `mount` is using Fuse
    if [ $? -ne 0 ] && hash mount.exfat-fuse; then
        sudo mount.exfat-fuse -o uid=$UID,gid=$(id -g) "$opl_part" "${OPL}" >> "${LOG_FILE}" 2>&1
    fi
}

UNMOUNT_OPL() {
    sync
    sudo umount -l "${OPL}" >> "${LOG_FILE}" 2>&1
}

flash_update() {
    local on=$1

    # Only flash if UPDATE is "YES"
    [[ "$UPDATE" != "YES" ]] && return

    prompt_len=$(( ${#UI_TEXT[MENU_PROMPT]} + padding ))
    opt3_len=$(( ${#UI_TEXT[MAIN_MENU_OPTION_3]} + padding ))

    if (( prompt_len > opt3_len )); then
        # Prompt is longer
        diff=$(( prompt_len - opt3_len - 4 ))
        move="tput cub $diff"
    elif (( prompt_len < opt3_len )); then
        # Prompt is shorter
        diff=$(( opt3_len - prompt_len + 4 ))
        move="tput cuf $diff"
    fi

    # Save current cursor (so user can type)
    tput sc
    # Move cursor up 10 lines from prompt to option 3
    tput cuu 10
    $move

    if (( on )); then
        printf %s "${UI_TEXT[UPDATE_AVAILABLE]}"
    else
        printf "%*s" "${#UI_TEXT[UPDATE_AVAILABLE]}" ""
    fi

    # Restore cursor so input stays at prompt
    tput rc
}

activate_python() {

    if [ -n "$IN_NIX_SHELL" ]; then
        echo "Running in Nix environment - packages should be provided by flake." >> "${LOG_FILE}"
        return
    fi

    echo >> "${LOG_FILE}"
    echo "Activating Python virtual environment..." >> "${LOG_FILE}"
    # Try activating the virtual environment twice before failing
    if ! source "${SCRIPTS_DIR}/venv/bin/activate" 2>>"${LOG_FILE}"; then
        echo "Failed to activate the Python virtual environment. Retrying..." >> "${LOG_FILE}"
        sleep 2
    
        if ! source "${SCRIPTS_DIR}/venv/bin/activate" 2>>"${LOG_FILE}"; then
            echo "[X] Error: Failed to activate the Python virtual environment." >> "${LOG_FILE}"
            error_msg "Error" "${UI_TEXT[ERROR_ACTIVATE_PYTHON]}"
        fi
    fi
}

option_one() {
    "${SCRIPTS_DIR}/PSBBN-Installer.sh" -install "$LANG_FILE" "$serialnumber" "$path_arg"
}

option_two() {
    "${SCRIPTS_DIR}/HOSDMenu-Installer.sh" "$LANG_FILE" "$serialnumber" "$path_arg"
}

option_three() {
    "${SCRIPTS_DIR}/PSBBN-Installer.sh" -update "$LANG_FILE" "$path_arg"
}

option_four() {
    "${SCRIPTS_DIR}/Game-Installer.sh" "$LANG_FILE" "$path_arg"
}

option_five() {
    "${SCRIPTS_DIR}/Media-Installer.sh" "$LANG_FILE" "$wsl" "$path_arg"
}

option_six() {
    "${SCRIPTS_DIR}/Extras.sh" "$LANG_FILE" "$path_arg"
}

option_seven() {
    PSBBN_PCSX2_IMAGE="$pcsx2_image_path" "${SCRIPTS_DIR}/pcsx2-boot.sh"
}

option_eight() {
    PSBBN_PCSX2_IMAGE="$pcsx2_image_path" "${SCRIPTS_DIR}/pcsx2-boot.sh" --psbbn
}

SPLASH() {
    clear
    cat << "EOF"

 ______  _________________ _   _  ______      __ _       _ _   _            ______          _           _   
 | ___ \/  ___| ___ \ ___ \ \ | | |  _  \    / _(_)     (_) | (_)           | ___ \        (_)         | |  
 | |_/ /\ `--.| |_/ / |_/ /  \| | | | | |___| |_ _ _ __  _| |_ ___   _____  | |_/ / __ ___  _  ___  ___| |_ 
 |  __/  `--. \ ___ \ ___ \ . ` | | | | / _ \  _| | '_ \| | __| \ \ / / _ \ |  __/ '__/ _ \| |/ _ \/ __| __|
 | |    /\__/ / |_/ / |_/ / |\  | | |/ /  __/ | | | | | | | |_| |\ V /  __/ | |  | | | (_) | |  __/ (__| |_ 
 \_|    \____/\____/\____/\_| \_/ |___/ \___|_| |_|_| |_|_|\__|_| \_/ \___| \_|  |_|  \___/| |\___|\___|\__|
                                                                                          _/ |              
                                                                                         |__/               

EOF
}

# Function to display the menu
display_menu() {
    SPLASH
    center_text "${UI_TEXT[CREDIT]}"
    printf "\n\n\n\n"
    if [[ "$pcsx2_mode" == "true" ]]; then
        printf "  PCSX2 HDD image: %s\n  HOSDMenu runs in stock PCSX2 2.8.2 (option 7).\n  PSBBN requires WhiteRhino with EnableEE = false (option 8).\n\n" "$pcsx2_image_path"
    fi
    printf "%*s%s\n\n" "$padding" "1) " "${UI_TEXT[MAIN_MENU_OPTION_1]}"
    printf "%*s%s\n\n" "$padding" "2) " "${UI_TEXT[MAIN_MENU_OPTION_2]}"
    printf "%*s%s\n\n" "$padding" "3) " "${UI_TEXT[MAIN_MENU_OPTION_3]}"
    printf "%*s%s\n\n" "$padding" "4) " "${UI_TEXT[MAIN_MENU_OPTION_4]}"
    printf "%*s%s\n\n" "$padding" "5) " "${UI_TEXT[MAIN_MENU_OPTION_5]}"
    printf "%*s%s\n\n" "$padding" "6) " "${UI_TEXT[MAIN_MENU_OPTION_6]}"
    if [[ "$pcsx2_mode" == "true" ]]; then
        printf "%*s%s\n\n" "$padding" "7) " "Boot HOSDMenu in PCSX2 (direct ELF)"
        printf "%*s%s\n\n" "$padding" "8) " "Boot PSBBN in WhiteRhino (direct ELF)"
    fi
    printf "%*s%s\n\n" "$padding" "q) " "${UI_TEXT[MENU_QUIT]}"
    printf "%*s%s " "$((padding - 3))" "" "${UI_TEXT[MENU_PROMPT]}"
}

trap 'echo; exit 130' INT
trap copy_log EXIT

cd "${TOOLKIT_PATH}"

if ! echo "########################################################################################################" | tee -a "${LOG_FILE}" >/dev/null 2>&1; then
    sudo rm -f "${LOG_FILE}"
    if ! echo "########################################################################################################" | tee -a "${LOG_FILE}" >/dev/null 2>&1; then
        echo
        error_msg "${UI_TEXT[ERROR_LOG]}"
    fi
fi

date >> "${LOG_FILE}"
echo >> "${LOG_FILE}"
echo "Tootkit path: $TOOLKIT_PATH" >> "${LOG_FILE}"
echo  >> "${LOG_FILE}"
{ echo -n "PSBBN Definitive Project Version: "; git rev-parse --short HEAD; } >> "${LOG_FILE}" 2>&1
cat /etc/*-release >> "${LOG_FILE}" 2>&1
echo >> "${LOG_FILE}"
echo "WSL: $wsl" >> "${LOG_FILE}"
echo "Disk Serial: $serialnumber" >> "${LOG_FILE}"
echo "Path: $path_arg" >> "${LOG_FILE}"
echo "Language: $LANG_FILE" >> "${LOG_FILE}"
echo >> "${LOG_FILE}"

if [[ "$arch" != "x86_64" && "$arch" != "aarch64" ]]; then
    echo "[X] Error: Unsupported CPU architecture: $(uname -m). This script requires x86-64 or ARM64." >> "${LOG_FILE}"
    error_msg "${UI_TEXT[ERROR_UNSUPPORTED_4]}"
    exit 1
fi

git_update

check_required_files

# Detect WSL
if grep -qi microsoft /proc/version 2>/dev/null; then
    # Detect distro
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        case " $ID $ID_LIKE " in
            *" fedora "*|*" arch "*)
                echo "Unsupported distro under WSL: $NAME. Please use Debian instead."
                echo -n "${UI_TEXT[ERROR_UNSUPPORTED_5]}"; echo -n " $NAME. "; echo "${UI_TEXT[ERROR_UNSUPPORTED_6]}"
                exit 1
                ;;
        esac
    fi
fi

rm "${TOOLKIT_PATH}/"*.log >/dev/null 2>&1
rm -rf "${TOOLKIT_PATH}/"{storage,node_modules,venv,gamepath.cfg} >/dev/null 2>&1
rm -rf "${TOOLKIT_PATH}/scripts/"{node_modules,package.json,package-lock.json} >/dev/null 2>&1
rm -rf "${TOOLKIT_PATH}/scripts/assets/"psbbn-definitive-image* >/dev/null 2>&1
rmdir "${TOOLKIT_PATH}/OPL" >/dev/null 2>&1

if ! check_dep; then
    if ! "${TOOLKIT_PATH}/scripts/Setup.sh" $LANG_FILE; then
        exit 1
    else
        # Forget where commands were found before Setup.sh installed packages.
        hash -r
        check_dep || {
            echo "[X] Error: Dependencies still missing after setup." >> "${LOG_FILE}"
            error_msg "${UI_TEXT[ERROR_CHECK_DEP]}"
        }
    fi
fi

activate_python

if [[ "$pcsx2_mode" == "true" ]]; then
    pcsx2_setup
fi

DEVICE="${PSBBN_DEVICE:-$(psbbn_detect_opl_device)}"

if [[ -z "$DEVICE" ]]; then
    UPDATE="NO"
else
    UNMOUNT_ALL
    MOUNT_OPL
    psbbn_version=$(head -n 1 "$OPL/version.txt" 2>/dev/null)
    osdmenu_version=$(awk -F' *= *' '$1=="OSDMenu"{print $2}' "${OPL}/version.txt")

    if [[ -z "$osdmenu_version" && "$(printf '%s\n' "4.0.0" "$psbbn_version" | sort -V | head -n1)" == "4.0.0" ]]; then
        osdmenu_version="1.0.0"
    fi

    lang=$(awk -F' *= *' '$1=="LANG"{print $2}' "${OPL}/version.txt")

    if [[ "$lang" != "jpn" && "$lang" != "ger" && "$lang" != "ita" && "$lang" != "por" && "$lang" != "spa" && "$lang" != "fre" && "$lang" != "hun" && "$lang" != "rus" ]]; then
        lang="eng"
    fi

    LANG_VER=$(awk -F' *= *' '$1=="LANG_VER"{print $2}' "${OPL}/version.txt")
    CHAN_VER=$(awk -F' *= *' '$1=="CHAN_VER"{print $2}' "${OPL}/version.txt")

    echo "psbbn_version = $psbbn_version" >> "${LOG_FILE}"
    echo "osdmenu_version = $osdmenu_version" >> "${LOG_FILE}"
    echo "LANG = $lang" >> "${LOG_FILE}"
    echo "LANG_VER = $LANG_VER" >> "${LOG_FILE}"
    echo "CHAN_VER = $CHAN_VER" >> "${LOG_FILE}"


    UNMOUNT_OPL

    if [[ -n "$psbbn_version" || -n $osdmenu_version || -n "$LANG_VER" || -n "$CHAN_VER" ]]; then

        HTML_FILE=$(mktemp)
        timeout 20 wget -O "$HTML_FILE" "$URL" -o - >> "$LOG_FILE" 2>&1

        if [[ -n "$psbbn_version" ]]; then
            get_latest_file "psbbn-definitive-patch" "PSBBN Definitive Patch"

            if [ "$(printf '%s\n' "$LATEST_VERSION" "$psbbn_version" | sort -V | tail -n1)" != "$psbbn_version" ]; then
                PSBBN_UPDATE="YES"
            fi
        fi

        if [[ -n "$LANG_VER" ]]; then
            get_latest_file "language-pak-$lang" "$lang language pack"

            if [ "$(printf '%s\n' "$LATEST_LANG" "$LANG_VER" | sort -V | tail -n1)" != "$LANG_VER" ]; then
                LANG_UPDATE="YES"
                echo "Lang Update: $LANG_UPDATE" >> "${LOG_FILE}"
            fi
        fi

        if [[ -n "$CHAN_VER" ]]; then
            get_latest_file "channels-$lang" "$lang channels"

            if [ "$(printf '%s\n' "$LATEST_CHAN" "$CHAN_VER" | sort -V | tail -n1)" != "$CHAN_VER" ]; then
                CHAN_UPDATE="YES"
            fi
        fi

        if [[ -n "$osdmenu_version" ]]; then
            LATEST_OSD=$(<"${ASSETS_DIR}/osdmenu/version.txt")
            
            if [ "$(printf '%s\n' "$LATEST_OSD" "$osdmenu_version" | sort -V | tail -n1)" != "$osdmenu_version" ]; then
                OSD_UPDATE="YES"
            fi
        fi

        if [ "$PSBBN_UPDATE" == "YES" ] || [ "$OSD_UPDATE" == "YES" ] || [ "$LANG_UPDATE" == "YES" ] || [ "$CHAN_UPDATE" == "YES" ]; then
            UPDATE="YES"
        else
            UPDATE="NO"
        fi
    fi
fi

echo >> "$LOG_FILE"

if [ "$UPDATE" == "NO" ]; then
    echo "PS2 System software is up to date." >> "$LOG_FILE"
else
    echo "PS2 System software update available." >> "$LOG_FILE"
fi

if [ -f "${ASSETS_DIR}/lang/changelog_main_$LANG_FILE.txt" ]; then
    SPLASH
    center_title "${UI_TEXT[CHANGELOG]}"
    echo
    print_centered_file "${ASSETS_DIR}/lang/changelog_main_$LANG_FILE.txt"
    echo
    echo
    center_text "${UI_TEXT[CHANGELOG_1]}"
    echo "$text"
    center_text "${UI_TEXT[CHANGE_URL]}"
    echo "$text"
    echo
    center_text "${UI_TEXT[CHANGELOG_2]}"
    echo "$text"
    center_text "https://youtu.be/GaJn694D9LA"
    echo "$text"
    echo
    echo "=============================================================================================================="
    echo
    center_text "${UI_TEXT[CONTINUE]}"
    read -n 1 -s -r -p "$text" </dev/tty
    rm "${ASSETS_DIR}/lang/changelog_main_$LANG_FILE.txt"
fi

clear
center_menu
display_menu

# Main loop
while true; do
    flash_update $flash
    flash=$((2 - flash))

    # Non-blocking read with 1s timeout
    if read -r -t 1 choice; then
        echo
        case $choice in
            1) option_one; UPDATE="NO"; display_menu ;;  # redraw menu once after script finishes
            2) option_two; UPDATE="NO"; display_menu ;;
            3) option_three; UPDATE="NO"; display_menu ;;
            4) option_four; display_menu ;;
            5) option_five; display_menu ;;
            6) option_six; display_menu ;;
            7)
               if [[ "$pcsx2_mode" == "true" ]]; then
                   clear
                   option_seven
                   clear
                   display_menu
               else
                   printf "%*s%s " "$((padding - 3))" "" "${UI_TEXT[MENU_INVALID]}"
                   sleep 2
                   display_menu
               fi
               ;;
            8)
               if [[ "$pcsx2_mode" == "true" ]]; then
                   clear
                   option_eight
                   clear
                   display_menu
               else
                   printf "%*s%s " "$((padding - 3))" "" "${UI_TEXT[MENU_INVALID]}"
                   sleep 2
                   display_menu
               fi
               ;;
            q|Q) clear; break ;;
            *) printf "%*s%s " "$((padding - 3))" "" "${UI_TEXT[MENU_INVALID]}"
               sleep 2
               display_menu ;;
        esac
    fi
done
