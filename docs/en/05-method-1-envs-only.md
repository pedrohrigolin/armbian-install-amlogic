# 05 — Method 1: U-Boot Variables Only (`Envs Only`)

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/05-method-1-envs-only.md)

[← Previous: 04 — Step 0 (`aml_autoscript`)](04-step0-uboot-env.md) | [Wiki Index](README.md) | [Next: 06 — Method 2 (`ampart` Dump) →](06-method-2-ampart-dump.md)

---

## Overview

**Method 1** produces a compact **`8 MiB`** asset containing exclusively the U-Boot environment (`env`) region.

- **How it works**: after zeroing the entire eMMC `user` area (`/dev/mmcblkX`), the SoC falls back to booting from the factory bootloader preserved in the hardware partitions `boot0`/`boot1` (`eMMC boot @ 1`). When you apply `aml_autoscript`, `saveenv` writes only the `env` block onto an otherwise all-zero disk — letting `tools/find_nonzero.py` map the exact sector where non-zero data begins and ends without guessing addresses or hunting for variable names in the dark.
- **Board requirements**: the U-Boot residing in `boot0`/`boot1` must (1) boot normally with no FIP or factory DTB in the `user` area, and (2) write and re-read `env` at a fixed fallback address when no Amlogic partition table is present.
- **Validated devices so far**: **HTV H8 (`SC2 / S905X4`, profile `htv_h8_envs_only.conf`)**. Boards with U-Boot `2015.01` (such as ATV A5, BTV B9, and BTV E10) fail to persist variables without a partition table and must use [Method 2](06-method-2-ampart-dump.md).

> [!NOTE]
> **Do not confuse the factory DTB in `user`/`reserved` with the mainline Linux DTB:** saying above that the `user` area holds no DTB refers strictly to Amlogic's proprietary vendor DTB formerly stored inside `reserved` (`40 MiB`) for stock U-Boot/Android. The DTB used by Armbian's Linux kernel is an independent `.dtb` file stored on the FAT32 `BOOT` partition (`/boot/dtb/`, configured via `fdtfile=` in `armbianEnv.txt`) and continues to be loaded into RAM normally by `boot.scr` — see the full comparison in [Chapter 01 §3](01-boot-and-layout.md#factory-dtb-in-reserved-asset--u-boot-vs-mainline-linux-dtb-bootdtb).

---

## Step by Step

Make sure you have already completed all backups in Section 3 of [Chapter 03](03-preparation-and-backups.md) and confirmed variable `E` (e.g., `E=/dev/mmcblk1`).

### Step 1 — Zero the entire eMMC `user` area

While running Armbian from the USB drive, fill the entire `user` area with zeros:

```bash
E=/dev/mmcblk1    # confirm with lsblk before executing!

if [ ! -b "$E" ]; then
    echo "ERROR: set E to the eMMC block device (e.g., E=/dev/mmcblk1)."
elif [ "/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")" = "$E" ]; then
    echo "ERROR: $E is the disk currently running the OS! Aborted."
else
    sudo dd if=/dev/zero of="$E" bs=4M status=progress conv=fsync,nocreat
fi
```

Hardware partitions `${E}boot0` and `${E}boot1` remain untouched. From this point onward, **every byte in the `user` area is `0x00`**.

> [!TIP]
> **Fast alternative (`blkdiscard -z`)**: on boards whose eMMC chip and kernel support `BLKZEROOUT`, `sudo blkdiscard -z "$E"` can zero the `user` area in seconds while guaranteeing `0x00` reads. **Never use `blkdiscard` without `-z` in this method**: on eMMC chips with `ERASED_MEM_CONT=1`, discarded blocks read back as `0xFF` instead of `0x00`, causing `tools/find_nonzero.py` to flag every sector as non-zero. When in doubt, stick to `dd` above.

### Step 2 — Apply Step 0 (`aml_autoscript`) without rebooting

Power off the device completely (`sudo poweroff` and unplug the power cord). Then power it back on with UART open and **only the Armbian USB drive** plugged in:

1. The BootROM fails the zeroed `user`-area check (`CHK:1`) and loads U-Boot from `boot0` (`eMMC boot @ 1`).
2. With an empty `user` area, one of two things will happen:
   - **Automatic execution**: U-Boot detects `bad CRC` in `env` / no OS on eMMC (e.g., `try upgrade as booting failure`, observed on HTV H8), searches for and runs `aml_autoscript` from the USB drive automatically, writes the new variables, and boots Armbian; **or**
   - **Halt / boot failure**: U-Boot does not execute the script on its own, requiring manual invocation.
   - **Recommendation**: even on boards that run it automatically, **it is best to interrupt autoboot over UART (`Enter`/`Space`) and run `aml_autoscript` manually** (Option B in [Chapter 04 — Step 0](04-step0-uboot-env.md#2-applying-aml_autoscript-on-the-device): `usb reset` → `fatload usb 0 $loadaddr aml_autoscript` → `autoscr $loadaddr`), keeping full control of the process and visually confirming the official banner and `saveenv` in the log.
3. `aml_autoscript` saves the environment (`saveenv`) and calls `run start_autoscript`, booting Armbian straight from the USB drive. **Do NOT reboot the board now** — extract the file first in Step 3 while the newly written `env` is still 100% clean.

### Step 3 — Map non-zero ranges, extract the asset, and audit (before any reboot)

With Armbian running from the USB drive right after Step 2 — **without mounting, partitioning, or writing anything to `$E`** — proceed through three explicit actions:

#### 3.1 Map where data stops being zero and returns to zero

Because you powered the board off and back on in Step 2, `$E` is no longer set in this new terminal session. Re-check the eMMC with `lsblk`, set `E` again, and run the read-only scanner `tools/find_nonzero.py` (by default it scans the first `256 MiB` of the eMMC aligned to `512-byte` sectors without changing a single byte):

```bash
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
E=/dev/mmcblk1    # confirm with lsblk in this new session!
sudo tools/find_nonzero.py "$E"
```

Real example on HTV H8:

```text
=== /dev/mmcblk1: scanned 256.00 MiB (524288 sectors of 512 bytes)
  Found 1 non-zero range(s):

  [1] Non-zero sectors : 237568 .. 237573  (back to zero at sector 237574)
      Offset on disk   : 0x07400000 .. 0x07400bff  (116.0000 MiB .. 116.0029 MiB)
      Non-zero span    : 6 sector(s) (3072 bytes)
      Profile values (8 MiB / 16384 sectors from start):
        ASSET_OFFSET=237568
        LINUX_START_SECTOR=262144
      Suggested dd command:
        sudo dd if=/dev/mmcblk1 of=uboot_<board>_envs_only.img bs=512 skip=237568 count=16384 status=progress
```

- **Write down `ASSET_OFFSET` and `LINUX_START_SECTOR` right now** from `Profile values` before proceeding to Step 4 (the reboot test will clear your terminal screen and you will use both numbers in `.conf`).
- **If it prints `Found 0 non-zero ranges`**: `saveenv` wrote nothing to the `user` area — restore your backup and move to [Method 2](06-method-2-ampart-dump.md).
- **If more than one range is listed** (for example, 1 residual sector written by the bootloader at sector `0` and another range at `116 MiB`): both appear numbered on screen (`[1]`, `[2]`, ...), so early residue cannot mask the real environment.

#### 3.2 Manually extract the `8 MiB` (`16384` sectors of 512 B)

Copy and run the `dd` command printed on the scanner's `Suggested dd command` line (adjusting only the output filename in `of=` — note that `skip=` uses the exact `ASSET_OFFSET` value shown above, e.g., `237568`):

```bash
E=/dev/mmcblk1    # repeat if you opened a new terminal

sudo dd if="$E" of=uboot_board_envs_only.img bs=512 skip=237568 count=16384 status=progress
stat -c %s uboot_board_envs_only.img    # expected: 8388608 bytes (8 MiB)
```

*(Using `bs=512` matches the installer's `dd bs=512 seek=$ASSET_OFFSET` alignment; keeping `count=16384` covers the standard `8 MiB` `env` partition size, preserving the `64 KiB` required by U-Boot's CRC32 calculation while the trailing zeros compress down to ~10 KiB in `.img.gz`.)*

#### 3.3 Immediately audit the extracted file (before rebooting)

Before rebooting or continuing, check the newly extracted file immediately with `tools/scan_asset.py --env 0 --dump-env` (or `strings` for a quick check before copying to your PC):

```bash
tools/scan_asset.py --env 0 --dump-env uboot_board_envs_only.img
```

Confirm the output shows `64 KiB block, ... CRC ok`, `after block 0 : 0 non-zero bytes in the rest of the 8 MiB`, `ethaddr`/`serial`/`usid : none`, and that all printed variables belong to the `main`-branch `aml_autoscript` (`bootcmd=run start_autoscript`, `start_autoscript`, `start_emmc_autoscript`, `start_usb_autoscript`, `bootdelay=1`, etc.).

*(Quick console alternative without Python/scripts:)*

```bash
strings uboot_board_envs_only.img
```

If the file does not contain those variables (or if you accidentally picked a residual range), check the next range listed by `find_nonzero.py`. Immediately copy the validated `uboot_board_envs_only.img` to a safe location.

### Step 4 — Mandatory reboot persistence test

Finding `env` in Step 3 proves that `saveenv` wrote to the eMMC, yet you still must prove that on a cold reboot U-Boot in `boot0` **reads back that same address** instead of ignoring it:

1. Run `sudo reboot` and interrupt autoboot over UART.
2. At the U-Boot prompt, run:

   ```text
   printenv bootcmd
   ```

3. **Expected result**: `bootcmd=run start_autoscript` (and in the early boot log before the prompt: `Loading Environment ... OK`, with no `Using default environment`).
   - **If it passed**: the board supports Method 1! Because you already extracted `uboot_<board>_envs_only.img` **before** this reboot (in Step 3), the saved file was not polluted by display variables written during this second boot.
   - **If the variables vanished** (`Using default environment`): this board's bootloader cannot locate `env` without the Amlogic table. Discard the extracted file, restore the full eMMC backup ([Chapter 03](03-preparation-and-backups.md#41-standard-recovery--restoring-the-dd-backup-from-usb)), and use [Method 2](06-method-2-ampart-dump.md).

---

## Values to Gather and Note for Chapter 08

With extraction and the persistence test done, do not worry about `.conf` syntax yet. Simply gather and note these **five pieces of information** obtained here — Chapter 08 shows exactly where each one goes:

1. **Extracted & validated `.img` file from Step 3**: path to the `8 MiB` (`8,388,608-byte`) file saved before rebooting (e.g., `uboot_htv_h8_envs_only.img`).
2. **Method used**: note that this asset came from **Method 1 (`Envs Only`)** (which triggers a mandatory naming suffix rule in the next chapter).
3. **Commercial brand/model and board SoC**: as labeled on the device and confirmed by the UART / Linux banner in earlier chapters (e.g., `HTV H8` and `S905X4`).
4. **`ASSET_OFFSET` (in `512`-byte sectors)**: the starting sector noted under `Profile values` in `tools/find_nonzero.py` output in Step 3.1 (e.g., `237568`).
5. **`LINUX_START_SECTOR` (in `512`-byte sectors)**: also already noted from `LINUX_START_SECTOR=` in `tools/find_nonzero.py` output in Step 3.1. To verify it manually in the terminal from the extracted file and `ASSET_OFFSET`:

   ```bash
   ASSET="uboot_board_envs_only.img"
   ASSET_OFFSET=237568       # starting sector reported by tools/find_nonzero.py

   SIZE=$(stat -c %s "$ASSET")
   END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
   END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
   LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
   [ "$LINUX_START_SECTOR" -lt 262144 ] && LINUX_START_SECTOR=262144

   echo "ASSET_OFFSET=$ASSET_OFFSET"
   echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
   ```

   *(On HTV H8: starts at `237568` (`116 MiB`) + `8 MiB` file = ends at `124 MiB` → `124 + 4 = 128 MiB` → `262144` sectors.)*

| What to note now | Where you obtained it in this chapter | Real example (HTV H8) |
| :--- | :--- | :--- |
| **1. Extracted `.img` file** | Step 3.2 (`dd bs=512 count=16384`) | `uboot_htv_h8_envs_only.img` (`8 MiB`) |
| **2. Extraction method** | This chapter | Method 1 (`Envs Only`) |
| **3. Model and SoC** | Board label / UART | `HTV H8` / `S905X4` |
| **4. `ASSET_OFFSET`** | Step 3.1 (`tools/find_nonzero.py`) | `237568` |
| **5. `LINUX_START_SECTOR`** | Step 3.1 (`tools/find_nonzero.py` or math above) | `262144` |

With these five notes in hand, proceed to [Chapter 08 — Profile Creation (`.conf`) and Asset Packaging](08-profile-configuration.md).

---

[← Previous: 04 — Step 0 (`aml_autoscript`)](04-step0-uboot-env.md) | [Wiki Index](README.md) | [Next: 06 — Method 2 (`ampart` Dump) →](06-method-2-ampart-dump.md)
