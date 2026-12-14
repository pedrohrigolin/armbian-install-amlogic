#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Read-only audit of a board asset (.img or .img.gz).

Checks sector 0 hygiene, partition signatures, donor UnifyKey slots (AMLSECURITY),
global leaks (ethaddr/serial/usid), and verifies the U-Boot environment CRC32
across standard block sizes (4..512 KiB), with optional --dump-env listing.
"""

import argparse
import gzip
import re
import struct
import sys
import zlib

MIB = 1048576
RESERVED = 36 * MIB          # standard start of the reserved partition (confirm with ampart)
KEY_SLOTS = (RESERVED + 16384, RESERVED + 16384 + 524288)   # +16 KiB .. +528 KiB
ENV_SIZES_KIB = (4, 8, 16, 32, 64, 128, 256, 512)


def load(path):
    opener = gzip.open if path.endswith(".gz") else open
    with opener(path, "rb") as f:
        return f.read()


def nonzero(buf):
    return len(buf) - buf.count(0)


def parse_env_entries(raw):
    entries = []
    for item in raw.split(b"\x00"):
        if not item:
            break
        entries.append(item.decode("latin1"))
    return entries


def detect_env(d, off):
    stored = struct.unpack("<I", d[off:off + 4])[0]
    for kib in ENV_SIZES_KIB:
        sz = kib * 1024
        if off + sz <= len(d) and (zlib.crc32(d[off + 4:off + sz]) & 0xFFFFFFFF) == stored:
            return kib, sz, 4, False
    for kib in ENV_SIZES_KIB:
        sz = kib * 1024
        if off + sz <= len(d) and (zlib.crc32(d[off + 5:off + sz]) & 0xFFFFFFFF) == stored:
            return kib, sz, 5, True
    return None, None, None, False


def scan(path, env_mib, dump_env):
    d = load(path)
    print(f"=== {path}: {len(d)} bytes ({len(d) / MIB:.1f} MiB)")

    if env_mib == 0 or (
        env_mib is None and len(d) >= 4096 and any(d[:4096]) and detect_env(d, 0)[0] is not None
    ):
        print("  sector 0            : n/a (U-Boot env at byte 0, ASSET_OFFSET > 0)")
    elif len(d) >= 0x14 and (d[0x10:0x14] == b"@AML" or d[0x00:0x04] == b"@ML "):
        print("  sector 0            : n/a (bootloader header at sector 0 / ASSET_OFFSET=1)")
    elif len(d) >= 512:
        print(f"  sector 0 non-zero   : {nonzero(d[:512])} bytes")

    if len(d) > RESERVED + 3:
        print(f"  MPT at 36 MiB       : {'yes' if d[RESERVED:RESERVED + 3] == b'MPT' else 'no'}")
        print(f"  key slots non-zero  : {nonzero(d[KEY_SLOTS[0]:KEY_SLOTS[1]])} bytes")
    else:
        print("  ends before 36 MiB  : no reserved region")

    sig = [m.start() for m in re.finditer(b"AMLSECURITY", d)]
    keys = [o for o in sig if o >= 4 * MIB]
    print(f"  AMLSECURITY         : {len(sig)} found, {len(keys)} outside the bootloader area {keys}")

    for name, pat in (
        ("ethaddr", rb"ethaddr=[0-9a-fA-F:]{17}"),
        ("serial", rb"\bserial=[^\x00\s]+"),
        ("usid", rb"\busid=[^\x00\s]+"),
    ):
        hits = [(m.start(), m.group().decode("latin1")) for m in re.finditer(pat, d)]
        print(f"  {name:<20}: {hits[:3] if hits else 'none'}")

    if env_mib is not None:
        off = env_mib * MIB
        if len(d) < off + 4096:
            print(f"  env at {env_mib} MiB      : not in this file")
            return

        kib, sz, hdr, redundant = detect_env(d, off)
        if kib is not None:
            entries = parse_env_entries(d[off + hdr:off + sz])
            last = max((i for i, c in enumerate(d[off:off + sz]) if c), default=-1)
            rest = d[off + sz:off + 8 * MIB]
            if redundant:
                label = f"{kib} KiB redundant block (flag=0x{d[off + 4]:02x})"
            else:
                label = f"{kib} KiB block"
            print(f"  env block 0         : {label}, {last + 1} bytes used ({len(entries)} variables), CRC ok")
            print(f"  after block 0       : {nonzero(rest)} non-zero bytes in the rest of the 8 MiB")
            if dump_env:
                print(f"  env variables ({len(entries)}, sorted):")
                for entry in sorted(entries):
                    print(f"    {entry}")
        else:
            stored = struct.unpack("<I", d[off:off + 4])[0]
            print(f"  env block 0         : CRC BAD (stored=0x{stored:08x}, no valid 4..512 KiB block at {env_mib} MiB)")
            if dump_env:
                print("  env variables       : skipped (invalid CRC32)")


def main():
    ap = argparse.ArgumentParser(
        description="Read-only audit of a board asset (.img or .img.gz)."
    )
    ap.add_argument(
        "--env",
        dest="env_mib",
        type=int,
        metavar="MiB",
        help="Offset in MiB of the U-Boot env inside the asset (e.g., 116 or 0 for Envs Only).",
    )
    ap.add_argument(
        "--dump-env",
        action="store_true",
        help="Print all variables parsed from env block 0 sorted alphabetically (requires --env).",
    )
    ap.add_argument(
        "assets",
        nargs="+",
        metavar="asset.img[.gz]",
        help="Path(s) to board asset file(s).",
    )
    args = ap.parse_args()

    if args.dump_env and args.env_mib is None:
        sys.exit("ERROR: --dump-env requires --env <MiB>")

    for path in args.assets:
        scan(path, args.env_mib, args.dump_env)


if __name__ == "__main__":
    main()
