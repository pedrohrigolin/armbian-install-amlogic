# 01 — Boot Architecture, eMMC Layout, and Asset Contract

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/01-boot-and-layout.md)

[← Wiki Index](README.md) | [Next: 02 — UART / Serial Console Connection →](02-uart-and-serial.md)

---

On consumer devices based on Amlogic SoCs, part of the boot process follows public U-Boot specifications and part depends on closed vendor customizations — verified through dump inspection and boot tests on real hardware. This chapter explicitly separates what is **documented** in open source from what was determined **empirically**.

## Quick Summary (1-Minute Overview)

- **Boot chain (`user → boot0 → boot1`)**: when the bootloader in the `user` area (`/dev/mmcblkX`) fails, the SoC tries the physical `boot0` and `boot1` partitions, which the installer's wipe never erases.
- **Sector `0` vs. Sector `1`**: on MBR (DOS), `fdisk` zeroes `0–439` and writes partitions at `440–511`; on `GXL` (`S905X`) and later SoCs, the Amlogic bootloader starts at sector `1` (`byte 512`), allowing both to coexist (the 1st-generation `GXBB`/`S905` family reads eMMC starting at sector `0` and therefore has uncertain / unvalidated support).
- **Proprietary partitions and two distinct DTBs**: `reserved` (`36 MiB`) holds the Amlogic table (`MPT`), copies of the **proprietary factory DTB** (used strictly by stock U-Boot / legacy Android, never by the Armbian kernel), and factory-unique keys (`AMLSECURITY`) that must never be cloned; `env` (`116 MiB`) stores the U-Boot variables. The **mainline Linux DTB** lives separately as a `.dtb` file on the FAT32 `BOOT` partition (`/boot/dtb/`).
- **Phase 1 order in the installer**: always **`wipe` → `wipefs` → asset injection → `fdisk`**.
- **Profile offsets**: `ASSET_OFFSET` places the start of the asset on eMMC; `LINUX_START_SECTOR` places partition 1 (`BOOT`) with a safe margin after the end of the asset.

*This chapter serves as an architectural reference — if you want to jump straight into physical bench setup, proceed to [Chapter 02 — UART / Serial Console Connection](02-uart-and-serial.md) and return to the sections below whenever you need to look up sector or header details.*

## Measurement Conventions

All calculations in this project use exact binary units and 512-byte sectors:

- `1 sector` = `512 bytes`
- `1 KiB` = `1,024 bytes` (`2 sectors`)
- `1 MiB` = `1,048,576 bytes` (`2,048 sectors`)
- Direct conversion: **`sectors = MiB × 2048`** (e.g., `116 MiB = 237568 sectors`; `136 MiB = 278528 sectors`).
- Byte numbering: always zero-based (`byte 0` is the first byte), **except** in `cmp` text output, which numbers the first byte as `byte 1`.

---

## 1. eMMC Boot Chain (`user` → `boot0` → `boot1`)

An eMMC chip exposes to the operating system not only the main storage area (`/dev/mmcblkX`, called the **`user` area**), but also two independent hardware boot partitions: `/dev/mmcblkXboot0` and `/dev/mmcblkXboot1` (typically `4 MiB` each).

1. **BootROM (BL1) search order** *(documented in U-Boot's Amlogic boot documentation and confirmed over UART)*: on power-up, the immutable code burned into silicon (BootROM) looks for the firmware package (**FIP** — *Firmware Image Package*, containing BL2, BL30/31/32, and U-Boot as BL33) first in the **`user` area**. If the integrity check (`CHK`) fails, the BootROM automatically falls back to **`boot0`** and then **`boot1`**.
2. **The installer's wipe only touches the `user` area**: operations against `/dev/mmcblkX` (`blkdiscard`, `dd`, `wipefs`, `fdisk`) never touch `boot0` or `boot1` (and the installer excludes them from disk selection).
3. **Evidence in UART log (HTV H8)**:
   - With valid FIP in the `user` area: `RD-0:0;CHK:0`, `eMMC boot @ 0`, `boot_seq:0`.
   - With the first `4 MiB` of the `user` area zeroed (or the whole eMMC zeroed): `RD-0:0;CHK:1;RD-1:0;CHK:0`, `eMMC boot @ 1`, `boot_seq:1` — the `user`-area check fails (`CHK:1`) and the SoC boots normally from the intact copy in `boot0` (identical to the `user` area from `byte 512` onward on the measured unit).

> [!NOTE]
> The bootloader that survives a full wipe of the `user` area lives inside the **hardware `boot0`/`boot1` partitions of the eMMC itself**, not on external SPI Flash.

---

## 2. Sector 0 (MBR) vs. Sector 1 (Amlogic Bootloader)

### 2.1 Where the BootROM looks for the bootloader

According to mainline U-Boot source code (`amlimage.c`, in the official U-Boot repository) and Amlogic support discussions *(documented)*:

- **`GXBB` family (1st-generation `S905`, without `X`/`W`/`L`/`D`/`X2`/`X3`/`X4` suffix)**: the BootROM reads starting from **sector `0` (`byte 0`)** on eMMC and from sector `1` on SD card.
- **`GXL` family (`S905X`/`W`/`L`/`D`) and later (`GXM`, `G12A`, `G12B`, `SM1`, `SC2`, etc.)**: the BootROM reads the boot image starting from **sector `1` (`byte 512` / `0x200`)** on both eMMC and SD card, leaving **sector `0` (`bytes 0–511`)** free for the MBR partition table.

> [!WARNING]
> **`GXBB` family (1st-generation `S905`) — uncertain / unvalidated support.** Because the installer runs `fdisk` **after** asset injection (`wipe → wipefs → injection → fdisk`) and `fdisk` zeroes bytes `0–439`, boot architecture analysis predicts that any data required by `GXBB` at the start of the `user` area will be erased during partitioning (so zeroing sector `0` in the asset does not make matters any worse). Without those bytes in the `user` area, the unit may rely on `boot0`/`boot1` fallback, fail to boot from eMMC, or require rewriting the first `440` bytes after `fdisk` (see the theoretical exception in [Chapter 10, Section 4.3](10-bonus-adding-sbcs.md#43-predicted-theoretical-exception--gxbb-family-1st-generation-s905)). Since no `GXBB` unit has been tested on real hardware yet, support for this family remains uncertain.

### 2.2 Sector 0 (DOS/MBR) anatomy and `fdisk` behavior

| Byte range | Size | Contents | What `fdisk` (`o` + `w` command) does |
| :--- | :--- | :--- | :--- |
| `0–439` (`0x000–0x1B7`) | `440 B` | x86 bootstrap area (unused by Amlogic) | **Zeroes completely** when recreating the DOS disklabel (tested with `util-linux 2.39.3`) |
| `440–443` (`0x1B8–0x1BB`) | `4 B` | Disk Identifier (*Disk ID*) | Writes a new identifier |
| `444–445` (`0x1BC–0x1BD`) | `2 B` | Reserved | Zeroes |
| `446–509` (`0x1BE–0x1FD`) | `64 B` | Table of 4 primary partitions (`4 × 16 B`) | Writes entries `p1` (BOOT) and `p2` (ROOT) |
| `510–511` (`0x1FE–0x1FF`) | `2 B` | MBR signature (`55 AA`) | Writes `55 AA` |

From **byte `512` (sector `1`) onward**, `fdisk` modifies absolutely nothing. Therefore, on `GXL` and later SoCs, any data found in sector `0` of a raw dump (memory garbage or an old donor MBR) **never reaches the installed device** — zeroing the first `512` bytes of the asset with `tools/clean_asset.sh sector0` is purely a hygiene and determinism policy, not a bootloader validity test.

> [!CAUTION]
> **Never use a GPT partition table on eMMC with a vendor bootloader.** The primary GPT header necessarily resides at **LBA 1 (`sector 1`, bytes `512–1023`)** and the partition entry array occupies the following sectors (`LBA 2–33`), directly overwriting the Amlogic bootloader header and breaking `user`-area boot. Partitioning must always be **MBR (DOS)**.

### 2.3 Documented `@AML` format (`GXL`, `G12A`, `SM1`) vs. Empirical SC2 case (`HTV H8`)

Hexadecimal inspection of the project's assets reveals two distinct patterns starting at `byte 512` (`0x200`):

#### Pattern 1 — Amlogic Boot Image Format (`@AML`) *(documented in mainline U-Boot `amlimage.c` and observed on ATV A5, BTV B9, and BTV E10)*

In the dumps of A5 (SM1), B9 (GXL), and E10 (G12A), bytes `0x000–0x1FF` (sector 0) are all zeros, and the image starts exactly at `0x200`:

| Bytes on eMMC | Offset in image | Contents | Evidence |
| :--- | :--- | :--- | :--- |
| `0x200–0x20F` (`512–527`) | `+0x00` (`16 B`) | 16-byte *Nonce* | **Documented** (position/size in `amlimage.c`); exact function unspecified publicly — preserve intact |
| `0x210–0x24F` (`528–591`) | `+0x10` (`64 B`) | 64-byte header starting with `@AML` magic (`40 41 4D 4C`), `header_size = 0x40`, version `1.1` | **Documented** (`HEADER_MAGIC = 0x4c4d4140`, `HEADER_OFFSET = 0x10`, `HEADER_SIZE = 0x40`) |
| `0x250–0x26F` (`592–623`) | `+0x50` (`32 B`) | 32-byte SHA-256 digest | **Documented** (`digest_offset = 0x40` relative to header start) |
| `0x270–0x11FF` | up to `+0x1000` | Zero padding | **Documented** (`PAYLOAD_OFFSET = 0x1000`) |
| `0x1200+` | `+0x1000+` | Initial payload (BL2) and remaining FIP stages | **Documented / Observed** (FIP read at `0xC200` on B9 and `0x10200` on A5/E10) |

#### Pattern 2 — Non-`@AML` format on SC2 / S905X4 *(observed and empirically validated on HTV H8)*

In the raw dump of the HTV H8 (SC2 / S905X4 SoC, which according to Amlogic's U-Boot `Kconfig` uses a newer *advanced boot loader* architecture):

- **Sector 0 (`0x000–0x1B1`)** *(observed)*: contained 64-bit words with `0xdeadbeefdeadbeef` sentinels (resembling residual memory state rather than a boot header). **Empirical finding**: zeroing bytes `0–511` completely keeps `user`-area boot (`eMMC boot @ 0`) working unchanged — a practice standardized under Rule 4 (`tools/clean_asset.sh sector0`).
- **Sector 1 (`0x200+`)** *(observed / empirical)*: there is no 16-byte nonce followed by `@AML` at `0x210`; instead, `0x200` begins with bytes `40 4D 4C 20` (`"@ML "`) followed by high-entropy blocks. There is no public documentation for this header, so `ASSET_OFFSET=0` on HTV H8 rests on **real-hardware boot validation**, not the `@AML` formula.

---

## 3. Proprietary Amlogic eMMC Layout (`ampart`)

In Amlogic Android firmwares, `user`-area space is described by a proprietary table (**EPT/MPT**), read by U-Boot from two redundant sources inside the `reserved` region: the binary structure starting with magic `MPT` and the `partitions` node inside the vendor DTB copies.

After compacting Android partitions with `ampart --mode dclone data::-1:4`, the map observed across tested boards is:

| Region | Start (hex / MiB) | Size | Role and internal contents |
| :--- | :--- | :--- | :--- |
| `bootloader` | `0x0` (`0 MiB`) | `4 MiB` | FIP copy in `user` area (sector 0 = MBR; sector 1+ = bootloader) |
| *(gap / GAP)* | `0x400000` (`4 MiB`) | `32 MiB` | Space reserved by Amlogic layout |
| `reserved` | `0x2400000` (`36 MiB`) | `64 MiB` | **`+0` (`36 MiB`)**: EPT table (`MPT` magic).<br>**`+16 KiB`**: 1st UnifyKey slot (`AMLSECURITY` signature; BTV B9 has a 2nd copy at **`+272 KiB`**).<br>**`+4 MiB` (`40 MiB`)**: factory DTB copies. |
| *(gap / GAP)* | `0x6400000` (`100 MiB`) | `8 MiB` | Gap before `cache` |
| `cache` | `0x6C00000` (`108 MiB`) | `0 MiB` | Shrunk to zero by `dclone` |
| *(gap / GAP)* | `0x6C00000` (`108 MiB`) | `8 MiB` | Gap before `env` |
| `env` | `0x7400000` (`116 MiB`) | `8 MiB` | U-Boot environment: the first `64 KiB` hold the active block (4-byte CRC32 + `key=value\0` strings); after `+64 KiB` an inert old donor copy may remain |
| *(gap / GAP)* | `0x7C00000` (`124 MiB`) | `8 MiB` | Gap before `data` |
| `data` | `0x8400000` (`132 MiB`) | Remainder | Where the Android data area would begin (`132 MiB = 138,412,032 bytes`) |

### Factory DTB in `reserved` (asset / U-Boot) vs. Mainline Linux DTB (`/boot/dtb/`)

A critical point to avoid confusion during extraction and testing is that **two completely distinct artifacts both called "DTB" (*Device Tree Blob*)** coexist across these boards — and they are **not interchangeable**:

| Characteristic | Proprietary Factory DTB (`reserved` / Asset) | Mainline Linux DTB (`/boot/dtb/` / Armbian) |
| :--- | :--- | :--- |
| **Where it is stored** | Raw eMMC space inside the proprietary `reserved` partition (typically starting at `reserved + 4 MiB`, i.e., `40 MiB`), outside any MBR partition. | Regular `.dtb` file inside the **FAT32** filesystem of Partition 1 (`BOOT`), under `/boot/dtb/amlogic/meson-*.dtb`, selected via `fdtfile=` in `/boot/armbianEnv.txt`. |
| **Part of the installer asset?** | **Only in Method 2** (kept alongside `reserved`). In **Methods 1 and 3** it is completely erased/zeroed. | **Never.** Belongs strictly to the Armbian OS image, never to the `.conf` profile asset. |
| **Who reads it and why** | Read by **factory U-Boot** to parse the `partitions` node (secondary source of the Amlogic partition table) and the `unifykey` (`keyman`) node — and, in stock firmware, passed to Amlogic's legacy Android kernel (`Linux 3.14` / `4.9` / `5.4`). | Loaded into RAM by Armbian's `boot.scr` script and passed via `booti` exclusively to the **mainline Linux kernel (`6.x`)** to describe CPU, RAM, networking, USB, storage, and video. |
| **Compatibility** | Amlogic proprietary *vendor* tree (Android-specific nodes and bindings); **incompatible with mainline Linux kernels**. | Official *mainline* Linux kernel tree; **does not contain** the proprietary `partitions` node expected by stock U-Boot. |

*(Additional note: alongside those two, the compiled U-Boot binary itself — stage BL33 inside the FIP — may also embed a minimal internal control FDT to initialize its own bootloader drivers before reading eMMC.)*

> [!IMPORTANT]
> **Three direct practical consequences for your bench work:**
> 1. **Armbian's kernel never receives the `reserved` DTB:** when booting Armbian (from USB, SD, or eMMC), `boot.scr` reads `fdtfile=` from `armbianEnv.txt`, loads the mainline `.dtb` file from the FAT32 partition into RAM (`$dtb_mem_addr`), and boots Linux with it — ignoring any DTB stored in raw eMMC space.
> 2. **Erasing or zeroing `reserved` DTBs (Methods 1 and 3) does not leave Linux without a DTB:** removing `reserved` only affects the proprietary table seen by stock U-Boot; all peripheral detection in Armbian continues to come normally from `/boot/dtb/` on the `BOOT` partition.
> 3. **Never extract the `40 MiB` DTB from a dump/Android to use as `fdtfile=` in Armbian:** passing an Android *vendor* DTB to a mainline kernel prevents Linux from booting. In **Method 2**, factory DTB copies stay inside `reserved` **solely** so U-Boot `2015.01` can mount its internal table and locate the `env` partition.

### Interaction between the Amlogic table, `env`, and the FAT32 partition

- **On `2015.01` U-Boots (ATV A5, BTV B9, BTV E10)**: without the Amlogic table (`reserved` absent/zeroed), U-Boot **cannot find `env`** (`Using default environment` and `saveenv` fails with `get partition info failed`). Conversely, with the `dclone`-compacted table (with `data` at `132 MiB`), this U-Boot still reads MBR partition 1 (FAT32) normally → **use Method 2**.
- **On `2019.01` U-Boot (HTV H8)**: the opposite happens. As long as **either** source of the Amlogic table (EPT `MPT` or DTB inside `reserved`) is valid, `fatload mmc 1` queries the Amlogic table instead of MBR and fails with `Unrecognized filesystem type`. However, when **both** are zeroed (`magic faild MPT`, `no LPT source`), U-Boot falls back to MBR (seeing FAT32) **and** still reads/writes `env` at its fixed fallback offset (`116 MiB`) → **use Method 1 or Method 3**.

---

## 4. Asset Contract (6 Project Rules)

The main installer always runs Phase 1 in this sequence: **wipe → `wipefs` → asset injection → `fdisk`**.

Regardless of the wipe mode selected by the user in the installer, the entire area before the first partition (`0` up to `OFFSET_START`) is erased before the asset is written:

- **Auto (recommended)**: uses hardware-accelerated discard (`blkdiscard -z` or `blkdiscard`) on the whole disk when supported; otherwise wipes the start and end with `dd`, benchmarks write speed, and only wipes the rest if the disk is up to `24 GiB` and the operation completes within `10 minutes`.
- **Full**: wipes the entire disk (via hardware discard when supported, or zeroing every byte with `dd`).
- **Partial**: wipes only the first `1 GiB` (or up to `OFFSET_START`, if larger) and the last `500 MiB` of the disk — old data in the middle of the disk is left untouched.

Every asset published in the repository must obey the six rules below:

| # | Rule | Technical reason |
| :--- | :--- | :--- |
| **1** | **Fixed order `wipe → injection → fdisk`**: the asset is written verbatim at `ASSET_OFFSET` (`dd bs=512 seek=ASSET_OFFSET conv=notrunc,nocreat`) before partitioning. | If `fdisk` ran before an `ASSET_OFFSET=0` asset, the asset's zeroed sector 0 would erase the newly created MBR. |
| **2** | **End strictly before `LINUX_START_SECTOR`**: `(ASSET_OFFSET × 512) + asset_size ≤ LINUX_START_SECTOR × 512`. | `validate_layout()` checks this inequality before wiping and aborts installation if it overlaps the BOOT partition. |
| **3** | **Sector 0 exception (`bytes 0–511`)**: in `ASSET_OFFSET=0` assets, bytes `0–439` are zeroed and bytes `440–511` are rewritten by `fdisk`. From byte `512` (sector 1) onward nothing is touched. | Sector 0 belongs to the MBR table; the bootloader must begin at sector 1 (`0x200`). |
| **4** | **Zeroed sector `0` (hygiene policy)**: in `ASSET_OFFSET=0` assets, zero bytes `0–511` with `tools/clean_asset.sh sector0 asset.img` **before** computing `ASSET_SHA256` and confirm `sector 0 non-zero : 0 bytes` in `tools/scan_asset.py`. | On `GXL` and later, the bootloader starts at sector `1` and `fdisk` rewrites sector `0` during installation; thus residue there does **not** invalidate the asset, but zeroing keeps the file deterministic and avoids publishing memory garbage or an old donor MBR (manual equivalent: `dd if=/dev/zero of=asset.img bs=512 count=1 conv=notrunc` / `head -c 512 asset.img \| tr -d '\000' \| wc -c`). Does not apply when `ASSET_OFFSET > 0` (Method 1 `Envs Only` or SBC with `ASSET_OFFSET=1`); for `GXBB`/`S905`, see the warning in Section 2.1. |
| **5** | **Zero donor-unique data**: no UnifyKey containers (`AMLSECURITY`), no `ethaddr`/`serial`/`usid`, and no leftover blocks of old `env`. | Since the wipe erases the beginning of the target disk (including its keys), any key present in the asset would be cloned onto every installed device, causing MAC and identity collisions. |
| **6** | **U-Boot environment generated exclusively by the official `aml_autoscript`**: no manual UART typing and no intermediate reboot before extraction. | Guarantees the presence of the standardized `main`-branch boot variables and removal of legacy Android firmware variables (verified via `tools/scan_asset.py --dump-env` and manual inspection during PR review). |

### Mandatory naming convention

- **Full asset (Methods 2 and 3)**: profile `<board>.conf`, asset `uboot_<board>.img` (compressed as `uboot_<board>.img.gz`), and `BOARD_NAME="<Model> (<SoC>)"`.
- **Variables-only asset (Method 1)**: profile `<board>_envs_only.conf`, asset `uboot_<board>_envs_only.img[.gz]`, and `BOARD_NAME` necessarily ending with **`(Envs Only)`** — e.g., `"HTV H8 (S905X4) (Envs Only)"`.

---

## 5. Calculating `ASSET_OFFSET` and `LINUX_START_SECTOR`

The two profile parameters are independent: `ASSET_OFFSET` positions the **start** of the asset on eMMC; `LINUX_START_SECTOR` positions **partition 1 (BOOT)** after the **end** of the region written by the asset.

> [!NOTE]
> This section only presents the general architectural rule. The practical step-by-step guide on how to inspect addresses on the board and obtain each value during real extraction is detailed in each method's chapter ([Chapter 05 — Method 1](05-method-1-envs-only.md), [Chapter 06 — Method 2](06-method-2-ampart-dump.md), and [Chapter 07 — Method 3](07-method-3-zeroed-reserved.md)), and assembling the `.conf` file is documented in [Chapter 08](08-profile-configuration.md).

### 5.1 Calculating `ASSET_OFFSET`

- **Methods 2 and 3 (dump copied from eMMC byte `0`)**: `ASSET_OFFSET=0`.
  - If an `@AML` bootloader dump was extracted skipping leading sectors (e.g., with `skip=1`), the image start inside the file is `magic_pos - 16` and the eMMC sector offset must satisfy:
    `ASSET_OFFSET = (512 - image_start_in_asset) / 512`
    *(E.g., `@AML` at `0x210` → start at `0x200 = 512` → `ASSET_OFFSET = 0`; `@AML` at `0x010` → start at `0` → `ASSET_OFFSET = 1`.)*
  - On SoCs without a documented `@AML` magic (such as SC2 on HTV H8), always extract from byte `0` (`ASSET_OFFSET=0`) and validate booting on real hardware.
- **Method 1 (`Envs Only`)**: `ASSET_OFFSET` is the exact eMMC sector where the `env` block starts (e.g., `116 MiB × 2048 = 237568`).

### 5.2 Calculating `LINUX_START_SECTOR`

Project rule: round the end of the written region up to whole MiB, add a **`4 MiB` safety margin**, convert to sectors (`× 2048`), and enforce the **`128 MiB` (`262144` sectors) floor**:

```bash
ASSET="uboot_board.img"   # uncompressed file
ASSET_OFFSET=0            # in 512-byte sectors (e.g., 0 or 237568)

SIZE=$(stat -c %s "$ASSET")
END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
[ "$LINUX_START_SECTOR" -lt 262144 ] && LINUX_START_SECTOR=262144

echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
```

| Scenario | Math | `LINUX_START_SECTOR` |
| :--- | :--- | :--- |
| **Method 1 (`htv_h8_envs_only`)** | `ASSET_OFFSET = 237568` (`116 MiB`) + `8 MiB` asset = ends at `124 MiB`; `124 + 4 = 128 MiB` (`≥ 128 MiB`) | **`262144`** (`128 MiB`) |
| **Methods 2 and 3 (`atv_a5`, `btv_b9`, `btv_e10`, `htv_h8`)** | `ASSET_OFFSET = 0` + `132 MiB` asset = ends at `132 MiB`; `132 + 4 = 136 MiB` | **`278528`** (`136 MiB`) |
| **Installer Generic Mode (no profile)** | Built-in default `OFFSET_START` of `armbian-install-amlogic.sh` (`132 MiB` typical factory layout + `4 MiB` margin) | **`278528`** (`136 MiB`) |

---

[← Wiki Index](README.md) | [Next: 02 — UART / Serial Console Connection →](02-uart-and-serial.md)
