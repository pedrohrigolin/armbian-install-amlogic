#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Removes device-unique data from an asset file (never from a block device).
#
#   clean_asset.sh keys <asset.img> <reserved_MiB>
#       Zeroes the UnifyKey containers (signature AMLSECURITY) found in the 1 MiB that follows the
#       start of the reserved partition: 256 KiB from the first byte of each signature.
#       <reserved_MiB> is the start of "reserved" that ampart prints (for example 36).
#
#   clean_asset.sh reserved <asset.img> <reserved_MiB> <reserved_size_MiB>
#       Verifies MPT at <reserved_MiB> (or skips idempotently if the full <reserved_size_MiB> range
#       is already zeroed) and zeroes all of <reserved_size_MiB> (Method 3). Aborts without
#       changing the file if non-zero data is found without MPT at <reserved_MiB>.
#
#   clean_asset.sh env <asset.img> <env_MiB> <env_size_MiB>
#       Verifies the U-Boot environment CRC32 at <env_MiB> across standard power-of-2 block sizes
#       (4..512 KiB, typically 64 KiB on Amlogic) to determine the exact end of block 0, then zeroes
#       the rest of <env_size_MiB> (which often holds an old copy of the donor's Android env).
#       Aborts without changing the file if no valid standard CRC32 is found or if redundant env
#       format is detected. <env_MiB> and <env_size_MiB> are the start and size of "env".
#
#   clean_asset.sh sector0 <asset.img>
#       Zeroes bytes 0..511 (sector 0) of a full asset (ASSET_OFFSET=0) as hygiene before signing
#       with ASSET_SHA256. Refuses to touch files smaller than 1 MiB, Method 1 Envs Only assets
#       (valid U-Boot env at byte 0), files with @AML at 0x10 or "@ML " at 0x00 in sector 0, or
#       files whose sector 1 (0x200..0x3FF) is completely zeroed.

set -euo pipefail

MIB=1048576
KEY_SKIP=16384          # nothing is touched in the first 16 KiB of reserved (the partition table)
KEY_WINDOW=$MIB         # where the signature is searched, counted from the start of reserved
KEY_ZERO=262144         # 256 KiB zeroed from the first byte of each signature

die() { echo "ERROR: $*" >&2; exit 1; }

read_bytes() { # file offset count
    dd if="$1" iflag=skip_bytes,count_bytes skip="$2" count="$3" bs=64k 2>/dev/null
}

zero_bytes() { # file offset count
    head -c "$3" /dev/zero | dd of="$1" oflag=seek_bytes seek="$2" bs=64k iflag=fullblock conv=notrunc status=none
}

nonzero() { # file offset count -> number of non-zero bytes
    read_bytes "$1" "$2" "$3" | tr -d '\0' | wc -c
}

# Probes <env_MiB> in <asset.img> (read-only) to confirm a valid standard U-Boot env CRC32 across
# standard block sizes (4..512 KiB). Prints the detected block size in bytes on stdout or exits
# non-zero with a diagnostic on stderr.
detect_env_block_bytes() {
    local img="$1"
    local env_mib="$2"
    local env_size_mib="$3"

    python3 - "$img" "$env_mib" "$env_size_mib" <<'PYEOF'
import os, struct, sys, zlib

img_path, env_mib_str, env_size_str = sys.argv[1], sys.argv[2], sys.argv[3]
env_mib = int(env_mib_str)
env_size_mib = int(env_size_str)
mib = 1048576
env_off = env_mib * mib
file_size = os.path.getsize(img_path)
probe_len = min(524288, env_size_mib * mib, file_size - env_off)

with open(img_path, "rb") as f:
    f.seek(env_off)
    buf = f.read(probe_len)

if buf.count(0) == len(buf):
    sys.stderr.write(
        f"ERROR: no U-Boot environment found at {env_mib} MiB in {img_path} "
        f"(the probed region is all zeros): nothing was changed. "
        f"Confirm the 'env' partition offset with ampart (or pass 0 for Method 1 Envs Only assets).\n"
    )
    sys.exit(1)

stored = struct.unpack("<I", buf[:4])[0]
sizes_kib = (4, 8, 16, 32, 64, 128, 256, 512)

for kib in sizes_kib:
    sz = kib * 1024
    if sz <= len(buf) and (zlib.crc32(buf[4:sz]) & 0xFFFFFFFF) == stored:
        print(sz)
        sys.exit(0)

for kib in sizes_kib:
    sz = kib * 1024
    if sz <= len(buf) and (zlib.crc32(buf[5:sz]) & 0xFFFFFFFF) == stored:
        sys.stderr.write(
            f"ERROR: redundant U-Boot environment format detected at {env_mib} MiB in {img_path} "
            f"({kib} KiB block with 1-byte active/obsolete flag): nothing was changed. "
            f"Redundant environments keep a second active copy right after block 0, so zeroing "
            f"after block 0 automatically is unsafe — inspect the file manually.\n"
        )
        sys.exit(1)

sys.stderr.write(
    f"ERROR: invalid U-Boot environment CRC32 at {env_mib} MiB in {img_path} "
    f"(stored CRC32=0x{stored:08x}; no match across standard block sizes 4..512 KiB): nothing was changed. "
    f"Possible causes: wrong <env_MiB> offset (confirm with ampart, or pass 0 for Method 1 Envs Only), "
    f"corrupted env block, or non-standard CONFIG_ENV_SIZE.\n"
)
sys.exit(1)
PYEOF
}

# Probes bytes 0..512 KiB in <asset.img> (read-only) before zeroing sector 0 (bytes 0..511).
# Aborts non-zero with a diagnostic on stderr if the file looks like Envs Only (ASSET_OFFSET > 0),
# already starts with a bootloader header in sector 0 (@AML or "@ML "), or lacks data in sector 1.
validate_sector0_target() {
    local img="$1"

    python3 - "$img" <<'PYEOF'
import os, struct, sys, zlib

img_path = sys.argv[1]
file_size = os.path.getsize(img_path)
if file_size < 1048576:
    sys.stderr.write(
        f"ERROR: {img_path} is too small ({file_size} bytes < 1 MiB) for a full ASSET_OFFSET=0 dump: "
        f"nothing was changed.\n"
    )
    sys.exit(1)

with open(img_path, "rb") as f:
    buf = f.read(min(524288, file_size))

stored = struct.unpack("<I", buf[:4])[0]
for kib in (4, 8, 16, 32, 64, 128, 256, 512):
    sz = kib * 1024
    if sz <= len(buf) and any(buf[:sz]):
        if (zlib.crc32(buf[4:sz]) & 0xFFFFFFFF) == stored or (zlib.crc32(buf[5:sz]) & 0xFFFFFFFF) == stored:
            sys.stderr.write(
                f"ERROR: valid U-Boot environment detected at byte 0 of {img_path} ({kib} KiB block): "
                f"nothing was changed. Method 1 Envs Only assets (ASSET_OFFSET > 0) start with the env "
                f"at byte 0 and must never have sector 0 zeroed.\n"
            )
            sys.exit(1)

if buf[0x10:0x14] == b"@AML" or buf[0x00:0x04] == b"@ML ":
    sig = "@AML at 0x10" if buf[0x10:0x14] == b"@AML" else "'@ML ' at 0x00"
    sys.stderr.write(
        f"ERROR: bootloader signature ({sig}) found inside sector 0 of {img_path}: "
        f"nothing was changed. Sector 0 holds bootloader code (ASSET_OFFSET=1 or sector-0 boot SoC such as GXBB/S905).\n"
    )
    sys.exit(1)

if buf[512:1024].count(0) == 512:
    sys.stderr.write(
        f"ERROR: sector 1 (0x200..0x3FF) of {img_path} is all zeros: nothing was changed. "
        f"A valid ASSET_OFFSET=0 dump is expected to start the bootloader at sector 1.\n"
    )
    sys.exit(1)
PYEOF
}

[ "$#" -ge 2 ] || die "usage: $0 {keys <asset.img> <reserved_MiB> | reserved <asset.img> <reserved_MiB> <reserved_size_MiB> | env <asset.img> <env_MiB> <env_size_MiB> | sector0 <asset.img>}"
MODE=$1; IMG=$2
[ -f "$IMG" ] || die "$IMG is not a regular file"

case "$MODE" in

    keys)
        [ "$#" -eq 3 ] || die "usage: $0 keys <asset.img> <reserved_MiB>"
        [[ "$3" =~ ^[0-9]+$ ]] || die "the offset must be a number of MiB (36 and not 36M)"

        RES=$(( $3 * MIB ))
        SIZE=$(stat -c%s "$IMG")
        [ "$SIZE" -ge $(( RES + 3 )) ] \
            || die "$IMG ($SIZE bytes) ends before ${3} MiB + 3 B: nothing was changed"
        [ "$(read_bytes "$IMG" "$RES" 3 | tr -d '\0')" = "MPT" ] \
            || die "no MPT at ${3} MiB in $IMG: nothing was changed"

        SIGS=$(read_bytes "$IMG" "$RES" "$KEY_WINDOW" | grep -abo "AMLSECURITY" | cut -d: -f1 || true)
        FOUND=0
        for REL in $SIGS; do
            [ "$REL" -ge "$KEY_SKIP" ] || continue
            FOUND=$(( FOUND + 1 ))
            ABS=$(( RES + REL ))
            USED=$(nonzero "$IMG" "$ABS" "$KEY_ZERO")
            echo "AMLSECURITY at reserved+$REL (byte $ABS): $USED non-zero bytes, zeroing $KEY_ZERO"
            zero_bytes "$IMG" "$ABS" "$KEY_ZERO"
        done
        sync

        LEFT=$(read_bytes "$IMG" "$RES" "$KEY_WINDOW" | grep -abo "AMLSECURITY" | cut -d: -f1 | awk -v s="$KEY_SKIP" '$1 >= s' | wc -l || true)
        [ "$LEFT" -eq 0 ] || die "$LEFT signature(s) still there after the cleaning"
        echo "keys: $FOUND container(s) zeroed, none left"
        if [ "$FOUND" -eq 0 ]; then
            echo "WARN: no AMLSECURITY container found after reserved+16 KiB (already cleaned, or confirm key slots with tools/scan_asset.py)" >&2
        fi
        ;;

    reserved)
        [ "$#" -eq 4 ] || die "usage: $0 reserved <asset.img> <reserved_MiB> <reserved_size_MiB>"
        [[ "$3" =~ ^[0-9]+$ ]] || die "the offset must be a number of MiB (36 and not 36M)"
        [[ "$4" =~ ^[1-9][0-9]*$ ]] || die "the reserved size must be a positive integer number of MiB (for example 64)"

        RES=$(( $3 * MIB ))
        LEN=$(( $4 * MIB ))
        SIZE=$(stat -c%s "$IMG")
        [ "$SIZE" -ge $(( RES + LEN )) ] \
            || die "$IMG ($SIZE bytes) ends before ${3} MiB + ${4} MiB: nothing was changed. Confirm <reserved_MiB> and <reserved_size_MiB> with ampart."

        USED=$(nonzero "$IMG" "$RES" "$LEN")
        if [ "$(read_bytes "$IMG" "$RES" 3 | tr -d '\0')" = "MPT" ]; then
            echo "reserved: MPT verified at ${3} MiB ($USED non-zero bytes across ${4} MiB), zeroing $LEN bytes"
            zero_bytes "$IMG" "$RES" "$LEN"
            sync
            [ "$(nonzero "$IMG" "$RES" "$LEN")" -eq 0 ] || die "bytes left in reserved after the cleaning"
            echo "reserved: done"
        elif [ "$USED" -eq 0 ]; then
            echo "reserved: ${4} MiB at ${3} MiB is already all zeros, nothing to do"
        else
            die "no MPT at ${3} MiB in $IMG ($USED non-zero bytes in that ${4} MiB range): nothing was changed. Confirm <reserved_MiB> and <reserved_size_MiB> with ampart."
        fi
        ;;

    env)
        [ "$#" -eq 4 ] || die "usage: $0 env <asset.img> <env_MiB> <env_size_MiB>"
        [[ "$3" =~ ^[0-9]+$ ]] || die "the offset must be a number of MiB (116 and not 116M)"
        [[ "$4" =~ ^[1-9][0-9]*$ ]] || die "the env size must be a positive integer number of MiB (for example 8)"
        command -v python3 >/dev/null 2>&1 || die "python3 is required to verify the U-Boot env CRC32"

        SIZE=$(stat -c%s "$IMG")
        ENV_OFF=$(( $3 * MIB ))
        [ "$SIZE" -ge $(( ENV_OFF + 4096 )) ] \
            || die "$IMG ($SIZE bytes) ends before ${3} MiB + 4 KiB: nothing was changed. Check <env_MiB> in ampart (or use 0 for Method 1 Envs Only)."

        ENV_BLOCK=$(detect_env_block_bytes "$IMG" "$3" "$4") || exit 1
        ENV_KIB=$(( ENV_BLOCK / 1024 ))
        echo "env: verified U-Boot environment at ${3} MiB (${ENV_KIB} KiB block, CRC32 ok)"

        START=$(( ENV_OFF + ENV_BLOCK ))
        COUNT=$(( $4 * MIB - ENV_BLOCK ))

        if [ "$SIZE" -le "$START" ] || [ "$COUNT" -le 0 ]; then
            echo "env: nothing after the ${ENV_KIB} KiB block to clean"
            exit 0
        fi

        [ "$SIZE" -ge $(( START + COUNT )) ] || COUNT=$(( SIZE - START ))

        USED=$(nonzero "$IMG" "$START" "$COUNT")
        echo "env: $USED non-zero bytes after the ${ENV_KIB} KiB block (${3} MiB), zeroing $COUNT bytes"
        zero_bytes "$IMG" "$START" "$COUNT"
        sync
        [ "$(nonzero "$IMG" "$START" "$COUNT")" -eq 0 ] || die "bytes left after the cleaning"
        detect_env_block_bytes "$IMG" "$3" "$4" >/dev/null || die "block 0 CRC32 check failed after cleaning"
        echo "env: done"
        ;;

    sector0)
        [ "$#" -eq 2 ] || die "usage: $0 sector0 <asset.img>"
        command -v python3 >/dev/null 2>&1 || die "python3 is required to verify sector 0 safety guards"
        validate_sector0_target "$IMG" || exit 1

        USED=$(nonzero "$IMG" 0 512)
        echo "sector0: $USED non-zero byte(s) in bytes 0..511, zeroing 512 bytes"
        zero_bytes "$IMG" 0 512
        sync
        [ "$(nonzero "$IMG" 0 512)" -eq 0 ] || die "bytes left in sector 0 after the cleaning"
        echo "sector0: 0 non-zero bytes left"
        ;;

    *)  die "unknown mode: $MODE" ;;
esac
