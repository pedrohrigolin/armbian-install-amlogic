# 06 — Method 2: Dump up to `data` with Key Cleaning (`ampart`)

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/06-method-2-ampart-dump.md)

[← Previous: 05 — Method 1 (`Envs Only`)](05-method-1-envs-only.md) | [Wiki Index](README.md) | [Next: 07 — Method 3 (Zeroed `reserved`) →](07-method-3-zeroed-reserved.md)

---

## Overview

**Method 2** reorganizes the proprietary Amlogic partition table using `ampart` to remove the Android system partitions (`system`, `vendor`, `product`, `odm`, etc.) and place the start of `data` immediately after `env` (`132 MiB`). It then extracts a continuous slice from byte `0` up to the start of `data` and strips the donor device's unique key containers (`AMLSECURITY`).

- **Why it is needed**: on Amlogic `2015.01` U-Boot generations, without a valid partition table in the `reserved` region, the bootloader cannot locate the `env` partition (`Using default environment` and `saveenv` failure) or loses initialization parameters required at boot. With the `dclone`-compacted table, U-Boot locates `env` normally at `116 MiB` while still seeing MBR partition 1 (FAT32) created by the installer.
- **Devices validated with this method**: **ATV A5 (`SM1 / S905X3`)**, **BTV B9 (`GXL / S905X`)**, and **BTV E10 (`G12A / S905X2`)**.

---

## Step by Step

Make sure you have completed all mandatory backups in Section 3 of [Chapter 03](03-preparation-and-backups.md) and have `ampart` installed in the USB drive system.

### Step 1 — Apply Step 0 (`aml_autoscript`) without rebooting

Follow [Chapter 04 — Step 0](04-step0-uboot-env.md): apply the official `aml_autoscript` (<https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>, `main` branch, already copied to the USB drive) via recovery button or UART and wait for Armbian to boot straight from the USB drive **without rebooting the board**, keeping the newly written `env` clean.

### Step 2 — Simulating the new table with `ampart --dry-run` and reading the offsets

*(Official reference for `ampart` modes and syntax: <https://github.com/7Ji/ampart/tree/master/doc> and complementary posts on the author's blog at <https://7ji.github.io/>.)*

With Armbian running from the USB drive, simulate partition compaction by passing `--dry-run` (which only computes and displays the resulting layout without touching the eMMC):

```bash
E=/dev/mmcblk1    # confirm with lsblk!
sudo ampart "$E" --mode dclone data::-1:4 --dry-run
```

> [!WARNING]
> Without the `--dry-run` flag, `ampart --mode dclone` **writes immediately** to the eMMC (updating both EPT and DTB copies). Always check the simulation output first.

On the tested boards, `ampart` prints the structure below:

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

#### How to read each column and extract the numbers for the next steps:

| Column / Value | Practical meaning |
| :--- | :--- |
| `offset (hex)` / `human` | Exact partition start position on eMMC (dividing the hex offset by `0x100000` converts bytes to MiB: `0x2400000 = 36 MiB`, `0x7400000 = 116 MiB`, `0x8400000 = 132 MiB`). |
| `size (hex)` / `human` | Partition size (`0x4000000 = 64 MiB` for `reserved`; `0x800000 = 8 MiB` for `env`; `0` for `cache`). |
| `(GAP)` | Internal gaps required by Amlogic's partition layout (`32 MiB` after `bootloader` and `8 MiB` between subsequent partitions). They are already baked into the following offsets; do not add them manually. |
| **Start of `reserved` (`36`)** | `<reserved_MiB>` argument passed to `tools/clean_asset.sh keys`. |
| **Start and size of `env` (`116` and `8`)** | Arguments for `env` audit/cleaning (`116 × 2048 = 237568` sectors). |
| **Start of `data` (`132`)** | Number of MiB (`count=132`) to extract with `dd` starting from byte `0` — captures `bootloader`, `reserved`, `env`, and all intermediate gaps, stopping right before the data area. |

*(If `ampart` reports `reserved`, `env`, or `data` at offsets different from `36`, `116`, and `132` on your board, substitute the real numbers from your table in all commands below.)*

> [!NOTE]
> **The DTB inside `reserved` is not the mainline Linux DTB:** the DTB copies updated by `ampart` inside `reserved` (`40 MiB`) are proprietary factory (*vendor*) trees, retained in the Method 2 asset **solely** so U-Boot `2015.01` can parse its internal table (`partitions`) and locate the `env` partition. When booting Armbian, `boot.scr` completely ignores that `reserved` DTB and loads into RAM the mainline `.dtb` file from the FAT32 `BOOT` partition (`fdtfile=` in `/boot/armbianEnv.txt`) — never try to extract the `reserved` DTB for use in `armbianEnv.txt`. See the full comparison in [Chapter 01 §3](01-boot-and-layout.md#factory-dtb-in-reserved-asset--u-boot-vs-mainline-linux-dtb-bootdtb).

### Step 3 — Apply the table to eMMC

Remove `--dry-run` to write the new table and list the final layout to confirm:

```bash
E=/dev/mmcblk1    # repeat if you opened a new terminal

if [ ! -b "$E" ]; then
    echo "ERROR: set E to the eMMC block device (e.g., E=/dev/mmcblk1)."
elif [ "/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")" = "$E" ]; then
    echo "ERROR: $E is the disk currently running the OS! Aborted."
else
    sudo ampart "$E" --mode dclone data::-1:4
    sudo ampart "$E"
fi
```

### Step 4 — Extract from byte `0` up to the start of `data`

Extract exactly the first `132 MiB` (or the `data` offset shown in Step 2):

```bash
E=/dev/mmcblk1    # repeat if you opened a new terminal

sudo dd if="$E" of=uboot_board.img bs=1M count=132 status=progress
stat -c %s uboot_board.img    # expected for 132 MiB: 138412032 bytes
```

From here on, **all cleaning operations are run on the file `uboot_board.img`**, never on `$E`.

### Step 5 — Confirm the offsets on the extracted file with `ampart`

`ampart` also reads the partition table straight from an image file (read-only, making no changes), letting you verify the exact numbers before running any cleaning:

```bash
ampart uboot_board.img
```

Confirm the three values in MiB fed into Step 6 commands (if your table shows different numbers, use your table's real values):

- **Start of `reserved`** (`offset` → `human` column): `36` (used in `clean_asset.sh keys`)
- **Start of `env`** (`offset` → `human` column): `116` (used in `clean_asset.sh env` and `scan_asset.py --env`)
- **Size of `env`** (`size` → `human` column): `8` (used in `clean_asset.sh env`)

### Step 6 — Remove UnifyKey (`AMLSECURITY`) keys and donor residue

Inside the `reserved` partition, right after the first `16 KiB` occupied by the EPT table (`MPT`), the firmware stores UnifyKey containers signed with `AMLSECURITY` holding factory-unique data from the donor unit (`mac`, `usid`, `mac_wifi`, `mac_bt`, Widevine/HDCP keys). Some boards keep a single copy at `+16 KiB` (ATV A5, BTV E10) while others keep **two copies** at `+16 KiB` and `+272 KiB` (BTV B9).

Run the cleaner passing the `reserved` start offset in MiB (`36`):

```bash
tools/clean_asset.sh keys uboot_board.img 36
```

The script enforces three automatic checks:
1. Verifies that the first 3 bytes at `36 MiB` are `MPT` (otherwise aborts without modifying the file).
2. Preserves the first `16 KiB` (`MPT`) intact, locates every `AMLSECURITY` signature within the first `1 MiB` of `reserved`, and zeroes `256 KiB` (`262,144 bytes`) starting from each container found.
3. Re-scans the region after `sync` and exits with error if any signature remains.

For additional hygiene, strip any old Android environment copies after active block `0` of the `env` partition (`116 MiB`, size `8 MiB`) and zero bytes `0..511` (sector `0`) of the file:

```bash
tools/clean_asset.sh env uboot_board.img 116 8
tools/clean_asset.sh sector0 uboot_board.img
```

*(The `env` mode first verifies the CRC32 of the active block at `116 MiB` to detect its exact size — typically `64 KiB` on Amlogic — and only then zeroes the rest of the `8 MiB`; if the offset or CRC32 is invalid, or if redundant `env` format is detected, it aborts without touching the file. The `sector0` mode strips any old MBR or memory garbage before sector `1`, since `fdisk` overwrites sector `0` during installation — and refuses to run, leaving the file untouched, if it does not look like a full `ASSET_OFFSET=0` dump: file smaller than `1 MiB`, valid `env` at byte `0` (Method 1), `@AML` signature at `0x10` or `"@ML "` at `0x00` (bootloader already at sector `0`), or an all-zero sector `1`.)*

#### Immediate check before leaving this session

While the board is still in the clean boot with no intermediate reboot, inspect the extracted file using `scan_asset.py`:

```bash
tools/scan_asset.py --env 116 --dump-env uboot_board.img
```

Confirm that the report displays `sector 0 non-zero : 0 bytes`, `key slots non-zero : 0 bytes`, `0 outside the bootloader area []`, `ethaddr`/`serial`/`usid : none`, `CRC ok`, `after block 0 : 0 non-zero bytes in the rest of the 8 MiB`, and the clean variables from `aml_autoscript`.

---

## Values to Gather and Note for Chapter 08

With extraction and the three cleaning stages (`clean_asset.sh keys`, `clean_asset.sh env`, and `clean_asset.sh sector0`) complete, gather and note the **five pieces of information** below — Chapter 08 walks you through turning them into the `.conf` file:

1. **Extracted & cleaned `.img` file**: the file generated in Step 4 and cleaned in Step 6 (e.g., `uboot_atv_a5.img`, `138,412,032 bytes` / `132 MiB` in standard layout).
2. **Method used**: **Method 2** (full dump from byte `0` preserving the table in `reserved`).
3. **Commercial brand/model and board SoC**: as labeled on the device and confirmed by the UART / Linux banner (e.g., `ATV A5` and `S905X3`).
4. **`ASSET_OFFSET` (in `512`-byte sectors)**: **`0`**, because `dd` in Step 4 copied starting at the first byte of the eMMC.
5. **`LINUX_START_SECTOR` (in `512`-byte sectors)**: run the snippet below pointing at your `.img` file to compute the exact sector where partition 1 (`BOOT`) should start (asset end in MiB + `4 MiB` margin, honoring the `262144`-sector / `128 MiB` floor):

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

| What to note now | Where you obtained it in this chapter | Real example (ATV A5) |
| :--- | :--- | :--- |
| **1. Cleaned `.img` file** | Steps 4 through 6 (`dd` + `tools/clean_asset.sh`) | `uboot_atv_a5.img` (`132 MiB`) |
| **2. Extraction method** | This chapter | Method 2 (dump from byte `0`) |
| **3. Model and SoC** | Board label / UART | `ATV A5` / `S905X3` |
| **4. `ASSET_OFFSET`** | Copy start in Step 4 (byte `0`) | `0` |
| **5. `LINUX_START_SECTOR`** | Calculation above on `.img` size | `278528` |

With these five notes in hand, move to [Chapter 08 — Profile Creation (`.conf`) and Asset Packaging](08-profile-configuration.md) to set up a bench testing profile and validate real eMMC installation ([Chapter 09](09-verification-and-testing.md)):

- If the board boots normally from eMMC (`eMMC boot @ 0` and loads `emmc_autoscript`), Method 2 is approved — just seal the final profile in Chapter 08!
- If during eMMC boot U-Boot fails to read the FAT32 partition with **`Unrecognized filesystem type`** (and `part list mmc 1` shows `Partition Type: AML`), the Amlogic table kept in `reserved` is hiding MBR on this U-Boot build — return to [Chapter 07 — Method 3 (Zeroed `reserved`)](07-method-3-zeroed-reserved.md) reusing the exact same extracted dump.

---

[← Previous: 05 — Method 1 (`Envs Only`)](05-method-1-envs-only.md) | [Wiki Index](README.md) | [Next: 07 — Method 3 (Zeroed `reserved`) →](07-method-3-zeroed-reserved.md)
