# 07 — Method 3: Dump up to `data` with Zeroed `reserved`

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/07-method-3-zeroed-reserved.md)

[← Previous: 06 — Method 2 (`ampart` Dump)](06-method-2-ampart-dump.md) | [Wiki Index](README.md) | [Next: 08 — Profile Creation (`.conf`) →](08-profile-configuration.md)

---

## Overview and Technical Motivation

**Method 3** is a variation of Method 2 created for devices whose U-Boot:
1. **Hides the MBR table whenever a valid Amlogic table exists**: when finding EPT (`MPT`) or DTB copies inside the `reserved` partition, U-Boot mounts the proprietary table (`Partition Type: AML`) and fails to load boot files from partition 1 (FAT32) with **`Unrecognized filesystem type`**.
2. **Has a fallback address for `env`**: even with no partition table and no DTB in `reserved`, it still reads and writes `env` at its fixed offset (`116 MiB`).

### Why zeroing the entire `reserved` partition is mandatory

Empirical hardware tests on the **HTV H8 (`SC2 / S905X4`, U-Boot `2019.01`)** demonstrated that U-Boot rebuilds the Amlogic table if **either** of the two sources inside `reserved` is still present:

| EPT (`MPT` at `36 MiB`) | DTB copies (`40 MiB+`) | U-Boot behavior on HTV H8 |
| :--- | :--- | :--- |
| Valid | Valid | **Fails** (`Unrecognized filesystem type` on FAT32) |
| Zeroed | Valid | **Fails** (rebuilds table from DTB) |
| Valid | Zeroed | **Fails** (uses `MPT` copy) |
| **Zeroed** | **Zeroed** | **Boots normally** (falls back to MBR and sees FAT32) |

Zeroing the full `64 MiB` of the `reserved` partition inside the asset file eliminates EPT, all factory DTB copies, and every donor `AMLSECURITY` key container in one stroke, keeping only the **FIP in the `user` area (`0–4 MiB`)** and the **clean `env` (`116–124 MiB`)**.

> [!NOTE]
> **Zeroing the `reserved` DTBs does not affect the Linux/Armbian DTB:** the DTBs erased here are strictly the proprietary factory U-Boot/Android trees (`40 MiB`), which are incompatible with mainline kernels. The actual DTB used by Armbian's Linux kernel is the mainline `.dtb` file located on the FAT32 `BOOT` partition (`/boot/dtb/`, selected via `fdtfile=` in `/boot/armbianEnv.txt`), which `boot.scr` loads straight into RAM on every boot — details in [Chapter 01 §3](01-boot-and-layout.md#factory-dtb-in-reserved-asset--u-boot-vs-mainline-linux-dtb-bootdtb).

### Practical difference between Method 3 and Method 1 on HTV H8

On the tested HTV H8 unit, both Method 1 (`htv_h8_envs_only.conf`) and Method 3 (`htv_h8.conf`) boot Armbian from eMMC:
- In **Method 1**, the `user` area receives no FIP and the BootROM falls back to `boot0` (`eMMC boot @ 1`).
- In **Method 3**, the validated FIP travels with the asset into the `user` area (`eMMC boot @ 0`). Because installer profiles are board-model-specific (and vendor DDRFIP binaries typically carry initialization support for multiple RAM chips used in that model), keeping the known FIP in the `user` area adds an extra safeguard if future board revisions/batches ship with different `boot0` behavior (a theoretical edge today, as on the measured unit `user` and `boot0` contain the exact same binary from sector 1 onward).

> [!WARNING]
> **Do not generalize Method 3 without testing.** On `2015.01` U-Boots (such as ATV A5), zeroing `reserved` breaks `env` lookup and DDR parameters (`Force loop cfg`). Even within the SC2 family, public reports (e.g., on `HK1 RBOX X4`) indicate boards that refuse to boot without the `partitions` node. Always keep the [Chapter 03](03-preparation-and-backups.md) backups before testing.

---

## Step by Step

### Step 1 — Obtain the raw `132 MiB` dump

Choose according to where you are right now:

#### Case A — You already have `uboot_board.img` extracted via [Method 2](06-method-2-ampart-dump.md)

You just tested Method 2 and the board failed with `Unrecognized filesystem type` trying to read FAT32: **reuse the exact same `uboot_board.img` file** and skip straight to **Step 2** below. *(Having run `tools/clean_asset.sh keys` earlier causes no issue, as the entire `reserved` partition will be zeroed next; if you want to keep the Method 2 file intact, make a copy with `cp uboot_board.img uboot_board_m3.img` and work on the copy.)*

#### Case B — You are starting directly with Method 3

Run the five items below in order. This is the same extraction procedure as Method 2, repeated here so this chapter can be followed standalone:

1. **Boot Armbian from USB applying Step 0, without rebooting.** Official scripts are in <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian> (`main` branch), already copied to the root of the USB drive's FAT32 partition per [Chapter 04 — Section 1](04-step0-uboot-env.md#1-preparing-the-boot-scripts-on-the-usb-drive). With UART open and only the USB drive plugged in, apply `aml_autoscript` via recovery button or the U-Boot prompt ([Chapter 04 — Section 2](04-step0-uboot-env.md#2-applying-aml_autoscript-on-the-device)) and wait for Armbian to boot. **Do NOT reboot the board from here until extraction is finished.**

2. **Identify the eMMC** (declare `E` in every new terminal session; it does not persist across reboots):

   ```bash
   lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
   E=/dev/mmcblk1    # confirm with lsblk above!
   ```

3. **Simulate table compaction and read offsets** (`--dry-run` only prints the result without writing to eMMC):

   ```bash
   sudo ampart "$E" --mode dclone data::-1:4 --dry-run
   ```

   Note only the `offset` (under `human`) of the `data` partition (e.g., `132 MiB`), used for `count=` in `dd` in item 5. The offsets and sizes of `reserved` and `env` will be read straight from the extracted file in Step 2.1. Column-by-column interpretation of this output is explained in [Chapter 06 — Step 2](06-method-2-ampart-dump.md#step-2--simulating-the-new-table-with-ampart---dry-run-and-reading-the-offsets).

4. **Apply the compacted table to eMMC** (without `--dry-run`, writes for real; the snippet below refuses to run if `E` is empty or matches the active OS disk):

   ```bash
   E=/dev/mmcblk1    # repeat declaration if you opened a new terminal

   if [ ! -b "$E" ]; then
       echo "ERROR: set E to the eMMC block device (e.g., E=/dev/mmcblk1)."
   elif [ "/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")" = "$E" ]; then
       echo "ERROR: $E is the disk currently running the OS! Aborted."
   else
       sudo ampart "$E" --mode dclone data::-1:4
       sudo ampart "$E"
   fi
   ```

5. **Extract from byte `0` up to the start of `data`** (`132 MiB`, or the `data` offset noted in item 3):

   ```bash
   E=/dev/mmcblk1    # repeat declaration if you opened a new terminal

   sudo dd if="$E" of=uboot_board.img bs=1M count=132 status=progress
   stat -c %s uboot_board.img    # expected for 132 MiB: 138412032 bytes
   ```

From here on, **all cleaning operations are run on `uboot_board.img`**, never on `$E`.

### Step 2 — Confirm offsets on the file and clean `reserved`, sector `0`, and `env` residue

#### 2.1 Read offsets directly from the extracted file using `ampart`

`ampart` also reads the partition table of an image file (read-only, making no changes). Run it on `uboot_board.img` **before cleaning** (while the `MPT` table is still present — applies to both Case A and Case B) to have on screen the exact numbers used in the next commands:

```bash
ampart uboot_board.img
```

Example expected output (column breakdown in [Chapter 06 — Step 2](06-method-2-ampart-dump.md#step-2--simulating-the-new-table-with-ampart---dry-run-and-reading-the-offsets)):

```text
ID| name        |  offset (hex)| human  |   size (hex)| human | masks
 0: bootloader               0   0.00M       400000   4.00M    0
    (GAP)                                   2000000  32.00M
 1: reserved           2400000  36.00M      4000000  64.00M    0
    (GAP)                                    800000   8.00M
 2: cache              6c00000 108.00M            0   0.00B    0
    (GAP)                                    800000   8.00M
 3: env                7400000 116.00M       800000   8.00M    0
    (GAP)                                    800000   8.00M
 4: data               8400000 132.00M    39bc00000  14.43G    4
```

Note the four values in MiB fed into the variables in the next block (if your table shows different numbers, use yours):

- **Start of `reserved`** (`RESERVED_MIB`, `offset` → `human` column): `36`
- **Size of `reserved`** (`RESERVED_SIZE_MIB`, `size` → `human` column): `64`
- **Start of `env`** (`ENV_MIB`, `offset` → `human` column): `116`
- **Size of `env`** (`ENV_SIZE_MIB`, `size` → `human` column): `8`

#### 2.2 Clean the file

Run the three `tools/clean_asset.sh` commands **on `uboot_board.img`** (the script only accepts regular files, checks signatures before writing, and never truncates the dump). The four numbers noted in item 2.1 go into the variables at the top:

```bash
IMG="uboot_board.img"
RESERVED_MIB=36         # start of reserved, in MiB (ampart)
RESERVED_SIZE_MIB=64    # size of reserved, in MiB (ampart)
ENV_MIB=116             # start of env, in MiB (ampart)
ENV_SIZE_MIB=8          # size of env, in MiB (ampart)

# 1. Zero the entire reserved partition: removes EPT, factory DTBs, and donor keys
tools/clean_asset.sh reserved "$IMG" "$RESERVED_MIB" "$RESERVED_SIZE_MIB"

# 2. Zero everything after active block 0 of the env partition
tools/clean_asset.sh env "$IMG" "$ENV_MIB" "$ENV_SIZE_MIB"

# 3. Zero sector 0 (bytes 0..511): hygiene before sector 1 (0x200)
tools/clean_asset.sh sector0 "$IMG"
```

#### Why each step above exists:
1. **`clean_asset.sh reserved "$IMG" 36 64`**: verifies beforehand that the `MPT` magic really is at `36 MiB` (or that all `64 MiB` are already zeroed, on re-runs) and zeroes the entire `reserved` region, aborting without touching the file if the offset is wrong (which is why you do **not** run `tools/clean_asset.sh keys` in Method 3).
2. **`clean_asset.sh env "$IMG" 116 8`**: on HTV H8 there was a second old Android environment block at `env + 64 KiB` (inert for booting, yet containing the donor's `serial`, `cpu_id`, and `ethaddr`). The script first validates the CRC32 of active block `0` at `116 MiB` to determine its exact size (`64 KiB` on Amlogic, probing `4..512 KiB`) and zeroes all remaining space across the `8 MiB`, ensuring zero unique leaks — aborting untouched if offset/CRC32 fails or redundant format is found.
3. **`clean_asset.sh sector0 "$IMG"`**: any raw dump can carry memory garbage or an old MBR in sector `0` (on HTV H8, words `0xdeadbeefdeadbeef` appeared in `0x000–0x1B1`); since `fdisk` overwrites sector `0` during installation, zeroing bytes `0–511` is standard hygiene policy (Rule 4 of the contract) — the script refuses to run, leaving the file untouched, in the cases listed in the [Chapter 09 troubleshooting table](09-verification-and-testing.md#3-troubleshooting) (file `< 1 MiB`, `env` at byte `0`, `@AML`/`"@ML "` in sector `0`, or all-zero sector `1`).

#### Immediate check of the cleaned file

```bash
tools/scan_asset.py --env "$ENV_MIB" --dump-env "$IMG"
```

Confirm that the report prints `sector 0 non-zero : 0 bytes`, `MPT at 36 MiB : no`, `key slots non-zero : 0 bytes`, `0 outside the bootloader area []`, `ethaddr`/`serial`/`usid : none`, `CRC ok`, `after block 0 : 0 non-zero bytes in the rest of the 8 MiB`, and the clean `aml_autoscript` variables.

---

## Expected UART Behavior and Known Impacts

When booting from eMMC with no USB drive connected after installing a Method 3 profile:

- **Success indicators in the UART log**:
  - `RD-0:0;CHK:0` and `eMMC boot @ 0` (FIP loaded from the `user` area, `boot_seq:0`).
  - `get_ptbl_rsv()...: magic faild MPT` and `dtb&rsv are not exist, no LPT source` (confirms no Amlogic partition table was mounted).
  - `_find_partition_by_name()...: do not find match in table env` immediately followed by `Loading Environment ... OK` (confirms `env` lookup via the fallback address).
  - Reading the MBR FAT32 partition with no `Unrecognized filesystem type`, executing `emmc_autoscript`, and booting the Linux kernel with `root=UUID=...` from eMMC.
- **Normal harmless warnings in this mode**: messages such as `"bcb_cmd" not defined`, `"common_dtb_load" not defined`, missing `misc`/`logo`/`odm_ext` partitions, and `keymanage_dts_parse ... not a fdt` are direct expected consequences of having no DTB/proprietary table in `reserved`.
- **Known impacts on the target device**:
  - Since the wipe + zeroed-`reserved` asset leave the `reserved` area clean on the installed device, any vendor UnifyKey entries previously stored in that area no longer exist (on HTV H8 the Ethernet MAC comes from secure register `sec_reg`, so it stays intact and unique).
  - Because `aml_autoscript` removes `update`, `upgrade_key`, and `usb_burning`, button-triggered *USB Burning Tool* flashing may not be invoked by U-Boot — keep UART access available when testing new boards.

---

## Values to Gather and Note for Chapter 08

With the `.img` file cleaned in Step 2, gather and note the **five pieces of information** below — Chapter 08 walks you through turning them into the `.conf` file:

1. **Cleaned `.img` file**: the output file from Step 2 with `reserved`, sector `0`, and excess `env` zeroed (e.g., `uboot_htv_h8.img`, `138,412,032 bytes` / `132 MiB` in standard layout).
2. **Method used**: **Method 3** (dump from byte `0` with zeroed `reserved`).
3. **Commercial brand/model and board SoC**: as labeled on the device and confirmed by the UART / Linux banner (e.g., `HTV H8` and `S905X4`).
4. **`ASSET_OFFSET` (in `512`-byte sectors)**: **`0`**, because the dump starts at the first byte of the eMMC.
5. **`LINUX_START_SECTOR` (in `512`-byte sectors)**: run the snippet below pointing at your `.img` file to compute the sector where partition 1 (`BOOT`) must start (asset end in MiB + `4 MiB` margin, honoring the `262144`-sector / `128 MiB` floor):

   ```bash
   ASSET="uboot_board.img"
   ASSET_OFFSET=0

   SIZE=$(stat -c %s "$ASSET")
   END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
   END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
   LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
   [ "$LINUX_START_SECTOR" -lt 262144 ] && LINUX_START_SECTOR=262144

   echo "ASSET_OFFSET=$ASSET_OFFSET"
   echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
   ```

   *(For the standard dump up to `data` at `132 MiB`, the math yields `(132 + 4) × 2048` = **`278528`** sectors, or `136 MiB`.)*

| What to note now | Where you obtained it in this chapter | Real example (HTV H8) |
| :--- | :--- | :--- |
| **1. Cleaned `.img` file** | Steps 1 and 2 (`dd` + `tools/clean_asset.sh`) | `uboot_htv_h8.img` (`132 MiB`) |
| **2. Extraction method** | This chapter | Method 3 (dump from byte `0` without `reserved`) |
| **3. Model and SoC** | Board label / UART | `HTV H8` / `S905X4` |
| **4. `ASSET_OFFSET`** | Copy start in Step 1 (byte `0`) | `0` |
| **5. `LINUX_START_SECTOR`** | Calculation above on `.img` size | `278528` |

With these five notes in hand, proceed to [Chapter 08 — Profile Creation (`.conf`) and Asset Packaging](08-profile-configuration.md).

---

[← Previous: 06 — Method 2 (`ampart` Dump)](06-method-2-ampart-dump.md) | [Wiki Index](README.md) | [Next: 08 — Profile Creation (`.conf`) →](08-profile-configuration.md)
