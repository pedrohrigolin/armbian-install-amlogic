# 04 — Step 0: Standardizing U-Boot Variables (`aml_autoscript`)

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/04-step0-uboot-env.md)

[← Previous: 03 — Preparation, Backups, and Recovery](03-preparation-and-backups.md) | [Wiki Index](README.md) | [Next: 05 — Method 1 (`Envs Only`) →](05-method-1-envs-only.md)

---

**Step 0** is the stage shared by **all three extraction methods** and is an **eliminatory requirement for contributions**: every asset published in this project must contain a U-Boot environment generated strictly by the official `main`-branch `aml_autoscript`. Assets created with manually typed UART commands or residual stock firmware variables are flagged during auditing (`tools/scan_asset.py --dump-env` and manual review) and rejected in pull requests.

**When to apply this chapter:**
- **If using [Method 2](06-method-2-ampart-dump.md) or [Method 3](07-method-3-zeroed-reserved.md)**: run this chapter **now**, right after completing the backups in Chapter 03.
- **If testing [Method 1 — `Envs Only`](05-method-1-envs-only.md)**: only confirm that the Section 1 scripts are on your USB drive, and **do NOT apply `aml_autoscript` yet** — in Method 1 it is applied in Step 2 of Chapter 05 (after wiping the `user` area).

> [!IMPORTANT]
> Make sure you have already completed the mandatory backups in [Chapter 03](03-preparation-and-backups.md) before running this chapter. `aml_autoscript` writes permanent changes to the environment (`saveenv`) and removes stock Android boot variables.

---

## 1. Preparing the Boot Scripts on the USB Drive

1. Download the boot scripts from the project's official repository using **exclusively the `main` branch**:
   - <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>
2. Copy the compiled scripts (`aml_autoscript`, `emmc_autoscript`, `s905_autoscript`) to the **root of the FAT32 (`BOOT`) partition** on your Armbian USB drive, keeping the rest of the image files intact.

> [!WARNING]
> If you created a temporary `aml_autoscript` just to unlock `bootdelay=0` in [Chapter 02](02-uart-and-serial.md#61-when-the-firmware-ships-with-bootdelay0), **make sure you overwrite it now** with the official files from the `main` branch.

---

## 2. Applying `aml_autoscript` on the Device

Power off the board, keep the UART serial terminal open recording a log ([Chapter 02](02-uart-and-serial.md)), and leave **only the Armbian USB drive** plugged in (no other USB drives or SD cards connected, so `usb 0` cannot point to the wrong medium).

Apply `aml_autoscript` via **one** of the two paths below:

### Option A — Physical recovery button

Hold down the **physical recovery button** the moment you connect power to the board. Factory U-Boot detects the button, enters the update path, and automatically finds and runs `aml_autoscript` from the FAT32 partition on the USB drive.

### Option B — Over the UART console (U-Boot prompt) — Recommended

This is the recommended path because it gives you tighter control over the process: you follow every step in the serial terminal and ensure exactly which script is being loaded and run. Power on the board, interrupt autoboot by pressing `Enter` or `Space` in the serial terminal until the U-Boot `#` prompt appears, and run:

```text
usb reset
fatload usb 0 $loadaddr aml_autoscript
autoscr $loadaddr
```

*(On newer U-Boot builds that warn `autoscr` is deprecated or lack that command, use `source $loadaddr` for the last line.)*

### Confirming over UART that the script was applied

In the serial terminal open during execution, you should observe three milestones within the same boot cycle:
1. Start of the official script (`## Executing script at ...`) immediately followed by the banner line:
   `=== [aml_autoscript] Applying U-Boot environment (mainline-only) ===` *(confirms you are running the official `main`-branch scripts rather than a temporary `bootdelay` `aml_autoscript` or another source)*;
2. Environment saved to eMMC with no error (`Saving Environment to aml-storage... OK` or `Saving Environment to MMC... OK`);
3. Immediate Armbian boot from the USB drive (`reading s905_autoscript` / `Starting kernel ...`) until the Linux login prompt appears.

---

## 3. What `aml_autoscript` Does

When executed, the `main`-branch `aml_autoscript` performs four actions in sequence:

1. **Sets the project's standard boot variables**: includes `bootcmd=run start_autoscript`, `bootdelay=1`, `start_autoscript`, `start_usb_autoscript` (iterating with `setenv devnum ${usbdev}`), `start_mmc_autoscript`, `start_emmc_autoscript`, bootlogo/display settings, and `preboot=run init_display`, etc.
2. **Removes (`unset`) dozens of legacy Android firmware variables**: clears unit-specific entries (`ethaddr`, `cmdline_keys`), proprietary partition/recovery parameters, and old update triggers (`update`, `upgrade_key`, `usb_burning`), from a list maintained on the `main` branch as new devices are analyzed.
3. **Persists the clean environment to eMMC**: executes `saveenv`.
4. **Boots Armbian immediately**: calls `run start_autoscript` at the end, loading Linux straight from the USB drive **within the same boot cycle, without resetting the hardware**.

---

## 4. Critical Rules Before Extracting

> [!CAUTION]
> **Do NOT reboot the device between running `aml_autoscript` and extracting the asset.**
>
> On several Amlogic boards, during every boot cycle U-Boot recalculates and automatically writes video/HDMI state variables into `env` (such as `colorattribute`, `dolby_status`, and `hdmichecksum`). If a reboot occurs before you extract the `.img` file in the next chapters, the environment loses its clean state, contaminating the asset with your display's state variables that will show up in environment inspection (`tools/scan_asset.py --dump-env`) and fail PR review.
>
> If an accidental reboot happens before extraction, simply repeat [Section 2](#2-applying-aml_autoscript-on-the-device) and extract immediately within the boot triggered by the script.

**Complementary rule — never type variables manually over UART:** besides leaving behind the legacy vendor variables that the script removes, older manual recipes contained subtle discrepancies (such as hardcoding `setenv devnum 0` instead of `setenv devnum ${usbdev}` in the USB scan loop) that break booting across different USB ports and make behavior inconsistent across devices.

---

Once Armbian boots directly from the USB drive from this step (and **without rebooting**), continue to the method selected for your board:

- [Chapter 05 — Method 1: U-Boot Variables Only (`Envs Only`)](05-method-1-envs-only.md) *(remembering that in Method 1, Step 0 is applied after wiping the `user` area)*
- [Chapter 06 — Method 2: Dump up to `data` with Key Cleaning (`ampart`)](06-method-2-ampart-dump.md)
- [Chapter 07 — Method 3: Dump up to `data` with Zeroed `reserved`](07-method-3-zeroed-reserved.md)

---

[← Previous: 03 — Preparation, Backups, and Recovery](03-preparation-and-backups.md) | [Wiki Index](README.md) | [Next: 05 — Method 1 (`Envs Only`) →](05-method-1-envs-only.md)
