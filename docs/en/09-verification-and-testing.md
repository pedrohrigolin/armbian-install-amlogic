# 09 — Auditing with `tools/`, Hardware Validation, and Troubleshooting

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/09-verification-and-testing.md)

[← Previous: 08 — Profile Creation (`.conf`)](08-profile-configuration.md) | [Wiki Index](README.md) | [Next: 10 (Bonus) — Adding SBCs →](10-bonus-adding-sbcs.md)

---

No asset should be added to the repository or submitted in a pull request without passing the static checks in `tools/` and the hardware validation suite below.

## 1. Static Audit with `tools/`

Quick reference for the utilities in `tools/`:

| Utility | Mode | Syntax | Main function |
| :--- | :--- | :--- | :--- |
| `tools/find_nonzero.py` | Read-only | `tools/find_nonzero.py [--limit-mib N] <disk_or_img>` | Maps non-zero `512 B` sectors on eMMC after a Method 1 wipe and suggests `ASSET_OFFSET`, `LINUX_START_SECTOR`, and `dd` command. |
| `tools/clean_asset.sh keys` | Modifies `.img` | `tools/clean_asset.sh keys <asset.img> <reserved_MiB>` | Verifies `MPT` at `<reserved_MiB>` and zeroes `256 KiB` at each `AMLSECURITY` container found (Method 2). |
| `tools/clean_asset.sh reserved` | Modifies `.img` | `tools/clean_asset.sh reserved <asset.img> <reserved_MiB> <reserved_size_MiB>` | Verifies `MPT` at `<reserved_MiB>` (or zeros if already clean) and zeroes the entire `reserved` partition (Method 3). |
| `tools/clean_asset.sh env` | Modifies `.img` | `tools/clean_asset.sh env <asset.img> <env_MiB> <env_size_MiB>` | Verifies block `0` CRC32 (`4..512 KiB`) at `<env_MiB>` and zeroes the rest of `<env_size_MiB>`. |
| `tools/clean_asset.sh sector0` | Modifies `.img` | `tools/clean_asset.sh sector0 <asset.img>` | Zeroes sector `0` (`bytes 0..511`) as hygiene on `ASSET_OFFSET=0` assets; refuses files `< 1 MiB`, `Envs Only` (`env` at byte `0`), `@AML` at `0x10` / `"@ML "` at `0x00`, and all-zero sector `1`. |
| `tools/scan_asset.py` | Read-only | `tools/scan_asset.py [--env MiB [--dump-env]] <asset.img[.gz]> ...` | Audits sector `0` hygiene, `MPT`, key slots, `AMLSECURITY`, `ethaddr`/`serial`/`usid` leaks, `env` CRC32/residue, and dumps variables (`--dump-env`, requires `--env`). |

Both `tools/find_nonzero.py` and `tools/scan_asset.py` accept uncompressed `.img` files as well as compressed `.img.gz` files in `armbian-install-amlogic/assets/` (`find_nonzero.py` also reads block devices such as `/dev/mmcblk1`).

Even if the checkpoint at the end of your method chapter already passed, re-run this audit on the final file placed inside `armbian-install-amlogic/assets/` (including the sealed `.img.gz`), as that is the exact artifact that gets injected and published.

### 1.1 Verify absence of keys and unique data (`scan_asset.py`)

The values used in the example commands (`36` for `reserved` start, `116` for `env` start, `8` for `env` size, and `132` for `data` start / dump size) reflect the most common Amlogic layout already noted in your method chapter. If your board uses different numbers, substitute your table's values — on Method 2 assets (or Method 3 dumps before zeroing `reserved`), you can also inspect them anytime on your PC by running `ampart uboot_board.img`.

- **For Method 2 and Method 3 assets** (where `env` starts at `116 MiB` in standard layout; adjust if your `ampart` output shows a different offset):

  ```bash
  tools/scan_asset.py --env 116 uboot_board.img
  ```

- **For Method 1 (`Envs Only`) assets** (where `env` starts at byte `0` of the file itself):

  ```bash
  tools/scan_asset.py --env 0 uboot_board_envs_only.img
  ```

#### Expected outputs:

- **Method 2** (`MPT at 36 MiB : yes`, since the Amlogic table was preserved):

  ```text
  === uboot_board.img: 138412032 bytes (132.0 MiB)
    sector 0 non-zero   : 0 bytes
    MPT at 36 MiB       : yes
    key slots non-zero  : 0 bytes
    AMLSECURITY         : 1 found, 0 outside the bootloader area []
    ethaddr             : none
    serial              : none
    usid                : none
    env block 0         : 64 KiB block, 2656 bytes used (38 variables), CRC ok
    after block 0       : 0 non-zero bytes in the rest of the 8 MiB
  ```

- **Method 3** (`MPT at 36 MiB : no`, since all of `reserved` was zeroed; `sector 0 non-zero : 0 bytes` and remaining lines `0` / `none` / `CRC ok`).
- **Method 1 (`Envs Only`)** (`sector 0 : n/a (U-Boot env at byte 0, ASSET_OFFSET > 0)`, `ends before 36 MiB : no reserved region`, `0 outside the bootloader area []`, `none`, `CRC ok`, `0 non-zero bytes in the rest of the 8 MiB`).

> [!NOTE]
> `scan_asset.py` checks `MPT` and key slots assuming the standard `reserved` start at `36 MiB`. On boards where `AMLSECURITY` appears within the first `4 MiB`, that is just the code string inside the U-Boot binary itself — what must be `0` is **`outside the bootloader area []`** and **`key slots non-zero : 0 bytes`**.

### 1.2 Inspect variables stored in the environment (`scan_asset.py --dump-env`)

Add `--dump-env` to extract and print every `KEY=VALUE` entry from `env` block `0` sorted alphabetically (accepts both `.img` and `.img.gz`):

- **Methods 2 and 3 (`env` at `116 MiB` in standard layout)**:

  ```bash
  tools/scan_asset.py --env 116 --dump-env uboot_board.img
  ```

- **Method 1 (`Envs Only`, where `env` begins at byte `0`)**:

  ```bash
  tools/scan_asset.py --env 0 --dump-env uboot_board_envs_only.img
  ```

Instead of grepping strings inside `132 MiB`, `--dump-env` lets you cleanly verify that the `aml_autoscript` boot flow (`bootcmd=run start_autoscript`, `start_autoscript`, `start_emmc_autoscript`, etc.) is present and that no unit-unique variable or HDMI state variable saved during an accidental reboot slipped into the asset. Final pull request acceptance also includes manual binary inspection by the maintainer (`strings`, `hexdump`, `binwalk`, etc.).

### 1.3 Check uncompressed size

```bash
# Uncompressed size (e.g., 138412032 bytes for 132 MiB; 8388608 bytes for 8 MiB Envs Only)
stat -c %s uboot_board.img

# Equivalent for a file already compressed in armbian-install-amlogic/assets/:
gzip -dc uboot_board.img.gz | wc -c
```

*(Sector `0` hygiene required by Rule 4 of [Chapter 01](01-boot-and-layout.md#4-asset-contract-6-project-rules) is already checked automatically by the `sector 0 non-zero : 0 bytes` line in `tools/scan_asset.py` — equivalent to `head -c 512 uboot_board.img | tr -d '\000' | wc -c` printing `0`. If you ever need to run `tools/clean_asset.sh sector0` on an asset, run it **before** compressing to `.img.gz` and computing `ASSET_SHA256`.)*

---

## 2. Real-Hardware Validation

1. Ensure you have already created `.conf` and injected the profile onto installation media per [Section 5 of Chapter 08](08-profile-configuration.md#5-injecting-the-profile-into-the-installation-media).
2. On the target device, run `sudo armbian-install-amlogic`, select the new profile, complete installation to eMMC, power off the unit, and **unplug the USB drive/SD card**.

### 2.1 U-Boot check (over UART)

Power the device with UART logging enabled and interrupt autoboot on the first test:

```text
keyman init 0x1234
keyman query exist mac
keyman query exist usid
printenv bootcmd ethaddr
run start_emmc_autoscript
```

- **FIP source in early log**: must show `eMMC boot @ 0` in Methods 2 and 3, or `eMMC boot @ 1` in Method 1.
- **UnifyKey slots**: in Method 2, `keyman query exist mac` and `keyman query exist usid` must return `is NOT Exist` (proving no donor key was written). In Method 3, `keyman` fails due to missing DTB/table, which is expected.
- **Variables**: `bootcmd=run start_autoscript`. `ethaddr` may appear in memory when U-Boot itself derives it at runtime from the Chip ID or a secure register (`from chipid` / `from sec_reg`).

### 2.2 Linux check and multi-reboot test

Once Armbian boots from eMMC with no external media attached:

```bash
findmnt -n -o SOURCE /                        # must point to eMMC partition p2
grep '^INSTALLED=true$' /etc/armbian-image-release
ip link show eth0
cat /sys/class/net/eth0/addr_assign_type      # 0 = firmware/permanent; 3 = derived from machine-id by systemd
cat /etc/machine-id
```

Next, run **three complete `sudo reboot` cycles without interrupting autoboot over UART**, confirming that:
1. The device boots autonomously from eMMC every time.
2. `/etc/machine-id` and `eth0`'s MAC address stay **stable and identical** across all three boots.

### 2.3 `user` × `boot0` × `boot1` comparison for PR submission

1. **On your computer (in the directory holding your Chapter 03 backups)**, compare all three dumps and generate SHA-256 checksums for the PR:

   ```bash
   gunzip -c backup_emmc_full.img.gz | head -c $((4 * 1048576)) > user_4M.bin
   cmp -i 512 user_4M.bin boot0.bin && echo "user == boot0 (from sector 1)"
   cmp -i 512 boot0.bin boot1.bin   && echo "boot0 == boot1 (from sector 1)"
   sha256sum user_4M.bin boot0.bin boot1.bin
   ```

2. **Optional — On the board booted from the newly installed eMMC Armbian** (to confirm that an `ASSET_OFFSET=0` asset was flashed byte-for-byte from sector `1` onward, detecting the eMMC device and asset size automatically):

   ```bash
   EMMC_DEV="/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")"
   ASSET_SIZE=$(stat -c %s uboot_board.img)
   sudo cmp -i 512:512 -n $((ASSET_SIZE - 512)) uboot_board.img "$EMMC_DEV" && echo "Asset intact on eMMC ($EMMC_DEV)"
   ```

---

## 3. Troubleshooting

*(For `dd` backup restore, copying FIP from `boot0`, maskrom mode, and Amlogic USB Burning Tool requirements, see [Section 4 of Chapter 03](03-preparation-and-backups.md#4-recovery-options-know-before-starting).)*

| Symptom observed | Cause | Recommended action |
| :--- | :--- | :--- |
| UART shows neither `=== [aml_autoscript] Applying U-Boot environment (mainline-only) ===` nor `Saving Environment to aml-storage... OK` / `Saving Environment to MMC... OK` | `main`-branch `aml_autoscript` did not run (or another script ran instead) | Verify the correct scripts are in the FAT32 root and re-apply per [Chapter 04 — Step 0](04-step0-uboot-env.md). |
| `tools/find_nonzero.py` prints `Found 0 non-zero ranges` (Method 1) | `aml_autoscript` did not run, `$E` points to the wrong disk, or `saveenv` did not write to the `user` area without a partition table | First check the UART milestones from [Chapter 04](04-step0-uboot-env.md#confirming-over-uart-that-the-script-was-applied) and `$E`; if both are right, restore the backup and use [Method 2](06-method-2-ampart-dump.md). |
| Variables vanish after reboot in Method 1 (`Using default environment` + `saveenv` failure) | U-Boot has no fallback address for `env` (typical of `2015.01`) | Drop Method 1 on this board, restore the backup, and use [Method 2](06-method-2-ampart-dump.md). |
| `clean_asset.sh keys` aborts with `no MPT at 36 MiB` | `reserved` offset differs from `36 MiB` on this board, or `reserved` was already zeroed (Method 3) | Check the `reserved` offset in `ampart` output; in Method 3 do not run `clean_asset.sh keys`. |
| `clean_asset.sh reserved` aborts with `no MPT at ...` | `<reserved_MiB>` offset or `<reserved_size_MiB>` size does not match `ampart` (and the region is not zeroed) | Verify start and size of `reserved` with `ampart uboot_board.img` before running. |
| `clean_asset.sh env` aborts (`no U-Boot environment found`, `invalid ... CRC32`, or `redundant ... detected`) | Wrong `<env_MiB>` offset, corrupted `env`, or U-Boot uses active redundant environment | Confirm the exact `env` partition offset in `ampart` (if you run it manually on a Method 1 asset, the offset is `0`); if redundant format, inspect the binary manually before cleaning. |
| `clean_asset.sh sector0` aborts refusing the file | Safety guards triggered: file `< 1 MiB`, `env` at byte `0` (Method 1 `Envs Only`), `@AML`/`"@ML "` signature in sector `0` (`ASSET_OFFSET=1` or sector-0 boot), or all-zero sector `1` | Do not zero sector `0` on this file; check whether it truly is a full `ASSET_OFFSET=0` dump from Method 2 or 3. |
| `scan_asset.py` shows `sector 0 non-zero` > `0` (with `ASSET_OFFSET=0`) | Memory residue (e.g., `0xdeadbeef...` seen on HTV H8) or an old donor MBR in bytes `0..511`; does **not** invalidate the asset on `GXL`+, as `fdisk` overwrites sector `0` | To comply with hygiene policy (Rule 4), run `tools/clean_asset.sh sector0 uboot_board.img`, recompute `ASSET_SHA256`, and rebuild `.img.gz`. |
| `scan_asset.py --dump-env` shows extra video/HDMI variables (e.g., `colorattribute`, `dolby_status`, `hdmichecksum`) or Android leftovers | A reboot happened between `aml_autoscript` and extraction, or variables were typed manually | Re-apply `main`-branch `aml_autoscript` ([Chapter 04 — Step 0](04-step0-uboot-env.md)) and extract immediately without rebooting. |
| `keyman query exist mac` returns `Exist` after installation (Method 2) | `AMLSECURITY` container was not cleaned in the asset | Run `tools/clean_asset.sh keys` on the asset, verify with `tools/scan_asset.py` (`key slots non-zero : 0 bytes`), re-inject the profile onto media, and reinstall onto eMMC. |
| `eth0` MAC address or `/etc/machine-id` changes across the 3 reboots in Section 2.2 | Environment/partition not persisting, or NIC generating a random MAC without a permanent/derived address | Inspect `addr_assign_type` and `ethaddr` in the UART log; do not seal the profile until stabilized, and document in the PR if it persists. |
| `Unrecognized filesystem type` loading from FAT32 in U-Boot (`part list mmc 1` shows `AML`) | Amlogic table in `reserved` is hiding the MBR | If U-Boot has an `env` fallback, apply [Method 3](07-method-3-zeroed-reserved.md) by zeroing the entire `reserved` partition. |
| `do not find match in table env` followed by `Loading Environment ... OK` (Method 3) | Normal message when no Amlogic table exists | No action needed: U-Boot read `env` from its fixed fallback address. |
| `Force loop cfg` in BL2 after zeroing `reserved` | SoC/BL2 depends on structures stored inside `reserved` (seen on ATV A5) | Recover the device using [Section 4 of Chapter 03](03-preparation-and-backups.md#4-recovery-options-know-before-starting), do not use Method 3 on this model, and stick to [Method 2](06-method-2-ampart-dump.md). |
| Device fails to boot after installation (no UART output or stuck in BL2) | Asset incompatible with batch/SoC, wrong `ASSET_OFFSET`, or corrupted write | Follow the recovery procedures in [Section 4 of Chapter 03](03-preparation-and-backups.md#4-recovery-options-know-before-starting). |
| Profile shows up with the `.conf` filename instead of `BOARD_NAME` in the menu | `BOARD_NAME` lacks double quotes, uses single quotes, or has spaces around `=` | Use `BOARD_NAME="Board Name"` per [Section 2 of Chapter 08](08-profile-configuration.md#2-conf-file-syntax-rules). |
| Error selecting the profile in the menu or broken paths/numbers in `.conf` | Spaces around `=` (`source` tries to execute the variable as a command) or `CRLF` line endings | Remove spaces around `=` and convert `.conf` to `LF` (`dos2unix board.conf` or `sed -i 's/\r$//' board.conf`). |
| Injector or installer reports `asset not found` even with `.img.gz` in the folder | `ASSET_FILE` was written ending in `.img.gz` instead of `.img` | Strip `.gz` from `ASSET_FILE` in `.conf` ([Section 3.4 of Chapter 08](08-profile-configuration.md#34-asset_file--using-the-base-name-defined-in-section-1)). |
| Installer aborts with `Pre-flight validation failed:` / `overlaps the first partition` | `LINUX_START_SECTOR` is smaller than the end of the asset | Recompute `LINUX_START_SECTOR` with the formula in Section 5.2 of [Chapter 01](01-boot-and-layout.md) (if the message under `Pre-flight validation failed:` mentions `gzip` or SHA-256, see the `ASSET_SHA256` row below and run `gzip -t` on `.img.gz`). |
| Installer or injector aborts on `ASSET_SHA256` | Hash computed on `.img.gz` instead of uncompressed `.img`, or asset modified without updating hash | Recompute on `.img` (`gzip -dc uboot_board.img.gz \| sha256sum`) or set `ASSET_SHA256=""` strictly during local bench tests ([Section 6 of Chapter 08](08-profile-configuration.md#6-practical-cycle-bench-testing-asset_sha256-vs-final-sealing)). |
| U-Boot autoboot fails to interrupt over UART | Short/zero `bootdelay`, loose `RX` wire, or wrong baudrate | See Section 6 of [Chapter 02 — UART / Serial Console](02-uart-and-serial.md#6-interrupting-autoboot-and-quick-serial-diagnostics). |

---

[← Previous: 08 — Profile Creation (`.conf`)](08-profile-configuration.md) | [Wiki Index](README.md) | [Next: 10 (Bonus) — Adding SBCs →](10-bonus-adding-sbcs.md)
