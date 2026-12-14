# 10 (Bonus) — Adding Amlogic SBCs on Dual-Partition Images (Theoretical Guide)

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/10-bonus-adding-sbcs.md)

[← Previous: 09 — Audit, Validation, and Troubleshooting](09-verification-and-testing.md) | [Wiki Index](README.md)

---

> [!WARNING]
> **Theoretical procedure — not yet tested on any physical SBC.**
>
> 1. **Theoretical basis from code inspection**: this entire guide (including the flow for `GXL` and later as well as the predicted `GXBB` exception) was deduced directly from reading official `armbian-install`, the `/usr/lib/u-boot/platform_install.sh` scripts in Armbian `linux-u-boot-*` packages, hexadecimal inspection of `u-boot.bin`, and the behavior of `armbian-install-amlogic.sh`. Use at your own risk, preferably watching the first boot over UART ([Chapter 02](02-uart-and-serial.md)).
> 2. **For local use only (SBC PRs are not accepted)**: this project focuses on consumer Amlogic devices originally shipped with Android. Because we do not own dedicated SBCs to validate hardware and standardize review criteria, the repository **does not accept pull requests adding SBC profiles**.

---

## 1. Overview and Prerequisites

Standard official Armbian images use a single (`ext4`) partition and already work properly with official `armbian-install`. The issue arises when you run a **custom image with a dual-partition layout** (`p1` FAT32 `BOOT` + `p2` `ext4` `ROOTFS`): official `armbian-install` recreates the disk with a single `ext4` partition (discarding the separate `BOOT` partition and writing an `/etc/fstab` without `/boot` on `vfat`). `armbian-install-amlogic` creates both partitions natively, copies each independently, and updates `/etc/fstab` and `rootdev=UUID=...` inside `armbianEnv.txt`.

On most SBCs without SPI NOR Flash configured for boot (such as the **Banana Pi M2 Pro**), Phase 1's wipe erases the start of the eMMC — so using `Generic` mode would leave the disk with no bootloader. Therefore, you need to generate a local `.conf` containing the mainline U-Boot extracted from the image itself.

### Prerequisites before starting

1. **Amlogic `GXL` (`S905X`) or newer SoC** (`S905X`, `S912`, `S905X2`/`S905Y2`, `S905X3`, `S922X`/`A311D` — see [Section 4.3](#43-predicted-theoretical-exception--gxbb-family-1st-generation-s905) for why 1st-generation `GXBB` / `S905` requires an extra step after the installer finishes).
2. **Source medium already dual-partitioned (`p1` FAT32 + `p2` `ext4`) with `boot.scr` + `armbianEnv.txt` on FAT32**: `armbian-install-amlogic` mounts `p1` and `p2` of the running system and updates `rootdev=UUID=...` strictly inside `armbianEnv.txt` (images relying solely on `extlinux.conf` or `boot.ini` without `armbianEnv.txt` do not get their UUID updated automatically).
3. **Free or disabled SPI NOR Flash**: if your SBC has an SPI chip carrying another bootloader (such as Petitboot), check the physical boot switch or SPI state so the eMMC is not bypassed.

---

## 2. Step by Step

On SBCs running Armbian's mainline U-Boot there is **no** `reserved` table, `AMLSECURITY` keys, `ampart`, or `aml_autoscript` (Chapters 03 through 07 do not apply): the clean bootloader binary is already packaged inside the image itself.

### Step 1 — Inspect `/usr/lib/u-boot/platform_install.sh` inside the image

With the SBC system running from external media (or with the image's `ext4` partition mounted on your Linux PC), read the U-Boot install script:

```bash
cat /usr/lib/u-boot/platform_install.sh
```

Across analyzed `meson64` images (`S905X`, `S905X2`/`S905Y2`, `S905X3`), the output follows this exact format:

```bash
DIR=/usr/lib/linux-u-boot-current-<board>
write_uboot_platform ()
{
    dd if=$1/u-boot.bin of=$2 bs=1 count=442 conv=fsync 2>&1;
    dd if=$1/u-boot.bin of=$2 bs=512 skip=1 seek=1 conv=fsync 2>&1
}
```

Note two values from this output:
- From `DIR=`: the directory containing **`u-boot.bin`** (always use the binary referenced inside `write_uboot_platform`, never `u-boot-dtb.img`).
- From the second line (`dd ... bs=512 skip=1 seek=1`): **`skip=1`** tells how many initial `512`-byte sectors to skip when slicing the file; **`seek=1`** tells which eMMC sector that slice must be written to — that becomes your **`ASSET_OFFSET`**. *(If your specific SBC uses another binary name or a different `skip`/`seek` in `512`-byte sectors, use the exact numbers printed in its `platform_install.sh`.)*

### Step 2 — Extract the asset from `u-boot.bin`

Source `DIR` and slice the binary starting at the exact sector specified by `skip` in Step 1:

```bash
# If running directly on the SBC:
source /usr/lib/u-boot/platform_install.sh
# (If inspecting the ext4 partition mounted on a PC, set DIR="/mount/path/usr/lib/linux-u-boot-...")

# 1. Extract from sector 1 (byte 512) to the end of u-boot.bin
dd if="$DIR/u-boot.bin" of=uboot_my_sbc.img bs=512 skip=1

# 2. Check byte size and verify the @AML header right at offset +0x0010
stat -c %s uboot_my_sbc.img
hexdump -C -n 64 uboot_my_sbc.img
```

Because sector `0` (the first `512` bytes) was skipped with `skip=1`, the `@AML` header (`40 41 4d 4c`, originally at `0x210`) now appears cleanly at `0x00000010` right after the 16-byte initial *nonce*:

```text
00000000  17 de e0 7e 88 15 7d f2  10 8e e5 61 07 07 68 ef  |...~..}....a..h.|
00000010  40 41 4d 4c f0 ff 00 00  40 00 01 01 00 00 00 00  |@AML....@.......|
```

### Step 3 — Obtain `ASSET_OFFSET` and compute `LINUX_START_SECTOR`

1. **`ASSET_OFFSET`**:
   This is the `seek=` value (in `512`-byte sectors) shown in `platform_install.sh`. For `bs=512 skip=1 seek=1`, **`ASSET_OFFSET=1`**: when the installer runs `dd if="$ASSET_FILE" of="$TARGET_DISK" bs=512 seek=1 conv=notrunc,nocreat`, it reproduces the exact write starting at sector `1` (`0x200`) without touching sector `0` (MBR).

   *(Equivalence with [Section 5.1 of Chapter 01](01-boot-and-layout.md#51-calculating-asset_offset): after slicing with `skip=1`, the `@AML` magic sits at `0x010`, so image start in the file is `0x010 - 0x010 = 0`, and `(512 - 0) / 512 = 1` → `ASSET_OFFSET=1`.)*

2. **`LINUX_START_SECTOR`**:
   The exact same project margin rule applies ([Section 5.2 of Chapter 01](01-boot-and-layout.md#52-calculating-linux_start_sector)): round the end of the asset up to whole MiB, add a **`4 MiB` safety margin**, and convert to sectors (`× 2048`). The only difference is the floor: on Android devices the floor is `262144` (`128 MiB`) to leave room for factory `reserved`/`env`, whereas on mainline SBCs that region does not exist and official `armbian-install` uses `FIRSTSECTOR=32768` (**`16 MiB`**). Since `validate_layout()` accepts any sector `>= 2048` past the end of the asset, use the **`32768`** floor:

   ```bash
   ASSET="uboot_my_sbc.img"
   ASSET_OFFSET=1            # seek= value (in 512 B sectors) observed in Step 1

   SIZE=$(stat -c %s "$ASSET")
   END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
   END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
   LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
   [ "$LINUX_START_SECTOR" -lt 32768 ] && LINUX_START_SECTOR=32768

   echo "ASSET_OFFSET=$ASSET_OFFSET"
   echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
   ```

   *(For a typical `~1` to `2 MiB` mainline `u-boot.bin`: `END_MIB = 2` → `(2 + 4) × 2048 = 12288` → the `16 MiB` floor kicks in → **`LINUX_START_SECTOR=32768`**. Should a board ship with a bootloader larger than `12 MiB`, the script raises the sector automatically to avoid overlapping `BOOT`.)*

---

## 3. Values to Gather and Note for Chapter 08

With the extracted file from Step 2 and both offsets from Step 3, note these **five pieces of information** in the exact same format as the previous methods:

| What to note now | Where you obtained it in this chapter | Illustrative example (Banana Pi M2 Pro) |
| :--- | :--- | :--- |
| **1. Extracted `.img` file** | Step 2 (`dd bs=512 skip=1`) | `uboot_bananapi_m2_pro.img` (`~1–2 MiB`) |
| **2. Method / Profile type** | Local SBC profile (identifier without `_envs_only` suffix) | Local use (`bananapi_m2_pro`) |
| **3. Model and SoC** | SBC identification | `Banana Pi M2 Pro` / `S905X3` |
| **4. `ASSET_OFFSET`** | Step 1 and Step 3 (`seek=` in `512 B` sectors) | `1` |
| **5. `LINUX_START_SECTOR`** | Step 3 (calculation with `32768` floor) | `32768` |

With these five notes in hand, follow [Chapter 08 — Profile Creation (`.conf`) and Asset Packaging](08-profile-configuration.md): there you will assemble `.conf` line by line (able to use `ASSET_SHA256=""` during the initial bench test and later seal `.img.gz` with the final hash) and inject it onto media with `install-to-device.sh`, `install-to-system.sh`, or `install-to-image.sh`.

---

## 4. Understanding the Technical Rationale Behind It

### 4.1 Why `u-boot.bin` instead of `u-boot-dtb.img`?

Inside `$DIR` other U-Boot build artifacts often exist:
- **`u-boot-dtb.img`** starts with bytes `27 05 19 56` (legacy `mkimage` header): it is only the unencrypted BL33 stage and does **not** boot from the Amlogic BootROM.
- **`u-boot.bin`** is already the complete FIP package packed in `u-boot.bin.sd.bin` format, ready for the BootROM, containing a `512`-byte leading block (`0x000–0x1FF`, for sector `0`) followed by the `@AML` image starting at byte `512` (`0x200` / sector `1`).

### 4.2 Why Armbian's first `dd` (`count=442`) is unnecessary from `GXL` onward

Official `armbian-install` creates partitions first (`parted`) and writes the bootloader last (`write_uboot_platform`). Because the partition table already exists at that stage, it writes `0..441` (`bs=1 count=442`), skips over the MBR partition table bytes (`442..511`), and writes the remainder starting at sector `1` (`skip=1 seek=1`).

In `armbian-install-amlogic`, Phase 1 runs **`wipe → wipefs → asset injection → fdisk` (`o`)**. As documented in [Section 2.2 of Chapter 01](01-boot-and-layout.md#22-sector-0-dosmbr-anatomy-and-fdisk-behavior), `fdisk`'s `o` command zeroes bytes `0..439` and writes the disk identifier and MBR table at `440..511`, **preserving everything from sector `1` (`byte 512`) onward intact**. Since on `GXL` (`S905X`) and later generations (`GXM`, `AXG`, `G12A`, `G12B`, `SM1`) the BootROM always reads eMMC starting at **sector `1` (`byte 512`)**, the first `442` bytes of sector `0` are ignored and only the portion from `skip=1` onward is needed.

### 4.3 Predicted theoretical exception — `GXBB` family (1st-generation `S905`)

As noted in [Section 2.1 of Chapter 01](01-boot-and-layout.md#21-where-the-bootrom-looks-for-the-bootloader), the **`GXBB` family (1st-generation `S905`, such as the Odroid C2)** is the sole documented exception: while reading SD cards from sector `1`, its BootROM reads **eMMC** starting at **sector `0` (`bytes 0..441`)**. Because `fdisk` runs after asset injection and zeroes bytes `0..439`, it is predicted that a `GXBB` SBC will require manually rewriting the first `440` bytes of `u-boot.bin` onto eMMC after the installer finishes (and before rebooting):

```bash
# Theoretical prediction exclusively for GXBB (1st-generation S905), after installer completion:
sudo dd if="$DIR/u-boot.bin" of=/dev/mmcblkX bs=1 count=440 conv=fsync
```

---

[← Previous: 09 — Audit, Validation, and Troubleshooting](09-verification-and-testing.md) | [Wiki Index](README.md)
