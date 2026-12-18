#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later

# ==============================================================================
# ARMBIAN INSTALLER FOR AMLogic DEVICES (UNOFFICIAL)
# @uthor: Pedro Rigolin
# ==============================================================================

# Keep in sync with VERSION at the repository root (enforced by CI). Embedded here so the installed
# script in /usr/bin reports its version on its own, without needing the repository around.
VERSION="2.0.0"

# ------------------------------------------------------------------------------
# ARGUMENT CHECK (VERSION / HELP / ARGC)
# Handled before the root check and cd / so a regular user can query --version
# or --help, and a mistyped option never starts an interactive installation.
# ------------------------------------------------------------------------------
if [ "$#" -gt 0 ]; then
    case "$1" in
        -v|-V|--version)
            if [ "$#" -gt 1 ]; then
                echo "Usage: ${0##*/} [-h | --help | -v | --version]" >&2
                exit 1
            fi
            echo "armbian-install-amlogic $VERSION"
            exit 0
            ;;
        -h|--help)
            if [ "$#" -gt 1 ]; then
                echo "Usage: ${0##*/} [-h | --help | -v | --version]" >&2
                exit 1
            fi
            echo "armbian-install-amlogic $VERSION — Armbian Installer for Amlogic Devices"
            echo ""
            echo "Usage: sudo ${0##*/}"
            echo "       ${0##*/} [-h | --help | -v | --version]"
            echo ""
            echo "Options:"
            echo "  -h, --help       Show this help message and exit"
            echo "  -v, --version    Show installer version and exit"
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            echo "Usage: sudo ${0##*/}" >&2
            echo "       ${0##*/} [-h | --help | -v | --version]" >&2
            exit 1
            ;;
    esac
fi

# ------------------------------------------------------------------------------
# ROOT PRIVILEGE CHECK
# This script requires root privileges to manipulate disks and partitions.
# ------------------------------------------------------------------------------
if [ "$EUID" -ne 0 ]; then
  echo "Please run as root!"
  exit 1
fi

# The installer must not stand inside a mount point of the target disk: a process whose current
# directory is there keeps the mount busy, and ensure_target_unmounted would list the installer itself
# as the holder. Every path used below is absolute
cd / || exit 1

# DEPENDENCY CHECK
# Required packages:
#   - pv: Progress viewer for disk operations
#   - ncurses-bin: Provides tput
#   - dialog: TUI dialogs for user interaction
#   - dosfstools: FAT32 filesystem tools (mkfs.vfat)
#   - e2fsprogs: ext4 filesystem tools (mkfs.ext4)
#   - util-linux: Provides lsblk, blkid, blockdev, findmnt, flock, dmesg, wipefs and blkdiscard
#                 (mount, umount and swapoff come from the package mount on Debian/Ubuntu,
#                 a required package that is always installed). blkdiscard is the only one
#                 that is optional: without it the wipe uses plain writes (dd) only, and the
#                 wipe mode dialog shows the fast erase as not available.
#   - fdisk: Partition table editor (standalone pkg on Debian 11+; binary ships
#            with util-linux on older Ubuntu — checked by binary, not by package)
#   - parted: Provides partprobe to notify kernel of partition changes
#   - pigz | gzip: Decompress the gzip-compressed asset (ASSET_FILE).
#                  At least one of them must be installed and working. They are
#                  NOT in DEPENDENCIES: they are handled separately below (see
#                  GZ_CANDIDATES), so a missing pigz never aborts the install.
#                  Priority: pigz first (parallel, faster), gzip as fallback.
#                  The tool in use is stored in $GZ.
#   - rsync: Efficient file synchronization
#   - udev: Provides udevadm
#
# Not in DEPENDENCIES, on purpose:
#   - coreutils, grep, sed, awk, findutils, diffutils, dpkg and apt: essential or required packages
#     of Debian and Ubuntu, always present.
#   - procps (free, uptime) and systemd (poweroff): used only for the log and for the final power
#     off, never in the middle of an installation.
#   - openssh-client (ssh-keygen): optional, the installer looks for it before using it.
# Every command that is needed is checked by name in COMMAND CHECK, before the lock.
# ------------------------------------------------------------------------------
DEPENDENCIES=(pv ncurses-bin dialog dosfstools e2fsprogs util-linux parted rsync udev)

# Compression tool candidates for ASSET_FILE (*.gz), in priority order.
# The first one that is installed AND works is used (see selection below).
GZ_CANDIDATES=(pigz gzip)    # preference order

# Decompression tool chosen for ASSET_FILE: "pigz" or "gzip".
# Filled by the loop below with the first candidate that is installed and passes
# a compress/decompress round trip. Used by the ASSET_FILE integrity check and by
# the on-the-fly decompression during injection, and recorded in the session
# log. Only empty until the loop runs: the script exits if no candidate works.
GZ=""

# apt options for the dependency installs (mandatory packages and the
# compression tools). Without a timeout, a device that has a link but no working internet
# (router without uplink, captive Wi-Fi, firewall) can hang for minutes before apt
# gives up. Timeout=30 abandons an unresponsive server after 30s (http and
# https); Retries=1 allows a single retry before moving on. Conservative on
# purpose, so slow links are not mistaken for "offline".
APT_OPTS=(-o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=1)

# Whether `apt-get update` already ran in this session (0 = no, 1 = yes).
# Lets the package lists be refreshed at most once: it is set to 1 right after
# the update in the mandatory install below, and checked again before the
# compression tool installs so they don't repeat it.
APT_UPDATED=0

# fdisk: standalone package on Debian 11+; already bundled in util-linux on older Ubuntu.
if ! command -v fdisk &>/dev/null; then
    DEPENDENCIES+=(fdisk)
fi

MISSING_PKGS=()

echo "armbian-install-amlogic v$VERSION"
echo "Checking dependencies..."

for pkg in "${DEPENDENCIES[@]}"; do

    if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed"; then

        echo "Dependency missing: $pkg"

        MISSING_PKGS+=("$pkg")

    fi

done

if [ ${#MISSING_PKGS[@]} -ne 0 ]; then

    echo "Installing missing dependencies: ${MISSING_PKGS[*]}"

    if [ "${APT_UPDATED:-0}" -eq 0 ]; then
        apt-get -q "${APT_OPTS[@]}" update
        APT_UPDATED=1
    fi

    # expand array unquoted so each element is a separate argument
    apt-get -q "${APT_OPTS[@]}" install -y "${MISSING_PKGS[@]}"

    if [ $? -ne 0 ]; then

        echo "CRITICAL ERROR: Failed to install dependencies (${MISSING_PKGS[*]})."

        echo "Please check your internet connection."

        exit 1

    fi

fi

for pkg in "${GZ_CANDIDATES[@]}"; do

    command -v "$pkg" &>/dev/null && continue

    echo "Compression tool missing: $pkg (trying to install)"

    if [ "${APT_UPDATED:-0}" -eq 0 ]; then
        apt-get -q "${APT_OPTS[@]}" update
        APT_UPDATED=1
    fi

    apt-get -q "${APT_OPTS[@]}" install -y "$pkg" || echo "Could not install $pkg."

done

for t in "${GZ_CANDIDATES[@]}"; do

    if command -v "$t" &>/dev/null && [ "$(echo ok | "$t" -c | "$t" -dc 2>/dev/null)" = "ok" ]; then
        GZ="$t"; break
    fi

done

if [ -z "$GZ" ]; then

    echo "CRITICAL ERROR: neither pigz nor gzip is installed and working."
    echo "Please check your internet connection."
    exit 1

fi

echo "Using $GZ for ASSET_FILE decompression."

# ------------------------------------------------------------------------------
# COMMAND CHECK
# The package check above (dpkg) does not prove that the commands can be run: many of them live in
# sbin directories, which are missing from the PATH of a shell started with "su" (without "-"), and
# the installer would only notice it in the middle of the installation, after the disk was wiped.
# Every command the installer needs is checked here, before anything is touched. Not checked:
# pigz and gzip (the compression tool selection above exits if none works), blkdiscard and
# ssh-keygen (optional, the installer looks for them before using them) and the commands of the
# packages that are always installed (coreutils, grep, sed, findutils, ...).
# ------------------------------------------------------------------------------
REQUIRED_COMMANDS=(awk blkid blockdev clear cmp dialog dmesg fdisk findmnt flock lsblk mkfs.ext4 mkfs.vfat mount partprobe pv rsync sha256sum swapoff tput udevadm umount wipefs)

MISSING_COMMANDS=()

for cmd in "${REQUIRED_COMMANDS[@]}"; do

    command -v "$cmd" &>/dev/null || MISSING_COMMANDS+=("$cmd")

done

if [ ${#MISSING_COMMANDS[@]} -ne 0 ]; then

    echo "CRITICAL ERROR: command(s) not found: ${MISSING_COMMANDS[*]}"
    echo "If the packages are installed, the PATH of this shell may lack /sbin and /usr/sbin."
    echo "Run the installer with sudo (or start the shell with 'su -') and try again."
    exit 1

fi

# ------------------------------------------------------------------------------
# SINGLE INSTANCE LOCK
# Prevents multiple instances of the installer from running simultaneously.
# Uses file descriptor 200 with flock for atomic locking.
# ------------------------------------------------------------------------------
LOCK_FILE="/tmp/armbian-install-amlogic.lock"

exec 200>"$LOCK_FILE"

flock -n -x 200 || {
    echo ""
    echo "################################################################"
    echo " CRITICAL ERROR: INSTALLER IS ALREADY RUNNING!"
    echo "################################################################"
    echo ""
    echo "Another instance of this script is holding the lock."
    echo "Please finish or kill the previous process before starting a new one."
    echo ""
    exit 1
}

# ------------------------------------------------------------------------------
# SESSION VARIABLES
# Unique session ID based on PID to allow safe concurrent debugging.
# Work directory contains all mount points for this installation session.
# ------------------------------------------------------------------------------
INSTALL_SESSION_ID="armbian-install-amlogic-$$"
WORK_DIR="/mnt/$INSTALL_SESSION_ID"

# Mount points for source (current system) and target (eMMC) partitions
MNT_SRC_BOOT="${WORK_DIR}/src_boot"
MNT_SRC_ROOT="${WORK_DIR}/src_root"
MNT_TGT_BOOT="${WORK_DIR}/tgt_boot"
MNT_TGT_ROOT="${WORK_DIR}/tgt_root"

# ------------------------------------------------------------------------------
# PRE-FLIGHT SPACE CHECK WORKSPACE
# Kept apart from the install mount points above so it is easy to debug.
# Everything inside is created/mounted only while check_space_requirements runs.
# ------------------------------------------------------------------------------
CHECK_DIR="${WORK_DIR}/space_check"
MNT_CHECK_BOOT="${CHECK_DIR}/src_boot"
MNT_CHECK_ROOT="${CHECK_DIR}/src_root"
CHECK_DST_DIR="${CHECK_DIR}/dst"     # empty dummy destination for rsync --dry-run

# ------------------------------------------------------------------------------
# RSYNC OPTIONS (single source of truth)
# The real copy (PHASE 3) and the space-check dry-run both expand these arrays,
# so the dry-run is guaranteed to use exactly the same flags and excludes.
#
# BOOT (FAT32 -> FAT32): -r and -t only. FAT stores no owner, group, permissions or hardlinks
#   (the --no-* flags make that explicit, and -H would fail on the target). -L copies what a
#   symlink points to, because FAT cannot store symlinks.
# ROOT (ext4 -> ext4): -a plus ACLs (-A), xattrs (-X: file capabilities live there) and hardlinks
#   (-H). --numeric-ids copies uid/gid as numbers, without looking up names.
#   -S (sparse) is deliberately NOT used: it turns any run of zeros into a hole, and a swapfile
#   with holes cannot be activated by swapon.
#   /boot/* is excluded: the new fstab mounts the BOOT partition over /boot, so anything under
#   /boot on the ROOT partition would be hidden dead weight (the /boot directory is still created).
# ROOT also leaves out: the journal directory (named after the old machine ID), the logs of the
#   installer (/var/lib/armbian-install-amlogic), the .deb files in the apt cache (what apt-get clean
#   removes) and crash dumps. Only exact paths with a known purpose: nothing is guessed by file name.
# Junk that other systems leave in the root of a volume they mounted (RSYNC_JUNK_ROOT): a pendrive that
#   was plugged into the Android of the device, or into Windows, macOS or a Linux desktop, comes back
#   with these folders, and they must not follow the system to the new disk. Same rule as above: exact
#   names at the root of the partition, each one created by a system on its own (never a folder a user
#   would make, like Music or DCIM), and none of them is created by Armbian. rsync compares names with
#   case, and FAT keeps the case of the system that created the name.
#   BOOT also leaves out the names that can show up in any folder (RSYNC_BOOT_JUNK_ANYWHERE): it is a
#   FAT partition with nothing but the kernel files, so no real file has these names. In ROOT the same
#   patterns could match real files, so ROOT does not use them.
# No -v: the file list is not needed (rsync errors still name the file) and bloats the log
#   (about 15 MiB for a desktop-sized rootfs). The real copies add --stats for a summary instead.
# ------------------------------------------------------------------------------
RSYNC_JUNK_ROOT=(
    # Android
    '/Android' '/LOST.DIR' '/.android_secure' '/.$Trash$'
    # Windows
    '/System Volume Information' '/$RECYCLE.BIN' '/RECYCLER' '/RECYCLED' '/FOUND.[0-9][0-9][0-9]'
    # macOS
    '/.Spotlight-V100' '/.fseventsd' '/.Trashes' '/.TemporaryItems' '/.DocumentRevisions-V100'
    '/.VolumeIcon.icns' '/.apdisk'
    # Linux desktops and fsck
    '/.Trash' '/.Trash-*' '/FSCK[0-9][0-9][0-9][0-9].REC'
)
RSYNC_BOOT_JUNK_ANYWHERE=('._*' '.DS_Store' '.TemporaryItems' 'Thumbs.db' 'ehthumbs.db' 'desktop.ini')

RSYNC_JUNK_OPTS=()
RSYNC_BOOT_JUNK_OPTS=()

for JUNK_NAME in "${RSYNC_JUNK_ROOT[@]}"; do
    RSYNC_JUNK_OPTS+=("--exclude=$JUNK_NAME")
done

for JUNK_NAME in "${RSYNC_BOOT_JUNK_ANYWHERE[@]}"; do
    RSYNC_BOOT_JUNK_OPTS+=("--exclude=$JUNK_NAME")
done

RSYNC_BOOT_OPTS=(-rtL --no-owner --no-group --no-perms "${RSYNC_JUNK_OPTS[@]}" "${RSYNC_BOOT_JUNK_OPTS[@]}")

RSYNC_ROOT_OPTS=(-aAXH --numeric-ids --delete
    --exclude={"/dev/*","/proc/*","/sys/*","/tmp/*","/run/*","/mnt/*","/media/*","/lost+found","/boot/*"}
    # logs: the journal directory is named after the old machine ID, and the logs of the installer
    # are kept apart from the installed system
    --exclude='/var/log/journal/*'
    --exclude='/var/lib/armbian-install-amlogic'
    # leftovers of the session on the source
    --exclude='/var/cache/apt/archives/*.deb'
    --exclude='/var/crash/*' --exclude='/var/lib/systemd/coredump/*'
    # junk of other systems at the root of the partition
    "${RSYNC_JUNK_OPTS[@]}")

# ==============================================================================
# FUNCTIONS
# Defined in the order they depend on each other: a function only uses the ones above it.
#
#   1. Logging                      6. Pre-flight checks (layout, space)
#   2. Formatting helpers           7. Target disk in-use guard
#   3. Terminal and dialog size     8. Disk wipe
#   4. Exit handling                9. SoC detection
#   5. Disk selection
# ==============================================================================
 
# ==============================================================================
# 1. LOGGING
# ==============================================================================

# ------------------------------------------------------------------------------
# LOGGING FUNCTIONS
# All operations are logged to a temporary file for debugging purposes.
# log(): Appends timestamped messages to the log file (default: INFO level).
# log_debug(): Detailed debug information for troubleshooting.
# log_error(): Error messages with ERROR prefix.
# log_warn(): Warning messages with WARN prefix.
# log_var(): Dumps variable name, value, and type for debugging.
# log_state(): Logs current state of important variables.
# log_header(): Creates a visual separator for major phases in the log.
# log_exit_code(): Logs a command and its exit code after execution.
# ------------------------------------------------------------------------------
TEMP_LOG="/tmp/armbian-install-amlogic.log"

# Writes an informational message with a timestamp to TEMP_LOG.
# Arguments: $1 - message text.
log() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO]  $1" >> "$TEMP_LOG"
}

# Writes a debug message with a timestamp to TEMP_LOG.
# Arguments: $1 - message text.
log_debug() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [DEBUG] $1" >> "$TEMP_LOG"
}

# Writes an error message with a timestamp to TEMP_LOG.
# Arguments: $1 - message text.
log_error() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] $1" >> "$TEMP_LOG"
}

# Writes a warning message with a timestamp to TEMP_LOG.
# Arguments: $1 - message text.
log_warn() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [WARN]  $1" >> "$TEMP_LOG"
}

# Logs a variable name, value and whether it is set or empty.
# Arguments: $1 - name of a variable available in the current shell.
log_var() {
    local var_name="$1"
    local var_value="${!var_name}"
    local var_status="SET"
    [ -z "$var_value" ] && var_status="EMPTY"
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [DEBUG] VAR: $var_name = '$var_value' [$var_status]" >> "$TEMP_LOG"
}

# Logs multiple variables as one labeled state snapshot.
# Arguments: $1 - snapshot label; $2 onward - variable names to include.
log_state() {
    local label="$1"
    shift
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [STATE] --- $label ---" >> "$TEMP_LOG"
    for var_name in "$@"; do
        local var_value="${!var_name}"
        local var_status="SET"
        [ -z "$var_value" ] && var_status="EMPTY"
        echo -e "    $var_name = '$var_value' [$var_status]" >> "$TEMP_LOG"
    done
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [STATE] --- END $label ---" >> "$TEMP_LOG"
}

# Logs the exit status captured from the previous command and returns it.
# Arguments: $1 - context describing the command.
# Returns: the captured exit status.
log_exit_code() {
    local code=$?
    local context="$1"
    if [ $code -eq 0 ]; then
        echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [DEBUG] EXIT_CODE: $code (SUCCESS) - $context" >> "$TEMP_LOG"
    else
        echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [DEBUG] EXIT_CODE: $code (FAILED) - $context" >> "$TEMP_LOG"
    fi
    return $code
}

# Writes a visual separator and title for a major phase to TEMP_LOG.
# Arguments: $1 - section title.
log_header() {
    echo -e "\n================================================================================" >> "$TEMP_LOG"
    echo -e "   $1" >> "$TEMP_LOG"
    echo -e "================================================================================\n" >> "$TEMP_LOG"
}

# ==============================================================================
# 2. FORMATTING HELPERS
# Pure helpers with no state: sizes, durations and text.
# ==============================================================================

# Formats a byte count using IEC units and a byte suffix.
# Arguments: $1 - non-negative byte count.
# Output: a formatted value such as "1.5KiB"; falls back to "<bytes> bytes"
# when numfmt is unavailable or cannot format the value.
fmt_bytes() {
    numfmt --to=iec-i --suffix=B --round=nearest --format=%.1f "$1" 2>/dev/null || echo "$1 bytes"
}

# Formats bytes as "N GiB" when they are a whole number of GiB, and as "N MiB" otherwise.
# Arguments: $1 - bytes.
format_size() {

    if [ $(( $1 % 1073741824 )) -eq 0 ]; then
        echo "$(( $1 / 1073741824 )) GiB"
    else
        echo "$(( $1 / 1048576 )) MiB"
    fi

}

# Formats seconds as "N s" or "N min" (rounded up).
# Arguments: $1 - seconds.
format_duration() {

    if [ "$1" -lt 60 ]; then
        echo "$1 s"
    else
        echo "$(( ($1 + 59) / 60 )) min"
    fi

}

# Formats seconds as "HH:MM:SS".
# Arguments: $1 - seconds.
format_hms() {

    printf '%02d:%02d:%02d' $(( $1 / 3600 )) $(( $1 % 3600 / 60 )) $(( $1 % 60 ))

}

# ------------------------------------------------------------------------------
# human_size: format a byte count as a short decimal string.
#
# Decimal units (1 GB = 10^9 bytes) on purpose, like balenaEtcher: they match
# the capacity printed on the package, so a "64 GB" card shows as "63.9 GB"
# instead of "59.5 GiB". There is no KB tier: anything under 1 GB is rounded to
# whole MB (and anything under 0.5 MB shows as "0 MB").
#
# Args:     $1  size in bytes (integer)
# Output:   "1.0 TB", "63.9 GB" or "512 MB" on stdout
# Returns:  0
# Needs:    awk
# ------------------------------------------------------------------------------
human_size() {   # bytes -> "63.9 GB" (decimal units, like balenaEtcher)
    awk -v b="$1" 'BEGIN {
        if (b >= 1e12)     printf "%.1f TB", b / 1e12
        else if (b >= 1e9) printf "%.1f GB", b / 1e9
        else               printf "%.0f MB", b / 1e6
    }'
}

# ------------------------------------------------------------------------------
# trim: strip leading and trailing whitespace from a string.
#
# Pure helper with no side effects (forks one sed). Whitespace inside the
# string is kept; disk_name squeezes it separately.
#
# Args:     $1  text to trim
# Output:   the trimmed text on stdout
# Returns:  0
# ------------------------------------------------------------------------------
trim() { sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<<"$1"; }

# ------------------------------------------------------------------------------
# shorten: truncate a string in the MIDDLE so both ends stay visible.
#
# Used for device names, where the tail is often the informative part. The
# marker is ASCII "..." rather than the Unicode ellipsis: serial and Linux
# consoles frequently cannot render the latter. The result is exactly <width>
# characters long when truncated, and the original text when it already fits.
#
# Args:     $1  text
#           $2  maximum width in columns; must be >= 4 (with 3 or less the
#               tail length becomes 0 and bash prints the whole string).
#               build_disk_menu guarantees >= 16.
# Output:   the (possibly shortened) text on stdout, no trailing newline
# Returns:  0
# ------------------------------------------------------------------------------
shorten() {      # shorten "text" width -> middle truncation with ASCII "..."
    local s="$1" w="$2" keep h t
    if [ "${#s}" -le "$w" ]; then printf '%s' "$s"; return; fi
    keep=$(( w - 3 )); h=$(( keep / 2 )); t=$(( keep - h ))
    printf '%s...%s' "${s:0:h}" "${s: -t}"
}

# ==============================================================================
# 3. TERMINAL AND DIALOG SIZE
# ==============================================================================

# Dialog sizing (see dialog_size). The margin leaves room for the backtitle, the shadow of the box and
# some padding: measured with dialog, 6 rows and 8 columns leave at least one free line above and below
# the box and three free columns at its left. The minimum keeps the result usable on a tiny terminal.
DIALOG_MARGIN_ROWS=6
DIALOG_MARGIN_COLS=8
DIALOG_MIN_ROWS=10
DIALOG_MIN_COLS=40
DIALOG_SIZE=()

# Size of the terminal, set by get_terminal_size; the fallback is used when it cannot be measured
TERMINAL_FALLBACK_ROWS=24
TERMINAL_FALLBACK_COLS=80
TERMINAL_ROWS=0
TERMINAL_COLS=0
TERMINAL_SIZE_WARNED=0

# Measures the terminal and sets TERMINAL_ROWS and TERMINAL_COLS. stty reads the terminal of stdin, and
# /dev/tty covers a stdin that was redirected. A size is accepted only when both numbers are positive
# (a serial console often reports 0 0). When nothing works, the fallback size is set, the failure is
# logged (only once per run, the size is measured again at every call) and 1 is returned.
get_terminal_size() {

    local method
    local size
    local rows
    local cols

    for method in stty_stdin stty_tty environment; do

        case "$method" in
            stty_stdin)     size=$(stty size 2>/dev/null) ;;
            stty_tty)       size=$( { stty size < /dev/tty; } 2>/dev/null) ;;
            environment)    size="${LINES:-} ${COLUMNS:-}" ;;
        esac

        read -r rows cols <<< "$size"

        if [[ "$rows" =~ ^[0-9]{1,6}$ && "$cols" =~ ^[0-9]{1,6}$ ]] && [ "$((10#$rows))" -gt 0 ] && [ "$((10#$cols))" -gt 0 ]; then

            TERMINAL_ROWS=$(( 10#$rows ))
            TERMINAL_COLS=$(( 10#$cols ))

            return 0

        fi

    done

    TERMINAL_ROWS=$TERMINAL_FALLBACK_ROWS
    TERMINAL_COLS=$TERMINAL_FALLBACK_COLS

    if [ "$TERMINAL_SIZE_WARNED" -eq 0 ]; then

        TERMINAL_SIZE_WARNED=1
        log_warn "Could not measure the terminal: using ${TERMINAL_ROWS}x${TERMINAL_COLS} for the size of the dialogs."

    fi

    return 1

}

# Chooses the size of a dialog from the maximum the caller wants and from the size of the terminal.
# The terminal minus a margin (DIALOG_MARGIN_ROWS and DIALOG_MARGIN_COLS) is the largest size a dialog
# gets. Each dimension is decided on its own:
#   - a number that fits is kept; a number that does not fit becomes the size that fits
#   - auto, a missing or an invalid value becomes the size that fits (an invalid one is also logged)
#   - 0 is passed as it is: dialog sizes that dimension by itself, with no margin
# The optional third value is the height of the list of a menu, checklist or radiolist. When the height
# had to be reduced, the list is reduced in the same proportion (never below 1 line). With auto, the list
# is the height of the dialog minus 8, as in the build script of Armbian; a number is also kept within it
# when the height is auto.
# Arguments: $1 - height; $2 - width; $3 - height of the list (optional).
# Sets DIALOG_SIZE (array): height, width and, when a third value was given, the height of the list.
# Use it as "${DIALOG_SIZE[@]}" right after the call.
dialog_size() {

    local -a requested=("${1:-}" "${2:-}" "${3:-}")
    local -a names=("height" "width" "list height")
    local -a kind=()
    local -a value=()
    local avail_h
    local avail_w
    local h
    local w
    local l
    local asked
    local i

    for i in 0 1 2; do

        if [ -z "${requested[i]}" ] || [ "${requested[i]}" = "auto" ]; then

            kind[i]="auto"

        elif [[ "${requested[i]}" =~ ^[0-9]{1,6}$ ]]; then

            value[i]=$(( 10#${requested[i]} ))
            kind[i]="num"
            [ "${value[i]}" -eq 0 ] && kind[i]="zero"

        else

            kind[i]="auto"
            log_warn "dialog_size: invalid ${names[i]} '${requested[i]}': using the calculated size."

        fi

    done

    get_terminal_size

    avail_h=$(( TERMINAL_ROWS - DIALOG_MARGIN_ROWS ))
    avail_w=$(( TERMINAL_COLS - DIALOG_MARGIN_COLS ))

    [ "$avail_h" -lt "$DIALOG_MIN_ROWS" ] && avail_h=$DIALOG_MIN_ROWS
    [ "$avail_w" -lt "$DIALOG_MIN_COLS" ] && avail_w=$DIALOG_MIN_COLS

    case "${kind[0]}" in
        zero)   h=0 ;;
        num)    h=${value[0]}; [ "$h" -gt "$avail_h" ] && h=$avail_h ;;
        *)      h=$avail_h ;;
    esac

    case "${kind[1]}" in
        zero)   w=0 ;;
        num)    w=${value[1]}; [ "$w" -gt "$avail_w" ] && w=$avail_w ;;
        *)      w=$avail_w ;;
    esac

    DIALOG_SIZE=("$h" "$w")

    if [ "$#" -ge 3 ]; then

        case "${kind[2]}" in

            zero)

                l=0
                ;;

            num)

                l=${value[2]}

                if [ "${kind[0]}" = "num" ] && [ "$h" -lt "${value[0]}" ]; then

                    # The height was reduced: the list follows in the same proportion
                    l=$(( l * h / value[0] ))

                elif [ "${kind[0]}" = "auto" ] && [ "$l" -gt $(( h - 8 )) ]; then

                    l=$(( h - 8 ))

                fi

                [ "$l" -lt 1 ] && l=1
                ;;

            *)

                l=0

                if [ "$h" -ne 0 ]; then

                    l=$(( h - 8 ))
                    [ "$l" -lt 1 ] && l=1

                fi
                ;;

        esac

        DIALOG_SIZE+=("$l")

    fi

    asked="'${1:-}' '${2:-}'"
    [ "$#" -ge 3 ] && asked+=" '$3'"

    log_debug "dialog_size: terminal ${TERMINAL_ROWS}x${TERMINAL_COLS}, asked $asked, result ${DIALOG_SIZE[*]}"

}

# ==============================================================================
# 4. EXIT HANDLING
# ==============================================================================

# ------------------------------------------------------------------------------
# KERNEL LOG LEVEL & TRAP HANDLER
# Saves original kernel log level to restore on exit.
# Suppresses kernel messages (dmesg -n 1) during installation to keep UI clean.
# Trap ensures cleanup runs on INT (Ctrl+C), TERM, or normal EXIT.
# ------------------------------------------------------------------------------
ORIGINAL_LOG_LEVEL=$(awk '{print $1}' /proc/sys/kernel/printk)

if [ -z "$ORIGINAL_LOG_LEVEL" ]; then ORIGINAL_LOG_LEVEL=7; fi

# Set by the "Exit to Shell" path: it is printed AFTER the screen is cleared, otherwise it would be erased
EXIT_NOTE=""

# Epoch seconds at the start of the session (set where the session header is written). on_exit
# uses it to log the total time. Empty until then, so an exit before that logs nothing.
SCRIPT_START=""

# Temp file with the exit status of the wipe pipeline (PHASE 1). Declared here so on_exit can
# remove it when the installer is interrupted while the wipe is running.
WIPE_STATUS_FILE=""

# Permanent copies of the session log. INSTALL_STARTED is set right before the first destructive step:
# only a session that got there is kept, so cancelling at a dialog does not use up one of the slots.
# The folder is outside /var/log on purpose: Armbian keeps /var/log in RAM and syncs it to the disk
# without propagating deletions, which would break the limit of copies.
INSTALL_STARTED=0
INSTALL_LOG_DIR="/var/lib/armbian-install-amlogic/logs"
INSTALL_LOG_KEEP=10
INSTALL_LOG_SAVED=""

# Set by the final dialog: on_exit issues the power off after the log has been saved
POWEROFF_REQUESTED=0

# ------------------------------------------------------------------------------
# CLEANUP FUNCTION
# Unmounts all partitions and removes temporary directories.
# Called on exit (trap) or when an error occurs.
# Uses lazy unmount (-l) as fallback for stubborn mounts.
# ------------------------------------------------------------------------------
cleanup_mounts() {

    local mnt
    local still_mounted=""

    if [ -z "$WORK_DIR" ]; then return; fi

    umount "$MNT_CHECK_ROOT" "$MNT_CHECK_BOOT" "$MNT_TGT_ROOT" "$MNT_TGT_BOOT" "$MNT_SRC_ROOT" "$MNT_SRC_BOOT" 2>/dev/null

    umount -l "$MNT_CHECK_ROOT" "$MNT_CHECK_BOOT" "$MNT_TGT_ROOT" "$MNT_TGT_BOOT" "$MNT_SRC_ROOT" "$MNT_SRC_BOOT" 2>/dev/null

    # rm --one-file-system does not protect the source ROOT: it is the partition of the running
    # system mounted a second time, with the same device number as /mnt, so rm would go into it.
    # Nothing is removed while any of the mount points is still mounted
    for mnt in "$MNT_CHECK_ROOT" "$MNT_CHECK_BOOT" "$MNT_TGT_ROOT" "$MNT_TGT_BOOT" "$MNT_SRC_ROOT" "$MNT_SRC_BOOT"; do
        findmnt --mountpoint "$mnt" &>/dev/null && still_mounted+=" $mnt"
    done

    if [ -n "$still_mounted" ]; then
        log_error "Still mounted after the cleanup:$still_mounted. $WORK_DIR was not removed."
        return
    fi

    if [ -d "$WORK_DIR" ]; then
        rmdir "$WORK_DIR" 2>/dev/null || rm -rf --one-file-system "$WORK_DIR" 2>/dev/null
    fi

}

# Saves a copy of the session log in INSTALL_LOG_DIR and keeps only the newest INSTALL_LOG_KEEP copies.
# Only a session that reached the first destructive step is kept (INSTALL_STARTED), so cancelling at
# a dialog does not use up one of the slots. It is best effort and never changes the exit status.
# The copy is written under a temporary name, flushed to the disk and compared with the original, and
# only then renamed: a power cut leaves the whole file or none. The folder belongs to the installer:
# once the new copy is in place, the old copies beyond the limit are removed, and so is everything
# else in the folder that is not a regular file with the exact name pattern. Nothing is removed when
# the copy fails, so a failure never shortens the history. The number in the name grows by one at
# each copy, because the clock of a device without an RTC is not reliable for ordering.
# Arguments: $1 - exit status of the installer.
# Sets INSTALL_LOG_SAVED to the path of the copy; it stays empty when the copy could not be made.
# Returns 1 when the copy could not be made.
save_install_log() {

    local status="$1"
    local result
    local pattern='^([0-9]{5})-[0-9]{8}-[0-9]{6}-(ok|failed|interrupted)\.log$'
    local name
    local entry
    local number
    local next=1
    local renamed
    local final
    local tmp
    local i
    local -a copies=()

    [ "$INSTALL_STARTED" -eq 1 ] || return 0

    # The folder is cleaned out below: refuse to touch anything that is not the folder of this installer
    case "$INSTALL_LOG_DIR" in
        */armbian-install-amlogic/logs) ;;
        *) return 1 ;;
    esac

    [ -L "$INSTALL_LOG_DIR" ] && return 1

    case "$status" in
        0)              result="ok" ;;
        129|130|143)    result="interrupted" ;;
        *)              result="failed" ;;
    esac

    (umask 077; mkdir -p "$INSTALL_LOG_DIR" 2>/dev/null) || return 1

    # A temporary file left by an interrupted copy
    rm -f "$INSTALL_LOG_DIR"/*.tmp

    # The copies that follow the naming pattern, oldest first (the number has a fixed width), and the next number
    for name in "$INSTALL_LOG_DIR"/*.log; do

        name="${name##*/}"

        if [[ "$name" =~ $pattern ]] && [ -f "$INSTALL_LOG_DIR/$name" ] && [ ! -L "$INSTALL_LOG_DIR/$name" ]; then

            copies+=("$name")
            number=$(( 10#${BASH_REMATCH[1]} ))

            [ "$number" -ge "$next" ] && next=$(( number + 1 ))

        fi

    done

    # The number has no room left: the copies that remain are renumbered from 1, in the same order, so the
    # rotation (which orders by the number) keeps working. A power cut halfway only scrambles their order
    if [ "$next" -gt 99999 ]; then

        for (( i = 0; i < ${#copies[@]}; i++ )); do

            name="${copies[i]}"
            renamed="$(printf '%05d' $(( i + 1 )))${name:5}"

            if [ "$name" != "$renamed" ]; then

                mv -f "$INSTALL_LOG_DIR/$name" "$INSTALL_LOG_DIR/$renamed" || return 1
                copies[i]="$renamed"

            fi

        done

        next=$(( ${#copies[@]} + 1 ))

    fi

    [ "$next" -le 99999 ] || return 1

    final="$INSTALL_LOG_DIR/$(printf '%05d' "$next")-$(date '+%Y%m%d-%H%M%S')-$result.log"
    tmp="$final.tmp"

    # Written before the copy, so that the copy says where it went
    log "Saving this log to $final."

    # fsync on the copy, then a byte-by-byte comparison with the original
    if ! ( umask 077; dd if="$TEMP_LOG" of="$tmp" conv=fsync 2>/dev/null ) || ! cmp -s "$TEMP_LOG" "$tmp"; then

        rm -f "$tmp"
        return 1

    fi

    # The rename is atomic: the final name only ever points to a complete file
    if ! mv -f "$tmp" "$final"; then

        rm -f "$tmp"
        return 1

    fi

    sync

    INSTALL_LOG_SAVED="$final"

    # Rotation: the new copy is already in place, so a failure above never shortens the history
    copies+=("${final##*/}")

    for (( i = 0; i < ${#copies[@]} - INSTALL_LOG_KEEP; i++ )); do

        rm -f "$INSTALL_LOG_DIR/${copies[i]}"

    done

    # Everything else in the folder is not ours: stray files, anything dropped there, hidden entries,
    # folders and links (a link is removed, never followed; a mounted filesystem is not entered)
    while IFS= read -r -d '' entry; do

        name="${entry##*/}"

        if ! [[ "$name" =~ $pattern ]] || [ ! -f "$entry" ] || [ -L "$entry" ]; then
            rm -rf --one-file-system "$entry"
        fi

    done < <(find "$INSTALL_LOG_DIR" -mindepth 1 -maxdepth 1 -print0)

}

# Restores the terminal and kernel log level, cleans up mounts, and exits with
# the status that triggered the EXIT, INT, or TERM trap.
on_exit() {

    local rc=$?
    local elapsed

    # The signals are ignored from here until the process ends: the unmount of a disk that has just
    # received the copy can take a long time to flush, and a second Ctrl+C (or a SIGTERM, or a dropped
    # SSH session) must not kill the cleanup, the copy of the log or the final power off halfway.
    # Ignored signals are inherited by umount, sync and dd, so they are not killed either
    trap - EXIT
    trap '' INT TERM HUP
    tput cnorm

    # Ctrl+C or SIGTERM after the first destructive step: the steps below can take a while and the
    # screen would show nothing, so the user may think the installer froze and turn the device off
    if { [ "$rc" -eq 130 ] || [ "$rc" -eq 143 ]; } && [ "$INSTALL_STARTED" -eq 1 ]; then

        dialog_size 11 60

        dialog --backtitle "$BACKTITLE" \
            --title "Wait" \
            --infobox "\nInterrupt received. Finishing the installation steps...\n\nUnmounting the disks and saving the log. This can take a while on slow disks.\n\nDo not turn the device off." \
            "${DIALOG_SIZE[@]}"

    fi

    cleanup_mounts

    if [ -n "$SCRIPT_START" ]; then
        elapsed=$(( $(date +%s) - SCRIPT_START ))
        log "Session ended at $(date '+%d/%m/%Y %H:%M:%S'). Total time: $(format_hms "$elapsed") (exit status $rc)."
    fi

    save_install_log "$rc"

    [ -n "$WIPE_STATUS_FILE" ] && rm -f "$WIPE_STATUS_FILE"

    dmesg -n "$ORIGINAL_LOG_LEVEL"
    clear
    echo "Installation finished or interrupted."

    [ -n "$EXIT_NOTE" ] && echo "$EXIT_NOTE"

    # Where the log of this session is
    if [ -n "$INSTALL_LOG_SAVED" ]; then
        echo "Log saved to $INSTALL_LOG_SAVED"
    elif [ "$INSTALL_STARTED" -eq 1 ]; then
        echo "WARNING: the log could not be saved. The copy in $TEMP_LOG is lost when the system restarts."
    elif [ "$rc" -ne 0 ]; then
        echo "Log of this session: $TEMP_LOG (kept until the system restarts)."
    fi

    # Last step: the log is already on the disk when the system goes down
    [ "$POWEROFF_REQUESTED" -eq 1 ] && poweroff

    exit "$rc"

}

trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

dmesg -n 1

# ==============================================================================
# 5. DISK SELECTION
# ==============================================================================

# Largest disk an MBR partition table can address: 2^32 sectors x 512 bytes.
MBR_MAX_BYTES=2199023255552            # 2 TiB: MBR addressing limit

# Root of the sysfs tree. Overridable only so the functions can be tested
# against a fake tree; always /sys in real use.
SYSFS="${SYSFS:-/sys}"

# --- device information ---------------------------------------------------------

# ------------------------------------------------------------------------------
# is_emmc_chip: decide whether an MMC-protocol device is an eMMC chip.
#
# DTB-independent by design. It uses only signals that come from the chip's own
# EXT_CSD register, which the kernel exposes in sysfs. The device tree's
# fixed/removable flag (device/removable) is deliberately NOT used: a community
# DTB that forgot `non-removable` would make a soldered eMMC look removable.
#
# Any ONE of these is proof (all are positive-only signals):
#   1. boot partitions   /sys/block/<n>boot0 exists         (BOOT_SIZE_MULT > 0)
#   2. RPMB partition    device/mmcblk*rpmb exists          (RPMB_SIZE_MULT > 0)
#   3. health reporting  device/pre_eol_info present and != 0x00
#   4. FFU support       device/ffu_capable = 1             (eMMC 5.0 feature)
#
# Deliberately ignored:
#   - rev          a high revision alone proves nothing
#   - cmdq_en      says whether the DRIVER enabled command queuing, not whether
#                  the chip supports it (0 on a 5.1 chip in practice)
#   - removable    comes from the device tree (see above)
#
# Limitation: if none of the four is present the answer is "not proven", and
# the caller labels the device "MMC". A genuine eMMC with none of them is rare
# and is only mislabelled; nothing in the installer branches on the label.
#
# Only meaningful when device/type is "MMC". disk_kind never calls it for SD.
#
# Args:     $1  kernel name (e.g. "mmcblk1"), NOT the /dev path
# Globals:  SYSFS (read)
# Returns:  0 = eMMC, 1 = not proven
# ------------------------------------------------------------------------------
is_emmc_chip() {   # DTB-independent: only signals that come from the chip itself

    local n="$1" d="$SYSFS/block/$1/device" v

    [ -e "$SYSFS/block/${n}boot0" ] && return 0                       # boot partitions

    compgen -G "$d/mmcblk*rpmb" >/dev/null && return 0                # RPMB partition

    v=$(cat "$d/pre_eol_info" 2>/dev/null)

    [ -n "$v" ] && [ "$v" != "0x00" ] && return 0                     # health reporting

    [ "$(cat "$d/ffu_capable" 2>/dev/null)" = "1" ] && return 0       # FFU (eMMC 5.0+)

    return 1

}

# ------------------------------------------------------------------------------
# disk_kind: short label for the kind of device, shown in the menu.
#
# Labels: eMMC | MMC | SD | NVMe | <transport> [HDD]
#   mmcblk*  sysfs device/type decides: SD -> "SD"; MMC -> "eMMC" when
#            is_emmc_chip says so, otherwise "MMC"; unreadable type -> "MMC".
#   nvme*    "NVMe".
#   others   the transport lsblk reports in TRAN, upper-cased (USB, SATA, ...),
#            "Disk" when unknown, plus " HDD" when queue/rotational is 1.
#
# Caveat: rotational=1 is the kernel default and most USB flash drives never
# clear it, so many pendrives are labelled "USB HDD". The label is cosmetic;
# nothing branches on it.
#
# Args:     $1  device node (/dev/...)
# Globals:  SYSFS (read)
# Output:   the label on stdout
# Returns:  0
# ------------------------------------------------------------------------------
disk_kind() {    # eMMC | SD | NVMe | USB | USB HDD | SATA | ...

    local dev="$1" n="${1##*/}" tran rota

    case "$n" in

        mmcblk*)

            case "$(cat "$SYSFS/block/$n/device/type" 2>/dev/null)" in
                SD)  echo "SD" ;;
                MMC) if is_emmc_chip "$n"; then echo "eMMC"; else echo "MMC"; fi ;;
                *)   echo "MMC" ;;
            esac ;;

        nvme*)
            echo "NVMe" ;;
        *)
            tran=$(lsblk -dno TRAN "$dev" 2>/dev/null | head -n1)

            rota=$(cat "$SYSFS/block/$n/queue/rotational" 2>/dev/null)

            tran="${tran^^}"
            : "${tran:=Disk}"
            [ "$rota" = "1" ] && tran="$tran HDD"

            echo "$tran" ;;

    esac
}

# ------------------------------------------------------------------------------
# disk_name: product name for the menu line.
#
#   mmcblk*  sysfs device/name, the product name from the card's CID register
#            (e.g. "8GTF4R"). These are terse chip identifiers, not marketing
#            names.
#   others   lsblk VENDOR + MODEL. The libata placeholder vendor "ATA" is
#            dropped because it appears on every SATA disk and says nothing.
#
# lsblk pads both fields with spaces, so runs of whitespace are squeezed to a
# single space. Falls back to "Unknown" when nothing could be read.
#
# Args:     $1  device node (/dev/...)
# Globals:  SYSFS (read)
# Output:   the name on stdout
# Returns:  0
# ------------------------------------------------------------------------------
disk_name() {    # product name: sysfs for mmc, VENDOR + MODEL for the rest

    local dev="$1" n="${1##*/}" v m

    case "$n" in

        mmcblk*)
            m=$(cat "$SYSFS/block/$n/device/name" 2>/dev/null) ;;
        *)
            v=$(trim "$(lsblk -dno VENDOR "$dev" 2>/dev/null | head -n1)")
            m=$(lsblk -dno MODEL "$dev" 2>/dev/null | head -n1)
            [ "$v" = "ATA" ] && v=""      # libata placeholder, says nothing useful
            m="$v $m" ;;

    esac

    m=$(trim "$(tr -s '[:space:]' ' ' <<<"$m")")   # squeeze lsblk's padding

    echo "${m:-Unknown}"

}

# ------------------------------------------------------------------------------
# partition_prefix: separator between a disk name and the partition number.
#
# The kernel puts a "p" there when the disk name ends with a digit, so that the
# number stays readable: mmcblk1 -> mmcblk1p1, nvme0n1 -> nvme0n1p1, sda -> sda1.
#
# Args:     $1  disk name or device node (mmcblk1 or /dev/mmcblk1)
# Output:   "p", or nothing when the name ends with a letter
# Returns:  0
# ------------------------------------------------------------------------------
partition_prefix() {   # partition_prefix disk -> "p", or nothing

    if [[ "$1" =~ [0-9]$ ]]; then
        echo "p"
    fi

}

# ------------------------------------------------------------------------------
# disk_badges: warning badge for a menu line (currently eMMC wear only).
#
# Reads device/pre_eol_info of mmcblk* devices. Per the eMMC specification:
#   0x02  "EOL warning"   reserved blocks mostly consumed (about 80%)
#   0x03  "EOL urgent"    reserved blocks nearly exhausted (about 90%)
# Prints nothing for 0x00 (not reported), 0x01 (normal), SD cards and every
# non-MMC device. Many cheap chips report 0x00 forever, so the absence of a
# badge is NOT a health guarantee.
#
# Args:     $1  device node (/dev/...)
# Globals:  SYSFS (read)
# Output:   the badge text on stdout, or nothing
# Returns:  0
# ------------------------------------------------------------------------------
disk_badges() {  # disk_badges dev -> warning badge (eMMC wear), or nothing

    local n="${1##*/}" eol

    if [[ "$n" == mmcblk* && -r "$SYSFS/block/$n/device/pre_eol_info" ]]; then

        eol=$(cat "$SYSFS/block/$n/device/pre_eol_info" 2>/dev/null)

        case "$eol" in
            0x02) echo "EOL warning" ;;
            0x03) echo "EOL urgent" ;;
        esac

    fi

}

# ------------------------------------------------------------------------------
# disk_skip_reason: decide whether a disk must NOT be offered as install target.
#
# Prints a short reason and returns at the FIRST failing check; prints nothing
# when the disk is usable. The verdict is the output, not the exit status:
#     reason=$(disk_skip_reason "$dev" "$size")
#     [ -n "$reason" ] && skip
#
# Checks, in order:
#   1. well-known non-targets by name (loop, ram, zram, nbd, sr, md, dm-, and
#      the eMMC boot/rpmb hardware partitions). Friendly reasons only.
#   2. device-type allowlist: only mmcblk<N>, sd<X> and nvme<N>n<M> pass.
#      This is the REAL gate. It also rejects what lsblk lists as TYPE=disk but
#      is not a plain block disk (mtdblock/NAND, ubiblock, null_blk, ...).
#      Editing check 1 never changes what is accepted.
#   3. the disk the system is running from (name equals $ROOT_DISK)
#   4. no media (size 0, e.g. an empty card reader)
#   5. read-only (blockdev --getro), e.g. an SD with the lock switch on
#   6. logical sector size other than 512 (4Kn): the installer's offset and
#      partition math assumes 512-byte sectors
#   7. larger than 2 TiB: the MBR limit ($MBR_MAX_BYTES)
#
# Partitions that are mounted or in use as swap are NOT a reason to skip a disk:
# ensure_target_unmounted offers to release them after the selection.
#
# Args:     $1  device node (/dev/...)
#           $2  size in bytes
# Globals:  ROOT_DISK (read, optional, a name like "mmcblk1"), MBR_MAX_BYTES
# Output:   the reason on stdout, or nothing when the disk is usable
# Returns:  0 (always)
# ------------------------------------------------------------------------------
disk_skip_reason() {   # disk_skip_reason dev size_bytes -> reason, or nothing if usable

    local dev="$1" size="$2" n="${1##*/}"

    case "$n" in
        loop*|ram*|zram*|nbd*|sr*|md*|dm-*) echo "virtual device"; return ;;
        mmcblk*boot[0-9]|mmcblk*rpmb)        echo "eMMC hardware partition"; return ;;
    esac

    # Real gate: only these device types can ever be offered. Everything above is
    # just a friendlier skip reason; editing it never changes what is accepted.
    if ! [[ "$n" =~ ^(mmcblk[0-9]+|sd[a-z]+|nvme[0-9]+n[0-9]+)$ ]]; then
        echo "unsupported device type"; return
    fi

    if [ -n "${ROOT_DISK:-}" ] && [ "$n" = "$ROOT_DISK" ]; then
        echo "running system disk"; return
    fi

    if [ "$size" -eq 0 ]; then
        echo "no media (size 0)"; return
    fi

    if [ "$(blockdev --getro "$dev" 2>/dev/null)" = "1" ]; then
        echo "read-only"; return
    fi

    if [ "$(blockdev --getss "$dev" 2>/dev/null)" != "512" ]; then
        echo "sector size is not 512"; return
    fi

    if [ "$size" -gt "$MBR_MAX_BYTES" ]; then
        echo "larger than 2 TiB (MBR limit)"; return
    fi

}

# --- menu ------------------------------------------------------------------------

# ------------------------------------------------------------------------------
# build_disk_menu: enumerate candidate disks and prepare the dialog menu.
#
# Walks `lsblk -d` entries of TYPE=disk, drops every disk disk_skip_reason
# rejects, and builds one menu line per survivor:
#     <size> <kind> <name> [! <badge>]
# Size and kind are fixed-width columns (8 each); the name is padded and
# shortened to the terminal width so badges line up. The menu TAG is the
# device node itself, so dialog hands the path straight back and no index
# mapping is needed.
#
# Width budget: one dialog menu line is the tag (12) + 2 spaces + the item, and the item
# is size (8) + kind (8) + 2 spaces between the columns + name + a 14-column badge reserve
# (" ! " + "EOL warning", the longest badge), with about 7 columns lost to the borders
# (measured with dialog in 80 and 100 column terminals). Hence name width = box width - 53,
# never below 16.
#
# Globals read:  ROOT_DISK, MBR_MAX_BYTES, SYSFS, DISK_MENU_WIDTH (optional
#                override of the box width, mainly for tests)
# Globals set (reset on every call):
#   DISK_MENU     array of tag/item pairs, ready for `dialog --menu`
#   DISK_SKIPPED  array of "dev: reason" for every rejected disk
#   DISK_BOX_W    dialog box width to use with this menu
#
# Side effects: none (read-only). Runs blockdev, lsblk and sysfs reads for each
#               disk, which can take a second or two on slow media.
# Returns:      0. An empty DISK_MENU means nothing is eligible.
# ------------------------------------------------------------------------------
build_disk_menu() {   # fills DISK_MENU=(tag item ...), DISK_SKIPPED=(...), DISK_BOX_W

    DISK_MENU=()
    DISK_SKIPPED=()

    local box_w name_w dev size reason kind name badges text line

    box_w="${DISK_MENU_WIDTH:-$(( $(tput cols 2>/dev/null || echo 80) - 4 ))}"

    [ "$box_w" -gt 100 ] && box_w=100
    
    DISK_BOX_W="$box_w"

    # dialog menu line = tag (12) + 2 spaces + item; item = size (8) + kind (8) + 2 spaces
    # between the columns + name + badge reserve (14: " ! " + "EOL warning", the longest
    # badge), with ~7 columns lost to the borders.
    name_w=$(( box_w - 53 ))

    [ "$name_w" -lt 16 ] && name_w=16

    while read -r dev; do

        [ -n "$dev" ] || continue
        size=$(blockdev --getsize64 "$dev" 2>/dev/null)
        : "${size:=0}"

        reason=$(disk_skip_reason "$dev" "$size")
    
        if [ -n "$reason" ]; then
            DISK_SKIPPED+=("$dev: $reason")
            continue
        fi

        kind=$(disk_kind "$dev")
        name=$(disk_name "$dev")
        badges=$(disk_badges "$dev")
        text=$(shorten "$name" "$name_w")

        if [ -n "$badges" ]; then
            line=$(printf '%-8s %-8s %-*s ! %s' "$(human_size "$size")" "$kind" "$name_w" "$text" "$badges")
        else
            line=$(printf '%-8s %-8s %s' "$(human_size "$size")" "$kind" "$text")
        fi

        DISK_MENU+=("$dev" "$line")

    done < <(lsblk -dnpo NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}')

}

# ------------------------------------------------------------------------------
# select_target_disk: show the disk menu and let the user pick the target.
#
# Builds the menu with build_disk_menu. When no disk is eligible it shows a
# msgbox listing every skipped disk with its reason, so "why isn't my disk
# listed?" is answered on screen. Otherwise it shows a `dialog --menu` (5 to
# 10 rows visible, scrolling beyond that). The warning text only reminds the
# user that the choice is destructive; nothing is written here.
#
# The dialog is drawn on /dev/tty: `2>&1 >/dev/tty` swaps the streams so the
# selection (dialog writes it to stderr) is captured by $(...) while the UI
# stays on screen.
#
# Globals read:  BACKTITLE, plus those of build_disk_menu
# Globals set:   TARGET_DISK (device node, e.g. /dev/mmcblk1), plus DISK_MENU,
#                DISK_SKIPPED and DISK_BOX_W from build_disk_menu
# Returns:       0  TARGET_DISK was set
#                1  the user cancelled ("Exit") OR nothing was eligible.
#                   Callers can tell them apart: nothing eligible means
#                   ${#DISK_MENU[@]} is 0.
# Needs:         dialog
# ------------------------------------------------------------------------------
select_target_disk() {   # sets TARGET_DISK; returns 1 if cancelled or nothing to offer

    build_disk_menu

    if [ "${#DISK_MENU[@]}" -eq 0 ]; then

        local skipped="  (none)"

        [ "${#DISK_SKIPPED[@]}" -gt 0 ] && skipped=$(printf '  %s\n' "${DISK_SKIPPED[@]}")

        dialog_size 18 "$DISK_BOX_W"    

        dialog --backtitle "$BACKTITLE" --title "No disk available" \
               --no-collapse --cr-wrap \
               --msgbox "\nNo eligible disk was found.\n\nSkipped:\n$skipped" \
               "${DIALOG_SIZE[@]}"

        return 1

    fi

    local count list_h
    count=$(( ${#DISK_MENU[@]} / 2 ))
    list_h=$(( count < 5 ? 5 : (count > 10 ? 10 : count) ))

    dialog_size $((list_h + 9)) "$DISK_BOX_W" "$list_h"

    TARGET_DISK=$(dialog --backtitle "$BACKTITLE" --title "Select target disk" \
        --no-collapse --cancel-label "Exit" \
        --menu "\nALL DATA on the selected disk will be erased.\n( ! = warning )" \
        "${DIALOG_SIZE[@]}" \
        "${DISK_MENU[@]}" \
        2>&1 >/dev/tty) || return 1
    [ -n "$TARGET_DISK" ]

}

# ==============================================================================
# 6. PRE-FLIGHT CHECKS
# Run in this order before anything destructive: layout, then space.
# ==============================================================================

# ------------------------------------------------------------------------------
# PRE-FLIGHT LAYOUT VALIDATION
# Rejects an invalid partition layout or a damaged board asset BEFORE anything destructive happens.
# fdisk exits 0 even when it rejects a value and re-prompts (an out-of-range first
# sector makes it consume the following lines of the heredoc), so the values must
# be validated here instead of being discovered after the wipe.
#   - BOOT_SIZE_MB must be a positive integer
#   - OFFSET_START (LINUX_START_SECTOR) must be an integer >= 2048
#   - ASSET_OFFSET must be an integer (profiles with an asset)
#   - the asset must end before the first partition starts
#   - when ASSET_SHA256 is set, it must be 64 hex chars and match the decompressed asset
# Returns 0 if valid, 1 otherwise (after showing the reason).
# ------------------------------------------------------------------------------
layout_check_fail() {

    log_error "Pre-flight layout validation FAILED:$1"

    dialog_size 15 70

    dialog --backtitle "$BACKTITLE" \
           --title "Error" \
           --ok-label "OK" \
           --msgbox "\nPre-flight validation failed:\n$1\n\nNothing was modified.\nCheck the device profile (.conf) and the log at $TEMP_LOG." \
           "${DIALOG_SIZE[@]}"

}

# Validates partition offsets, BOOT size, and the optional asset bounds and SHA-256
# before the target disk can be wiped.
# Returns 0 for a safe layout, or 1 after displaying the validation errors.
validate_layout() {

    local errors=""
    local asset_bytes=""
    local asset_gzip_failed=0
    local expected_sha=""
    local sha_out=""
    local actual_sha=""

    log_header "PRE-FLIGHT LAYOUT VALIDATION"

    if [ "$ASSET_INJECTION" = "true" ]; then

        dialog_size 5 55

        dialog --backtitle "$BACKTITLE" \
               --title "Wait" \
               --infobox "\nChecking the partition layout and board asset..." \
               "${DIALOG_SIZE[@]}"

    fi

    if ! [[ "$BOOT_SIZE_MB" =~ ^[1-9][0-9]*$ ]]; then
        errors+="\n• BOOT_SIZE_MB must be a positive integer (got '$BOOT_SIZE_MB')."
    fi

    if ! [[ "$OFFSET_START" =~ ^[0-9]+$ ]]; then
        errors+="\n• The partition start (LINUX_START_SECTOR) must be an integer number of sectors (got '$OFFSET_START')."
    elif [ "$OFFSET_START" -lt 2048 ]; then
        errors+="\n• The partition start ($OFFSET_START) is below the first usable sector (2048)."
    fi

    if [ "$ASSET_INJECTION" = "true" ]; then

        if ! [[ "$ASSET_OFFSET" =~ ^[0-9]+$ ]]; then

            errors+="\n• ASSET_OFFSET must be an integer number of sectors (got '$ASSET_OFFSET')."

        elif [[ "$OFFSET_START" =~ ^[0-9]+$ ]]; then

            if [[ "$ASSET_FILE" == *.gz ]]; then

                if "$GZ" -t "$ASSET_FILE" >> "$TEMP_LOG" 2>&1; then
                    asset_bytes=$("$GZ" -dc "$ASSET_FILE" 2>>"$TEMP_LOG" | wc -c)
                else
                    errors+="\n• ASSET_FILE failed the gzip integrity check ($ASSET_FILE)."
                    asset_gzip_failed=1
                fi

            else
                asset_bytes=$(stat -c%s "$ASSET_FILE" 2>>"$TEMP_LOG")
            fi

            if [[ "$asset_bytes" =~ ^[0-9]+$ ]] && [ "$asset_bytes" -gt 0 ]; then

                log_debug "Asset: $asset_bytes bytes at sector $ASSET_OFFSET | first partition starts at sector $OFFSET_START"

                if [ $(( ASSET_OFFSET * 512 + asset_bytes )) -gt $(( OFFSET_START * 512 )) ]; then
                    errors+="\n• The asset (sector $ASSET_OFFSET, $asset_bytes bytes) overlaps the first partition (starts at sector $OFFSET_START)."
                fi

            else

                # A failed gzip check was already reported above, and it is why the size is unknown
                if [ "$asset_gzip_failed" -eq 0 ]; then
                    errors+="\n• Could not read the size of the asset ($ASSET_FILE)."
                fi

            fi

        fi

        if [ -z "$ASSET_SHA256" ]; then

            log_warn "ASSET_SHA256 is not set in the profile: skipping SHA-256 check."

        else

            expected_sha="${ASSET_SHA256,,}"

            if ! [[ "$expected_sha" =~ ^[0-9a-f]{64}$ ]]; then

                errors+="\n• ASSET_SHA256 in the profile must be a 64-character hex SHA-256 (got '$ASSET_SHA256')."

            elif [ "$asset_gzip_failed" -eq 0 ] && [[ "$asset_bytes" =~ ^[0-9]+$ ]] && [ "$asset_bytes" -gt 0 ]; then

                log "Verifying SHA-256 of the decompressed board asset..."

                if [[ "$ASSET_FILE" == *.gz ]]; then

                    if sha_out=$(set -o pipefail; "$GZ" -dc "$ASSET_FILE" 2>>"$TEMP_LOG" | sha256sum 2>>"$TEMP_LOG"); then
                        actual_sha="${sha_out%% *}"
                    else
                        log_error "Failed to compute SHA-256 of compressed asset: $ASSET_FILE"
                        errors+="\n• Could not compute the SHA-256 of the compressed asset ($ASSET_FILE)."
                    fi

                else

                    if sha_out=$(sha256sum "$ASSET_FILE" 2>>"$TEMP_LOG"); then
                        actual_sha="${sha_out%% *}"
                    else
                        log_error "Failed to compute SHA-256 of asset: $ASSET_FILE"
                        errors+="\n• Could not compute the SHA-256 of the asset ($ASSET_FILE)."
                    fi

                fi

                if [ -n "$actual_sha" ]; then

                    actual_sha="${actual_sha,,}"
                    log_debug "Asset SHA-256 expected: $expected_sha"
                    log_debug "Asset SHA-256 actual:   $actual_sha"

                    if [ "$actual_sha" != "$expected_sha" ]; then
                        log_error "Asset SHA-256 mismatch: expected $expected_sha, got $actual_sha"
                        errors+="\n• ASSET_FILE failed the SHA-256 integrity check (expected ${expected_sha:0:12}..., got ${actual_sha:0:12}...)."
                    else
                        log "Asset SHA-256 verified: $actual_sha"
                    fi

                fi

            fi

        fi

    fi

    if [ -n "$errors" ]; then
        layout_check_fail "$errors"
        return 1
    fi

    log "Pre-flight layout validation passed."
    return 0

}

# ------------------------------------------------------------------------------
# PRE-FLIGHT SPACE CHECK
# Verifies, BEFORE any destructive operation, that the data to be copied fits in
# the target layout: [OFFSET_START][BOOT][ROOT = remaining space].
#
#   BOOT: always measured with rsync --dry-run (RSYNC_BOOT_OPTS). There is no
#         shortcut because -L can copy symlinked content more than once, so the
#         size of the source partition is not an upper bound.
#   ROOT: 1) shortcut: if the WHOLE source ROOT partition fits in the target
#            ROOT minus the headroom, the data fits for sure and the file tree
#            is never read.
#         2) otherwise rsync --dry-run (RSYNC_ROOT_OPTS) measures the real cost.
#
# Both dry-runs read the source partitions mounted on their own (MNT_CHECK_*),
# exactly like PHASE 3 mounts them, so the file tree is the one the real copy
# will see (no submounts of the running system).
#
# rsync reports bytes of data, not disk blocks. For ROOT an allowance per file
# and per directory is added for block rounding; ext4 metadata is covered by
# treating only part of the partition as usable.
#
# Globals used: TARGET_DISK P2_START BOOT_SIZE_MB ACTUAL_BOOT ACTUAL_ROOT
#               CHECK_DIR MNT_CHECK_BOOT MNT_CHECK_ROOT CHECK_DST_DIR
#               RSYNC_BOOT_OPTS RSYNC_ROOT_OPTS BACKTITLE TEMP_LOG
# Returns 0 if everything fits, 1 otherwise (after showing the reason).
# ------------------------------------------------------------------------------

# Runs rsync with the given options plus --dry-run --stats against the empty
# destination and prints ONLY the two summary lines (the grep drops everything else,
# e.g. a file list if -v is ever added to the options).
# Usage: rsync_dry_run_stats <src_dir> <rsync options...>
rsync_dry_run_stats() {

    local src="$1"
    local rc

    shift

    LC_ALL=C rsync "$@" --dry-run --stats "$src"/ "$CHECK_DST_DIR"/ 2>>"$TEMP_LOG" \
        | grep -E '^(Number of files|Total file size)'

    # Return rsync's own exit status (the pipeline would return grep's).
    # 24 = files vanished while scanning the running system: not an error.
    rc=${PIPESTATUS[0]}

    [ "$rc" -eq 24 ] && rc=0

    return "$rc"

}

# Unmounts the space-check mounts and removes its temporary directories.
# Returns 0 even when a mount or directory is already absent.
space_check_cleanup() {
    umount "$MNT_CHECK_ROOT" "$MNT_CHECK_BOOT" 2>/dev/null
    rmdir "$MNT_CHECK_ROOT" "$MNT_CHECK_BOOT" "$CHECK_DST_DIR" "$CHECK_DIR" 2>/dev/null
}

# Logs a pre-flight space-check failure and displays its reason to the user.
# Arguments: $1 - human-readable failure details.
space_check_fail() {

    log_error "Pre-flight space check FAILED:$1"

    dialog_size 18 70

    dialog --backtitle "$BACKTITLE" \
           --title "Error" \
           --ok-label "OK" \
           --msgbox "\nThe space check failed for $TARGET_DISK:\n$1\n\nNothing was modified.\nCheck the log at $TEMP_LOG for details." \
           "${DIALOG_SIZE[@]}"

}

# Verifies that BOOT and ROOT data fit the target partition layout before any
# destructive operation. Mounts source partitions temporarily for rsync dry-runs.
# Returns 0 when all requirements fit, or 1 after reporting the failure.
check_space_requirements() {

    # Tunables
    local ROOT_USABLE_PERCENT=97                   # ext4 metadata (inode tables + journal) is ~3%
    local ROOT_HEADROOM_BYTES=$((256 * 1048576))   # free space that must remain after the copy
    local BOOT_USABLE_PERCENT=95                   # FAT tables + cluster rounding
    local WASTE_PER_FILE=2048                      # average slack per regular file (half a 4KiB block)
    local WASTE_PER_DIR=4096                       # a directory occupies at least one 4KiB block

    local errors=""
    local disk_bytes root_cap
    local boot_stats boot_rc boot_used boot_avail
    local src_root_bytes root_stats root_rc root_used root_files root_reg root_dirs root_waste root_need root_avail

    dialog_size 7 60

    # Shown right away: the first calculation (BOOT included) starts below.
    dialog --backtitle "$BACKTITLE" \
           --title "Wait" \
           --infobox "\nCalculating required free space...\n\nThis may take a while. Please wait." \
           "${DIALOG_SIZE[@]}"

    log_header "PRE-FLIGHT SPACE CHECK"

    # Fail loudly if called before the source partitions are known
    if [ -z "$ACTUAL_BOOT" ] || [ -z "$ACTUAL_ROOT" ]; then
        space_check_fail "\n• Internal error: ACTUAL_BOOT/ACTUAL_ROOT are not defined yet. Define them before calling check_space_requirements."
        return 1
    fi

    # --- Target layout ------------------------------------------------------
    disk_bytes=$(lsblk -b -n -d -o SIZE "$TARGET_DISK" 2>/dev/null | head -n1)

    [[ "$disk_bytes" =~ ^[0-9]+$ ]] || disk_bytes=0

    root_cap=$(( disk_bytes - P2_START * 512 ))

    log_debug "Target disk: $disk_bytes bytes | P2_START: $P2_START sectors | target ROOT capacity: $root_cap bytes"

    if [ "$root_cap" -le 0 ]; then
        space_check_fail "\n• Target disk ($(fmt_bytes "$disk_bytes")) is too small for the partition layout (BOOT: ${BOOT_SIZE_MB}MiB)."
        return 1
    fi

    # --- Workspace ----------------------------------------------------------
    if ! mkdir -p "$MNT_CHECK_BOOT" "$MNT_CHECK_ROOT" "$CHECK_DST_DIR" 2>>"$TEMP_LOG"; then

        space_check_fail "\n• Could not create the workspace: $CHECK_DIR"

        space_check_cleanup

        return 1

    fi

    # --- BOOT: always dry-run -----------------------------------------------
    boot_avail=$(( BOOT_SIZE_MB * 1048576 * BOOT_USABLE_PERCENT / 100 ))
    boot_used=""

    log_debug "Mounting source BOOT: $ACTUAL_BOOT -> $MNT_CHECK_BOOT"

    if mount "$ACTUAL_BOOT" "$MNT_CHECK_BOOT" >> "$TEMP_LOG" 2>&1; then
    
        log_debug "BOOT dry-run: rsync ${RSYNC_BOOT_OPTS[*]} --dry-run --stats $MNT_CHECK_BOOT/ $CHECK_DST_DIR/"
    
        boot_stats=$(rsync_dry_run_stats "$MNT_CHECK_BOOT" "${RSYNC_BOOT_OPTS[@]}")

        boot_rc=$?
  
        if [ "$boot_rc" -ne 0 ]; then
            log_error "BOOT dry-run failed (rsync exit code $boot_rc)."
            boot_stats=""
        fi
    
        log_debug "BOOT dry-run summary: $(echo "$boot_stats" | tr '\n' ' ')"
    
        boot_used=$(echo "$boot_stats" | grep '^Total file size' | tr -dc '0-9')
    
        umount "$MNT_CHECK_BOOT" >> "$TEMP_LOG" 2>&1
    
    fi

    if [[ "$boot_used" =~ ^[0-9]+$ ]]; then

        log_debug "BOOT: data=$boot_used bytes | usable=$boot_avail bytes"

        if [ "$boot_used" -gt "$boot_avail" ]; then
            errors+="\n• BOOT: needs $(fmt_bytes "$boot_used") (size as it will be copied), but only $(fmt_bytes "$boot_avail") is usable in the ${BOOT_SIZE_MB}MiB partition."
        fi

    else

        errors+="\n• BOOT: could not measure the source partition ($ACTUAL_BOOT)."

    fi

    # --- ROOT: shortcut first, dry-run only if needed -----------------------
    src_root_bytes=$(blockdev --getsize64 "$ACTUAL_ROOT" 2>/dev/null)

    if [[ "$src_root_bytes" =~ ^[0-9]+$ ]] && [ "$src_root_bytes" -le $(( root_cap - ROOT_HEADROOM_BYTES )) ]; then

        log "ROOT: the whole source partition ($src_root_bytes bytes) fits in the target ROOT ($root_cap bytes) minus headroom. Dry-run skipped."

    else

        log_debug "ROOT shortcut not applicable (source partition: ${src_root_bytes:-unknown} bytes | target ROOT: $root_cap bytes). Running rsync --dry-run."

        root_used=""

        log_debug "Mounting source ROOT: $ACTUAL_ROOT -> $MNT_CHECK_ROOT"

        if mount "$ACTUAL_ROOT" "$MNT_CHECK_ROOT" >> "$TEMP_LOG" 2>&1; then

            log_debug "ROOT dry-run: rsync ${RSYNC_ROOT_OPTS[*]} --dry-run --stats $MNT_CHECK_ROOT/ $CHECK_DST_DIR/"

            root_stats=$(rsync_dry_run_stats "$MNT_CHECK_ROOT" "${RSYNC_ROOT_OPTS[@]}")

            root_rc=$?
            if [ "$root_rc" -ne 0 ]; then
                log_error "ROOT dry-run failed (rsync exit code $root_rc)."
                root_stats=""
            fi            

            log_debug "ROOT dry-run summary: $(echo "$root_stats" | tr '\n' ' ')"

            root_used=$(echo "$root_stats" | grep '^Total file size' | tr -dc '0-9')

            root_files=$(echo "$root_stats" | sed -nE 's/^Number of files: ([0-9,]+).*/\1/p' | tr -d ',')

            root_reg=$(echo "$root_stats" | sed -nE 's/.*reg: ([0-9,]+).*/\1/p' | tr -d ',')

            root_dirs=$(echo "$root_stats" | sed -nE 's/.*dir: ([0-9,]+).*/\1/p' | tr -d ',')

            umount "$MNT_CHECK_ROOT" >> "$TEMP_LOG" 2>&1

        fi

        if [[ "$root_used" =~ ^[0-9]+$ ]]; then

            # rsync counts bytes of data; add block rounding per file/dir (falls back to the
            # total file count if this rsync version does not print the reg/dir breakdown)
            root_waste=$(( ${root_reg:-${root_files:-0}} * WASTE_PER_FILE + ${root_dirs:-0} * WASTE_PER_DIR ))
            root_need=$(( root_used + root_waste + ROOT_HEADROOM_BYTES ))
            root_avail=$(( root_cap * ROOT_USABLE_PERCENT / 100 ))

            log_debug "ROOT: data=$root_used | block allowance=$root_waste | headroom=$ROOT_HEADROOM_BYTES | need=$root_need | usable=$root_avail (bytes)"

            if [ "$root_need" -gt "$root_avail" ]; then
                errors+="\n• ROOT: needs $(fmt_bytes "$root_need") ($(fmt_bytes "$root_used") of data + $(fmt_bytes "$root_waste") block allowance + $((ROOT_HEADROOM_BYTES / 1048576))MiB free), but only $(fmt_bytes "$root_avail") is usable on the target."
            fi

        else
        
            errors+="\n• ROOT: could not measure the source partition ($ACTUAL_ROOT)."
        
        fi

    fi

    # --- Result -------------------------------------------------------------
    space_check_cleanup

    if [ -n "$errors" ]; then
        space_check_fail "$errors"
        return 1
    fi

    log "Pre-flight space check passed."
    return 0

}

# ==============================================================================
# 7. TARGET DISK IN-USE GUARD
# ==============================================================================

# ------------------------------------------------------------------------------
# TARGET DISK IN-USE GUARD
# Repartitioning a disk whose partitions are mounted (or used as swap) fails late
# and badly: the kernel cannot re-read the new partition table (EBUSY) and mkfs
# refuses mounted filesystems, after the wipe has already happened. These helpers
# detect that state before anything destructive and offer to release it.
# ------------------------------------------------------------------------------

# Prints one "<mountpoint length>\t<device>\t<mountpoint>" line for every mount (or
# active swap, which lsblk reports as [SWAP]) on the target disk and its partitions,
# deepest mountpoint first so that nested mounts are released in the right order.
# A device mounted in N places yields N lines. Prints nothing when the target is free.
# util-linux older than 2.37 has no MOUNTPOINTS column and reports a single mountpoint
# per device; ensure_target_unmounted covers that by running repeated passes.
list_target_mounts() {

    local col=MOUNTPOINT dev mps mp

    LC_ALL=C lsblk -dno MOUNTPOINTS "$TARGET_DISK" &>/dev/null && col=MOUNTPOINTS

    LC_ALL=C lsblk -nrp -o NAME,"$col" "$TARGET_DISK" 2>/dev/null | while read -r dev mps; do

        [ -n "$mps" ] || continue

        # lsblk -r escapes spaces as \x20 and separates several mountpoints with \x0a
        while IFS= read -r mp; do

            [ -n "$mp" ] && printf '%s\t%s\t%s\n' "${#mp}" "$dev" "$mp"

        done <<< "$(printf '%b' "$mps")"

    done | sort -t $'\t' -k1,1nr

}

# Prints "PID (command)" for every process holding the directory $1 or anything under
# it: as working directory, executable, open file or memory mapping. Reads /proc
# directly, so it works where fuser/lsof are not installed.
# Arguments: $1 - mountpoint.
list_mount_holders() {

    local mp="$1" p

    for p in /proc/[0-9]*; do
    
        if { readlink "$p/cwd" "$p/exe" "$p"/fd/* 2>/dev/null
             awk '{ $1 = $2 = $3 = $4 = $5 = ""; sub(/^ +/, ""); print }' "$p/maps" 2>/dev/null
           } | awk -v m="$mp" 'index($0, m "/") == 1 || $0 == m { found = 1; exit } END { exit !found }'; then
    
            printf '%s (%s)\n' "${p#/proc/}" "$(cat "$p/comm" 2>/dev/null)"
    
        fi
    
    done

}

# Unmounts mountpoint $2, or disables swap on device $1 when $2 is [SWAP]. Never lazy
# or forced: that would leave the disk busy and bring back the late failures.
# Arguments: $1 - device, $2 - mountpoint or [SWAP].
# Sets RELEASE_ERR to the tool's error output and returns the tool's exit code.
release_target_device() {

    if [ "$2" = "[SWAP]" ]; then
        RELEASE_ERR=$(LC_ALL=C swapoff "$1" 2>&1)
    else
        RELEASE_ERR=$(LC_ALL=C umount "$2" 2>&1)
    fi

}

# Makes sure nothing on the target disk is mounted or in use as swap. If something is,
# asks whether to release it. A busy mountpoint shows which processes hold it and lets
# the user close them and retry.
# Returns 0 when the target is free, or 1 after reporting the failure. The user choosing
# "Exit" ends the installer with status 0, like the critical warning does.
ensure_target_unmounted() {
    
    local pass n entries list line dev mp what holders holders_text
    local -a lines

    log_header "TARGET DISK MOUNT CHECK"

    # One pass releases everything listed. Repeated passes are only needed with an lsblk that
    # reports a single mountpoint per device (see list_target_mounts): a device mounted N
    # times then needs N passes. The cap is a safety net against something that remounts as
    # fast as it is unmounted (e.g. an automounter), not a limit on the number of mounts.
    for ((pass = 1; pass <= 100; pass++)); do

        entries=$(list_target_mounts)

        if [ -z "$entries" ]; then
            log "No mounts or swap in use on $TARGET_DISK."
            return 0
        fi

        mapfile -t lines <<< "$entries"

        if [ "$pass" -eq 1 ]; then

            # The dialog shows at most 12 entries (it must fit the screen); the log gets all of them
            list=""

            n=0

            log_warn "Target disk $TARGET_DISK is in use (${#lines[@]} mount(s)/swap):"

            for line in "${lines[@]}"; do

                IFS=$'\t' read -r _ dev mp <<< "$line"

                log_warn "  $dev -> $mp"

                n=$((n + 1))

                [ "$n" -le 12 ] && list+="\n  $dev  ->  $mp"

            done

            [ "$n" -gt 12 ] && list+="\n  ... and $((n - 12)) more"

            dialog_size 20 70

            dialog --backtitle "$BACKTITLE" \
                   --title "Target disk in use" \
                   --yes-label "Unmount" \
                   --no-label "Exit" \
                   --yesno "\nThese are mounted or in use on $TARGET_DISK:\n$list\n\nThe disk cannot be repartitioned while it is in use.\nUnmount them now?" \
                   "${DIALOG_SIZE[@]}"
            
            if [ $? -ne 0 ]; then
                log "Installation cancelled by user: target disk in use."
                exit 0
            fi

        fi

        for line in "${lines[@]}"; do

            IFS=$'\t' read -r _ dev mp <<< "$line"

            what="unmount $mp"
            [ "$mp" = "[SWAP]" ] && what="disable swap on $dev"

            while true; do

                log "Trying to $what"
                release_target_device "$dev" "$mp" && break

                log_warn "Failed to $what: $RELEASE_ERR"

                if [ "$mp" = "[SWAP]" ]; then

                    holders_text="\n\nFree up memory or stop programs, then choose Retry."

                else

                    holders=$(list_mount_holders "$mp" | head -n 10)
                    [ -n "$holders" ] || holders="(none identified)"
                    log_warn "Processes using $mp:\n$holders"
                    holders_text="\n\nProcesses using it:\n$holders\n\nClose them (from another terminal or the desktop), then choose Retry."

                fi

                dialog_size 20 70

                dialog --backtitle "$BACKTITLE" \
                       --title "Cannot release $dev" \
                       --yes-label "Retry" \
                       --no-label "Exit" \
                       --yesno "\nFailed to $what:\n$RELEASE_ERR$holders_text" \
                       "${DIALOG_SIZE[@]}"

                if [ $? -ne 0 ]; then
                    log "Installation cancelled by user: could not release $dev."
                    exit 0
                fi

            done
    
        done
    
    done

    if [ -z "$(list_target_mounts)" ]; then
        log "No mounts or swap in use on $TARGET_DISK."
        return 0
    fi

    log_error "Could not free $TARGET_DISK from active mounts."
    
    dialog_size 10 60

    dialog --backtitle "$BACKTITLE" \
           --title "Error" \
           --ok-label "OK" \
           --msgbox "\nCould not free $TARGET_DISK from active mounts.\n\nNothing was modified.\nCheck the log at $TEMP_LOG for details." \
           "${DIALOG_SIZE[@]}"
    
    return 1

}

# ==============================================================================
# 8. DISK WIPE
# ==============================================================================

# ------------------------------------------------------------------------------
# WIPE MODES
# The user picks the mode BEFORE the critical warning (choose_wipe_mode), so nothing touches the
# disk before the confirmation and the installation afterwards only shows progress.
# - Auto (recommended):
#     1. blkdiscard -z (hardware zeroing) over the whole disk when the disk advertises it, or a
#        plain blkdiscard (discard) when only that is advertised. Both are checked by reading
#        windows back: the exit code alone proved nothing once.
#     2. Otherwise, or when that fails: dd over the start and the end of the disk, timed. The
#        rest of the disk is wiped too only when the disk is not larger than WIPE_AUTO_MAX_BYTES
#        and the measured speed says it takes up to WIPE_MAX_SECONDS (a disk of up to
#        WIPE_FULL_LIMIT_BYTES is always wiped completely). The cap exists because the speed is
#        measured on the start and the end only: a write cache that is still absorbing them makes
#        a big disk look faster than it is, and the wait would be much longer than planned.
# - Full: the same fast methods over the whole disk, falling back to dd over the whole disk.
# - Partial: the same fast methods only over the start (at least WIPE_HEAD_MIN_BYTES, and always
#   up to the first partition) and over the end (WIPE_TAIL_BYTES) of the disk, falling back to
#   dd on them. The old data in the rest of the disk is NOT erased.
# ------------------------------------------------------------------------------
WIPE_HEAD_MIN_BYTES=$(( 1024 * 1024 * 1024 ))
WIPE_TAIL_BYTES=$(( 500 * 1024 * 1024 ))
WIPE_FULL_LIMIT_BYTES=$(( 2 * 1024 * 1024 * 1024 ))
WIPE_AUTO_MAX_BYTES=$(( 24 * 1024 * 1024 * 1024 ))
WIPE_MAX_SECONDS=600
WIPE_CHUNK_BYTES=$(( 256 * 1024 * 1024 ))
WIPE_WINDOW_BYTES=$(( 16 * 1024 * 1024 ))

# Prints how many bytes the wipe zeroes at the start of the disk
wipe_head_bytes() {

    local first_partition_bytes=$(( OFFSET_START * 512 ))

    if [ "$first_partition_bytes" -gt "$WIPE_HEAD_MIN_BYTES" ]; then
        echo "$first_partition_bytes"
    else
        echo "$WIPE_HEAD_MIN_BYTES"
    fi

}

# Succeeds when the installed blkdiscard knows the long option $1. The options used here arrived in
# different util-linux versions: -z (--zeroout) in 2.29, and -f (--force) in 2.36, together with the
# refusal to discard a device that holds a filesystem or a partition table.
# Arguments: $1 - long option, e.g. --force.
blkdiscard_supports() {

    blkdiscard --help 2>&1 | grep -q -- "$1"

}

# Prints the fast wipe method the disk advertises: zeroout (hardware zeroing, blkdiscard -z),
# discard (plain blkdiscard) or none. blkdiscard has no other mode that zeroes: -s is a secure discard.
# Arguments: $1 - disk device.
wipe_fast_method() {

    local name="${1##*/}"
    local write_zeroes
    local discard

    if ! command -v blkdiscard &>/dev/null; then
        echo "none"
        return
    fi

    write_zeroes=$(cat "$SYSFS/block/$name/queue/write_zeroes_max_bytes" 2>/dev/null)
    discard=$(cat "$SYSFS/block/$name/queue/discard_max_bytes" 2>/dev/null)

    # zeroout is offered only when blkdiscard supports -z; otherwise a disk that also advertises discard gets a plain discard.
    if [ "${write_zeroes:-0}" -gt 0 ] && blkdiscard_supports --zeroout; then
        echo "zeroout"
    elif [ "${discard:-0}" -gt 0 ]; then
        echo "discard"
    else
        echo "none"
    fi

}

# Succeeds when the auto mode can wipe the rest of the disk by dd: the disk is not larger than
# WIPE_AUTO_MAX_BYTES (the speed is measured on the start and the end only, and a write cache that is
# still absorbing them makes a big disk look faster than it is), and it is either small or fast enough.
# Arguments: $1 - disk size (bytes); $2 - estimated seconds for the rest of the disk.
wipe_full_dd_ok() {

    [ "$1" -le "$WIPE_AUTO_MAX_BYTES" ] && { [ "$1" -le "$WIPE_FULL_LIMIT_BYTES" ] || [ "$2" -le "$WIPE_MAX_SECONDS" ]; }

}

# Asks which wipe mode to use. Auto comes pre-selected (Enter), and A, F and P are shortcuts.
# Sets WIPE_FAST (zeroout|discard|none), WIPE_MODE (auto|full|partial) and WIPE_PLAN (the text
# shown in the critical warning). ESC cancels the installation.
choose_wipe_mode() {

    local fast_text
    local choice

    WIPE_FAST=$(wipe_fast_method "$TARGET_DISK")

    if [ "$WIPE_FAST" = "none" ] && ! command -v blkdiscard &>/dev/null; then
        log_warn "blkdiscard not found: the fast erase is not available and the wipe will use plain writes (dd)."
    fi

    case "$WIPE_FAST" in
        zeroout) fast_text="hardware zeroing (seconds)" ;;
        discard) fast_text="discard (seconds)" ;;
        *)       fast_text="not available (plain writes only)" ;;
    esac

    dialog_size 25 75

    dialog --colors \
           --backtitle "$BACKTITLE" \
           --title "Wipe mode" \
           --yes-label "Auto" \
           --extra-button --extra-label "Full" \
           --no-label "Partial" \
           --yesno "\nHow should $TARGET_DISK be wiped before the installation?\nFast erase on this disk: $fast_text\n\n\ZbAuto (recommended)\Zn\n  Fast erase when the disk supports it. Otherwise it wipes the start and the end of the disk, measures the speed and wipes the rest only if the disk is up to $(format_size "$WIPE_AUTO_MAX_BYTES") and that takes up to $(format_duration "$WIPE_MAX_SECONDS").\n\n\ZbFull\Zn\n  Wipes the whole disk: fast when supported, otherwise zeroes every byte (slow on big disks).\n\n\ZbPartial\Zn\n  Wipes only the first $(format_size "$(wipe_head_bytes)") and the last $(format_size "$WIPE_TAIL_BYTES"). Quick, but the old data in the rest of the disk is NOT erased." \
           "${DIALOG_SIZE[@]}"
    
    choice=$?

    # Exit status: Auto (Yes) 0, Partial (No) 1, Full (Extra) 3, ESC 255
    case "$choice" in
        0) WIPE_MODE="auto";    WIPE_PLAN="auto (fast erase if the disk supports it)" ;;
        3) WIPE_MODE="full";    WIPE_PLAN="full (the whole disk)" ;;
        1) WIPE_MODE="partial"; WIPE_PLAN="partial (start and end only; old data elsewhere is NOT erased)" ;;
        *) log "Installation cancelled by user at the wipe mode dialog."; exit 0 ;;
    esac

    log "Wipe mode: $WIPE_MODE (fast method: $WIPE_FAST)"

}

# Zeroes LENGTH bytes at OFFSET with dd, showing a gauge.
# Arguments: $1 - offset (bytes), $2 - length (bytes), $3 - text of the gauge.
# Returns 0 when every stage of the pipeline succeeded.
wipe_dd_range() {

    local offset="$1"
    local length="$2"
    local text="$3"
    local reader
    local counter
    local writer

    dialog_size 15 70 0

    WIPE_STATUS_FILE=$(mktemp /tmp/armbian-wipe-status.XXXXXX)

    (
        dd if=/dev/zero bs=1M count="$length" iflag=count_bytes status=none | \
        pv -n -s "$length" | \
        dd of="$TARGET_DISK" bs=1M seek="$offset" iflag=fullblock oflag=direct,seek_bytes conv=fsync,nocreat status=none 2>>"$TEMP_LOG"
        echo "${PIPESTATUS[*]}" > "$WIPE_STATUS_FILE"
    ) 2>&1 | dialog \
            --backtitle "$BACKTITLE" \
            --title "Wait" \
            --gauge "$text" \
            "${DIALOG_SIZE[@]}"

    read -r reader counter writer < "$WIPE_STATUS_FILE"
    rm -f "$WIPE_STATUS_FILE"
    WIPE_STATUS_FILE=""

    log_debug "Wipe exit codes at offset $offset (zero reader | pv | writer): ${reader:-?} ${counter:-?} ${writer:-?}"

    [ "$reader" = "0" ] && [ "$counter" = "0" ] && [ "$writer" = "0" ]

}

# Zeroes the start and the end of the disk (WIPE_BORDERS), one gauge for each (a disk that fits in
# the borders has a single range).
# Arguments: $1 - text of the gauge.
wipe_dd_borders() {

    local text="$1"
    local parts=$(( ${#WIPE_BORDERS[@]} / 2 ))
    local part=1
    local step=""
    local i

    for (( i = 0; i < ${#WIPE_BORDERS[@]}; i += 2 )); do

        if [ "$parts" -gt 1 ]; then
            step="\n\nStep $part of $parts."
        fi

        wipe_dd_range "${WIPE_BORDERS[i]}" "${WIPE_BORDERS[i+1]}" "$text$step Please wait." || return 1

        part=$(( part + 1 ))

    done

}

# Wipes ranges of TARGET_DISK with blkdiscard in chunks, showing ONE gauge for all of them. Uses -z
# (hardware zeroing) when WIPE_FAST is zeroout and a plain discard otherwise. The chunks have the
# size that never gave erase timeouts on SD cards (one discard of a whole 32 GB card did, once,
# with exit 0), and the exit code of each chunk is checked.
# Arguments: $1 - text of the gauge, then pairs "offset length" (bytes).
# Returns 0 when every chunk succeeded.
wipe_fast_ranges() {

    local text="$1"
    shift

    local -a ranges=("$@")
    local options=""
    local total=0
    local written=0
    local offset
    local end
    local chunk
    local i
    local result
    local output
    local status

    # -f: on a terminal blkdiscard refuses (exit 1) a device that holds a filesystem or a partition
    # table, and wiping it is the whole point (the user already confirmed). Without a terminal it
    # only warns, which is why tests outside a terminal never showed this. -f also turns off its
    # exclusive-open check, so it would discard a mounted device: ensure_target_unmounted is what
    # guards that. -f and that refusal appeared together in util-linux 2.36: older versions have no -f
    # (invalid option), so it is only passed when supported. The wipefs further down is the net for
    # any case where it is not.
    blkdiscard_supports --force && options="-f"
    [ "$WIPE_FAST" = "zeroout" ] && options="${options:+$options }-z"
    log_debug "Fast wipe command, once per chunk of $(format_size "$WIPE_CHUNK_BYTES"): blkdiscard${options:+ $options} -o <offset> -l <chunk> $TARGET_DISK"

    for (( i = 1; i < ${#ranges[@]}; i += 2 )); do
        total=$(( total + ranges[i] ))
    done

    # blkdiscard (util-linux >= 2.36) refuses, on a terminal, a device that still holds a signature
    # (filesystem, RAID, partition table) unless -f is given. Clearing the signatures first leaves the
    # refusal nothing to complain about, whatever the version or the options. Only signature bytes are
    # touched, and the wipe was already confirmed. A failure is not fatal: if blkdiscard then refuses,
    # its exit status sends the wipe to dd.
    if ! wipefs --all --force "$TARGET_DISK" >> "$TEMP_LOG" 2>&1; then
        log_warn "wipefs failed on $TARGET_DISK before the fast wipe: blkdiscard may refuse the disk and the wipe will fall back to dd."
    fi    

    dialog_size 15 70 0

    WIPE_STATUS_FILE=$(mktemp /tmp/armbian-wipe-status.XXXXXX)

    (
        for (( i = 0; i < ${#ranges[@]}; i += 2 )); do

            offset="${ranges[i]}"
            end=$(( offset + ranges[i+1] ))

            while [ "$offset" -lt "$end" ]; do

                chunk=$(( end - offset ))
                [ "$chunk" -gt "$WIPE_CHUNK_BYTES" ] && chunk="$WIPE_CHUNK_BYTES"

                # The notice of -f ("Operation forced, data will be lost!") is printed once per chunk and says
                # nothing new, so it is dropped; anything else blkdiscard prints still goes to the log.
                # LC_ALL=C keeps the message untranslated, so the filter always matches.
                # shellcheck disable=SC2086
                output=$(LC_ALL=C blkdiscard $options -o "$offset" -l "$chunk" "$TARGET_DISK" 2>&1)
                status=$?

                if [ -n "$output" ]; then
                    printf '%s\n' "$output" | grep -v -F 'Operation forced, data will be lost!' >> "$TEMP_LOG"
                fi

                if [ "$status" -ne 0 ]; then
                    echo "failed at offset $offset" > "$WIPE_STATUS_FILE"
                    exit 1
                fi

                offset=$(( offset + chunk ))
                written=$(( written + chunk ))
                echo $(( written * 100 / total ))

            done

        done

        echo "0" > "$WIPE_STATUS_FILE"
    ) | dialog \
            --backtitle "$BACKTITLE" \
            --title "Wait" \
            --gauge "$text" \
            "${DIALOG_SIZE[@]}"

    result=$(cat "$WIPE_STATUS_FILE")
    rm -f "$WIPE_STATUS_FILE"
    WIPE_STATUS_FILE=""

    if [ "$result" != "0" ]; then
        log_warn "blkdiscard failed ($result): its message is in the log lines just above."
    else
        log_debug "Fast wipe result: $result"
    fi

    [ "$result" = "0" ]

}

# Succeeds when WIPE_WINDOW_BYTES at OFFSET read back as a uniform fill of 0x00 or 0xFF (an erased
# flash cell reads as either one, depending on the device). Anything else, such as old data, fails.
# Buffered reads are used instead of iflag=direct (uutils dd fails with EINVAL on O_DIRECT reads, and
# intermediate windows are 512-byte aligned); wipe_fast_path invalidates the kernel buffer cache via
# blockdev --flushbufs beforehand so every window comes from the physical storage.
# Arguments: $1 - offset (bytes).
wipe_window_is_erased() {

    if dd if="$TARGET_DISK" bs=1M skip="$1" iflag=skip_bytes,count_bytes count="$WIPE_WINDOW_BYTES" status=none 2>>"$TEMP_LOG" \
       | cmp -s -n "$WIPE_WINDOW_BYTES" - /dev/zero; then
        return 0
    fi

    dd if="$TARGET_DISK" bs=1M skip="$1" iflag=skip_bytes,count_bytes count="$WIPE_WINDOW_BYTES" status=none 2>>"$TEMP_LOG" \
        | cmp -s -n "$WIPE_WINDOW_BYTES" - <(tr '\0' '\377' < /dev/zero | head -c "$WIPE_WINDOW_BYTES")

}

# Checks that windows spread over a range (the first and the last included) are erased.
# Arguments: $1 - offset, $2 - length, $3 - number of windows (at least 2).
wipe_verify() {

    local start="$1"
    local length="$2"
    local count="$3"
    local i
    local offset

    for (( i = 0; i < count; i++ )); do

        offset=$(( start + (length - WIPE_WINDOW_BYTES) * i / (count - 1) / 512 * 512 ))

        if ! wipe_window_is_erased "$offset"; then
            log_warn "Wipe check failed: the window at byte $offset is not erased."
            return 1
        fi

    done

}

# Checks every range: 8 windows in total, split evenly among the ranges. The exit code of blkdiscard
# alone proves nothing: it returned 0 while the kernel logged erase errors.
# Arguments: pairs "offset length" (bytes).
wipe_verify_ranges() {

    local count=$(( 8 / ($# / 2) ))

    while [ "$#" -gt 0 ]; do

        wipe_verify "$1" "$2" "$count" || return 1
        shift 2

    done

    log_debug "Wipe check passed: windows of $(( WIPE_WINDOW_BYTES / 1048576 )) MiB read back as erased."

}

# Fast method plus read-back check.
# Arguments: $1 - text of the gauge, then pairs "offset length" (bytes).
wipe_fast_path() {

    wipe_fast_ranges "$@" || return 1

    # The gauge stays at 100% while the windows are read back, so the screen says what is going on
    dialog_size 10 60

    dialog --backtitle "$BACKTITLE" \
        --title "Wait" \
        --infobox "\nChecking the wipe on $TARGET_DISK...\n\nReading back samples of the disk to confirm it was erased." \
        "${DIALOG_SIZE[@]}"

    if ! blockdev --flushbufs "$TARGET_DISK" >> "$TEMP_LOG" 2>&1; then
        log_warn "blockdev --flushbufs failed on $TARGET_DISK before the wipe check: cannot confirm uncached reads."
        return 1
    fi

    wipe_verify_ranges "${@:2}"

}

# The dd part of the auto mode. Wipes the start and the end of the disk (WIPE_BORDERS) and uses that
# to measure the write speed. The rest of the disk is wiped too, with another gauge, only when it
# takes up to WIPE_MAX_SECONDS at that speed (a disk of up to WIPE_FULL_LIMIT_BYTES always is) and the
# disk is not larger than WIPE_AUTO_MAX_BYTES, whatever the speed.
# Uses WIPE_SIZE, WIPE_HEAD and WIPE_BORDERS. Sets WIPE_RESULT (full|partial); returns 1 on a write failure.
wipe_dd_auto() {

    local rest_offset="$WIPE_HEAD"
    local rest_bytes=$(( WIPE_SIZE - WIPE_HEAD - WIPE_TAIL_BYTES ))
    local started
    local elapsed
    local rate
    local rest_seconds
    local borders_note="The speed measured here decides if the rest is wiped too."

    # A disk that is not larger than the borders is simply wiped completely
    if [ "${#WIPE_BORDERS[@]}" -eq 2 ]; then
        wipe_dd_range 0 "$WIPE_SIZE" "\nWiping the disk ($TARGET_DISK)...\n\nThis may take a while. Please wait." && WIPE_RESULT="full"
        return
    fi

    [ "$WIPE_SIZE" -gt "$WIPE_AUTO_MAX_BYTES" ] && borders_note="The rest is not wiped: the disk is larger than $(format_size "$WIPE_AUTO_MAX_BYTES")."

    started=$(date +%s.%N)

    wipe_dd_borders "\nWiping the start and the end of the disk ($TARGET_DISK)...\n\n$borders_note" || return 1

    elapsed=$(awk -v a="$started" -v b="$(date +%s.%N)" 'BEGIN { printf "%.3f", b - a }')
    rate=$(awk -v bytes=$(( WIPE_HEAD + WIPE_TAIL_BYTES )) -v t="$elapsed" 'BEGIN { if (t < 0.001) t = 0.001; r = bytes / t; printf "%d", (r < 1 ? 1 : r) }')
    rest_seconds=$(( rest_bytes / rate ))

    log "Wipe speed measured on the start and the end of the disk: $(( rate / 1000000 )) MB/s (the rest would take about $(format_duration "$rest_seconds"))."

    if wipe_full_dd_ok "$WIPE_SIZE" "$rest_seconds"; then

        wipe_dd_range "$rest_offset" "$rest_bytes" "\nWiping the rest of the disk ($TARGET_DISK), about $(format_duration "$rest_seconds")...\n\nPlease wait." && WIPE_RESULT="full"

    else

        if [ "$WIPE_SIZE" -gt "$WIPE_AUTO_MAX_BYTES" ]; then
            log "The disk is larger than $(format_size "$WIPE_AUTO_MAX_BYTES"): only the start and the end were wiped, whatever the speed measured."
        else
            log "The rest of the disk would take too long: only the start and the end were wiped."
        fi

        WIPE_RESULT="partial"

    fi

}

# ==============================================================================
# 9. SOC DETECTION
# ==============================================================================

# Tells whether the DTB of the running system declares a GXBB (S905) or GXL (S905X/W/L/D) SoC,
# the families that need the fake u-boot header (soc_fixup=gxl-).
# Reads the "compatible" list (NUL-separated entries). An entry counts only when, once an
# optional "amlogic," vendor prefix is removed, it is EXACTLY gxbb, gxl, meson-gxbb or meson-gxl
# (case and spaces ignored: vendor DTs write "amlogic, Gxl"). Matching the whole entry avoids the
# false positives of a substring search (letters inside another word, or a board of another
# vendor that merely contains them).
# Arguments: $1 - compatible file (/proc/device-tree/compatible on a running system).
# Returns 0 when detected, 1 otherwise (also when the file does not exist).
is_gxl_family() {

    local dt_file="$1" entry

    [ -r "$dt_file" ] || return 1

    while IFS= read -r -d '' entry || [ -n "$entry" ]; do

        entry=${entry,,}
        entry=${entry// /}

        case "${entry#amlogic,}" in
            gxbb|gxl|meson-gxbb|meson-gxl) return 0 ;;
        esac

    done < "$dt_file"

    return 1

}

# ==============================================================================
# MAIN FLOW
# From here on the script runs: only the functions above are used.
# ==============================================================================

# Clear previous log
echo "" > "$TEMP_LOG"

DATE_TIME=$(date '+%d/%m/%Y %H:%M:%S')
SCRIPT_START=$(date +%s)

log_header "New Installation Session: $DATE_TIME"

log "Installer version: v$VERSION"
log "Collecting System Info..."
log "Kernel: $(uname -r)"
log "Uptime: $(uptime -p)"
log_debug "Total Memory: $(free -h | awk '/^Mem:/ {print $2}')"
log_debug "Available Memory: $(free -h | awk '/^Mem:/ {print $7}')"
log_debug "CPU Info: $(grep -m1 'model name' /proc/cpuinfo | cut -d':' -f2 | xargs)"
log_debug "Architecture: $(uname -m)"

# Hardware and image of the device, to know where a saved log came from
DT_MODEL=$(cat /proc/device-tree/model 2>/dev/null | tr '\0' ' ')
DT_COMPATIBLE=$(cat /proc/device-tree/compatible 2>/dev/null | tr '\0' ' ')
log_debug "Device model: ${DT_MODEL:-(unavailable)}"
log_debug "Device compatible: ${DT_COMPATIBLE:-(unavailable)}"


# MAC address of each physical NIC, how the kernel got it (addr_assign_type: 0 permanent, 1 random,
# 2 stolen, 3 set by userspace) and the one the firmware passed in the device tree, if any
for NIC in "$SYSFS"/class/net/*; do

    [ -e "$NIC/device" ] || continue

    NIC_DT_MAC=$(od -An -tx1 "$NIC/device/of_node/local-mac-address" 2>/dev/null | xargs | tr ' ' ':')

    log_debug "NIC ${NIC##*/}: address $(cat "$NIC/address" 2>/dev/null), addr_assign_type $(cat "$NIC/addr_assign_type" 2>/dev/null), device tree MAC ${NIC_DT_MAC:-(none)}, driver $(basename "$(readlink -f "$NIC/device/driver")" 2>/dev/null)"

done

for RELEASE_FILE in /etc/armbian-release /etc/armbian-image-release; do

    if [ -f "$RELEASE_FILE" ]; then
        log_debug "$RELEASE_FILE:"
        cat "$RELEASE_FILE" >> "$TEMP_LOG" 2>&1
    else
        log_debug "$RELEASE_FILE: not found"
    fi

done

log "Decompression tool: $GZ ($("$GZ" -V 2>&1 | head -n1))"
log "Mounted Disks (Before):"
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT >> "$TEMP_LOG"
log_debug "Block devices with details:"
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINT >> "$TEMP_LOG" 2>/dev/null

log_state "Session Variables" VERSION INSTALL_SESSION_ID GZ WORK_DIR MNT_SRC_BOOT MNT_SRC_ROOT MNT_TGT_BOOT MNT_TGT_ROOT

BACKTITLE="ARMBIAN INSTALLER FOR AMLogic DEVICES v${VERSION} - UNOFFICIAL - by Pedro Rigolin"

# ------------------------------------------------------------------------------
# DEFAULT CONFIGURATION
# These values can be overridden by device-specific profiles.
# ------------------------------------------------------------------------------
BASE_CONFIG_DIR="/etc/armbian-install-amlogic"

PROFILES_DIR="${BASE_CONFIG_DIR}/profiles"

# Default partition start offset: 136 MiB = 278528 sectors (512 B)
# Reserved gap before BOOT: 132 MiB for the factory layout + 4 MiB margin.
# Reserved region before partition 1 (sectors 0 to OFFSET_START). The disk wipe clears it in every
# mode, because it is part of the start of the disk (zeroes, or the fill of an erased flash): only a
# device profile (ASSET_FILE) restores it, a generic installation leaves it cleared.
OFFSET_START="278528"

# Asset injection flag and optional checksum (enabled/set by device profiles)
ASSET_INJECTION="false"
ASSET_SHA256=""

SELECTED_PROFILE_NAME="Generic / No Profile"

# ------------------------------------------------------------------------------
# PARTITION SIZE CALCULATIONS
# BOOT partition: 512MB FAT32 for kernel, DTB, and boot scripts.
# ROOT partition: Remaining space as ext4 for the root filesystem.
# Sector size is 512 bytes, so 2048 sectors = 1MB.
# ------------------------------------------------------------------------------
BOOT_SIZE_MB=512

BOOT_WIDTH_SECTORS=$((BOOT_SIZE_MB * 2048))

# ROOT partition starts right after BOOT partition
P2_START=$((OFFSET_START + BOOT_WIDTH_SECTORS))

BOOT_SIZE_STR="+${BOOT_SIZE_MB}M"

dialog_size 5 40

dialog --backtitle "$BACKTITLE" \
    --title "Wait" \
    --infobox "\nDetecting available disks..." \
    "${DIALOG_SIZE[@]}"

# ------------------------------------------------------------------------------
# DISK DETECTION
# Identifies the current root partition to exclude it from target selection.
# The disk menu is built by select_target_disk (functions above), which skips this disk.
# ------------------------------------------------------------------------------
ROOT_PART=$(findmnt / -o SOURCE -n)
log_debug "findmnt returned: '$ROOT_PART'"

ROOT_DISK=$(lsblk -no pkname "$ROOT_PART" 2>/dev/null | head -n1)
log_debug "lsblk pkname returned: '$ROOT_DISK'"

# Without a known root disk the running system could be offered as an installation target
if [ -z "$ROOT_DISK" ]; then

    log_error "Could not determine the disk of the running root filesystem (findmnt returned: '$ROOT_PART')."

    dialog_size 13 65

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nCould not determine which disk holds the running system (root: '$ROOT_PART').\n\nThe installer cannot continue, to avoid erasing the running system.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

log "Current System Root: $ROOT_PART (Disk: $ROOT_DISK)"
log_state "Root Detection" ROOT_PART ROOT_DISK

# Every disk that disk_skip_reason accepts is listed (see the functions above) and
# select_target_disk sets TARGET_DISK. The rejected disks, and why, stay in DISK_SKIPPED so
# the log can answer "why isn't my disk listed?".
log_debug "Starting disk enumeration..."
log_debug "All block devices: $(lsblk -d -n -o NAME | tr '\n' ' ')"

select_target_disk
SELECT_STATUS=$?

log_debug "Disk enumeration complete. Eligible: $(( ${#DISK_MENU[@]} / 2 )) | Skipped: ${#DISK_SKIPPED[@]}"
log_debug "Menu entries: ${DISK_MENU[*]}"
log_debug "Skipped disks: ${DISK_SKIPPED[*]:-(none)}"

if [ "$SELECT_STATUS" -ne 0 ]; then

    # An empty menu means nothing was eligible (select_target_disk already told the user why)
    if [ "${#DISK_MENU[@]}" -eq 0 ]; then
        log_error "No eligible disk found for installation."
        exit 1
    fi

    log "Installation cancelled by user during disk selection."
    exit 0

fi

log "User selected target: $TARGET_DISK"
log_var TARGET_DISK
log_debug "Target disk details:"
fdisk -l "$TARGET_DISK" >> "$TEMP_LOG" 2>&1

# ------------------------------------------------------------------------------
# DEVICE PROFILE SELECTION
# Profiles contain device-specific configurations such as:
#   - BOARD_NAME: Human-readable device name
#   - LINUX_START_SECTOR: Custom partition offset for locked bootloaders
#   - ASSET_FILE: Binary written as it is at ASSET_OFFSET (U-Boot, its environment, or other board data)
#   - ASSET_OFFSET: Sector offset where the asset is written
#   - ASSET_SHA256: Optional SHA-256 of the decompressed asset (64 hex chars)
# ------------------------------------------------------------------------------
BOARD_OPTIONS=()

PROFILE_FILES=()

# 1. Scan for profiles in the configuration directory
log_debug "Scanning profiles directory: $PROFILES_DIR"
log_var PROFILES_DIR

if [ -d "$PROFILES_DIR" ]; then

    log_debug "Profiles directory exists, listing .conf files..."

    while IFS= read -r file; do

        if [ -f "$file" ]; then

            log_debug "Found profile file: $file"

            # Extract BOARD_NAME from config file
            B_NAME=$(grep -oP 'BOARD_NAME="\K[^"]+' "$file")

            if [ -z "$B_NAME" ]; then 
                B_NAME=$(basename "$file")
                log_debug "  -> No BOARD_NAME found, using filename: $B_NAME"
            else
                log_debug "  -> BOARD_NAME extracted: $B_NAME"
            fi
            
            # Add to arrays
            BOARD_OPTIONS+=("${#PROFILE_FILES[@]}" "$B_NAME")

            PROFILE_FILES+=("$file")

        fi

    done < <(ls "$PROFILES_DIR"/*.conf 2>/dev/null)

    log_debug "Total profiles loaded: ${#PROFILE_FILES[@]}"

else
    log_warn "Profiles directory does not exist: $PROFILES_DIR"
fi

# 2. Add "Generic" Option at the end
GENERIC_INDEX=${#PROFILE_FILES[@]}

BOARD_OPTIONS+=("$GENERIC_INDEX" "Generic / Standard Installation (No U-Boot Mod)")

log "Available installation profiles for selection: ${BOARD_OPTIONS[*]}"

dialog_size 15 75 8

# 3. Show Menu
CHOICE_INDEX=$(dialog --clear \
    --backtitle "$BACKTITLE" \
    --title "Select Device Model" \
    --ok-label "Select" \
    --cancel-label "Exit" \
    --menu "\nSelect the target device configuration:\n" \
    "${DIALOG_SIZE[@]}" \
    "${BOARD_OPTIONS[@]}" \
    2>&1 >/dev/tty)

EXIT_CODE=$?
if [ $EXIT_CODE -ne 0 ]; then
    log "Installation cancelled by user during device selection."
    exit 0
fi

if [ "$CHOICE_INDEX" -eq "$GENERIC_INDEX" ]; then
    
    dialog_size 16 65

    dialog --backtitle "$BACKTITLE" \
           --title "\Z1\ZbWARNING: GENERIC INSTALLATION\Zn" \
           --colors \
           --yes-label "Proceed Anyway" \
           --no-label "Exit" \
           --yesno "\nYou selected the \Z1Generic Installation\Zn.\n\nThis mode will \Z1NOT\Zn write any board asset (U-Boot or its environment).\n\n\Z1RISK:\Zn On locked devices (common among consumer devices), the factory bootloader might fail to load Linux without these modifications, resulting in a black screen or boot loop.\n\nUse this only if:\n1. Your device has an unlocked/standard bootloader.\n2. You are sure you don't need special memory offsets.\n\nDo you want to proceed?" \
           "${DIALOG_SIZE[@]}"
    
    if [ $? -ne 0 ]; then
        log "Installation cancelled by user at GENERIC installation warning."
        exit 0
    fi
    
    # Apply Defaults (Generic)
    SELECTED_PROFILE_NAME="Generic / Standard"
    
    ASSET_INJECTION="false"
    
else
    
    SELECTED_CONF="${PROFILE_FILES[$CHOICE_INDEX]}"
    log_debug "Loading profile configuration from: $SELECTED_CONF"

    # Log profile content before sourcing
    log_debug "--- Profile content before sourcing ---"
    cat "$SELECTED_CONF" >> "$TEMP_LOG" 2>&1
    log_debug "--- End profile content ---"

    # Clear profile variables before sourcing so nothing leaks from the environment
    BOARD_NAME=""
    LINUX_START_SECTOR=""
    ASSET_FILE=""
    ASSET_OFFSET=""
    ASSET_SHA256=""

    # Load profile configuration into current shell environment
    # shellcheck source=/dev/null
    source "$SELECTED_CONF"
    log_debug "Profile sourced successfully"
    
    # Log all variables that might have been set by the profile
    log_state "Post-Profile Variables" BOARD_NAME LINUX_START_SECTOR ASSET_FILE ASSET_OFFSET ASSET_SHA256
    
    # Override default partition offset if profile specifies a custom one
    if [ -n "$LINUX_START_SECTOR" ]; then 
        log_debug "Overriding OFFSET_START with profile value: $LINUX_START_SECTOR"
        OFFSET_START="$LINUX_START_SECTOR"; 
    else
        log_debug "Using default OFFSET_START: $OFFSET_START"
    fi
    
    # Enable the asset injection if profile provides both file and offset
    if [ -n "$ASSET_FILE" ] && [ -n "$ASSET_OFFSET" ]; then
    
        ASSET_INJECTION="true"
        log_debug "Asset injection ENABLED"
    
        SELECTED_PROFILE_NAME="$BOARD_NAME"

        if [ ! -f "$ASSET_FILE" ]; then

            # .img not found, try .img.gz
            if [ -f "${ASSET_FILE}.gz" ]; then

                log_debug "ASSET_FILE '$ASSET_FILE' not found, found compressed variant: ${ASSET_FILE}.gz"

                ASSET_FILE="${ASSET_FILE}.gz"

                log "Validating gzip integrity of ASSET_FILE: $ASSET_FILE"
                if ! "$GZ" -t "$ASSET_FILE" >> "$TEMP_LOG" 2>&1; then
                    log_error "ASSET_FILE '${ASSET_FILE}' failed gzip integrity check"
                    exit 1
                fi

                log_debug "ASSET_FILE gzip integrity OK"

            else

                log_error "Specified ASSET_FILE '${ASSET_FILE}' does not exist (tried .img and .img.gz)"
                log_debug "Checking path: $(ls -la "$(dirname "$ASSET_FILE")" 2>&1)"
                exit 1

            fi

        fi
        log_debug "ASSET_FILE exists and is accessible"

    else

        ASSET_INJECTION="false"
        log_debug "Asset injection DISABLED (missing ASSET_FILE or ASSET_OFFSET)"
        log_var ASSET_FILE
        log_var ASSET_OFFSET
    
        SELECTED_PROFILE_NAME="$BOARD_NAME (No Asset Injection)"
    
    fi
    
fi

log "Selected Profile: $SELECTED_PROFILE_NAME"

log "Partition Start Offset: $OFFSET_START"

if [ "$ASSET_INJECTION" == "true" ]; then

    log "Asset Injection: ENABLED (File: $ASSET_FILE @ Offset: $ASSET_OFFSET)"
    log_debug "ASSET_FILE size: $(stat -c%s "$ASSET_FILE" 2>/dev/null || echo 'N/A') bytes"

else

    log "Asset Injection: DISABLED"

fi

# Recalculate partition layout after potential profile override
BOOT_WIDTH_SECTORS=$((BOOT_SIZE_MB * 2048))
P2_START=$((OFFSET_START + BOOT_WIDTH_SECTORS))
BOOT_SIZE_STR="+${BOOT_SIZE_MB}M"

log_header "FINAL CONFIGURATION STATE"
log_state "Partition Layout" OFFSET_START BOOT_SIZE_MB BOOT_WIDTH_SECTORS P2_START BOOT_SIZE_STR
log_state "Target Configuration" TARGET_DISK ASSET_INJECTION SELECTED_PROFILE_NAME
log_state "Source Identification" ROOT_PART ROOT_DISK

PART_PREFIX_ROOT=$(partition_prefix "$ROOT_DISK")

log_debug "Using partition prefix for root: '$PART_PREFIX_ROOT'"

ACTUAL_BOOT="/dev/${ROOT_DISK}${PART_PREFIX_ROOT}1"
ACTUAL_ROOT="/dev/${ROOT_DISK}${PART_PREFIX_ROOT}2"

# Pre-flight checks. Nothing destructive has happened yet, so a failure here leaves the disk untouched:
#   1. the partition layout is valid
#   2. the data to copy fits on the target
#   3. nothing on the target disk is mounted or in use as swap (offers to unmount it)
validate_layout || exit 1
check_space_requirements || exit 1
ensure_target_unmounted || exit 1

choose_wipe_mode

dialog_size 18 70

dialog --colors \
       --backtitle "$BACKTITLE" \
       --title "\Z1\Zb!!! CRITICAL WARNING !!!\Zn" \
       --yes-label "Continue" \
       --no-label "Exit" \
       --yesno "\nTarget Device: \Z1\Zb$TARGET_DISK\Zn\n\nThis operation will \Z1\ZbERASE ALL DATA\Zn on the selected storage.\nThe partition table will be overwritten.\n\nThis action is \Z1\ZbIRREVERSIBLE\Zn.\n\nProfile: \Zb$SELECTED_PROFILE_NAME\Zn\nWipe: \Zb$WIPE_PLAN\Zn\n\nAre you absolutely sure you want to proceed?" \
       "${DIALOG_SIZE[@]}"

EXIT_CODE=$?
if [ $EXIT_CODE -ne 0 ]; then
    log "Installation cancelled by user at critical warning."
    exit 0
fi

# The warning dialog may stay open for a while: re-check that nothing was mounted meanwhile
ensure_target_unmounted || exit 1

# From here on the installer changes the disk: the log of this session is kept (see save_install_log)
INSTALL_STARTED=1

log_header "PHASE 1: DISK WIPE & PARTITIONING"

DISK_SIZE=$(lsblk -b -n -o SIZE "$TARGET_DISK" | head -n1)
DISK_SIZE_HUMAN=$(numfmt --to=iec-i --suffix=B "$DISK_SIZE" 2>/dev/null || echo "$DISK_SIZE bytes")

log "Target Disk Size: $DISK_SIZE bytes ($DISK_SIZE_HUMAN)"
log_var DISK_SIZE

log_debug "Pre-wipe disk state:"
log_debug "  Partitions: $(lsblk -n -o NAME "$TARGET_DISK" | tr '\n' ' ')"
log_debug "  Partition table type: $(blkid -o value -s PTTYPE "$TARGET_DISK" 2>/dev/null || echo 'none/unknown')"

# ------------------------------------------------------------------------------
# DISK WIPE (mode chosen by choose_wipe_mode before the critical warning)
# The fast methods (blkdiscard) come first when the disk advertises them; dd is the fallback and
# the only method on the other disks. See "WIPE MODES" above for what each mode does.
# dd writes zeros with oflag=direct (bypasses the cache for reliable writes) and conv=fsync
# (flushes the device write cache at the end; a flush error shows up in the writer exit status).
# The reader is limited to the length (iflag=count_bytes), so the pipeline ends on its own and
# dd handles the last partial block. Without a limit the writer only stops when it hits the end
# of the device (ENOSPC), and a successful wipe would look exactly like a failed one.
# The exit status of each stage is saved to a file because the pipeline ends in dialog.
# ------------------------------------------------------------------------------
WIPE_SIZE="$DISK_SIZE"
WIPE_HEAD=$(wipe_head_bytes)
WIPE_RESULT=""
WIPE_START=$(date +%s)

# The start and the end of the disk, or the whole disk when it is not larger than both together
if [ "$WIPE_SIZE" -le $(( WIPE_HEAD + WIPE_TAIL_BYTES )) ]; then
    WIPE_BORDERS=(0 "$WIPE_SIZE")
else
    WIPE_BORDERS=(0 "$WIPE_HEAD" $(( WIPE_SIZE - WIPE_TAIL_BYTES )) "$WIPE_TAIL_BYTES")
fi

# What the fast methods cover, and how the result is called when they succeed
if [ "$WIPE_MODE" = "partial" ]; then
    WIPE_RANGES=("${WIPE_BORDERS[@]}")
    WIPE_DONE="partial"
else
    WIPE_RANGES=(0 "$WIPE_SIZE")
    WIPE_DONE="full"
fi

# A partial wipe of a disk that fits in the borders is a full wipe
[ "${#WIPE_BORDERS[@]}" -eq 2 ] && WIPE_DONE="full"

if [ "$WIPE_FAST" != "none" ]; then

    log "Wiping $TARGET_DISK with $WIPE_FAST (mode: $WIPE_MODE)..."

    if wipe_fast_path "\nWiping $TARGET_DISK ($WIPE_FAST)...\n\nPlease wait." "${WIPE_RANGES[@]}"; then

        WIPE_RESULT="$WIPE_DONE"

    else

        log_warn "The fast wipe failed or could not be verified: using dd instead."

    fi

fi

if [ -z "$WIPE_RESULT" ]; then

    log "Wiping $TARGET_DISK with zeros (dd, mode: $WIPE_MODE)..."

    case "$WIPE_MODE" in

        auto)
            wipe_dd_auto
            ;;

        full)
            wipe_dd_range 0 "$WIPE_SIZE" "\nWiping entire disk ($TARGET_DISK)...\n\nThis may take a while. Please wait." \
                && WIPE_RESULT="full"
            ;;

        partial)
            wipe_dd_borders "\nWiping the start and the end of the disk ($TARGET_DISK)..." \
                && WIPE_RESULT="$WIPE_DONE"
            ;;

    esac

fi

if [ -z "$WIPE_RESULT" ]; then

    log_error "Disk wipe failed on $TARGET_DISK."

    dialog_size 12 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to wipe $TARGET_DISK.\n\nThe disk may be partially erased. Do not reboot from it.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

dialog_size 7 60

dialog --backtitle "$BACKTITLE" \
    --title "Wait" \
    --infobox "\nFinishing the wipe on $TARGET_DISK...\n\nFlushing buffers and clearing old signatures." \
    "${DIALOG_SIZE[@]}"

log_debug "Syncing filesystem buffers..."
sync
log_debug "Waiting 5 seconds for device to settle..."
sleep 5

log "Wipe result: $WIPE_RESULT, in $(( $(date +%s) - WIPE_START )) s."

log "Disk wipe completed."
log_debug "Post-wipe verification:"
log_debug "  Partition table: $(blkid -o value -s PTTYPE "$TARGET_DISK" 2>/dev/null || echo 'none (expected after wipe)')"

# Removes any filesystem, RAID or partition table signature still on the whole disk (a partial wipe
# leaves the middle of the disk alone), so fdisk finds a clean disk and never stops to ask about an
# old signature. --force is the flag util-linux documents for erasing a partition table signature
# on a block device, and it turns off the exclusive-open check: ensure_target_unmounted is what
# guards a disk in use. The signatures inside the old partitions are removed later, before mkfs.
log "Erasing leftover signatures on $TARGET_DISK (wipefs)..."

if wipefs --all --force "$TARGET_DISK" >> "$TEMP_LOG" 2>&1; then

    log_debug "wipefs: signatures erased (or none found)."

else

    log_warn "wipefs failed on $TARGET_DISK (exit status $?): fdisk will run on the disk as it is."

fi

log_debug "Syncing filesystem buffers..."
sync
log_debug "Waiting 5 seconds for device to settle..."
sleep 5

# ASSET INJECTION
# For locked bootloaders (common among consumer devices), the profile provides an asset: a binary
# that is written as it is at a sector offset of the disk. Depending on the board it is
# the whole U-Boot extracted from the Android firmware (offset 0), or only its environment
# (the variables that tell U-Boot where to find the Linux kernel).
# It runs after the wipe and before fdisk: fdisk writes a new MBR in sector 0, so an asset
# that covers sector 0 keeps everything from sector 1 on, but not the first 440 bytes.
if [ "$ASSET_INJECTION" == "true" ]; then

    log "Injecting the board asset..."
    log_debug "ASSET_FILE: $ASSET_FILE"
    log_debug "ASSET_OFFSET: $ASSET_OFFSET sectors"
    log_debug "ASSET_OFFSET in bytes: $((ASSET_OFFSET * 512))"
    log_debug "ASSET_FILE size: $(stat -c%s "$ASSET_FILE") bytes"
    log_debug "DD command: dd if=$ASSET_FILE of=$TARGET_DISK bs=512 seek=$ASSET_OFFSET conv=notrunc,nocreat"

    dialog_size 7 60

    dialog \
        --backtitle "$BACKTITLE" \
        --title "Wait" \
        --infobox "\nWriting the board assets for $BOARD_NAME..." \
        "${DIALOG_SIZE[@]}"
    
    # Write the asset to the sector offset
    if [[ "$ASSET_FILE" == *.gz ]]; then

        log_debug "ASSET_FILE is gzip compressed, decompressing on-the-fly via $GZ"
        log_debug "$GZ command: $GZ -dc $ASSET_FILE | dd of=$TARGET_DISK bs=512 seek=$ASSET_OFFSET conv=notrunc,nocreat"

        "$GZ" -dc "$ASSET_FILE" 2>>"$TEMP_LOG" | dd of="$TARGET_DISK" bs=512 seek="$ASSET_OFFSET" conv=notrunc,nocreat >> "$TEMP_LOG" 2>&1
        INJECT_PIPE_STATUS=("${PIPESTATUS[@]}")

        log_debug "Injection pipeline exit codes ($GZ | dd): ${INJECT_PIPE_STATUS[0]} ${INJECT_PIPE_STATUS[1]}"

        # dd's status first; if dd succeeded, a decompression failure still fails the injection
        DD_EXIT_CODE=${INJECT_PIPE_STATUS[1]}
        [ "$DD_EXIT_CODE" -eq 0 ] && DD_EXIT_CODE=${INJECT_PIPE_STATUS[0]}

    else

        log_debug "DD command: dd if=$ASSET_FILE of=$TARGET_DISK bs=512 seek=$ASSET_OFFSET conv=notrunc,nocreat"

        dd if="$ASSET_FILE" of="$TARGET_DISK" bs=512 seek="$ASSET_OFFSET" conv=notrunc,nocreat >> "$TEMP_LOG" 2>&1
        DD_EXIT_CODE=$?

    fi
    
    log_debug "Injection exit code: $DD_EXIT_CODE"
        
    if [ "$DD_EXIT_CODE" -ne 0 ]; then

        log_error "Asset injection failed! Exit code: $DD_EXIT_CODE"
        log_debug "Checking if target disk is still accessible: $(ls -la "$TARGET_DISK" 2>&1)"

        dialog_size 7 50

        dialog --backtitle "$BACKTITLE" \
            --title "Error" \
            --ok-label "OK" \
            --msgbox "\nError writing the board asset.\nCheck log." \
            "${DIALOG_SIZE[@]}"

        exit 1

    fi

    log "Asset injection successful."

    sync
    log_debug "Waiting 5 seconds after asset injection..."
    sleep 5

fi

dialog_size 7 55

dialog --backtitle "$BACKTITLE" \
    --title "Wait" \
    --infobox "\nCreating partition table on $TARGET_DISK..." \
    "${DIALOG_SIZE[@]}"

log "Running fdisk on $TARGET_DISK..."
log_debug "fdisk parameters:"
log_debug "  OFFSET_START (first sector): $OFFSET_START"
log_debug "  BOOT_SIZE_STR: $BOOT_SIZE_STR"
log_debug "  P2_START (root start sector): $P2_START"
log_debug "  P2 will use remaining space"

# ------------------------------------------------------------------------------
# PARTITION TABLE CREATION (fdisk heredoc)
# Creates MBR partition table with:
#   o     - Create new DOS partition table
#   n p 1 - New primary partition 1 (BOOT)
#   t c   - Set type to W95 FAT32 (LBA)
#   a   - Set bootable flag on partition 1
#   n p 2 - New primary partition 2 (ROOT) using remaining space
#   w     - Write changes and exit
# ------------------------------------------------------------------------------
fdisk "$TARGET_DISK" >> "$TEMP_LOG" 2>&1 <<EOF
o
n
p
1
$OFFSET_START
$BOOT_SIZE_STR
t
c
a
n
p
2
$P2_START

w
EOF

partprobe "$TARGET_DISK" >> "$TEMP_LOG" 2>&1
PARTPROBE_EXIT=$?

log_debug "Waiting for udev to process the new partitions..."
udevadm settle --timeout=30 2>/dev/null

sleep 5

if [ $PARTPROBE_EXIT -ne 0 ]; then
    
    log_error "fdisk/partprobe failed. Exit code: $PARTPROBE_EXIT"

    dialog_size 10 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to create partition table on $TARGET_DISK.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

# ------------------------------------------------------------------------------
# VERIFY THE PARTITION LAYOUT
# fdisk exits 0 even when it rejected a value and re-prompted (e.g. an out-of-range first
# sector), so confirm that the table on disk is the one that was requested.
# ------------------------------------------------------------------------------
FDISK_PARTS=$(LC_ALL=C fdisk -l "$TARGET_DISK" 2>>"$TEMP_LOG" | awk -v d="$TARGET_DISK" '$1 ~ ("^" d "p?[0-9]+$") { i = ($2 == "*") ? 3 : 2; print $i, $(i+2) }')
LAYOUT_PARTS=$(echo "$FDISK_PARTS" | grep -c .)
read -r LAYOUT_P1_START LAYOUT_P1_SIZE <<< "$(echo "$FDISK_PARTS" | sed -n '1p')"
read -r LAYOUT_P2_START _ <<< "$(echo "$FDISK_PARTS" | sed -n '2p')"

log_debug "Layout check: partitions=$LAYOUT_PARTS | p1 start=$LAYOUT_P1_START (expected $OFFSET_START) size=$LAYOUT_P1_SIZE (expected $BOOT_WIDTH_SECTORS) | p2 start=$LAYOUT_P2_START (expected $P2_START)"

if [ "$LAYOUT_PARTS" -ne 2 ] || [ "$LAYOUT_P1_START" != "$OFFSET_START" ] || [ "$LAYOUT_P1_SIZE" != "$BOOT_WIDTH_SECTORS" ] || [ "$LAYOUT_P2_START" != "$P2_START" ]; then

    log_error "Partition layout on $TARGET_DISK does not match the requested one."

    dialog_size 15 70

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nThe partition table created on $TARGET_DISK does not match the requested layout.\n\nExpected start/size: $OFFSET_START / $BOOT_WIDTH_SECTORS (BOOT) and $P2_START (ROOT).\nFound: $LAYOUT_P1_START / $LAYOUT_P1_SIZE and $LAYOUT_P2_START.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

log "Partition table created successfully. New layout:"
fdisk -l "$TARGET_DISK" >> "$TEMP_LOG"

log_debug "Verifying partitions were created:"
log_debug "  Partitions found: $(lsblk -n -o NAME "$TARGET_DISK" | tail -n +2 | tr '\n' ' ')"
log_debug "  Partition table type: $(blkid -o value -s PTTYPE "$TARGET_DISK" 2>/dev/null || echo 'unknown')"

# ------------------------------------------------------------------------------
# PARTITION NAMING CONVENTION
# Linux uses different naming schemes for partitions:
#   - mmcblk0 -> mmcblk0p1, mmcblk0p2 (needs 'p' prefix)
#   - sda -> sda1, sda2 (no prefix needed)
# partition_prefix() detects which scheme to use based on the disk name.
# ------------------------------------------------------------------------------
PART_PREFIX=$(partition_prefix "$TARGET_DISK")

# Build full partition device paths
TARGET_BOOT="${TARGET_DISK}${PART_PREFIX}1"
TARGET_ROOT="${TARGET_DISK}${PART_PREFIX}2"

log_debug "Using partition prefix for target: '$PART_PREFIX'"

log "Target BOOT: $TARGET_BOOT"
log "Target ROOT: $TARGET_ROOT"
log "Source BOOT: $ACTUAL_BOOT"
log "Source ROOT: $ACTUAL_ROOT"

log_state "Partition Paths" TARGET_BOOT TARGET_ROOT ACTUAL_BOOT ACTUAL_ROOT

# Verify partitions exist
log_debug "Verifying partition devices exist:"
for part in "$TARGET_BOOT" "$TARGET_ROOT" "$ACTUAL_BOOT" "$ACTUAL_ROOT"; do
    if [ -b "$part" ]; then
        log_debug "  $part: EXISTS (block device)"
    else
        log_warn "  $part: NOT FOUND or not a block device"
    fi
done

log_header "PHASE 2: FORMATTING"

dialog_size 7 55

dialog --backtitle "$BACKTITLE" \
    --title "Wait" \
    --infobox "\nFormatting partitions on $TARGET_DISK..." \
    "${DIALOG_SIZE[@]}"

# Old filesystem signatures inside the new partitions (a partial wipe leaves them) would confuse
# blkid; fdisk only reports them
log "Removing old signatures from the new partitions..."
wipefs -a "$TARGET_BOOT" "$TARGET_ROOT" >> "$TEMP_LOG" 2>&1 || log_warn "wipefs failed on the new partitions (see the log)."

log "Formatting BOOT (vfat)..."
log_debug "mkfs.vfat command: mkfs.vfat -F 32 -n BOOT $TARGET_BOOT"

mkfs.vfat -F 32 -n BOOT "$TARGET_BOOT" >> "$TEMP_LOG" 2>&1
MKFS_VFAT_EXIT=$?

log_debug "mkfs.vfat exit code: $MKFS_VFAT_EXIT"

if [ $MKFS_VFAT_EXIT -ne 0 ]; then
    
    log_error "Failed to format BOOT partition. Exit code: $MKFS_VFAT_EXIT"
    log_debug "Checking partition state: $(blkid -p "$TARGET_BOOT" 2>&1 || echo "(blkid exit code $?)")"
    
    dialog_size 10 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to format BOOT partition on $TARGET_DISK.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"
    
    exit 1

fi

log "BOOT partition formatted successfully."
log_debug "BOOT partition details: $(blkid "$TARGET_BOOT" 2>/dev/null)"

log "Formatting ROOT (ext4)..."
log_debug "mkfs.ext4 command: mkfs.ext4 -F -q -L ROOTFS $TARGET_ROOT"

mkfs.ext4 -F -q -L ROOTFS "$TARGET_ROOT" >> "$TEMP_LOG" 2>&1
MKFS_EXT4_EXIT=$?

log_debug "mkfs.ext4 exit code: $MKFS_EXT4_EXIT"

if [ $MKFS_EXT4_EXIT -ne 0 ]; then
    
    log_error "Failed to format ROOT partition. Exit code: $MKFS_EXT4_EXIT"
    log_debug "Checking partition state: $(blkid -p "$TARGET_ROOT" 2>&1 || echo "(blkid exit code $?)")"
    
    dialog_size 10 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to format ROOT partition on $TARGET_DISK.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"
    
    exit 1

fi

log "ROOT partition formatted successfully."
log_debug "ROOT partition details: $(blkid "$TARGET_ROOT" 2>/dev/null)"

log_header "PHASE 3: MOUNTING & COPYING"

log "Creating workspace at $WORK_DIR..."
log_debug "Mount point paths:"
log_debug "  MNT_SRC_BOOT: $MNT_SRC_BOOT"
log_debug "  MNT_SRC_ROOT: $MNT_SRC_ROOT"
log_debug "  MNT_TGT_BOOT: $MNT_TGT_BOOT"
log_debug "  MNT_TGT_ROOT: $MNT_TGT_ROOT"

dialog_size 7 55

dialog --backtitle "$BACKTITLE" \
       --title "Wait" \
       --infobox "\nCreating mount points and mounting partitions..." \
       "${DIALOG_SIZE[@]}"

# ------------------------------------------------------------------------------
# MOUNT PARTITIONS
# Mounts both source (current system) and target (eMMC) partitions.
# Uses subshell with 'set -e' to fail fast if any mount fails.
# Source partitions: Currently running Armbian system
# Target partitions: Newly formatted eMMC partitions
# ------------------------------------------------------------------------------
log_debug "Creating mount point directories..."
mkdir -p "$MNT_SRC_BOOT" "$MNT_SRC_ROOT" "$MNT_TGT_BOOT" "$MNT_TGT_ROOT" 2>> "$TEMP_LOG"
log_debug "Directories created successfully"

MOUNT_FAILED=0

log_debug "Mounting source BOOT: ${ACTUAL_BOOT} -> $MNT_SRC_BOOT"
mount "${ACTUAL_BOOT}" "$MNT_SRC_BOOT" >> "$TEMP_LOG" 2>&1 || { log_error "Failed to mount ${ACTUAL_BOOT}"; MOUNT_FAILED=1; }

if [ $MOUNT_FAILED -eq 0 ]; then
    log_debug "Mounting source ROOT: ${ACTUAL_ROOT} -> $MNT_SRC_ROOT"
    mount "${ACTUAL_ROOT}" "$MNT_SRC_ROOT" >> "$TEMP_LOG" 2>&1 || { log_error "Failed to mount ${ACTUAL_ROOT}"; MOUNT_FAILED=1; }
fi

if [ $MOUNT_FAILED -eq 0 ]; then
    log_debug "Mounting target BOOT: ${TARGET_BOOT} -> $MNT_TGT_BOOT"
    mount "${TARGET_BOOT}" "$MNT_TGT_BOOT" >> "$TEMP_LOG" 2>&1 || { log_error "Failed to mount ${TARGET_BOOT}"; MOUNT_FAILED=1; }
fi

if [ $MOUNT_FAILED -eq 0 ]; then
    log_debug "Mounting target ROOT: ${TARGET_ROOT} -> $MNT_TGT_ROOT"
    mount "${TARGET_ROOT}" "$MNT_TGT_ROOT" >> "$TEMP_LOG" 2>&1 || { log_error "Failed to mount ${TARGET_ROOT}"; MOUNT_FAILED=1; }
fi

EXIT_CODE=$MOUNT_FAILED

log_debug "Current mounts after mount operations:"
mount | grep "$WORK_DIR" >> "$TEMP_LOG" 2>&1 || log_debug "No mounts found under $WORK_DIR"

if [ $EXIT_CODE -ne 0 ]; then
    
    log_error "Failed to mount one or more partitions. Check individual mount logs above."
    
    dialog_size 15 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to mount one or more partitions.\nInstallation cannot continue.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

log "All partitions mounted successfully."
log_debug "Mount verification:"
log_debug "  Source BOOT files: $(ls -1 "$MNT_SRC_BOOT" 2>/dev/null | wc -l) items"
log_debug "  Source ROOT files: $(ls -1 "$MNT_SRC_ROOT" 2>/dev/null | wc -l) items"
log_debug "  Target BOOT files: $(ls -1 "$MNT_TGT_BOOT" 2>/dev/null | wc -l) items (should be 0)"
log_debug "  Target ROOT files: $(ls -1 "$MNT_TGT_ROOT" 2>/dev/null | wc -l) items (should be 1 - lost+found)"

log "Starting CP for BOOT partition..."

BOOT_SRC_SIZE=$(df -h "$MNT_SRC_BOOT" 2>/dev/null | tail -1)
log_debug "Source BOOT usage: $BOOT_SRC_SIZE"
log_debug "Source BOOT contents: $(ls -la "$MNT_SRC_BOOT" 2>/dev/null | head -20)"
log_debug "rsync command: rsync ${RSYNC_BOOT_OPTS[*]} --stats $MNT_SRC_BOOT/ $MNT_TGT_BOOT/"

dialog_size 7 60

dialog --backtitle "$BACKTITLE" \
       --title "Wait" \
       --infobox "\nCopying BOOT partition data...\n\nThis may take a while. Please wait." \
       "${DIALOG_SIZE[@]}"

# Options are defined in RSYNC_BOOT_OPTS (top of the script), shared with the space check.
# --stats is added here only: it leaves a summary in the log (the dry-run adds its own).
rsync "${RSYNC_BOOT_OPTS[@]}" --stats "$MNT_SRC_BOOT"/ "$MNT_TGT_BOOT"/ >> "$TEMP_LOG" 2>&1
CP_BOOT_EXIT=$?

log_debug "cp exit code: $CP_BOOT_EXIT"

if [ $CP_BOOT_EXIT -ne 0 ]; then
    
    log_error "Failed to copy BOOT partition data. Exit code: $CP_BOOT_EXIT"
    log_debug "Target BOOT free space: $(df -h "$MNT_TGT_BOOT" 2>/dev/null | tail -1)"
    
    dialog_size 15 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to copy BOOT partition data.\nInstallation cannot continue.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

log "BOOT partition copy completed successfully."
log_debug "Target BOOT usage after copy: $(df -h "$MNT_TGT_BOOT" 2>/dev/null | tail -1)"
log_debug "Target BOOT files: $(ls -1 "$MNT_TGT_BOOT" 2>/dev/null | wc -l) items"

log "Starting RSYNC for ROOT partition..."

ROOT_SRC_SIZE=$(df -h "$MNT_SRC_ROOT" 2>/dev/null | tail -1)
log_debug "Source ROOT usage: $ROOT_SRC_SIZE"
log_debug "Target ROOT free space: $(df -h "$MNT_TGT_ROOT" 2>/dev/null | tail -1)"
log_debug "Source ROOT /boot contents (hidden by the BOOT mount, not copied): $(ls -A "$MNT_SRC_ROOT/boot" 2>/dev/null | head -20)"
log_debug "rsync command: rsync ${RSYNC_ROOT_OPTS[*]} --stats $MNT_SRC_ROOT/ $MNT_TGT_ROOT/"

dialog_size 7 60

dialog --backtitle "$BACKTITLE" \
       --title "Wait" \
       --infobox "\nCopying ROOT partition data...\n\nThis may take a while. Please wait." \
       "${DIALOG_SIZE[@]}"

# ROOT PARTITION COPY (rsync)
# Flags: -a (archive), -A (ACLs), -X (xattrs), -H (hardlinks), --numeric-ids, --delete (sync)
# Excludes virtual filesystems, temporary directories and the contents of /boot (the BOOT
# partition is mounted over it) that should not be copied to the target system.
# ------------------------------------------------------------------------------
# Options are defined in RSYNC_ROOT_OPTS (top of the script), shared with the space check.
# --stats is added here only: it leaves a summary in the log (the dry-run adds its own).
rsync "${RSYNC_ROOT_OPTS[@]}" --stats \
      "$MNT_SRC_ROOT"/ \
      "$MNT_TGT_ROOT"/ >> "$TEMP_LOG" 2>&1
RSYNC_EXIT=$?

log_debug "rsync exit code: $RSYNC_EXIT"

# Exit 24 = some source files vanished during the copy. Expected here, because the source
# is the running system (logs, caches). Everything else was transferred, so it is not a failure.
if [ $RSYNC_EXIT -eq 24 ]; then
    log_warn "rsync exit code 24: some source files vanished during the copy (live system). Not an error, continuing."
fi

if [ $RSYNC_EXIT -ne 0 ] && [ $RSYNC_EXIT -ne 24 ]; then
    
    log_error "Failed to copy ROOT partition data. rsync exit code: $RSYNC_EXIT"
    log_debug "rsync exit codes: 0=success, 23=partial transfer (some files could not be transferred)"
    log_debug "rsync exit codes: 24=some source files vanished, 25=max delete limit reached"
    log_debug "Target ROOT free space: $(df -h "$MNT_TGT_ROOT" 2>/dev/null | tail -1)"
    
    dialog_size 15 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to copy ROOT partition data.\nInstallation cannot continue.\n\nCheck the log at $TEMP_LOG for details." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

log "ROOT partition copy completed successfully."
log_debug "Target ROOT disk usage: $(df -h "$MNT_TGT_ROOT" 2>/dev/null | tail -1)"

log_header "PHASE 4: CONFIGURATION & UUIDs"

dialog_size 7 60

dialog --backtitle "$BACKTITLE" \
       --title "Final Configurations" \
       --infobox "\nUpdating UUIDs and boot configuration...\n\nThis may take a while. Please wait." \
       "${DIALOG_SIZE[@]}"

# ------------------------------------------------------------------------------
# UUID DETECTION
# After formatting, each partition gets a new UUID.
# These UUIDs must be updated in fstab and armbianEnv.txt for proper booting.
# partprobe and udevadm ensure the kernel sees the new partitions.
# ------------------------------------------------------------------------------
log "Forcing sync and partprobe to read new UUIDs..."
log_debug "Running partprobe on $TARGET_DISK"

partprobe "$TARGET_DISK"
PARTPROBE_EXIT=$?
log_debug "partprobe exit code: $PARTPROBE_EXIT"

log_debug "Running udevadm settle..."
udevadm settle --timeout=30 2>/dev/null
log_debug "Waiting for device settle (5s)..."
sleep 5
log_debug "Syncing..."
sync
log_debug "Final wait (5s)..."
sleep 5

log_debug "Querying UUIDs with blkid..."
log_debug "Full blkid output for target disk:"
blkid "$TARGET_BOOT" "$TARGET_ROOT" >> "$TEMP_LOG" 2>&1

NEW_UUID_BOOT=$(blkid -s UUID -o value "$TARGET_BOOT")
NEW_UUID_ROOT=$(blkid -s UUID -o value "$TARGET_ROOT")

log "Detected UUID BOOT: $NEW_UUID_BOOT"
log "Detected UUID ROOT: $NEW_UUID_ROOT"
log_state "UUIDs" NEW_UUID_BOOT NEW_UUID_ROOT

if [ -z "$NEW_UUID_ROOT" ] || [ -z "$NEW_UUID_BOOT" ]; then
    
    log_error "CRITICAL: Failed to obtain UUIDs. Aborting config."
    log_debug "UUID_BOOT empty: $([ -z "$NEW_UUID_BOOT" ] && echo 'YES' || echo 'NO')"
    log_debug "UUID_ROOT empty: $([ -z "$NEW_UUID_ROOT" ] && echo 'YES' || echo 'NO')"
    log_debug "Attempting alternate UUID detection methods..."
    log_debug "lsblk UUID for BOOT: $(lsblk -no UUID "$TARGET_BOOT" 2>/dev/null)"
    log_debug "lsblk UUID for ROOT: $(lsblk -no UUID "$TARGET_ROOT" 2>/dev/null)"
    
    dialog_size 7 60

    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nCritical Error: Could not read new UUIDs." \
        "${DIALOG_SIZE[@]}"

    exit 1

fi

# ------------------------------------------------------------------------------
# ARMBIAN BOOT CONFIGURATION (armbianEnv.txt)
# This file contains boot parameters read by U-Boot:
#   - extraargs: Kernel command line arguments
#   - fdtfile: Device Tree Blob file for hardware description
#   - rootdev: UUID of root partition for mounting
#   - rootfstype: Filesystem of the root partition (always ext4 here)
# If file exists, we update it. Otherwise, create from template.
# ------------------------------------------------------------------------------
ARMBIANENV_FILE="$MNT_TGT_BOOT/armbianEnv.txt"
log_var ARMBIANENV_FILE
log_debug "Checking if armbianEnv.txt exists at: $ARMBIANENV_FILE"

ROOT_ENTRY_REGEX='^[[:space:]]*#*[[:space:]]*(rootdev|rootfstype)'

if [ -f "$ARMBIANENV_FILE" ]; then

    log "armbianEnv.txt found, backing up..."
    log_debug "Original armbianEnv.txt content:"
    cat "$ARMBIANENV_FILE" >> "$TEMP_LOG" 2>&1

    cp "$ARMBIANENV_FILE" "${ARMBIANENV_FILE}.bak"
    log_debug "Backup created at: ${ARMBIANENV_FILE}.bak"

    log "Removing existing rootdev and rootfstype entries from armbianEnv.txt..."
    log_debug "Lines matching rootdev or rootfstype before removal: $(grep -c -E "$ROOT_ENTRY_REGEX" "$ARMBIANENV_FILE" 2>/dev/null || true)"

    # Remove existing rootdev and rootfstype entries (commented ones too) to avoid duplicates
    sed -i -E "/$ROOT_ENTRY_REGEX/d" "$ARMBIANENV_FILE"
    log_debug "Lines matching rootdev or rootfstype after removal: $(grep -c -E "$ROOT_ENTRY_REGEX" "$ARMBIANENV_FILE" 2>/dev/null || true)"

else

    log "armbianEnv.txt not found. It will be created from template."
    log_debug "Expected location was: $ARMBIANENV_FILE"
    log_debug "BOOT partition contents: $(ls -la "$MNT_TGT_BOOT" 2>/dev/null)"

    # ------------------------------------------------------------------
    # DTB (DEVICE TREE BLOB) SELECTION
    # The DTB describes the hardware configuration to the kernel.
    # Selecting the wrong DTB can cause boot failures or missing
    # peripherals (WiFi, Bluetooth, etc.).
    # Common naming: meson-gxl-s905x-*, meson-gxl-s905w-*, etc.
    # ------------------------------------------------------------------
    DTB_BASE_DIR="$MNT_TGT_BOOT/dtb"
    log_var DTB_BASE_DIR

    DTB_SEARCH_DIR="${DTB_BASE_DIR}/amlogic"
    log_debug "Checking for amlogic subdirectory: $DTB_SEARCH_DIR"

    if [ ! -d "$DTB_SEARCH_DIR" ]; then
        log_debug "amlogic subdirectory not found, using base DTB directory"
        DTB_SEARCH_DIR="$DTB_BASE_DIR"
    fi
    log_var DTB_SEARCH_DIR

    log "Scanning for DTBs in $DTB_SEARCH_DIR..."
    log_debug "DTB directory contents: $(ls "$DTB_SEARCH_DIR" 2>/dev/null | head -20)"

    DTB_OPTIONS=()

    while IFS= read -r filepath; do

        filename=$(basename "$filepath")

        relative_path="${filepath#"$DTB_BASE_DIR"/}"
        
        DTB_OPTIONS+=("$relative_path" "$filename")
    
    done < <(find "$DTB_SEARCH_DIR" -maxdepth 1 -name "*.dtb" | sort)    

    if [ ${#DTB_OPTIONS[@]} -eq 0 ]; then

        log "ERROR: No DTB files found."

        dialog_size 10 50

        dialog --backtitle "$BACKTITLE" \
            --title "Error" \
            --ok-label "OK" \
            --msgbox "\nNo .dtb files found in $DTB_SEARCH_DIR.\nCannot configure bootloader automatically." \
            "${DIALOG_SIZE[@]}"

        SELECTED_DTB_REL=""

    else

        dialog_size 15 60

        dialog --backtitle "$BACKTITLE" \
            --title "DTB Selection" \
            --msgbox "\nWe need to specify the correct Device Tree Blob (DTB).\n\nSelecting the wrong DTB may cause boot failure or Wi-Fi issues.\n\nExample:\n- S905X usually uses 'meson-gxl-s905x...'\n- S905W usually uses 'meson-gxl-s905w...'" \
            "${DIALOG_SIZE[@]}"

        dialog_size 20 75 10

        SELECTED_DTB_REL=$(dialog --clear \
            --backtitle "$BACKTITLE" \
            --title "Select Hardware Model (DTB)" \
            --no-tags \
            --menu "\nChoose the DTB file that matches your device:\n" \
            "${DIALOG_SIZE[@]}" \
            "${DTB_OPTIONS[@]}" \
            2>&1 >/dev/tty)
        
        EXIT_CODE=$?
        log_debug "DTB dialog exit code: $EXIT_CODE"
        if [ $EXIT_CODE -ne 0 ]; then
            log_warn "User cancelled DTB selection."
            SELECTED_DTB_REL=""
        else
            log "User selected DTB: $SELECTED_DTB_REL"
            log_debug "Full DTB path would be: $DTB_BASE_DIR/$SELECTED_DTB_REL"
        fi

    fi

    if [ -z "$SELECTED_DTB_REL" ]; then
        FDT_LINE="# fdtfile=SELECT_MANUALLY_AFTER_REBOOT"
        log_warn "No DTB selected - user must configure manually after reboot"
    else
        FDT_LINE="fdtfile=$SELECTED_DTB_REL"
    fi
    log_var FDT_LINE

    log "Writing armbianEnv.txt using Amlogic template..."
    log_debug "Template will include: extraargs, bootlogo, verbosity, usbstoragequirks, console, fdtfile"

    # Default kernel parameters for AMLogic devices:
    # - earlycon: Early console for boot debugging. No driver or address on purpose: the kernel
    #   takes the UART from stdout-path in the DTB, so it works on any SoC (naming the driver and
    #   address starts the log earlier on some devices, but is SoC specific)
    # - rootflags=data=writeback: Improves eMMC write performance
    # - fsck.fix/repair: Auto-fix filesystem errors on boot
    # - pd_ignore_unused/clk_ignore_unused: Prevents power domain issues
    echo "extraargs=earlycon rootflags=data=writeback rw no_console_suspend consoleblank=0 fsck.fix=yes fsck.repair=yes net.ifnames=0 watchdog.stop_on_reboot=0 pd_ignore_unused clk_ignore_unused rootdelay=5" > "$ARMBIANENV_FILE"
    echo "bootlogo=false" >> "$ARMBIANENV_FILE"
    echo "verbosity=7" >> "$ARMBIANENV_FILE"
    echo "usbstoragequirks=0x2537:0x1066:u,0x2537:0x1068:u" >> "$ARMBIANENV_FILE"
    echo "console=both" >> "$ARMBIANENV_FILE"
    echo "" >> "$ARMBIANENV_FILE"
    echo "# DTB file selected during installation" >> "$ARMBIANENV_FILE"
    echo "$FDT_LINE" >> "$ARMBIANENV_FILE"
    echo "" >> "$ARMBIANENV_FILE"
    echo "# Enable ONLY for gxbb (S905) / gxl (S905X/L/W) to create fake u-boot header" >> "$ARMBIANENV_FILE"
    
    # (enabled automatically when the DTB of the running system declares one of them)
    if is_gxl_family /proc/device-tree/compatible; then

        log "GXBB/GXL SoC found in the DTB of the running system: enabling soc_fixup=gxl-"
        echo "soc_fixup=gxl-" >> "$ARMBIANENV_FILE"

        [ -f "$MNT_TGT_BOOT/gxl-fixup.scr" ] || log_warn "soc_fixup is enabled but gxl-fixup.scr is not on the BOOT partition"

    else

        log_debug "No GXBB/GXL SoC found in the DTB of the running system: soc_fixup stays disabled"
        echo "#soc_fixup=gxl-" >> "$ARMBIANENV_FILE"
        
    fi

fi

echo -e "\nrootdev=UUID=$NEW_UUID_ROOT" >> "$ARMBIANENV_FILE"
echo -e "\nrootfstype=ext4" >> "$ARMBIANENV_FILE"

log "--- CONTENT VERIFICATION: armbianEnv.txt ---"
cat "$ARMBIANENV_FILE" >> "$TEMP_LOG"
log "--------------------------------------------"

# ------------------------------------------------------------------------------
# FSTAB CONFIGURATION
# Creates a new /etc/fstab with UUID-based mount points.
# Using UUIDs ensures correct mounting even if device names change.
# Options:
#   - noatime: Don't update access times (reduces eMMC writes)
#   - commit=120: Commit the journal every 2 minutes, the same as Armbian. It bounds what a power
#     cut can lose: devices are usually unplugged without a shutdown
#   - errors=remount-ro: Remount read-only on errors
# ------------------------------------------------------------------------------
log "Updating /etc/fstab with new UUIDs..."

FSTAB_FILE="$MNT_TGT_ROOT/etc/fstab"
log_var FSTAB_FILE

# none: the source had no fstab; kept: the old one is /etc/fstab.old; failed: it could not be saved
FSTAB_BACKUP_STATUS="none"

if [ -f "$FSTAB_FILE" ]; then
    log "Backing up existing fstab..."
    log_debug "Original fstab content:"
    cat "$FSTAB_FILE" >> "$TEMP_LOG" 2>&1

    if mv "$FSTAB_FILE" "${FSTAB_FILE}.old"; then
        FSTAB_BACKUP_STATUS="kept"
        log_debug "Backup created at: ${FSTAB_FILE}.old"
    else
        FSTAB_BACKUP_STATUS="failed"
        log_warn "Could not move the old fstab to ${FSTAB_FILE}.old"
    fi
else
    log_debug "No existing fstab found at $FSTAB_FILE"
fi

log "Creating new fstab..."
log_debug "fstab entries will use:"
log_debug "  ROOT UUID: $NEW_UUID_ROOT"
log_debug "  BOOT UUID: $NEW_UUID_BOOT"

echo "# <file system> <mount point> <type> <options> <dump> <pass>" > "$FSTAB_FILE"
echo "tmpfs /tmp tmpfs defaults,nosuid 0 0" >> "$FSTAB_FILE"
echo "UUID=$NEW_UUID_ROOT / ext4 defaults,noatime,commit=120,errors=remount-ro 0 1" >> "$FSTAB_FILE"
echo "UUID=$NEW_UUID_BOOT /boot vfat defaults,noatime,umask=0077 0 2" >> "$FSTAB_FILE"

log "New fstab created successfully."

log "--- CONTENT VERIFICATION: fstab ---"
cat "$FSTAB_FILE" >> "$TEMP_LOG"
log "-----------------------------------"

# ------------------------------------------------------------------------------
# INSTALLED MARKER
# Armbian marks an image that was installed with INSTALLED=true in /etc/armbian-image-release.
# Only the target is changed, and only if the file is there (it is not created here).
# ------------------------------------------------------------------------------
IMAGE_RELEASE_FILE="$MNT_TGT_ROOT/etc/armbian-image-release"

if [ -f "$IMAGE_RELEASE_FILE" ] && [ ! -L "$IMAGE_RELEASE_FILE" ]; then

    # Remove an old marker (and any duplicate), make sure the last line ends with a newline, then add it
    if {
        sed -i '/^INSTALLED=/d' "$IMAGE_RELEASE_FILE" \
        && { [ -z "$(tail -c1 "$IMAGE_RELEASE_FILE")" ] || echo >> "$IMAGE_RELEASE_FILE"; } \
        && echo "INSTALLED=true" >> "$IMAGE_RELEASE_FILE"
    } >> "$TEMP_LOG" 2>&1; then

        log "Marked the image as installed (INSTALLED=true in /etc/armbian-image-release)."

    else

        log_warn "Could not write INSTALLED=true to /etc/armbian-image-release of the target."

    fi

else

    log_debug "/etc/armbian-image-release not found in the target (or not a regular file): installed marker not written"

fi

# ------------------------------------------------------------------------------
# MACHINE ID RESET
# Devices installed from the same pendrive would all inherit its machine ID, and a repeated ID
# means a repeated identity (for example, the DHCP client ID is derived from it). The MAC address
# of a device whose firmware gives none is derived from it too (see MAC ADDRESS PINS).
# - /etc/machine-id is left as an empty file, the documented state for an image used on many
#   machines: systemd generates a new ID on the next boot and saves it.
# - /var/lib/dbus/machine-id is the D-Bus copy of the same ID. When /etc/machine-id is empty,
#   systemd tries that file FIRST, so a regular file there would bring the old ID back. It
#   becomes a symlink to /etc/machine-id (absolute: it is resolved inside the target at boot).
# Both files are replaced (rm + create) instead of being written in place: if the target holds
# a symlink at one of these paths, writing through it would follow the link on the HOST system.
# ------------------------------------------------------------------------------
log "Resetting the machine ID of the target..."

MACHINE_ID_FILE="$MNT_TGT_ROOT/etc/machine-id"
DBUS_MACHINE_ID_FILE="$MNT_TGT_ROOT/var/lib/dbus/machine-id"
log_var MACHINE_ID_FILE
log_var DBUS_MACHINE_ID_FILE

log_debug "machine-id before the reset: $(cat "$MACHINE_ID_FILE" 2>/dev/null || echo '(none)')"
log_debug "dbus machine-id before the reset: $(ls -l "$DBUS_MACHINE_ID_FILE" 2>/dev/null || echo '(none)')"

MACHINE_ID_RESET_STATUS="ok"

if rm -f "$MACHINE_ID_FILE" && : > "$MACHINE_ID_FILE" && chmod 0444 "$MACHINE_ID_FILE"; then
    log "/etc/machine-id emptied: systemd will generate a new ID on the next boot."
else
    log_warn "Could not empty /etc/machine-id: the target may keep the machine ID of the source."
    MACHINE_ID_RESET_STATUS="failed"
fi

# Without this file (D-Bus not installed, or an image that never created it) there is nothing to fix
if [ -e "$DBUS_MACHINE_ID_FILE" ] || [ -L "$DBUS_MACHINE_ID_FILE" ]; then

    if rm -f "$DBUS_MACHINE_ID_FILE" && ln -s /etc/machine-id "$DBUS_MACHINE_ID_FILE"; then
        log "/var/lib/dbus/machine-id now points to /etc/machine-id."
    else
        log_warn "Could not replace /var/lib/dbus/machine-id: systemd may bring the old machine ID back."
        MACHINE_ID_RESET_STATUS="failed"
    fi

else
    log_debug "No /var/lib/dbus/machine-id in the target: nothing to replace."
fi

# ------------------------------------------------------------------------------
# MAC ADDRESS PINS
# The installation media is a system that already booted once, so it can carry a MAC address
# that Armbian fixed on it. Copied as it is, every device installed from the same media would get
# the same address. Only what Armbian is known to write is undone, and only when it holds a
# literal address (random, stable, permanent and preserve are policies, not addresses):
#   - /etc/netplan/20-eth-fixed-mac.yaml (since June 2024, images that use networkd): removed
#   - cloned-mac-address=<MAC> in the NetworkManager profiles (2018 to 2024): the line is removed
#   - MACAddress=<MAC> under [Link] in /etc/systemd/network/*.network (2021 to 2024): commented
#     out again, as it was before Armbian wrote it ([Match] and [Neighbor] entries are not touched)
#   - ethaddr= and eth1addr= in armbianEnv.txt: firstrun only rewrites the lines that already
#     exist, with a random address
# Nothing is generated. The device keeps the address of its firmware or, when the firmware gives
# none, the one systemd derives from the machine ID (MACAddressPolicy=persistent in
# 99-default.link), which is why the machine ID reset above also makes that address unique.
# A failure is counted and warned about, and never stops the installation.
# ------------------------------------------------------------------------------
log "Removing the MAC addresses fixed by Armbian from the target..."

MAC_LITERAL='([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}'
NM_MAC_REGEX="^[[:space:]]*cloned-mac-address=${MAC_LITERAL}[[:space:]]*\$"
NETWORKD_MAC_REGEX="^[[:space:]]*MACAddress=${MAC_LITERAL}[[:space:]]*\$"
ARMBIANENV_MAC_REGEX='^[[:space:]]*(ethaddr|eth1addr)='

MAC_PINS_REMOVED=0
MAC_PINS_FAILED=0

NETPLAN_MAC_FILE="$MNT_TGT_ROOT/etc/netplan/20-eth-fixed-mac.yaml"

if [ -f "$NETPLAN_MAC_FILE" ] && [ ! -L "$NETPLAN_MAC_FILE" ]; then

    log_debug "Netplan file with fixed MACs: $(grep -i 'macaddress' "$NETPLAN_MAC_FILE" 2>/dev/null | xargs)"

    if rm -f "$NETPLAN_MAC_FILE"; then
        log "Removed /etc/netplan/20-eth-fixed-mac.yaml."
        MAC_PINS_REMOVED=$(( MAC_PINS_REMOVED + 1 ))
    else
        log_warn "Could not remove /etc/netplan/20-eth-fixed-mac.yaml: the target keeps the MAC fixed on the source."
        MAC_PINS_FAILED=$(( MAC_PINS_FAILED + 1 ))
    fi

fi

for MAC_PIN_FILE in "$MNT_TGT_ROOT"/etc/NetworkManager/system-connections/*; do

    [ -f "$MAC_PIN_FILE" ] && [ ! -L "$MAC_PIN_FILE" ] || continue

    if grep -qE "$NM_MAC_REGEX" "$MAC_PIN_FILE"; then

        log_debug "NetworkManager profile with a fixed MAC (${MAC_PIN_FILE#"$MNT_TGT_ROOT"}): $(grep -E "$NM_MAC_REGEX" "$MAC_PIN_FILE" | xargs)"

        if sed -i -E "/$NM_MAC_REGEX/d" "$MAC_PIN_FILE"; then
            log "Removed cloned-mac-address from ${MAC_PIN_FILE#"$MNT_TGT_ROOT"}."
            MAC_PINS_REMOVED=$(( MAC_PINS_REMOVED + 1 ))
        else
            log_warn "Could not edit ${MAC_PIN_FILE#"$MNT_TGT_ROOT"}: the target keeps the MAC fixed on the source."
            MAC_PINS_FAILED=$(( MAC_PINS_FAILED + 1 ))
        fi

    fi

done

for MAC_PIN_FILE in "$MNT_TGT_ROOT"/etc/systemd/network/*.network; do

    [ -f "$MAC_PIN_FILE" ] && [ ! -L "$MAC_PIN_FILE" ] || continue

    if sed -n '/^\[Link\][[:space:]]*$/,/^\[/p' "$MAC_PIN_FILE" | grep -qE "$NETWORKD_MAC_REGEX"; then

        log_debug "systemd-networkd file with a fixed MAC (${MAC_PIN_FILE#"$MNT_TGT_ROOT"}): $(sed -n '/^\[Link\][[:space:]]*$/,/^\[/p' "$MAC_PIN_FILE" | grep -E "$NETWORKD_MAC_REGEX" | xargs)"

        if sed -i -E "/^\[Link\][[:space:]]*\$/,/^\[/ s/$NETWORKD_MAC_REGEX/#MACAddress=/" "$MAC_PIN_FILE"; then
            log "Commented out MACAddress in ${MAC_PIN_FILE#"$MNT_TGT_ROOT"}."
            MAC_PINS_REMOVED=$(( MAC_PINS_REMOVED + 1 ))
        else
            log_warn "Could not edit ${MAC_PIN_FILE#"$MNT_TGT_ROOT"}: the target keeps the MAC fixed on the source."
            MAC_PINS_FAILED=$(( MAC_PINS_FAILED + 1 ))
        fi

    fi

done

if [ -f "$ARMBIANENV_FILE" ] && grep -qE "$ARMBIANENV_MAC_REGEX" "$ARMBIANENV_FILE"; then

    log_debug "armbianEnv.txt with fixed MACs: $(grep -E "$ARMBIANENV_MAC_REGEX" "$ARMBIANENV_FILE" | xargs)"

    if sed -i -E "/$ARMBIANENV_MAC_REGEX/d" "$ARMBIANENV_FILE"; then
        log "Removed ethaddr and eth1addr from armbianEnv.txt."
        MAC_PINS_REMOVED=$(( MAC_PINS_REMOVED + 1 ))
    else
        log_warn "Could not edit armbianEnv.txt: the target keeps the MAC fixed on the source."
        MAC_PINS_FAILED=$(( MAC_PINS_FAILED + 1 ))
    fi

fi

MAC_RESET_STATUS="none"

[ "$MAC_PINS_REMOVED" -gt 0 ] && MAC_RESET_STATUS="removed"
[ "$MAC_PINS_FAILED" -gt 0 ] && MAC_RESET_STATUS="failed"

log "MAC pins: $MAC_PINS_REMOVED removed, $MAC_PINS_FAILED failed."

# Check only, nothing is changed. A device whose firmware gives no MAC address depends on the
# MACAddressPolicy of the target: persistent (the default of systemd) makes udev derive the address
# from the machine ID. Without it the kernel would draw a random address at every boot. A file in
# /etc hides the one with the same name in /usr/lib, and 99-default.link is the generic one
MAC_DEFAULT_POLICY=""

for MAC_LINK_FILE in "$MNT_TGT_ROOT"/etc/systemd/network/*.link "$MNT_TGT_ROOT"/usr/lib/systemd/network/*.link; do

    [ -f "$MAC_LINK_FILE" ] || continue

    case "$MAC_LINK_FILE" in
        "$MNT_TGT_ROOT"/usr/lib/*)
            [ -e "$MNT_TGT_ROOT/etc/systemd/network/${MAC_LINK_FILE##*/}" ] && continue
            ;;
    esac

    MAC_POLICY=$(grep -E '^[[:space:]]*MACAddressPolicy=' "$MAC_LINK_FILE" | tail -1 | cut -d'=' -f2 | xargs)

    [ -n "$MAC_POLICY" ] || continue

    log_debug "MACAddressPolicy=$MAC_POLICY in ${MAC_LINK_FILE#"$MNT_TGT_ROOT"}"

    [ "${MAC_LINK_FILE##*/}" = "99-default.link" ] && MAC_DEFAULT_POLICY="$MAC_POLICY"

done

if [ "$MAC_DEFAULT_POLICY" != "persistent" ]; then
    log_warn "99-default.link of the target has no MACAddressPolicy=persistent: a device without a MAC address from the firmware may get a random one at every boot."
fi

# ------------------------------------------------------------------------------
# SSH HOST KEYS RESET
# The host keys identify the machine to SSH clients, so devices installed from the same pendrive
# must not share them. ssh-keygen -A creates only the keys that are MISSING, so the old ones
# are moved out of the target first. They are put back if the generation fails, because a
# target without host keys would not accept SSH connections at all.
# The backup lives in WORK_DIR, which is removed when the partitions are unmounted, so it only
# covers this block. If a restore fails, the originals are still on the installation media.
# User keys (authorized_keys, id_*) are not touched: they belong to the users, not to the machine.
# ------------------------------------------------------------------------------
SSH_KEYS_BACKUP="$WORK_DIR/ssh_old"
SSH_RESET_STATUS="skipped"

if [ -x "$MNT_TGT_ROOT/usr/sbin/sshd" ]; then

    if command -v ssh-keygen &>/dev/null; then

        log "Regenerating SSH host keys for the target..."
        mkdir -p "$SSH_KEYS_BACKUP"

        # Back up the old keys (having none is not an error)
        BACKUP_OK=1

        if compgen -G "$MNT_TGT_ROOT/etc/ssh/ssh_host_*" > /dev/null; then
            mv "$MNT_TGT_ROOT"/etc/ssh/ssh_host_* "$SSH_KEYS_BACKUP/" >> "$TEMP_LOG" 2>&1 || BACKUP_OK=0
        fi

        if [ "$BACKUP_OK" -eq 0 ]; then

            log_warn "Backup of the original SSH host keys failed; leaving them untouched."
            SSH_RESET_STATUS="kept"

            # Give back whatever was moved before the failure
            if ! compgen -G "$SSH_KEYS_BACKUP/ssh_host_*" > /dev/null \
               || mv "$SSH_KEYS_BACKUP"/ssh_host_* "$MNT_TGT_ROOT/etc/ssh/" >> "$TEMP_LOG" 2>&1; then
                rmdir "$SSH_KEYS_BACKUP"
            else
                log_warn "Could not give back all the original SSH host keys: the target may have only some of them, or none. The copies in $SSH_KEYS_BACKUP are removed when the partitions are unmounted; the originals are still on the installation media."
            fi

        elif ssh-keygen -A -f "$MNT_TGT_ROOT" >> "$TEMP_LOG" 2>&1 \
             && compgen -G "$MNT_TGT_ROOT/etc/ssh/ssh_host_*_key" > /dev/null; then

            log "SSH host keys regenerated."
            SSH_RESET_STATUS="regenerated"
            rm -rf "$SSH_KEYS_BACKUP"

            for KEY_PUB in "$MNT_TGT_ROOT"/etc/ssh/ssh_host_*_key.pub; do
                log_debug "  $(ssh-keygen -l -f "$KEY_PUB" 2>/dev/null)"
            done

        else

            log_warn "SSH host key generation failed; restoring the original keys."
            SSH_RESET_STATUS="kept"
            rm -f "$MNT_TGT_ROOT"/etc/ssh/ssh_host_*

            # Only drop the backup when the restore worked (or when there was nothing to restore)
            if ! compgen -G "$SSH_KEYS_BACKUP/ssh_host_*" > /dev/null \
               || mv "$SSH_KEYS_BACKUP"/ssh_host_* "$MNT_TGT_ROOT/etc/ssh/" >> "$TEMP_LOG" 2>&1; then
                rmdir "$SSH_KEYS_BACKUP"
            else
                log_warn "Could not restore the original SSH host keys: the target may have only some of them, or none. The copies in $SSH_KEYS_BACKUP are removed when the partitions are unmounted; the originals are still on the installation media."
            fi

        fi

    else
        log_warn "sshd is installed in the target but ssh-keygen was not found: the SSH host keys of the source were kept."
        SSH_RESET_STATUS="kept"
    fi

else
    log_debug "sshd not found in the target: skipping the SSH host keys reset."
fi

# "kept" only holds if the target really has host keys (a failed restore, or a target that never had any, leaves none)
if [ "$SSH_RESET_STATUS" = "kept" ] && ! compgen -G "$MNT_TGT_ROOT/etc/ssh/ssh_host_*_key" > /dev/null; then
    SSH_RESET_STATUS="failed"
fi

log_header "PHASE 5: FINALIZATION"

dialog_size 7 60

dialog --backtitle "$BACKTITLE" \
       --title "Finishing" \
       --infobox "\nFinalizing installation and cleaning up...\n\nPlease wait." \
       "${DIALOG_SIZE[@]}"

log "Forcing final sync to disk..."
log_debug "Sync started at: $(date '+%H:%M:%S')"

sync

log_debug "Sync completed at: $(date '+%H:%M:%S')"
log_debug "Waiting 5 seconds before unmount..."
sleep 5

log "Unmounting all partitions..."
log_debug "Current mounts before cleanup:"
mount | grep "$WORK_DIR" >> "$TEMP_LOG" 2>&1 || log_debug "No mounts found under $WORK_DIR"

cleanup_mounts

log "Unmount step finished."
log_debug "Verifying unmount - mounts under $WORK_DIR:"
mount | grep "$WORK_DIR" >> "$TEMP_LOG" 2>&1 || log_debug "Confirmed: No mounts under $WORK_DIR"

log_header "INSTALLATION SUMMARY"
log "Profile Used: $SELECTED_PROFILE_NAME"
log "Target Disk: $TARGET_DISK"
log "Target BOOT: $TARGET_BOOT (UUID: $NEW_UUID_BOOT)"
log "Target ROOT: $TARGET_ROOT (UUID: $NEW_UUID_ROOT)"
log "Partition Offset: $OFFSET_START sectors"
log "Asset Injection: $ASSET_INJECTION"
log "Old fstab: $FSTAB_BACKUP_STATUS"
log "SSH Host Keys: $SSH_RESET_STATUS"
log "Machine ID Reset: $MACHINE_ID_RESET_STATUS"
log "MAC Pins: $MAC_RESET_STATUS ($MAC_PINS_REMOVED removed, $MAC_PINS_FAILED failed)"
log "Disk Wipe: $WIPE_RESULT"
log_debug "Installation end time: $(date '+%Y-%m-%d %H:%M:%S')"
log_debug "Log file location: $TEMP_LOG"

# ------------------------------------------------------------------------------
# IDENTITY NOTICE
# What the user must know about the SSH host keys, the machine ID and the fstab, in two formats:
# DIALOG_NOTICE (dialog markup, shown in the final dialog) and PLAIN_NOTICE (printed after
# the exit to the shell, where the commands can be copied).
# ------------------------------------------------------------------------------
DIALOG_NOTICE=""
PLAIN_NOTICE=""

case "$SSH_RESET_STATUS" in

    regenerated)
        DIALOG_NOTICE+="\n\ZbSSH host keys regenerated.\Zn SSH clients that knew an older install of this device will warn that the host key changed. On each client, run:\n  ssh-keygen -R <address>\n"
        PLAIN_NOTICE+=$'SSH host keys regenerated. SSH clients that knew an older install of this device\nwill warn that the host key changed. On each client, run:\n  ssh-keygen -R <address>\n\n'
        ;;

    kept)
        DIALOG_NOTICE+="\n\Z1\ZbWARNING:\Zn the SSH host keys were NOT regenerated: every device installed from this media shares them. After the first boot, on the device, as root:\n  rm /etc/ssh/ssh_host_* && ssh-keygen -A && systemctl restart ssh\n"
        PLAIN_NOTICE+=$'WARNING: the SSH host keys were NOT regenerated: every device installed from this\nmedia shares them. After the first boot, on the device, as root:\n  rm /etc/ssh/ssh_host_* && ssh-keygen -A && systemctl restart ssh\n\n'
        ;;

    failed)
        DIALOG_NOTICE+="\n\Z1\ZbWARNING:\Zn the SSH host keys could not be set up and the device may have NONE: SSH will not start. After the first boot, on the device, as root:\n  ssh-keygen -A && systemctl restart ssh\n"
        PLAIN_NOTICE+=$'WARNING: the SSH host keys could not be set up and the device may have NONE: SSH\nwill not start. After the first boot, on the device, as root:\n  ssh-keygen -A && systemctl restart ssh\n\n'
        ;;

esac

if [ "$MACHINE_ID_RESET_STATUS" = "ok" ]; then

    DIALOG_NOTICE+="\nThe machine ID is new (generated at the first boot): the DHCP lease, and so the IP address, may change. If the firmware of the device gives no MAC address, the MAC address changes too: systemd derives it from the machine ID.\n"
    PLAIN_NOTICE+=$'The machine ID is new (generated at the first boot): the DHCP lease, and so the IP\naddress, may change. If the firmware of the device gives no MAC address, the MAC address changes\ntoo: systemd derives it from the machine ID.\n\n'

else

    DIALOG_NOTICE+="\n\Z1\ZbWARNING:\Zn the machine ID was NOT reset: the device keeps the ID of the source and, if its firmware gives no MAC address, the MAC address derived from it. After the first boot, on the device, as root:\n  truncate -s 0 /etc/machine-id && rm -f /var/lib/dbus/machine-id\n  ln -s /etc/machine-id /var/lib/dbus/machine-id && reboot\n"
    PLAIN_NOTICE+=$'WARNING: the machine ID was NOT reset: the device keeps the ID of the source and, if its firmware\ngives no MAC address, the MAC address derived from it.\nAfter the first boot, on the device, as root:\n  truncate -s 0 /etc/machine-id && rm -f /var/lib/dbus/machine-id\n  ln -s /etc/machine-id /var/lib/dbus/machine-id && reboot\n\n'

fi

case "$MAC_RESET_STATUS" in

    removed)
        DIALOG_NOTICE+="\n\ZbMAC address:\Zn Armbian had fixed a MAC address on the installation media. It was removed: the device uses the address of its firmware or, if the firmware gives none, the one systemd derives from the new machine ID. A DHCP reservation made for the old address no longer applies.\n"
        PLAIN_NOTICE+=$'MAC address: Armbian had fixed a MAC address on the installation media. It was removed:\nthe device uses the address of its firmware or, if the firmware gives none, the one systemd\nderives from the new machine ID. A DHCP reservation made for the old address no longer applies.\n\n'
        ;;

    failed)
        DIALOG_NOTICE+="\n\Z1\ZbWARNING:\Zn a MAC address fixed by Armbian could not be removed: the device may share its MAC address with other devices installed from this media. The log says which files. After the first boot, on the device, as root:\n  rm -f /etc/netplan/20-eth-fixed-mac.yaml\n  sed -i '/^cloned-mac-address=/d' /etc/NetworkManager/system-connections/*\n  sed -i '/^ethaddr=/d;/^eth1addr=/d' /boot/armbianEnv.txt\n"
        PLAIN_NOTICE+=$'WARNING: a MAC address fixed by Armbian could not be removed: the device may share its MAC\naddress with other devices installed from this media. The log says which files. After the first\nboot, on the device, as root:\n  rm -f /etc/netplan/20-eth-fixed-mac.yaml\n  sed -i \'/^cloned-mac-address=/d\' /etc/NetworkManager/system-connections/*\n  sed -i \'/^ethaddr=/d;/^eth1addr=/d\' /boot/armbianEnv.txt\n\n'
        ;;

esac

# fstab: the new one mounts only /, /boot and /tmp (see FSTAB CONFIGURATION)
case "$FSTAB_BACKUP_STATUS" in

    kept)

        DIALOG_NOTICE+="\n\ZbOther mounts:\Zn the new fstab only mounts /, /boot and /tmp. If the old one had data disks, network shares or swap files, they were not carried over. The old fstab is /etc/fstab.old on $TARGET_DISK.\n"
        PLAIN_NOTICE+=$'The new fstab only mounts /, /boot and /tmp. If the fstab of the installation media had\nother mounts (data disks, network shares, swap files), they were not carried over. The old\nfstab is /etc/fstab.old on the disk that received the installation ('"$TARGET_DISK"$'). To bring\nan entry back, copy it from /etc/fstab.old to /etc/fstab.\n\n'
        ;;

    failed)

        DIALOG_NOTICE+="\n\Z1\ZbWARNING:\Zn the old fstab could not be saved, and the new one only mounts /, /boot and /tmp. Any other mount of the installation media (data disks, network shares, swap files) must be added again.\n"
        PLAIN_NOTICE+=$'WARNING: the old fstab could not be saved, and the new one only mounts /, /boot and /tmp.\nAny other mount of the installation media (data disks, network shares, swap files) must be\nadded again to /etc/fstab.\n\n'
        ;;

esac

if [ "$WIPE_RESULT" = "partial" ]; then

    DIALOG_NOTICE+="\n\Z1\ZbPartial wipe:\Zn the old data outside the start and the end of the disk was NOT erased.\n"
    PLAIN_NOTICE+=$'Partial wipe: the old data outside the start and the end of the disk was NOT erased.\n\n'

fi

dialog_size 32 75

dialog --colors \
       --backtitle "$BACKTITLE" \
       --title "Installation Complete" \
       --yes-label "Power Off" \
       --no-label "Exit to Shell" \
       --yesno "\n\Z2\ZbARMBIAN INSTALLATION COMPLETED SUCCESSFULLY!\Zn\n\nThe system has been installed to $TARGET_DISK.\nYou can now safely remove the installation media.\n$DIALOG_NOTICE\nWould you like to power off the device now?" \
       "${DIALOG_SIZE[@]}"

EXIT_CODE=$?
log_debug "Final dialog exit code: $EXIT_CODE"

clear

if [ $EXIT_CODE -eq 0 ]; then

    log "User opted to power off the system."

    log "Installation complete. Powering off."

    echo "System is going down for power off now!"

    echo "Remove the installation media."
    
    sleep 2
    
    POWEROFF_REQUESTED=1

else

    log "User opted to exit to shell."

    log "Installation complete. Exiting to shell."

    EXIT_NOTE=$'Exiting to shell.\nRemember to reboot or poweroff manually before removing the media.'

    if [ -n "$PLAIN_NOTICE" ]; then
        EXIT_NOTE+=$'\n\n'"${PLAIN_NOTICE%$'\n\n'}"
    fi

fi

# The installation finished: the exit status must not depend on the last command of the block above
exit 0