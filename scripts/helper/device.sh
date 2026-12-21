# Shared helpers for locating the PS2 HDD and naming its partitions.

# Print the partition device node for a whole-disk device and partition number.
# Linux names partitions of loop, nvme, mmcblk, zram, ram and partitionable md
# devices with a "p" separator (/dev/loop35p3); SCSI/SATA/IDE and macOS use a
# suffix without one (/dev/sda3, /dev/disk43 through the macOS sudo shim).
psbbn_partition_node() {
    local device="$1" number="$2"
    if [[ "$(uname -s)" == Darwin ]]; then
        printf '%s%s\n' "$device" "$number"
        return 0
    fi
    case "$device" in
        /dev/loop*|/dev/nvme*|/dev/mmcblk*|/dev/zram*|/dev/ram*|/dev/md*)
            printf '%sp%s\n' "$device" "$number"
            ;;
        *)
            printf '%s%s\n' "$device" "$number"
            ;;
    esac
}

# Print the whole-disk device node containing the exFAT partition labelled OPL.
# Handles partition names that end in "pN" as well as the traditional sdXN.
psbbn_detect_opl_device() {
    local part parent
    part=$(sudo blkid -t TYPE=exfat | grep OPL | awk -F: '{print $1; exit}')
    [[ -z "$part" ]] && return 0

    # The macOS blkid shim already prints the whole disk.
    if [[ "$(uname -s)" != Darwin ]]; then
        parent=$(lsblk -ndo PKNAME "$part" 2>/dev/null | head -n1)
        if [[ -n "$parent" ]]; then
            printf '/dev/%s\n' "$parent"
            return 0
        fi
    fi

    printf '%s\n' "$part" | sed 's/[0-9]*$//'
}
