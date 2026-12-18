#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later

# ==============================================================================
# ARMBIAN-INSTALL-AMLOGIC — DEVICE INSTALLER
# Injects armbian-install-amlogic directly into a block device (SD card, USB
# drive, etc.) that already has Armbian flashed onto it, without needing to
# boot the target device or point to a raw .img file.
# Usage: sudo ./install-to-device.sh [block-device]
# @uthor: Pedro Rigolin
# ==============================================================================

# Keep in sync with VERSION at the repository root (enforced by CI)
VERSION="2.0.0"

# ------------------------------------------------------------------------------
# ARGUMENT CHECK (VERSION / HELP / ARGC)
# Handled before the root check so --version and --help work without sudo.
# ------------------------------------------------------------------------------
case "${1:-}" in
    -v|-V|--version)
        if [ "$#" -gt 1 ]; then
            echo "Usage: $0 [-h | --help | -v | --version] [block-device]" >&2
            exit 1
        fi
        echo "install-to-device.sh (armbian-install-amlogic) $VERSION"
        exit 0
        ;;
    -h|--help)
        if [ "$#" -gt 1 ]; then
            echo "Usage: $0 [-h | --help | -v | --version] [block-device]" >&2
            exit 1
        fi
        echo "install-to-device.sh (armbian-install-amlogic) $VERSION"
        echo ""
        echo "Usage: sudo $0 [block-device]"
        echo "       $0 [-h | --help | -v | --version]"
        echo ""
        echo "Options:"
        echo "  -h, --help       Show this help message and exit"
        echo "  -v, --version    Show version and exit"
        echo ""
        echo "Example: sudo $0"
        echo "         sudo $0 /dev/sdb"
        echo "         sudo $0 /dev/mmcblk0"
        exit 0
        ;;
    -*)
        echo "ERROR: Unknown option: $1" >&2
        echo "Usage: sudo $0 [block-device]" >&2
        echo "       $0 [-h | --help | -v | --version]" >&2
        exit 1
        ;;
esac

if [ "$#" -gt 1 ]; then
    echo "Usage: sudo $0 [block-device]" >&2
    echo "" >&2
    echo "Example: sudo $0 /dev/sdb" >&2
    exit 1
fi

ARG_DEVICE="${1:-}"

# ------------------------------------------------------------------------------
# ROOT PRIVILEGE CHECK
# ------------------------------------------------------------------------------
if [ "$EUID" -ne 0 ]; then
    echo "Please run as root!"
    exit 1
fi

# ------------------------------------------------------------------------------
# SOURCE DIRECTORY
# ------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_SCRIPT="${SCRIPT_DIR}/armbian-install-amlogic.sh"
SRC_PROFILES_DIR="${SCRIPT_DIR}/armbian-install-amlogic/profiles"
SRC_ASSETS_DIR="${SCRIPT_DIR}/armbian-install-amlogic/assets"
SRC_EXTRAS_DIR="${SCRIPT_DIR}/extras"
SRC_WARNING="${SRC_EXTRAS_DIR}/installer-warning"
SRC_MOTD="${SRC_EXTRAS_DIR}/motd-notice"
SRC_DESKTOP="${SRC_EXTRAS_DIR}/armbian-install-amlogic.desktop"
SRC_ICON="${SRC_EXTRAS_DIR}/armbian-install-amlogic.svg"

# ------------------------------------------------------------------------------
# DESTINATION PATHS (inside the target device rootfs)
# ------------------------------------------------------------------------------
DEST_BIN="/usr/bin/armbian-install-amlogic"
DEST_BASE="/etc/armbian-install-amlogic"
DEST_PROFILES_DIR="${DEST_BASE}/profiles"
DEST_ASSETS_DIR="${DEST_BASE}/assets"

# The warning goes to /usr/local/bin, which comes before /usr/bin and /usr/sbin in the PATH: the
# installer of Armbian is not touched. Each file carries a marker, so that only files installed by
# this script are ever replaced
DEST_WARNING_DIR="/usr/local/bin"
DEST_MOTD="/etc/update-motd.d/36-armbian-install-amlogic"
WARNING_MARKER="armbian-install-amlogic-wrapper"
MOTD_MARKER="armbian-install-amlogic-motd"

# Desktop entry and icon go to the standard Freedesktop paths so the shortcut is picked up
# automatically by any desktop environment (XFCE, GNOME, KDE, Cinnamon)
DEST_DESKTOP="/usr/share/applications/armbian-install-amlogic.desktop"
DEST_ICON="/usr/share/icons/hicolor/scalable/apps/armbian-install-amlogic.svg"

# ------------------------------------------------------------------------------
# LOGGING
# ------------------------------------------------------------------------------
TEMP_LOG="/tmp/armbian-install-amlogic-device-installer.log"
BACKTITLE="ARMBIAN-INSTALL-AMLOGIC v${VERSION} — Device Installer — by Pedro Rigolin"

echo "" > "$TEMP_LOG"

log() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO]  $1" >> "$TEMP_LOG"
}

log_debug() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [DEBUG] $1" >> "$TEMP_LOG"
}

log_error() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] $1" >> "$TEMP_LOG"
}

log_warn() {
    echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [WARN]  $1" >> "$TEMP_LOG"
}

log_header() {
    echo -e "\n================================================================================" >> "$TEMP_LOG"
    echo -e "   $1" >> "$TEMP_LOG"
    echo -e "================================================================================\n" >> "$TEMP_LOG"
}

log_header "New Device Installer Session: $(date '+%d/%m/%Y %H:%M:%S')"
log "Injector version: v$VERSION"
log "Script directory: $SCRIPT_DIR"
[ -n "$ARG_DEVICE" ] && log "Device argument: $ARG_DEVICE"

# ------------------------------------------------------------------------------
# TERMINAL AND DIALOG SIZE
# The same functions of armbian-install-amlogic: every dialog is sized from the terminal it runs in
# ------------------------------------------------------------------------------

# Dialog sizing (see dialog_size). The margin leaves room for the backtitle, the shadow of the dialog
# box and some padding: measured with dialog, 6 rows and 8 columns leave at least one free line above
# and below the dialog box and three free columns at its left. The minimum keeps the result usable on
# a tiny terminal.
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

# ------------------------------------------------------------------------------
# HELPER FUNCTIONS
# ------------------------------------------------------------------------------

# Value of KEY in a profile (.conf), with or without quotes. Only the first line that is not a
# comment counts
profile_value() {

    local line
    local value

    line=$(grep -m1 -E "^[[:space:]]*$1=" "$2") || return 0

    value="${line#*=}"

    case "$value" in
        \"*)
            value="${value#\"}"
            value="${value%%\"*}"
            ;;
        \'*)
            value="${value#\'}"
            value="${value%%\'*}"
            ;;
        *)
            value="${value%%[[:space:]#]*}"
            ;;
    esac

    echo "$value"

}

# Verifies a board asset file (.img or .img.gz) against an optional expected SHA-256 of the
# decompressed stream. Sets ASSET_VERIFY_REASON and returns 1 on failure; returns 0 on success.
# Arguments: $1 - asset file path; $2 - expected SHA-256 (empty if not set in the profile);
#            $3 - profile name (for log messages).
ASSET_VERIFY_REASON=""

verify_asset_file() {

    local file="$1"
    local expected_sha="$2"
    local board_name="$3"
    local sha_out=""
    local actual_sha=""

    ASSET_VERIFY_REASON=""

    if [ ! -f "$file" ]; then
        log_error "Profile '$board_name': asset file not found: $file"
        ASSET_VERIFY_REASON="asset file not found ($file)"
        return 1
    fi

    if [ ! -s "$file" ]; then
        log_error "Profile '$board_name': asset file is empty: $file"
        ASSET_VERIFY_REASON="asset file is empty ($file)"
        return 1
    fi

    if [ -z "$expected_sha" ]; then

        log_warn "Profile '$board_name': ASSET_SHA256 is not set, skipping SHA-256 check ($file)."

        if [[ "$file" == *.gz ]]; then

            if ! "$GZ" -t "$file" 2>>"$TEMP_LOG"; then
                log_error "Profile '$board_name': compressed asset failed gzip integrity check: $file"
                ASSET_VERIFY_REASON="compressed asset failed the gzip integrity check ($file)"
                return 1
            fi

            log_debug "Profile '$board_name': gzip integrity OK ($file)"

        fi

        return 0

    fi

    expected_sha="${expected_sha,,}"

    if ! [[ "$expected_sha" =~ ^[0-9a-f]{64}$ ]]; then
        log_error "Profile '$board_name': invalid ASSET_SHA256 '$2' (must be 64 hex chars)."
        ASSET_VERIFY_REASON="ASSET_SHA256 in the profile is not a 64-character hex SHA-256 ('$2')"
        return 1
    fi

    if [[ "$file" == *.gz ]]; then

        if ! sha_out=$(set -o pipefail; "$GZ" -dc "$file" 2>>"$TEMP_LOG" | sha256sum 2>>"$TEMP_LOG"); then
            log_error "Profile '$board_name': failed to decompress or hash compressed asset: $file"
            ASSET_VERIFY_REASON="compressed asset failed decompression or SHA-256 calculation ($file)"
            return 1
        fi

    else

        if ! sha_out=$(sha256sum "$file" 2>>"$TEMP_LOG"); then
            log_error "Profile '$board_name': failed to compute SHA-256 of asset: $file"
            ASSET_VERIFY_REASON="could not read asset for SHA-256 calculation ($file)"
            return 1
        fi

    fi

    actual_sha="${sha_out%% *}"
    actual_sha="${actual_sha,,}"

    log_debug "Profile '$board_name' ($file): expected SHA-256 $expected_sha | actual $actual_sha"

    if [ "$actual_sha" != "$expected_sha" ]; then
        log_error "Profile '$board_name': SHA-256 mismatch on $file (expected $expected_sha, got $actual_sha)."
        ASSET_VERIFY_REASON="SHA-256 mismatch on $(basename "$file") (expected ${expected_sha:0:12}..., got ${actual_sha:0:12}...)"
        return 1
    fi

    log "Profile '$board_name': asset SHA-256 verified ($file)."
    return 0

}

# Installs the extras (extras/ at the repository root): the warning for the installer of Armbian,
# the login notice, and the desktop shortcut with its icon.
# ROOT is the base of the system that receives them: empty for the running system, or the mount point
# of a target rootfs. A warning is installed only for the installers that exist in the target
# (armbian-install and nand-sata-install), and a file with the same name that was not installed by
# this script is left untouched. Sets EXTRAS_REPORT (one line for each file, for the final dialog)
# and counts the failures in INSTALL_ERRORS.
install_extras() {

    local root="$1"
    local name
    local dir
    local found
    local dest

    EXTRAS_REPORT=""

    for name in armbian-install nand-sata-install; do

        found=0

        for dir in /usr/bin /usr/sbin /bin /sbin; do

            if [ -e "${root}${dir}/${name}" ] || [ -L "${root}${dir}/${name}" ]; then
                found=1
                break
            fi

        done

        if [ "$found" -eq 0 ]; then
            log "No $name in the target: its warning was not installed."
            continue
        fi

        dest="${root}${DEST_WARNING_DIR}/${name}"

        if { [ -e "$dest" ] || [ -L "$dest" ]; } && { [ -L "$dest" ] || ! grep -q "$WARNING_MARKER" "$dest"; }; then
            log_warn "${DEST_WARNING_DIR}/${name} already exists and was not installed by this script: left untouched."
            EXTRAS_REPORT+="\n  • ${name}: NOT installed (another ${DEST_WARNING_DIR}/${name} exists)"
            continue
        fi

        mkdir -p "${root}${DEST_WARNING_DIR}" 2>>"$TEMP_LOG"

        if cp "$SRC_WARNING" "$dest" 2>>"$TEMP_LOG" && chmod 755 "$dest" 2>>"$TEMP_LOG"; then
            log "Warning installed: ${DEST_WARNING_DIR}/${name}"
            EXTRAS_REPORT+="\n  • ${name}: warning installed"
        else
            log_error "Failed to install the warning ${DEST_WARNING_DIR}/${name}"
            ((INSTALL_ERRORS++))
        fi

    done

    dest="${root}${DEST_MOTD}"

    if [ ! -d "${root}${DEST_MOTD%/*}" ]; then

        log "No ${DEST_MOTD%/*} in the target: the login notice was not installed."

    elif { [ -e "$dest" ] || [ -L "$dest" ]; } && { [ -L "$dest" ] || ! grep -q "$MOTD_MARKER" "$dest"; }; then

        log_warn "${DEST_MOTD} already exists and was not installed by this script: left untouched."
        EXTRAS_REPORT+="\n  • login notice: NOT installed (another ${DEST_MOTD##*/} exists)"

    elif cp "$SRC_MOTD" "$dest" 2>>"$TEMP_LOG" && chmod 755 "$dest" 2>>"$TEMP_LOG"; then

        log "Login notice installed: ${DEST_MOTD}"
        EXTRAS_REPORT+="\n  • login notice installed"

    else

        log_error "Failed to install the login notice ${DEST_MOTD}"
        ((INSTALL_ERRORS++))

    fi

    # Desktop icon (.svg)
    dest="${root}${DEST_ICON}"
    mkdir -p "${root}${DEST_ICON%/*}" 2>>"$TEMP_LOG"

    if cp "$SRC_ICON" "$dest" 2>>"$TEMP_LOG" && chmod 644 "$dest" 2>>"$TEMP_LOG"; then
        log "Desktop icon installed: ${DEST_ICON}"
        EXTRAS_REPORT+="\n  • desktop icon installed"
    else
        log_error "Failed to install the desktop icon ${DEST_ICON}"
        ((INSTALL_ERRORS++))
    fi

    # Desktop entry (.desktop)
    dest="${root}${DEST_DESKTOP}"
    mkdir -p "${root}${DEST_DESKTOP%/*}" 2>>"$TEMP_LOG"

    if cp "$SRC_DESKTOP" "$dest" 2>>"$TEMP_LOG" && chmod 644 "$dest" 2>>"$TEMP_LOG"; then
        log "Desktop entry installed: ${DEST_DESKTOP}"
        EXTRAS_REPORT+="\n  • desktop shortcut installed"
    else
        log_error "Failed to install the desktop entry ${DEST_DESKTOP}"
        ((INSTALL_ERRORS++))
    fi

    # Update desktop/icon caches only when installing into the running system
    if [ -z "$root" ]; then
        if command -v gtk-update-icon-cache &>/dev/null && [ -f "/usr/share/icons/hicolor/index.theme" ]; then
            gtk-update-icon-cache -f -t /usr/share/icons/hicolor >>"$TEMP_LOG" 2>&1 \
                && log "Icon cache updated." \
                || log_warn "gtk-update-icon-cache failed (non-fatal)."
        fi

        if command -v update-desktop-database &>/dev/null; then
            update-desktop-database /usr/share/applications >>"$TEMP_LOG" 2>&1 \
                && log "Desktop database updated." \
                || log_warn "update-desktop-database failed (non-fatal)."
        fi
    fi

    if [ -z "$EXTRAS_REPORT" ]; then
        EXTRAS_REPORT="\n  • nothing: the target has none of the installers or update-motd.d"
    fi

}

# ------------------------------------------------------------------------------
# WORK DIRECTORY & CLEANUP
# ------------------------------------------------------------------------------
WORK_DIR="/mnt/armbian-device-installer-$$"
MNT_ROOTFS="${WORK_DIR}/rootfs"

cleanup() {

    # Only unmount our own mount point; never touch any other mount point of the device
    if mountpoint -q "$MNT_ROOTFS" 2>/dev/null; then
        umount "$MNT_ROOTFS" 2>/dev/null
        if mountpoint -q "$MNT_ROOTFS" 2>/dev/null; then
            umount -l "$MNT_ROOTFS" 2>/dev/null
        fi
    fi

    # The work directory is removed only if nothing is mounted on it: rm -rf must never reach the device
    if mountpoint -q "$MNT_ROOTFS" 2>/dev/null; then
        log_error "$MNT_ROOTFS is still mounted: $WORK_DIR was not removed."
    elif [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR" 2>/dev/null
    fi

}

on_exit() {

    local rc=$?

    # The signals are ignored until the end: a second Ctrl+C during cleanup would leave a mount behind
    trap '' INT TERM HUP
    trap - EXIT

    tput cnorm
    cleanup
    clear
    echo "Installer finished or interrupted."

    exit "$rc"

}

trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# ------------------------------------------------------------------------------
# DEPENDENCY CHECK
# This script runs on the host system, which may not be Debian/Ubuntu based.
# Dependencies are checked by binary availability only — no auto-install.
# ------------------------------------------------------------------------------
MISSING_BINS=()

for bin in awk blkid blockdev clear dialog fdisk find findmnt lsblk mount mountpoint readlink sed sha256sum stat sync tput tr umount; do
    command -v "$bin" &>/dev/null || MISSING_BINS+=("$bin")
done

# pigz is faster and gzip is available almost everywhere: the same choice of armbian-install-amlogic
if command -v pigz &>/dev/null; then
    GZ="pigz"
elif command -v gzip &>/dev/null; then
    GZ="gzip"
else
    MISSING_BINS+=("pigz or gzip")
fi

if [ ${#MISSING_BINS[@]} -ne 0 ]; then
    echo "ERROR: The following required tools are missing on this system:"
    for bin in "${MISSING_BINS[@]}"; do
        echo "  - $bin"
    done
    echo ""
    echo "Please install them using your distribution's package manager and try again."
    exit 1
fi

log "Compression tool: $GZ"

# ------------------------------------------------------------------------------
# PRE-FLIGHT VALIDATION
# ------------------------------------------------------------------------------
log "Running pre-flight validation..."

if [ ! -f "$SRC_SCRIPT" ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nInstaller script not found:\n  $SRC_SCRIPT\n\nEnsure you are running this from the repository root." "${DIALOG_SIZE[@]}"
    log_error "Main script not found: $SRC_SCRIPT"
    exit 1
fi

SRC_SCRIPT_VERSION=$(profile_value "VERSION" "$SRC_SCRIPT")
log "Main script version ($SRC_SCRIPT): ${SRC_SCRIPT_VERSION:+v$SRC_SCRIPT_VERSION}${SRC_SCRIPT_VERSION:-(unknown)}"

if [ ! -d "$SRC_PROFILES_DIR" ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nProfiles directory not found:\n  $SRC_PROFILES_DIR\n\nEnsure the repository structure is intact." "${DIALOG_SIZE[@]}"
    log_error "Profiles directory not found: $SRC_PROFILES_DIR"
    exit 1
fi

if [ ! -d "$SRC_ASSETS_DIR" ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nAssets directory not found:\n  $SRC_ASSETS_DIR\n\nEnsure the repository structure is intact." "${DIALOG_SIZE[@]}"
    log_error "Assets directory not found: $SRC_ASSETS_DIR"
    exit 1
fi

if [ ! -f "$SRC_WARNING" ] || [ ! -f "$SRC_MOTD" ] || [ ! -f "$SRC_DESKTOP" ] || [ ! -f "$SRC_ICON" ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nExtras not found in:\n  $SRC_EXTRAS_DIR\n\nEnsure the repository structure is intact." "${DIALOG_SIZE[@]}"
    log_error "Extras not found: $SRC_WARNING / $SRC_MOTD / $SRC_DESKTOP / $SRC_ICON"
    exit 1
fi

# ------------------------------------------------------------------------------
# BLOCK DEVICE DISCOVERY & SAFETY HELPERS
# Reused from armbian-install-amlogic.sh with multi-layer host protection (LVM,
# LUKS/dm-crypt, mdadm, btrfs subvolumes, system mounts and swap).
# ------------------------------------------------------------------------------
SYSFS="${SYSFS:-/sys}"

human_size() {
    awk -v b="$1" 'BEGIN {
        if (b >= 1e12)     printf "%.1f TB", b / 1e12
        else if (b >= 1e9) printf "%.1f GB", b / 1e9
        else               printf "%.0f MB", b / 1e6
    }'
}

trim() { sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<<"$1"; }

shorten() {
    local s="$1" w="$2" keep h t
    if [ "${#s}" -le "$w" ]; then printf '%s' "$s"; return; fi
    keep=$(( w - 3 )); h=$(( keep / 2 )); t=$(( keep - h ))
    printf '%s...%s' "${s:0:h}" "${s: -t}"
}

is_emmc_chip() {

    local n="$1" d="$SYSFS/block/$1/device" v

    [ -e "$SYSFS/block/${n}boot0" ] && return 0

    compgen -G "$d/mmcblk*rpmb" >/dev/null && return 0

    v=$(cat "$d/pre_eol_info" 2>/dev/null)

    [ -n "$v" ] && [ "$v" != "0x00" ] && return 0

    [ "$(cat "$d/ffu_capable" 2>/dev/null)" = "1" ] && return 0

    return 1

}

disk_kind() {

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

disk_name() {

    local dev="$1" n="${1##*/}" v m

    case "$n" in

        mmcblk*)
            m=$(cat "$SYSFS/block/$n/device/name" 2>/dev/null) ;;
        *)
            v=$(trim "$(lsblk -dno VENDOR "$dev" 2>/dev/null | head -n1)")
            m=$(lsblk -dno MODEL "$dev" 2>/dev/null | head -n1)
            [ "$v" = "ATA" ] && v=""
            m="$v $m" ;;

    esac

    m=$(trim "$(tr -s '[:space:]' ' ' <<<"$m")")

    echo "${m:-Unknown}"

}

partition_prefix() {

    if [[ "$1" =~ [0-9]$ ]]; then
        echo "p"
    fi

}

disk_badges() {

    local n="${1##*/}" eol

    if [[ "$n" == mmcblk* && -r "$SYSFS/block/$n/device/pre_eol_info" ]]; then

        eol=$(cat "$SYSFS/block/$n/device/pre_eol_info" 2>/dev/null)

        case "$eol" in
            0x02) echo "EOL warning" ;;
            0x03) echo "EOL urgent" ;;
        esac

    fi

}

declare -A HOST_SYSTEM_DISKS=()

# Resolves all underlying physical disk names for a mounted source or swap device
# (handles partitions, LVM, LUKS/dm-crypt, mdadm RAID, and btrfs subvolumes).
add_backing_disks() {

    local src="$1"
    local disk_node

    # Strip btrfs/filesystem subvolume suffix if present (e.g. /dev/nvme0n1p2[/@])
    src="${src%%\[*}"

    [[ "$src" == /dev/* ]] || return 0
    [ -b "$src" ] || return 0

    while IFS= read -r disk_node; do
        [ -n "$disk_node" ] || continue
        HOST_SYSTEM_DISKS["${disk_node##*/}"]=1
    done < <(lsblk -snpo NAME,TYPE "$src" 2>/dev/null | awk '$2=="disk"{print $1}')

}

# Mandatory protection for the running host root filesystem
HOST_ROOT_SRC=$(findmnt -n -o SOURCE / 2>/dev/null)
add_backing_disks "$HOST_ROOT_SRC"

if [ "${#HOST_SYSTEM_DISKS[@]}" -eq 0 ]; then
    log_error "Could not determine the backing disk(s) of the running root filesystem (findmnt returned: '$HOST_ROOT_SRC')."
    dialog_size 13 65
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nCould not determine which disk holds the running system (root: '${HOST_ROOT_SRC}').\n\nThe installer cannot continue, to avoid modifying the running host disk.\n\nCheck the log for details:\n  $TEMP_LOG" \
        "${DIALOG_SIZE[@]}"
    exit 1
fi

# Also exclude disks backing core host filesystems and active swap devices
for sys_mnt in /boot /boot/efi /home /usr /var; do
    sys_src=$(findmnt -n -o SOURCE "$sys_mnt" 2>/dev/null)
    [ -n "$sys_src" ] && add_backing_disks "$sys_src"
done

if command -v swapon &>/dev/null; then
    while IFS= read -r swap_src; do
        [ -n "$swap_src" ] && add_backing_disks "$swap_src"
    done < <(swapon --noheadings --raw --output=NAME 2>/dev/null)
fi

log "Protected host system disks: ${!HOST_SYSTEM_DISKS[*]}"

disk_skip_reason() {

    local dev="$1" size="$2" n="${1##*/}"

    case "$n" in
        loop*|ram*|zram*|nbd*|sr*|md*|dm-*) echo "virtual device"; return ;;
        mmcblk*boot[0-9]|mmcblk*rpmb)        echo "eMMC hardware partition"; return ;;
    esac

    if ! [[ "$n" =~ ^(mmcblk[0-9]+|sd[a-z]+|nvme[0-9]+n[0-9]+)$ ]]; then
        echo "unsupported device type"; return
    fi

    if [ -n "${HOST_SYSTEM_DISKS[$n]:-}" ]; then
        echo "host system disk"; return
    fi

    if [ "$size" -eq 0 ]; then
        echo "no media (size 0)"; return
    fi

    if [ "$(blockdev --getro "$dev" 2>/dev/null)" = "1" ]; then
        echo "read-only"; return
    fi

}

build_disk_menu() {

    DISK_MENU=()
    DISK_SKIPPED=()

    local menu_w name_w dev size reason kind name badges text line

    menu_w="${DISK_MENU_WIDTH:-$(( $(tput cols 2>/dev/null || echo 80) - 4 ))}"

    [ "$menu_w" -gt 100 ] && menu_w=100

    DISK_MENU_W="$menu_w"

    name_w=$(( menu_w - 53 ))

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

select_target_disk() {

    build_disk_menu

    if [ "${#DISK_MENU[@]}" -eq 0 ]; then

        local skipped="  (none)"

        [ "${#DISK_SKIPPED[@]}" -gt 0 ] && skipped=$(printf '  %s\n' "${DISK_SKIPPED[@]}")

        dialog_size 18 "$DISK_MENU_W"

        dialog --backtitle "$BACKTITLE" --title "No disk available" \
               --no-collapse --cr-wrap \
               --msgbox "\nNo eligible block device was found.\n\nSkipped:\n$skipped" \
               "${DIALOG_SIZE[@]}"

        return 1

    fi

    local count list_h
    count=$(( ${#DISK_MENU[@]} / 2 ))
    list_h=$(( count < 5 ? 5 : (count > 10 ? 10 : count) ))

    dialog_size $((list_h + 10)) "$DISK_MENU_W" "$list_h"

    TARGET_DISK=$(dialog --backtitle "$BACKTITLE" --title "Select Target Device" \
        --no-collapse --cancel-label "Exit" \
        --menu "\nSelect the target block device already flashed with Armbian.\nOnly its ext4 rootfs partition will be mounted to inject the installer.\n( ! = warning )" \
        "${DIALOG_SIZE[@]}" \
        "${DISK_MENU[@]}" \
        2>&1 >/dev/tty) || return 1
    [ -n "$TARGET_DISK" ]

}

# ------------------------------------------------------------------------------
# TARGET DEVICE SELECTION
# ------------------------------------------------------------------------------
TARGET_DISK=""

if [ -n "$ARG_DEVICE" ]; then

    RESOLVED_DEV=$(readlink -f "$ARG_DEVICE" 2>/dev/null)
    [ -n "$RESOLVED_DEV" ] || RESOLVED_DEV="$ARG_DEVICE"

    if [ ! -b "$RESOLVED_DEV" ]; then
        dialog_size 10 60
        dialog --backtitle "$BACKTITLE" \
            --title "Error" \
            --ok-label "OK" \
            --msgbox "\nBlock device not found:\n  $ARG_DEVICE" "${DIALOG_SIZE[@]}"
        log_error "Block device not found: $ARG_DEVICE"
        exit 1
    fi

    DEV_TYPE=$(lsblk -dnpo TYPE "$RESOLVED_DEV" 2>/dev/null | head -n1)
    if [ "$DEV_TYPE" != "disk" ]; then
        dialog_size 12 65
        dialog --backtitle "$BACKTITLE" \
            --title "Error" \
            --ok-label "OK" \
            --msgbox "\nInvalid target device:\n  $ARG_DEVICE\n\nPlease pass the whole disk device (e.g. /dev/sdb or /dev/mmcblk0), not a partition or non-disk device (detected type: ${DEV_TYPE:-unknown})." "${DIALOG_SIZE[@]}"
        log_error "Target '$ARG_DEVICE' ($RESOLVED_DEV) has TYPE='${DEV_TYPE:-unknown}', expected 'disk'."
        exit 1
    fi

    DEV_SIZE=$(blockdev --getsize64 "$RESOLVED_DEV" 2>/dev/null)
    : "${DEV_SIZE:=0}"

    SKIP_REASON=$(disk_skip_reason "$RESOLVED_DEV" "$DEV_SIZE")
    if [ -n "$SKIP_REASON" ]; then
        dialog_size 12 65
        dialog --backtitle "$BACKTITLE" \
            --title "Error" \
            --ok-label "OK" \
            --msgbox "\nCannot use target device:\n  $RESOLVED_DEV\n\nReason: ${SKIP_REASON}" "${DIALOG_SIZE[@]}"
        log_error "Target device $RESOLVED_DEV rejected: $SKIP_REASON"
        exit 1
    fi

    TARGET_DISK="$RESOLVED_DEV"

else

    if ! select_target_disk; then
        if [ "${#DISK_MENU[@]}" -eq 0 ]; then
            log "No eligible block device found. Skipped: ${DISK_SKIPPED[*]:-(none)}"
            exit 1
        fi
        log "Device selection cancelled by user."
        exit 0
    fi

fi

TARGET_SIZE_BYTES=$(blockdev --getsize64 "$TARGET_DISK" 2>/dev/null)
: "${TARGET_SIZE_BYTES:=0}"
TARGET_SIZE_STR=$(human_size "$TARGET_SIZE_BYTES")
TARGET_KIND=$(disk_kind "$TARGET_DISK")
TARGET_NAME=$(disk_name "$TARGET_DISK")

log "Selected target device: $TARGET_DISK ($TARGET_SIZE_STR, $TARGET_KIND, $TARGET_NAME)"

# ------------------------------------------------------------------------------
# ROOTFS (EXT4) PARTITION DETECTION
# Searches the partitions of the selected block device and picks the first ext4
# partition, matching install-to-image.sh.
# ------------------------------------------------------------------------------
dialog_size 7 65
dialog --backtitle "$BACKTITLE" \
    --title "Inspecting Device" \
    --infobox "\nScanning partitions on:\n  $TARGET_DISK ($TARGET_SIZE_STR $TARGET_KIND $TARGET_NAME)" "${DIALOG_SIZE[@]}"

log_debug "Partition table of ${TARGET_DISK}:"
fdisk -l "$TARGET_DISK" >> "$TEMP_LOG" 2>&1

ROOTFS_PART=""
PART_CANDIDATES=()

while IFS= read -r part; do
    [ -n "$part" ] && PART_CANDIDATES+=("$part")
done < <(lsblk -lnpo NAME,TYPE "$TARGET_DISK" 2>/dev/null | awk '$2=="part"{print $1}')

if [ "${#PART_CANDIDATES[@]}" -eq 0 ]; then
    PART_PREFIX=$(partition_prefix "$TARGET_DISK")
    for part in "${TARGET_DISK}${PART_PREFIX}"[0-9]*; do
        [ -b "$part" ] && PART_CANDIDATES+=("$part")
    done
fi

for part in "${PART_CANDIDATES[@]}"; do
    [ -b "$part" ] || continue
    fs_type=$(blkid -o value -s TYPE "$part" 2>/dev/null)
    log_debug "Partition $part: TYPE=$fs_type"
    if [ "$fs_type" = "ext4" ]; then
        ROOTFS_PART="$part"
        break
    fi
done

if [ -z "$ROOTFS_PART" ]; then
    dialog_size 12 65
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nCould not identify a rootfs (ext4) partition on:\n  $TARGET_DISK\n\nEnsure the device already has an Armbian system flashed onto it.\n\nCheck the log for details:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "No ext4 partition found on $TARGET_DISK"
    exit 1
fi

log "Rootfs partition identified: $ROOTFS_PART"

# ------------------------------------------------------------------------------
# PROFILE DISCOVERY
# ------------------------------------------------------------------------------
log "Scanning profiles directory: $SRC_PROFILES_DIR"

PROFILE_FILES=()
PROFILE_NAMES=()
PROFILE_ASSETS=()
PROFILE_SHA256=()

while IFS= read -r conf_file; do

    [ -f "$conf_file" ] || continue

    board_name=$(profile_value BOARD_NAME "$conf_file")
    asset_file=$(profile_value ASSET_FILE "$conf_file")
    asset_sha256=$(profile_value ASSET_SHA256 "$conf_file")

    if [ -z "$board_name" ]; then
        board_name=$(basename "$conf_file" .conf)
        log_debug "No BOARD_NAME in $conf_file, using filename: $board_name"
    fi

    asset_basename=""
    if [ -n "$asset_file" ]; then
        asset_basename=$(basename "$asset_file")
    fi

    log_debug "Profile: $conf_file | BOARD_NAME=$board_name | asset=$asset_basename | sha256=${asset_sha256:-(not set)}"

    PROFILE_FILES+=("$conf_file")
    PROFILE_NAMES+=("$board_name")
    PROFILE_ASSETS+=("$asset_basename")
    PROFILE_SHA256+=("$asset_sha256")

done < <(ls "$SRC_PROFILES_DIR"/*.conf 2>/dev/null | sort)

log "Total profiles found: ${#PROFILE_FILES[@]}"

if [ ${#PROFILE_FILES[@]} -eq 0 ]; then
    log_debug "No profiles found, proceeding with generic installation only."
fi

# ------------------------------------------------------------------------------
# PROFILE SELECTION — CHECKLIST
# Generic Installation is always listed first regardless of available profiles.
# ------------------------------------------------------------------------------
CHECKLIST_ITEMS=()

# Generic entry uses reserved tag "Generic"
CHECKLIST_ITEMS+=("Generic" "Generic Installation (no device-specific profiles)" "off")

for i in "${!PROFILE_FILES[@]}"; do
    CHECKLIST_ITEMS+=("$i" "${PROFILE_NAMES[$i]}" "off")
done

dialog_size 20 70 10
SELECTED_INDEXES=$(dialog --clear \
    --backtitle "$BACKTITLE" \
    --title "Select Device Profiles" \
    --ok-label "Next" \
    --cancel-label "Cancel" \
    --checklist "\nSelect the device profiles to inject into the device.\nUse SPACE to select, ENTER to confirm.\n" \
    "${DIALOG_SIZE[@]}" \
    "${CHECKLIST_ITEMS[@]}" \
    2>&1 >/dev/tty)

EXIT_CODE=$?
log_debug "Checklist exit code: $EXIT_CODE | Selected: '$SELECTED_INDEXES'"

if [ $EXIT_CODE -ne 0 ]; then
    log "Injection cancelled by user."
    exit 0
fi

if [ -z "$SELECTED_INDEXES" ]; then
    dialog_size 7 45
    dialog --backtitle "$BACKTITLE" \
        --title "No Selection" \
        --ok-label "OK" \
        --msgbox "\nNo profiles selected. Installation aborted." "${DIALOG_SIZE[@]}"
    log "No profiles selected. Exiting."
    exit 0
fi

read -ra SELECTED_IDX_ARRAY <<< "$SELECTED_INDEXES"
log "Selected profile indexes: ${SELECTED_IDX_ARRAY[*]}"

# Detect if generic installation was selected
INSTALL_GENERIC=false
BOARD_IDX_ARRAY=()
for idx in "${SELECTED_IDX_ARRAY[@]}"; do
    if [ "$idx" = "Generic" ]; then
        INSTALL_GENERIC=true
        log_debug "Generic installation selected."
    else
        BOARD_IDX_ARRAY+=("$idx")
    fi
done

# ------------------------------------------------------------------------------
# FORMAT SELECTION — RADIOLIST PER PROFILE
# Generic installation skips this step entirely.
# For each selected board profile with an asset, ask: compressed or decompressed.
# ------------------------------------------------------------------------------
declare -A BOARD_FORMAT

for idx in "${BOARD_IDX_ARRAY[@]}"; do

    asset="${PROFILE_ASSETS[$idx]}"

    if [ -z "$asset" ]; then
        BOARD_FORMAT[$idx]="none"
        log_debug "Profile $idx has no asset, skipping format selection."
        continue
    fi

    board_name="${PROFILE_NAMES[$idx]}"

    dialog_size 14 65 2
    FORMAT_CHOICE=$(dialog --clear \
        --backtitle "$BACKTITLE" \
        --title "Asset Format — ${board_name}" \
        --ok-label "OK" \
        --cancel-label "Cancel" \
        --radiolist "\nSelect the installation format for the board asset:\n\n  ${asset}\n" \
        "${DIALOG_SIZE[@]}" \
        "gz"  "Compressed   (.img.gz) — recommended, saves disk space" "on" \
        "img" "Decompressed (.img)    — larger, no decompression overhead" "off" \
        2>&1 >/dev/tty)

    EXIT_CODE=$?
    log_debug "Radiolist exit code: $EXIT_CODE | Profile $idx format: '$FORMAT_CHOICE'"

    if [ $EXIT_CODE -ne 0 ]; then
        log "Injection cancelled by user during format selection."
        exit 0
    fi

    BOARD_FORMAT[$idx]="$FORMAT_CHOICE"

done

# ------------------------------------------------------------------------------
# CONFIRMATION SUMMARY
# ------------------------------------------------------------------------------
SUMMARY=""
if [ "$INSTALL_GENERIC" = true ]; then
    SUMMARY+="\n  • Generic Installation (no device-specific profiles)"
fi
for idx in "${BOARD_IDX_ARRAY[@]}"; do
    fmt="${BOARD_FORMAT[$idx]}"
    name="${PROFILE_NAMES[$idx]}"
    case "$fmt" in
        gz)   fmt_label="compressed (.img.gz)" ;;
        img)  fmt_label="decompressed (.img)"  ;;
        none) fmt_label="no asset"             ;;
    esac
    SUMMARY+="\n  • ${name} — ${fmt_label}"
done

# ------------------------------------------------------------------------------
# EXTRAS
# The extras (warning, login notice, desktop shortcut and icon) are the only files put outside the
# folders of this installer, so the user decides. Install is the default button and the recommended
# answer. ESC cancels the whole run: nothing was changed yet.
# ------------------------------------------------------------------------------
dialog_size 22 72
dialog --backtitle "$BACKTITLE" \
    --title "Extras" \
    --colors \
    --yes-label "Install" \
    --no-label "Skip" \
    --yesno "\nInstall the extras? \Z2\ZbRecommended.\Zn\n\nIncludes:\n\n  • a warning before armbian-install / nand-sata-install starts\n  • a login notice (MOTD) with the command of this installer\n  • a desktop menu shortcut and icon (Install System)\n\nFiles: /usr/local/bin/armbian-install, /usr/local/bin/nand-sata-install (if present), /etc/update-motd.d/36-armbian-install-amlogic, ${DEST_DESKTOP} and ${DEST_ICON}.\n" \
    "${DIALOG_SIZE[@]}"

EXTRAS_ANSWER=$?

if [ "$EXTRAS_ANSWER" -eq 0 ]; then
    INSTALL_EXTRAS=1
elif [ "$EXTRAS_ANSWER" -eq 1 ]; then
    INSTALL_EXTRAS=0
else
    log "Injection cancelled by user at the extras question."
    exit 0
fi

log "Install the extras (warning, login notice and desktop shortcut): $INSTALL_EXTRAS"

if [ "$INSTALL_EXTRAS" -eq 1 ]; then
    EXTRAS_SUMMARY="Also: warning for armbian-install/nand-sata-install (if present),\nlogin notice, and desktop shortcut + icon."
else
    EXTRAS_SUMMARY="Extras: skipped (warning, login notice and desktop shortcut)."
fi

dialog_size 22 70
dialog --backtitle "$BACKTITLE" \
    --title "Confirm Injection" \
    --yes-label "Inject" \
    --no-label "Cancel" \
    --yesno "\nThe following profiles will be injected into:\n  ${TARGET_DISK} (${TARGET_SIZE_STR} ${TARGET_KIND} ${TARGET_NAME})\n\nRootfs partition: ${ROOTFS_PART}\n\nProfiles:${SUMMARY}\n\n${EXTRAS_SUMMARY}\n" \
    "${DIALOG_SIZE[@]}"

if [ $? -ne 0 ]; then
    log "Injection cancelled by user at confirmation."
    exit 0
fi

# ------------------------------------------------------------------------------
# SOURCE ASSET VERIFICATION
# Checks every selected board asset (existence, format of ASSET_SHA256, gzip
# stream and decompressed SHA-256) before the device rootfs is mounted.
# ------------------------------------------------------------------------------
if [ ${#BOARD_IDX_ARRAY[@]} -gt 0 ]; then

    log_header "Source Asset Verification"

    dialog_size 5 55
    dialog --backtitle "$BACKTITLE" \
        --title "Verifying" \
        --infobox "\nVerifying selected board assets..." "${DIALOG_SIZE[@]}"

    VERIFY_ERRORS=""

    for idx in "${BOARD_IDX_ARRAY[@]}"; do

        fmt="${BOARD_FORMAT[$idx]}"
        [ "$fmt" = "none" ] && continue

        board_name="${PROFILE_NAMES[$idx]}"
        asset_basename="${PROFILE_ASSETS[$idx]}"
        expected_sha="${PROFILE_SHA256[$idx]}"
        src_img="${SRC_ASSETS_DIR}/${asset_basename}"
        src_gz="${SRC_ASSETS_DIR}/${asset_basename}.gz"
        src_chosen=""

        if [ "$fmt" = "gz" ]; then

            if [ -f "$src_gz" ]; then
                src_chosen="$src_gz"
            elif [ -f "$src_img" ]; then
                src_chosen="$src_img"
            fi

        elif [ "$fmt" = "img" ]; then

            if [ -f "$src_img" ]; then
                src_chosen="$src_img"
            elif [ -f "$src_gz" ]; then
                src_chosen="$src_gz"
            fi

        fi

        if [ -z "$src_chosen" ]; then
            log_error "Profile '$board_name': asset not found (tried $src_gz and $src_img)."
            VERIFY_ERRORS+="\n  • ${board_name}: asset not found (${asset_basename} / ${asset_basename}.gz)"
            continue
        fi

        if ! verify_asset_file "$src_chosen" "$expected_sha" "$board_name"; then
            VERIFY_ERRORS+="\n  • ${board_name}: ${ASSET_VERIFY_REASON}"
        fi

    done

    if [ -n "$VERIFY_ERRORS" ]; then
        dialog_size 16 72
        dialog --backtitle "$BACKTITLE" \
            --title "Error" \
            --ok-label "OK" \
            --msgbox "\nAsset verification failed:\n${VERIFY_ERRORS}\n\nNothing on the device was modified.\nCheck the log for details:\n  $TEMP_LOG" \
            "${DIALOG_SIZE[@]}"
        log_error "Aborted before mounting device due to source asset verification failure."
        exit 1
    fi

fi

# ------------------------------------------------------------------------------
# MOUNT ROOTFS
# Mounts directly to a temporary mount point without disturbing any existing
# mount points on the host (e.g. desktop automount).
# ------------------------------------------------------------------------------
log_header "Injection"

dialog_size 6 55
dialog --backtitle "$BACKTITLE" \
    --title "Injecting" \
    --infobox "\nMounting rootfs partition...\n  $ROOTFS_PART" "${DIALOG_SIZE[@]}"

mkdir -p "$MNT_ROOTFS"

mount -o rw "$ROOTFS_PART" "$MNT_ROOTFS" 2>>"$TEMP_LOG"

if [ $? -ne 0 ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to mount rootfs partition:\n  $ROOTFS_PART\n\nCheck the log:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "Failed to mount $ROOTFS_PART at $MNT_ROOTFS"
    exit 1
fi

MNT_OPTS=$(findmnt -no OPTIONS --mountpoint "$MNT_ROOTFS" 2>/dev/null)
if [[ ",${MNT_OPTS}," == *,ro,* ]]; then
    dialog_size 11 65
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nRootfs partition mounted read-only:\n  $ROOTFS_PART\n\nCannot inject files into a read-only filesystem.\nCheck the log:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "$ROOTFS_PART mounted read-only ($MNT_OPTS) at $MNT_ROOTFS"
    exit 1
fi

log "Rootfs mounted at: $MNT_ROOTFS (options: ${MNT_OPTS:-default})"

# ------------------------------------------------------------------------------
# FREE SPACE CHECK
# A freshly flashed device may not have expanded its rootfs yet, and a .img asset
# takes about 132 MiB. The space needed is summed before anything is written.
# ------------------------------------------------------------------------------
log "Checking the free space of the rootfs..."

# Margin for the profiles, the extras and the metadata of the filesystem, plus the main script
NEEDED_BYTES=$(( 1048576 + $(stat -c %s "$SRC_SCRIPT") ))
SIZE_UNKNOWN=""

for idx in "${BOARD_IDX_ARRAY[@]}"; do

    [ "${BOARD_FORMAT[$idx]}" = "none" ] && continue

    asset_basename="${PROFILE_ASSETS[$idx]}"
    src_img="${SRC_ASSETS_DIR}/${asset_basename}"
    src_gz="${SRC_ASSETS_DIR}/${asset_basename}.gz"
    asset_bytes=0

    if [ "${BOARD_FORMAT[$idx]}" = "gz" ] && [ -f "$src_gz" ]; then

        asset_bytes=$(stat -c %s "$src_gz")

    elif [ -f "$src_img" ]; then

        # Copied as it is or compressed: the compressed file is never larger than this
        asset_bytes=$(stat -c %s "$src_img")

    elif [ -f "$src_gz" ]; then

        # Only the .gz exists and the .img was asked for: the size once decompressed
        asset_bytes=$("$GZ" -l "$src_gz" 2>/dev/null | awk 'NR==2 {print $2}')

        if ! [[ "$asset_bytes" =~ ^[0-9]+$ ]]; then
            asset_bytes=0
            SIZE_UNKNOWN+=" ${asset_basename}"
        fi

    fi

    NEEDED_BYTES=$(( NEEDED_BYTES + asset_bytes ))

done

read -r FS_BLOCK_SIZE FS_FREE_BLOCKS < <(stat -f -c '%S %f' "$MNT_ROOTFS")
FREE_BYTES=$(( FS_BLOCK_SIZE * FS_FREE_BLOCKS ))

log "Space needed: $NEEDED_BYTES bytes | free in the rootfs: $FREE_BYTES bytes"

[ -n "$SIZE_UNKNOWN" ] && log_warn "Could not read the decompressed size of:${SIZE_UNKNOWN}. The check does not count it."

if [ "$NEEDED_BYTES" -gt "$FREE_BYTES" ]; then
    dialog_size 12 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nNot enough free space in the rootfs of the device.\n\n  Needed:    $(( (NEEDED_BYTES + 1048575) / 1048576 )) MiB\n  Available: $(( FREE_BYTES / 1048576 )) MiB\n\nThe compressed format (.img.gz) takes less space." "${DIALOG_SIZE[@]}"
    log_error "Not enough free space on device: needed $NEEDED_BYTES bytes, free $FREE_BYTES bytes."
    exit 1
fi

MNT_DEST_BIN="${MNT_ROOTFS}${DEST_BIN}"
MNT_DEST_PROFILES="${MNT_ROOTFS}${DEST_PROFILES_DIR}"
MNT_DEST_ASSETS="${MNT_ROOTFS}${DEST_ASSETS_DIR}"

log "Creating destination directories inside device rootfs..."
mkdir -p "$MNT_DEST_PROFILES" "$MNT_DEST_ASSETS"
mkdir -p "$(dirname "$MNT_DEST_BIN")"

if [ -f "$MNT_DEST_BIN" ]; then
    OLD_DEST_VERSION=$(profile_value "VERSION" "$MNT_DEST_BIN")
    log "Existing installed script ($MNT_DEST_BIN): ${OLD_DEST_VERSION:+v$OLD_DEST_VERSION}${OLD_DEST_VERSION:-(pre-2.0.0 / unversioned)}"
fi

log "Injecting main script (${SRC_SCRIPT_VERSION:+v$SRC_SCRIPT_VERSION}${SRC_SCRIPT_VERSION:-unversioned}): $SRC_SCRIPT -> $MNT_DEST_BIN"
cp "$SRC_SCRIPT" "$MNT_DEST_BIN" && chmod +x "$MNT_DEST_BIN"
if [ $? -ne 0 ]; then
    dialog_size 8 55
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to inject main script into device." "${DIALOG_SIZE[@]}"
    log_error "Failed to copy main script to $MNT_DEST_BIN"
    exit 1
fi

INSTALL_ERRORS=0

# Generic installation: directories already created above, nothing else to do.
if [ "$INSTALL_GENERIC" = true ] && [ ${#BOARD_IDX_ARRAY[@]} -eq 0 ]; then
    log "Generic installation selected with no board profiles — skipping asset loop."
fi

for idx in "${BOARD_IDX_ARRAY[@]}"; do

    conf_file="${PROFILE_FILES[$idx]}"
    conf_basename=$(basename "$conf_file")
    asset_basename="${PROFILE_ASSETS[$idx]}"
    expected_sha="${PROFILE_SHA256[$idx]}"
    fmt="${BOARD_FORMAT[$idx]}"
    board_name="${PROFILE_NAMES[$idx]}"
    dest_conf="${MNT_DEST_PROFILES}/${conf_basename}"
    dest_asset=""

    dialog_size 5 55
    dialog --backtitle "$BACKTITLE" \
        --title "Injecting" \
        --infobox "\nInjecting profile: ${board_name}..." "${DIALOG_SIZE[@]}"

    log "Copying profile: $conf_file -> $dest_conf"
    cp "$conf_file" "$dest_conf"

    if [ $? -ne 0 ]; then
        log_error "Failed to copy profile: $conf_file"
        ((INSTALL_ERRORS++))
        continue
    fi

    [ "$fmt" = "none" ] && continue

    src_img="${SRC_ASSETS_DIR}/${asset_basename}"
    src_gz="${SRC_ASSETS_DIR}/${asset_basename}.gz"

    if [ "$fmt" = "gz" ]; then

        dest_asset="${MNT_DEST_ASSETS}/${asset_basename}.gz"

        if [ -f "$src_gz" ]; then
            log "Copying asset (gz): $src_gz -> $dest_asset"
            cp "$src_gz" "$dest_asset"
            if [ $? -ne 0 ]; then
                log_error "Failed to copy asset: $src_gz"
                rm -f "$dest_asset" "$dest_conf"
                ((INSTALL_ERRORS++))
                continue
            fi
        elif [ -f "$src_img" ]; then
            log "Asset .gz not found, compressing from .img: $src_img"
            dialog_size 6 55
            dialog --backtitle "$BACKTITLE" \
                --title "Injecting" \
                --infobox "\nCompressing asset for ${board_name}...\nThis may take a moment." "${DIALOG_SIZE[@]}"
            "$GZ" -9 -c "$src_img" > "$dest_asset"
            if [ $? -ne 0 ]; then
                log_error "Failed to compress asset: $src_img"
                rm -f "$dest_asset" "$dest_conf"
                ((INSTALL_ERRORS++))
                continue
            fi
        else
            log_error "Asset not found (tried .gz and .img): $asset_basename"
            rm -f "$dest_conf"
            ((INSTALL_ERRORS++))
            continue
        fi

    elif [ "$fmt" = "img" ]; then

        dest_asset="${MNT_DEST_ASSETS}/${asset_basename}"

        if [ -f "$src_img" ]; then
            log "Copying asset (img): $src_img -> $dest_asset"
            cp "$src_img" "$dest_asset"
            if [ $? -ne 0 ]; then
                log_error "Failed to copy asset: $src_img"
                rm -f "$dest_asset" "$dest_conf"
                ((INSTALL_ERRORS++))
                continue
            fi
        elif [ -f "$src_gz" ]; then
            log "Asset .img not found, decompressing from .gz: $src_gz"
            dialog_size 6 55
            dialog --backtitle "$BACKTITLE" \
                --title "Injecting" \
                --infobox "\nDecompressing asset for ${board_name}...\nThis may take a moment." "${DIALOG_SIZE[@]}"
            "$GZ" -dc "$src_gz" > "$dest_asset"
            if [ $? -ne 0 ]; then
                log_error "Failed to decompress asset: $src_gz"
                rm -f "$dest_asset" "$dest_conf"
                ((INSTALL_ERRORS++))
                continue
            fi
        else
            log_error "Asset not found (tried .img and .gz): $asset_basename"
            rm -f "$dest_conf"
            ((INSTALL_ERRORS++))
            continue
        fi

    fi

    dialog_size 5 55
    dialog --backtitle "$BACKTITLE" \
        --title "Injecting" \
        --infobox "\nVerifying injected asset for ${board_name}..." "${DIALOG_SIZE[@]}"

    if ! verify_asset_file "$dest_asset" "$expected_sha" "$board_name"; then
        log_error "Injected asset verification failed for '${board_name}': removing $dest_asset and $dest_conf"
        rm -f "$dest_asset" "$dest_conf"
        ((INSTALL_ERRORS++))
        continue
    fi

    log "Profile '${board_name}' injected successfully."

done

if [ "$INSTALL_EXTRAS" -eq 1 ]; then
    log "Installing extras (warning, login notice, desktop shortcut and icon)..."
    install_extras "$MNT_ROOTFS"
else
    log "Extras skipped by the user: warning, login notice and desktop shortcut were not installed."
    EXTRAS_REPORT="\n  • skipped by your choice: warning, login notice and desktop shortcut"
fi

log "Setting permissions on $MNT_DEST_ASSETS and $MNT_DEST_PROFILES..."
chmod -R 755 "$MNT_ROOTFS$DEST_BASE"
find "$MNT_ROOTFS$DEST_BASE" -type f -exec chmod 644 {} \;

# Sync before unmount
dialog_size 5 40
dialog --backtitle "$BACKTITLE" \
    --title "Injecting" \
    --infobox "\nFlushing writes to device..." "${DIALOG_SIZE[@]}"

log "Syncing filesystem..."
sync

log "Unmounting rootfs..."

UMOUNT_OK=0

for attempt in 1 2 3; do

    if umount "$MNT_ROOTFS" 2>>"$TEMP_LOG"; then
        UMOUNT_OK=1
        break
    fi

    log_debug "Unmount attempt $attempt failed."
    sleep 2

done

if [ "$UMOUNT_OK" -ne 1 ]; then
    dialog_size 12 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nCould not unmount the device rootfs.\n\nWrites may be incomplete: do not unplug the device yet.\nTry unmounting manually or running the injection again.\n\nCheck the log:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "Failed to unmount $MNT_ROOTFS after 3 attempts. Writes may be incomplete."
    exit 1
fi

# ------------------------------------------------------------------------------
# RESULT
# ------------------------------------------------------------------------------
if [ $INSTALL_ERRORS -gt 0 ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Injection Completed with Errors" \
        --ok-label "OK" \
        --msgbox "\nInjection completed with ${INSTALL_ERRORS} error(s).\n\nCheck the log for details:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "Injection completed with $INSTALL_ERRORS error(s)."
    exit 1
else
    dialog_size 18 70
    dialog --backtitle "$BACKTITLE" \
        --title "Injection Complete" \
        --ok-label "OK" \
        --msgbox "\nInjection completed successfully.\n\nTarget device:\n  ${TARGET_DISK} (${ROOTFS_PART})\n\nExtras:${EXTRAS_REPORT}\n\nNote: eject/unmount the device safely in your system before unplugging it." "${DIALOG_SIZE[@]}"
    log "Injection completed successfully."
fi

exit 0
