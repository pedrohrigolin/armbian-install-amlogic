#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later

# ==============================================================================
# ARMBIAN-INSTALL-AMLOGIC — IMAGE INSTALLER
# Injects armbian-install-amlogic into an Armbian .img file via losetup,
# without requiring the system to be running on the target hardware.
# Usage: sudo ./install-to-image.sh <path-to-armbian.img>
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
            echo "Usage: $0 [-h | --help | -v | --version] <path-to-armbian.img>" >&2
            exit 1
        fi
        echo "install-to-image.sh (armbian-install-amlogic) $VERSION"
        exit 0
        ;;
    -h|--help)
        if [ "$#" -gt 1 ]; then
            echo "Usage: $0 [-h | --help | -v | --version] <path-to-armbian.img>" >&2
            exit 1
        fi
        echo "install-to-image.sh (armbian-install-amlogic) $VERSION"
        echo ""
        echo "Usage: sudo $0 <path-to-armbian.img>"
        echo "       $0 [-h | --help | -v | --version]"
        echo ""
        echo "Options:"
        echo "  -h, --help       Show this help message and exit"
        echo "  -v, --version    Show version and exit"
        echo ""
        echo "Example: sudo $0 /home/user/Armbian_24.11_amlogic.img"
        exit 0
        ;;
    -*)
        echo "ERROR: Unknown option: $1" >&2
        echo "Usage: sudo $0 <path-to-armbian.img>" >&2
        echo "       $0 [-h | --help | -v | --version]" >&2
        exit 1
        ;;
esac

if [ "$#" -ne 1 ] || [ -z "${1:-}" ]; then
    echo "Usage: sudo $0 <path-to-armbian.img>" >&2
    echo "" >&2
    echo "Example: sudo $0 /home/user/Armbian_24.11_amlogic.img" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# ROOT PRIVILEGE CHECK
# ------------------------------------------------------------------------------
if [ "$EUID" -ne 0 ]; then
    echo "Please run as root!"
    exit 1
fi

IMAGE_FILE="$1"

if [ ! -f "$IMAGE_FILE" ]; then
    echo "ERROR: Image file not found: $IMAGE_FILE"
    exit 1
fi

# ------------------------------------------------------------------------------
# COMPRESSED IMAGE CHECK
# Images are usually downloaded compressed (.img.xz). A compressed file attaches to a loop device
# without any error but has no partitions, so the failure would only show up later, as "no ext4
# partition found". The type is read from the first bytes of the file, not from its name.
# ------------------------------------------------------------------------------
IMAGE_MAGIC=$(head -c 6 "$IMAGE_FILE" 2>/dev/null | od -An -tx1 | tr -d ' \n')
IMAGE_COMPRESSION=""
IMAGE_DECOMPRESS=""

case "$IMAGE_MAGIC" in
    fd377a585a00)
        IMAGE_COMPRESSION="xz"
        IMAGE_DECOMPRESS="xz -dk"
        ;;
    1f8b*)
        IMAGE_COMPRESSION="gzip"
        IMAGE_DECOMPRESS="gzip -dk"
        ;;
    425a68*)
        IMAGE_COMPRESSION="bzip2"
        IMAGE_DECOMPRESS="bzip2 -dk"
        ;;
    28b52ffd*)
        IMAGE_COMPRESSION="zstd"
        IMAGE_DECOMPRESS="zstd -dk"
        ;;
    504b0304*)
        IMAGE_COMPRESSION="zip"
        IMAGE_DECOMPRESS="unzip"
        ;;
    377abcaf271c)
        IMAGE_COMPRESSION="7z"
        IMAGE_DECOMPRESS="7z x"
        ;;
esac

if [ -n "$IMAGE_COMPRESSION" ]; then
    echo "ERROR: $IMAGE_FILE is a $IMAGE_COMPRESSION compressed file, not a disk image."
    echo ""
    echo "Decompress it first and use the resulting .img file, for example:"
    echo "  $IMAGE_DECOMPRESS \"$IMAGE_FILE\""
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
# DESTINATION PATHS (inside the image)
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
TEMP_LOG="/tmp/armbian-install-amlogic-image-installer.log"
BACKTITLE="ARMBIAN-INSTALL-AMLOGIC v${VERSION} — Image Installer — by Pedro Rigolin"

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

log_header "New Image Installer Session: $(date '+%d/%m/%Y %H:%M:%S')"
log "Injector version: v$VERSION"
log "Script directory: $SCRIPT_DIR"
log "Target image: $IMAGE_FILE"

# ------------------------------------------------------------------------------
# TERMINAL AND DIALOG SIZE
# The same functions of armbian-install-amlogic: every dialog is sized from the terminal it runs in
# ------------------------------------------------------------------------------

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
# of an image. A warning is installed only for the installers that exist in the target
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
# WORK DIRECTORY
# ------------------------------------------------------------------------------
WORK_DIR="/mnt/armbian-image-installer-$$"
MNT_ROOTFS="${WORK_DIR}/rootfs"
LOOP_DEV=""

# ------------------------------------------------------------------------------
# CLEANUP FUNCTION
# ------------------------------------------------------------------------------
cleanup() {

    # Only attempt unmount if the directory is actually mounted
    if mountpoint -q "$MNT_ROOTFS" 2>/dev/null; then
        umount "$MNT_ROOTFS" 2>/dev/null
        umount -l "$MNT_ROOTFS" 2>/dev/null
    fi

    if [ -n "$LOOP_DEV" ]; then
        losetup -d "$LOOP_DEV" 2>/dev/null
        log_debug "Loop device detached: $LOOP_DEV"
        LOOP_DEV=""
    fi

    # The work directory is removed only if nothing is mounted on it: rm -rf must never reach the image
    if mountpoint -q "$MNT_ROOTFS" 2>/dev/null; then
        log_error "$MNT_ROOTFS is still mounted: $WORK_DIR was not removed."
    elif [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR" 2>/dev/null
    fi

}

on_exit() {

    local rc=$?

    # The signals are ignored until the end: a second Ctrl+C during the cleanup would leave a mount
    # or a loop device behind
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

for bin in awk blkid clear dialog fdisk find losetup mount mountpoint sha256sum stat sync tput umount; do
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
        --msgbox "\nProfiles directory not found:\n  $SRC_PROFILES_DIR" "${DIALOG_SIZE[@]}"
    log_error "Profiles directory not found: $SRC_PROFILES_DIR"
    exit 1
fi

if [ ! -d "$SRC_ASSETS_DIR" ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nAssets directory not found:\n  $SRC_ASSETS_DIR" "${DIALOG_SIZE[@]}"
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
# IMAGE VALIDATION & ROOTFS DETECTION
# Attaches the image as a loop device and identifies the rootfs partition.
# Expects a standard two-partition Armbian layout: BOOT (FAT32) + ROOT (ext4).
#
# Detection strategy:
#   1. losetup -fP attaches the image and creates one partition device per entry
#      in the partition table (e.g. /dev/loop0p1, /dev/loop0p2).
#   2. blkid probes each partition device for its filesystem type.
#   3. The first partition reporting TYPE="ext4" is selected as rootfs.
#
# blkid is used instead of lsblk because it reads the superblock directly from
# the device, which does not depend on the udev database that lsblk uses. The device nodes
# themselves can take a moment to show up, so udevadm settle and a short wait come first.
# ------------------------------------------------------------------------------
dialog_size 7 65
dialog --backtitle "$BACKTITLE" \
    --title "Validating Image" \
    --infobox "\nAttaching image as loop device...\n\n  $(basename "$IMAGE_FILE")" "${DIALOG_SIZE[@]}"

log "Attaching image: $IMAGE_FILE"

LOOP_DEV=$(losetup -fP --show "$IMAGE_FILE" 2>>"$TEMP_LOG")

if [ $? -ne 0 ] || [ -z "$LOOP_DEV" ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to attach image as loop device.\n\nCheck the log for details:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "losetup failed for: $IMAGE_FILE"
    exit 1
fi

log "Loop device attached: $LOOP_DEV"
log_debug "Partition table:"
fdisk -l "$LOOP_DEV" >> "$TEMP_LOG" 2>&1

# The partition devices of a freshly attached loop device can take a moment to show up
if command -v udevadm &>/dev/null; then
    udevadm settle --timeout=30 2>>"$TEMP_LOG"
fi

sleep 5

# Probe each partition with blkid and select the first ext4
ROOTFS_PART=""
for part in "${LOOP_DEV}"p*; do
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
        --msgbox "\nCould not identify a rootfs (ext4) partition in the image.\n\nThis installer expects a standard two-partition Armbian image.\nThe image may be unsupported or corrupt.\n\nCheck the log for details:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "No ext4 partition found in $LOOP_DEV"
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
    --checklist "\nSelect the device profiles to inject into the image.\nUse SPACE to select, ENTER to confirm.\n" \
    "${DIALOG_SIZE[@]}" \
    "${CHECKLIST_ITEMS[@]}" \
    2>&1 >/dev/tty)

EXIT_CODE=$?
log_debug "Checklist exit code: $EXIT_CODE | Selected: '$SELECTED_INDEXES'"

if [ $EXIT_CODE -ne 0 ]; then
    log "Installation cancelled by user."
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
    log "Installation cancelled by user at the extras question."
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
    --yesno "\nThe following profiles will be injected into:\n  $(basename "$IMAGE_FILE")\n\nRootfs partition: ${ROOTFS_PART}\n\nProfiles:${SUMMARY}\n\n${EXTRAS_SUMMARY}\n" \
    "${DIALOG_SIZE[@]}"

if [ $? -ne 0 ]; then
    log "Installation cancelled by user at confirmation."
    exit 0
fi

# ------------------------------------------------------------------------------
# SOURCE ASSET VERIFICATION
# Checks every selected board asset (existence, format of ASSET_SHA256, gzip
# stream and decompressed SHA-256) before the image rootfs is even mounted.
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
            --msgbox "\nAsset verification failed:\n${VERIFY_ERRORS}\n\nNothing in the image was modified.\nCheck the log for details:\n  $TEMP_LOG" \
            "${DIALOG_SIZE[@]}"
        log_error "Aborted before mounting image due to source asset verification failure."
        exit 1
    fi

fi

# ------------------------------------------------------------------------------
# MOUNT ROOTFS
# ------------------------------------------------------------------------------
log_header "Injection"

dialog_size 6 55
dialog --backtitle "$BACKTITLE" \
    --title "Injecting" \
    --infobox "\nMounting rootfs partition...\n  $ROOTFS_PART" "${DIALOG_SIZE[@]}"

mkdir -p "$MNT_ROOTFS"

mount "$ROOTFS_PART" "$MNT_ROOTFS" 2>>"$TEMP_LOG"

if [ $? -ne 0 ]; then
    dialog_size 10 60
    dialog --backtitle "$BACKTITLE" \
        --title "Error" \
        --ok-label "OK" \
        --msgbox "\nFailed to mount rootfs partition:\n  $ROOTFS_PART\n\nCheck the log:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "Failed to mount $ROOTFS_PART at $MNT_ROOTFS"
    exit 1
fi

log "Rootfs mounted at: $MNT_ROOTFS"

# ------------------------------------------------------------------------------
# FREE SPACE CHECK
# The rootfs of an Armbian image has little free space, and a .img asset takes about 132 MiB. The
# space needed is added up before anything is copied, so that the image is never left half written.
# The blocks reserved for root count as free, because this script runs as root.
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
        --msgbox "\nNot enough free space in the rootfs of the image.\n\n  Needed:    $(( (NEEDED_BYTES + 1048575) / 1048576 )) MiB\n  Available: $(( FREE_BYTES / 1048576 )) MiB\n\nThe compressed format (.img.gz) takes less space." "${DIALOG_SIZE[@]}"
    log_error "Not enough free space in the image: needed $NEEDED_BYTES bytes, free $FREE_BYTES bytes."
    exit 1
fi

MNT_DEST_BIN="${MNT_ROOTFS}${DEST_BIN}"
MNT_DEST_PROFILES="${MNT_ROOTFS}${DEST_PROFILES_DIR}"
MNT_DEST_ASSETS="${MNT_ROOTFS}${DEST_ASSETS_DIR}"

log "Creating destination directories inside image..."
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
        --msgbox "\nFailed to inject main script into image." "${DIALOG_SIZE[@]}"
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
    --infobox "\nFlushing writes to image..." "${DIALOG_SIZE[@]}"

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
        --msgbox "\nCould not unmount the image.\n\nThe image may be incomplete: do not use it.\nRun the injection again.\n\nCheck the log:\n  $TEMP_LOG" "${DIALOG_SIZE[@]}"
    log_error "Failed to unmount $MNT_ROOTFS after 3 attempts. The image may be incomplete."
    exit 1
fi

if losetup -d "$LOOP_DEV" 2>>"$TEMP_LOG"; then
    LOOP_DEV=""
else
    log_warn "Could not detach $LOOP_DEV now: it will be tried again on exit."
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
    dialog_size 16 70
    dialog --backtitle "$BACKTITLE" \
        --title "Injection Complete" \
        --ok-label "OK" \
        --msgbox "\nInjection completed successfully.\n\nImage is ready to flash:\n  $(basename "$IMAGE_FILE")\n\nExtras:${EXTRAS_REPORT}\n" "${DIALOG_SIZE[@]}"
    log "Injection completed successfully."
fi

exit 0
