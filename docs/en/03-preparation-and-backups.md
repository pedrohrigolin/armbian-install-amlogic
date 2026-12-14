# 03 — Preparation, Backups, and Recovery Options

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/03-preparation-and-backups.md)

[← Previous: 02 — UART / Serial Console](02-uart-and-serial.md) | [Wiki Index](README.md) | [Next: 04 — Step 0 (`aml_autoscript`) →](04-step0-uboot-env.md)

---

All extraction methods share the same hardware preparation, the same set of backups, and the same recovery plan. Read this entire chapter — especially the recovery options in [Section 4](#4-recovery-options-know-before-starting) — before performing any write to the eMMC.

## 1. Prerequisites

1. **Tested `3.3V` UART serial connection logging to a file** — see the complete guide on wiring, baudrates (`115200` / `921600`), and tools (`picocom`, `picocom-launcher`, etc.) in [Chapter 02 — UART / Serial Console Connection](02-uart-and-serial.md).
2. **A single USB drive (or SD card)** plugged into the device, flashed with an Armbian image that already boots properly on the board from external media and has free space for backups (or transfer backups over the network via `ssh`). Keeping only one USB storage medium plugged in prevents U-Boot from picking the wrong `usb 0` device.
3. **Official project boot scripts**: on your computer, copy the compiled scripts (`aml_autoscript`, `emmc_autoscript`, `s905_autoscript`) from the `main` branch of <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian> to the **root of the FAT32 (`BOOT`) partition** of your Armbian USB drive — see how to boot with them without modifying the eMMC prematurely in [Section 3.1](#31-booting-from-the-usb-drive-for-the-first-time-without-altering-the-stock-env) and full details in [Chapter 04](04-step0-uboot-env.md).
4. **[`ampart`](https://github.com/7Ji/ampart) utility** compiled inside Armbian running from the USB drive (needed for Methods 2 and 3; requires network access on the board or a pre-copied binary):

   ```bash
   sudo apt-get update && sudo apt-get install -y git build-essential python3
   git clone https://github.com/7Ji/ampart.git
   cd ampart && make && sudo make install
   ```

5. **Utilities from this repository's `tools/` directory** (`find_nonzero.py`, `clean_asset.sh`, `scan_asset.py`): while still on your computer, copy `tools/` onto the `ext4` (`ROOTFS`) partition of the USB drive (or send it later over the network with `scp -r tools/ user@<board-ip>:~/`). `find_nonzero.py` runs directly on the board during Method 1; `clean_asset.sh` and `scan_asset.py` can run either on the board or on your computer after transferring the extracted `.img` via `scp`.

---

## 2. Prior Cleanup in Android Recovery (Recommended)

If stock Android is still functional on the donor device, it is **recommended (though not mandatory)** to enter the factory recovery menu before starting the steps below and run all available wipe options (*Wipe data / factory reset* and *Wipe cache partition*). This reduces leftover user data on the eMMC before backup and extraction.

---

## 3. First USB Boot, eMMC Identification, and Mandatory Backups

### 3.1 Booting from the USB drive for the first time without altering the stock `env`

On a device still running stock Android, normal power-on boots Android from eMMC; pressing the physical recovery button while `main`'s `aml_autoscript` is on the USB drive causes U-Boot to execute the script and write (`saveenv`) the new environment **before** you take backups.

To boot Armbian from the USB drive **without writing a single byte to the eMMC**, keep UART open ([Chapter 02](02-uart-and-serial.md)), plug in only the Armbian USB drive, interrupt autoboot in the serial terminal (`Enter` or `Space`), and load **`s905_autoscript` directly into RAM**:

```text
usb start
for usbdev in 0 1 2 3; do if fatload usb ${usbdev} 1020000 s905_autoscript; then setenv devtype usb; setenv devnum ${usbdev}; autoscr 1020000; fi; done
```

*(If your board's U-Boot lacks `autoscr`, replace `autoscr 1020000` with `source 1020000`. If you cannot use UART on this first boot and instead boot via the physical recovery button, the backups below still preserve the bootloader, `boot0`, `boot1`, and `reserved` completely — only the `env` block inside `backup_emmc_full.img.gz` will already contain the standardized variables instead of stock Android's original environment.)*

*(Likewise, if you used Option 2 in [Chapter 02 §6.1](02-uart-and-serial.md#61-when-the-firmware-ships-with-bootdelay0) — the minimal `aml_autoscript` to unlock `bootdelay` — that script already ran `saveenv`, so the `env` inside `backup_emmc_full.img.gz` will contain the modified `bootdelay` instead of the untouched factory value; everything else, such as the bootloader, `boot0`, `boot1`, and `reserved`, remains stock.)*

### 3.2 Identify the eMMC and create the four mandatory backups

Once Armbian boots from the USB drive, identify the internal eMMC block device (commonly `/dev/mmcblk1` or `/dev/mmcblk2`, though **always verify** so you do not confuse it with the USB/SD boot medium):

```bash
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
findmnt -n -o SOURCE /    # shows the active root partition (NOT the eMMC)
```

Set variable `E` to point to the eMMC and create the **four backup files** before running any destructive command:

```bash
E=/dev/mmcblk1            # adjust to match your board's lsblk output

# 1. Complete user area (compressed so it fits on USB or transfers over the network)
sudo dd if="$E" bs=1M status=progress | gzip -9 > backup_emmc_full.img.gz

# 2. Hardware boot partitions boot0 and boot1 (located outside $E!)
sudo dd if="${E}boot0" of=boot0.bin bs=1M
sudo dd if="${E}boot1" of=boot1.bin bs=1M

# 3. Isolated copy of the reserved partition (36 MiB .. 100 MiB in standard layout)
sudo dd if="$E" of=reserved_36_100M.bak bs=1M skip=36 count=64
sync
```

> [!IMPORTANT]
> Copy these four files off the donor device (to your PC via `scp`) before proceeding. Dumping `$E` does **not** include `${E}boot0` or `${E}boot1`, and `dd` images are restored through Linux (they do **not** open in *Amlogic USB Burning Tool* — see below).

### 3.3 Hardware metadata to record now (for future Pull Requests)

If you plan to submit the new profile in a pull request, take this moment to record and store alongside your PC backups:
- From the initial UART boot log: **`Board ID`**, **`BL2 Built`** date, and the **U-Boot version banner** (e.g., `U-Boot 2015.01` or `2019.01`).
- On your computer, keep `backup_emmc_full.img.gz`, `boot0.bin`, and `boot1.bin` for the `user × boot0 × boot1` comparison in [Chapter 09](09-verification-and-testing.md#23-user--boot0--boot1-comparison-for-pr-submission).

---

## 4. Recovery Options (Know Before Starting)

In raw eMMC write operations the risk of severe failure is never zero, yet it drops drastically when you keep the Section 3 backups and double-check every `of=` target. Know your recovery paths upfront — and check beforehand whether you have all requirements if you want *USB Burning Tool* as an extra fallback:

### 4.1 Standard recovery — Restoring the `dd` backup from USB

Because hardware partitions `${E}boot0` and `${E}boot1` are untouched by these procedures, in the vast majority of failures the board still brings up U-Boot normally and boots Armbian from the USB drive or SD card. To return the device to its exact factory state (or start over from scratch):

```bash
gunzip -c backup_emmc_full.img.gz | sudo dd of="$E" bs=1M status=progress conv=fsync
```

If only the `user`-area bootloader was zeroed/corrupted and you want to restore it from `boot0` without overwriting sector `0` (MBR):

```bash
sudo dd if="${E}boot0" of="$E" bs=512 skip=1 seek=1 count=8191 conv=fsync
```

### 4.2 Critical cases — *Maskrom* mode (eMMC short) and *Amlogic USB Burning Tool*

In rare cases where an invalid binary written to the `user` area passes the BootROM's initial check and hangs before U-Boot initializes (preventing even USB booting), two hardware/BootROM-level recovery paths exist:

1. **Temporary eMMC disable (*eMMC pin short / maskrom mode*)**:
   - Momentarily preventing the eMMC from being read right as power is applied causes the BootROM to fail reading the internal chip and jump to external interfaces — letting it boot from USB/SD (to run the `dd` restore in Section 4.1) or enter *maskrom* mode over the USB OTG port.
   - **Warning**: there is no universal pin across models. The exact point (usually the memory's `CLK` or `D0` line to `GND`) depends on each board's eMMC package/PCB; never probe blindly, as shorting power rails (`VCC`/`VCCQ`) will destroy the component.

2. ***Amlogic USB Burning Tool* (especially useful paired with *maskrom* mode)**:
   - It is an effective full-recovery tool for Amlogic boards (especially combined with *maskrom* mode, since [Chapter 04 — Step 0](04-step0-uboot-env.md) removes the `update`/`upgrade_key`/`usb_burning` variables that triggered USB mode via the button in U-Boot).
   - **However, do not rely on it without verifying ALL 3 mandatory requirements FIRST**:
     1. **Proper USB OTG cable**: almost always a **USB-A male to USB-A male** cable plugged into the specific USB port wired as OTG on the board (not every USB port on a device carries OTG lines).
     2. **A computer running Windows**: unfortunately, the official *USB Burning Tool* depends on Windows-only software and drivers.
     3. **Official stock ROM in Amlogic's own format** (*AML Upgrade Package* `.img`): **bit-for-bit `dd` backups (such as `backup_emmc_full.img.gz`) and custom recovery backups (such as TWRP) do NOT work** in *USB Burning Tool*.

If you have all three items ready ahead of time, you gain a second independent safety net beyond the USB `dd` backup.

---

[← Previous: 02 — UART / Serial Console](02-uart-and-serial.md) | [Wiki Index](README.md) | [Next: 04 — Step 0 (`aml_autoscript`) →](04-step0-uboot-env.md)
