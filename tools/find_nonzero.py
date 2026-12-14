#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Scans a zeroed disk or image and lists every 512-byte sector range that is non-zero.

Read-only. Intended for Method 1 (Envs Only): after zeroing the eMMC user area and
running aml_autoscript (saveenv), this script shows where non-zero data starts and
where it goes back to zero, aligned to 512-byte sectors, along with the profile
values (ASSET_OFFSET and LINUX_START_SECTOR) for an 8 MiB (16384-sector) cut.

usage: find_nonzero.py <device-or-image> [--limit-mib N]
  --limit-mib  how many MiB from the start to scan (default: 256; 0 = entire file/device)
"""
import argparse
import gzip
import sys

SECTOR = 512
MIB = 1048576
SECTORS_PER_MIB = MIB // SECTOR
ENV_CUT_SECTORS = 16384          # 8 MiB standard env partition size
MIN_LINUX_START = 262144         # 128 MiB minimum partition start
MARGIN_MIB = 4
ZERO_SECTOR = b"\x00" * SECTOR
ZERO_MIB = b"\x00" * MIB


def linux_start_for(start_sector, count_sectors=ENV_CUT_SECTORS):
    end_mib = (start_sector + count_sectors + SECTORS_PER_MIB - 1) // SECTORS_PER_MIB
    lss = (end_mib + MARGIN_MIB) * SECTORS_PER_MIB
    return max(MIN_LINUX_START, lss)


def scan_ranges(path, limit_mib):
    opener = gzip.open if path.endswith(".gz") else open
    max_bytes = None if limit_mib == 0 else limit_mib * MIB
    runs = []
    in_run = False
    run_start = 0
    total_bytes = 0

    with opener(path, "rb") as f:
        while max_bytes is None or total_bytes < max_bytes:
            to_read = MIB if max_bytes is None else min(MIB, max_bytes - total_bytes)
            buf = f.read(to_read)
            if not buf:
                break

            base_sector = total_bytes // SECTOR
            total_bytes += len(buf)

            # Fast path: whole 1 MiB chunk is zero
            if len(buf) == MIB and buf == ZERO_MIB:
                if in_run:
                    runs.append((run_start, base_sector - 1))
                    in_run = False
                continue

            # Inspect 512-byte sectors (pad partial trailing sector if any)
            n_sectors = (len(buf) + SECTOR - 1) // SECTOR
            for i in range(n_sectors):
                chunk = buf[i * SECTOR:(i + 1) * SECTOR]
                is_nonzero = any(chunk) if len(chunk) < SECTOR else (chunk != ZERO_SECTOR)
                sec = base_sector + i
                if is_nonzero and not in_run:
                    run_start = sec
                    in_run = True
                elif not is_nonzero and in_run:
                    runs.append((run_start, sec - 1))
                    in_run = False

    if in_run:
        runs.append((run_start, (total_bytes + SECTOR - 1) // SECTOR - 1))

    return runs, total_bytes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("target", help="block device (e.g. /dev/mmcblk1) or image file")
    ap.add_argument("--limit-mib", type=int, default=256,
                    help="MiB to scan from byte 0 (default: 256; 0 = full device/file)")
    args = ap.parse_args()

    if args.limit_mib < 0:
        sys.exit("ERROR: --limit-mib must be >= 0")

    runs, scanned_bytes = scan_ranges(args.target, args.limit_mib)
    scanned_sectors = (scanned_bytes + SECTOR - 1) // SECTOR
    print(f"=== {args.target}: scanned {scanned_bytes / MIB:.2f} MiB ({scanned_sectors} sectors of 512 bytes)")

    if not runs:
        print("  Found 0 non-zero ranges (all scanned bytes are 0x00).")
        sys.exit(1)

    print(f"  Found {len(runs)} non-zero range(s):\n")
    for idx, (start, end) in enumerate(runs, 1):
        span = end - start + 1
        start_byte = start * SECTOR
        end_byte = (end + 1) * SECTOR - 1
        lss = linux_start_for(start)
        print(f"  [{idx}] Non-zero sectors : {start} .. {end}  (back to zero at sector {end + 1})")
        print(f"      Offset on disk   : 0x{start_byte:08x} .. 0x{end_byte:08x}  "
              f"({start_byte / MIB:.4f} MiB .. {(end_byte + 1) / MIB:.4f} MiB)")
        print(f"      Non-zero span    : {span} sector(s) ({span * SECTOR} bytes)")
        print(f"      Profile values (8 MiB / {ENV_CUT_SECTORS} sectors from start):")
        print(f"        ASSET_OFFSET={start}")
        print(f"        LINUX_START_SECTOR={lss}")
        print("      Suggested dd command:")
        print(f"        sudo dd if={args.target} of=uboot_<board>_envs_only.img "
              f"bs=512 skip={start} count={ENV_CUT_SECTORS} status=progress\n")


if __name__ == "__main__":
    main()
