# Armbian Installer for Amlogic Devices

[![Version](https://img.shields.io/badge/Version-v2.0.0-purple.svg)](https://github.com/pedrohrigolin/armbian-install-amlogic/releases/latest)
[![License: GPL-2.0-or-later](https://img.shields.io/badge/License-GPL--2.0--or--later-blue.svg)](LICENSE)
[![Shell Script](https://img.shields.io/badge/Shell_Script-Bash-green.svg)](https://www.gnu.org/software/bash/)
[![Armbian](https://img.shields.io/badge/Armbian-Focused-orange.svg)](https://www.armbian.com/)
[![Amlogic](https://img.shields.io/badge/Amlogic-Focused-blue.svg)](https://en.wikipedia.org/wiki/Amlogic)

> **Language / Idioma:** **[🟢 English]** | [Português](README.md)

Automated installer to transfer **Armbian** (in dual-partition layout, booted from a USB drive or SD card) onto internal storage (**eMMC**) or other target disks (**SATA, NVMe, USB, and SD card**) on devices powered by **Amlogic SoCs**, with dedicated support for hardware shipping with factory-locked bootloaders — such as **consumer TV Boxes originally shipped with Android**.

> [!NOTE]
> **New here and just want to install?** Jump straight to the [Quick Start (How to Use in 2 Steps)](#-quick-start-how-to-use-in-2-steps) and check whether your device is listed under [Supported Devices](#-supported-devices-and-operating-modes). If you want to understand the boot architecture, safety mechanisms, or port a new board, the sections below and the [Technical Wiki](docs/en/README.md) document the entire process.

- **What it is:** an interactive installer (`bash` + `dialog`) paired with three injector scripts that copy the Armbian system already running from external media onto internal flash (**eMMC**) or another disk attached to the device.
- **Who it is for and what it solves:** Amlogic devices with stock factory bootloaders (such as **Android TV Boxes**) — as well as **Amlogic SBCs** when used with **dual-partition** images (`FAT32 BOOT` + `ext4 ROOTFS`, theoretical procedure not yet tested on physical SBC hardware). In those setups, Armbian's official installer (`armbian-install` / `nand-sata-install`) fails because it recreates the target disk as a single `ext4` partition.
- **Purpose:** make eMMC installation safe, auditable, and repeatable (including batch provisioning of multiple units from a single USB drive while regenerating network and system identities), backed by model-validated profiles and open engineering documentation for adding new hardware.
- **Outside official scope:** distributions other than Armbian; profile pull requests for **SBCs** running mainline U-Boot (documented only as a theoretical guide for local use in [Wiki Chapter 10](docs/en/10-bonus-adding-sbcs.md)); and the `GXBB` family (1st-generation `S905`), whose support remains uncertain and untested on physical hardware. By default, PRs for these scenarios are not accepted — if you wish to discuss or propose anything related, open a topic in **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)** beforehand.

```mermaid
flowchart LR
    A["Armbian Image (dual-partition)"] -->|"Step 1: install-to-*.sh"| B["USB/SD with installer, profiles, and assets"]
    B -->|"Step 2: boot on device + armbian-install-amlogic"| C["eMMC (or other target disk) running Armbian"]
```

> [!WARNING]
> **Destructive operation and Android replacement:** both initial *multiboot* activation (which rewrites U-Boot boot environment variables) and **eMMC** installation (which completely erases all data and partitions on the selected disk) cause **the stock Android system to stop booting**. Back up anything important **before** enabling *multiboot* or confirming installation — if you are porting or testing a new model, always create the full raw eMMC backups documented in **[Wiki Chapter 03](docs/en/03-preparation-and-backups.md)**.

---

## 📑 Table of Contents

- [🚀 Quick Start (How to Use in 2 Steps)](#-quick-start-how-to-use-in-2-steps)
  - [Before you begin](#before-you-begin)
  - [Quick glossary](#quick-glossary)
  - [Script overview](#script-overview)
  - [Step 1 — Prepare the Armbian media (Injection)](#step-1--prepare-the-armbian-media-injection)
  - [Step 2 — Install Armbian onto the device (`armbian-install-amlogic`)](#step-2--install-armbian-onto-the-device-armbian-install-amlogic)
- [📋 Supported Devices and Operating Modes](#-supported-devices-and-operating-modes)
  - [Validated profiles](#validated-profiles)
  - [Profile Installation vs. Generic Mode (`Generic / Standard`)](#profile-installation-vs-generic-mode-generic--standard)
- [💻 Software Compatibility and Tested Environments](#-software-compatibility-and-tested-environments)
  - [Technical installer compatibility with Armbian (by codebase and tools)](#technical-installer-compatibility-with-armbian-by-codebase-and-tools)
  - [Officially hardware-tested Armbian environments](#officially-hardware-tested-armbian-environments)
  - [General component compatibility (Host PC, Injectors, and `tools/`)](#general-component-compatibility-host-pc-injectors-and-tools)
  - [Other ARM Linux distributions (outside Armbian)](#other-arm-linux-distributions-outside-armbian)
- [🔍 Context and Motivation](#-context-and-motivation)
  - [Why Armbian's official installer fails on dual-partition images](#why-armbians-official-installer-fails-on-dual-partition-images)
  - [Why creating two partitions alone is not enough on locked bootloaders (The role of Assets)](#why-creating-two-partitions-alone-is-not-enough-on-locked-bootloaders-the-role-of-assets)
  - [Armbian media preparation ecosystem](#armbian-media-preparation-ecosystem)
- [✨ Features and Safety Guarantees (v2.0)](#-features-and-safety-guarantees-v20)
- [🧩 Injectors and Optional Extras in Detail](#-injectors-and-optional-extras-in-detail)
  - [Technical comparison of the three injectors](#technical-comparison-of-the-three-injectors)
  - [Injected asset format: `.img.gz` or `.img`?](#injected-asset-format-imggz-or-img)
  - [Optional extras (`extras/`)](#optional-extras-extras)
- [🔧 Internal Architecture, File Structure, and Pipeline](#-internal-architecture-file-structure-and-pipeline)
  - [Repository layout and installed paths](#repository-layout-and-installed-paths)
  - [Profile file anatomy (`.conf`)](#profile-file-anatomy-conf)
  - [MBR disk layout created on target storage](#mbr-disk-layout-created-on-target-storage)
  - [Detailed internal pipeline of `armbian-install-amlogic.sh`](#detailed-internal-pipeline-of-armbian-install-amlogicsh)
- [📚 Technical Documentation (Wiki) and New Devices](#-technical-documentation-wiki-and-new-devices)
- [🩺 Logs, Diagnostics, and Troubleshooting](#-logs-diagnostics-and-troubleshooting)
  - [Where logs are stored](#where-logs-are-stored)
  - [Quick troubleshooting for common issues](#quick-troubleshooting-for-common-issues)
- [❓ Frequently Asked Questions (FAQ)](#-frequently-asked-questions-faq)
- [🙏 Acknowledgements](#-acknowledgements)
- [📄 License and Legal Disclaimer](#-license-and-legal-disclaimer)

---

## 🚀 Quick Start (How to Use in 2 Steps)

### Before you begin

1. **Confirm support for your device:** check whether your model appears under [Supported Devices](#-supported-devices-and-operating-modes) or whether your setup qualifies for `Generic / Standard` mode (read the risk warning in Step 2 before selecting it).
2. **Have a USB drive or SD card with dual-partition Armbian that already boots on the device:**
   - To automatically convert a standard single-partition official Armbian image into the dual-partition layout (`FAT32 BOOT` + `ext4 ROOTFS`) bundled with the required boot scripts, use [**`pedrohrigolin/armbian-amlogic-image-repacker`**](https://github.com/pedrohrigolin/armbian-amlogic-image-repacker).
   - The boot scripts stored in the FAT32 partition (`aml_autoscript`, `s905_autoscript`, `emmc_autoscript`, and `boot.scr`) live at [**`pedrohrigolin/amlogic-bootscripts-Armbian`**](https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian) (`main` branch), which also documents `armbianEnv.txt` configuration and **DTB** selection for your board.
   - If the unit still runs stock Android and has never booted from external media, enable *multiboot* once (via the physical *recovery* button or UART console, following the bootscripts repository guide or [Wiki Chapter 04](docs/en/04-step0-uboot-env.md)). **Important:** enabling *multiboot* persistently rewrites U-Boot variables in eMMC and immediately replaces stock Android booting — create backups beforehand if you need to preserve the factory state.
3. **Understand why there are 2 steps:** Armbian images do not ship with `armbian-install-amlogic` pre-installed. In **Step 1 (Injection)** you copy the installer, profiles, and assets into your Armbian boot media; in **Step 2 (Installation)** you boot the device from that media and run the installer to flash the OS onto eMMC. Injection is fully automated by the scripts below — manual file copying or permission tweaking is neither required nor recommended.

### Quick glossary

- **Profile (`.conf`)**: model-specific configuration file (defines the menu display name, starting sector for Linux partitions, asset path, write sector offset, and SHA-256 digest).
- **Asset (`.img.gz` / `.img`)**: raw binary written to the leading sectors of the target disk **before** the Linux partitions, containing the standardized U-Boot environment (`env`) and, when required by the board, the validated bootloader and early layout needed for eMMC boot.
- **Injector (`install-to-*.sh`)**: helper script that installs `armbian-install-amlogic`, selected profiles, assets, and optional extras into a flashed USB/SD drive, a raw `.img` file, or a live running Armbian system.
- **Multiboot**: persistent U-Boot environment configuration (written by `aml_autoscript`) instructing the board to search for and execute `s905_autoscript` / `emmc_autoscript` on USB, SD, or eMMC instead of booting Android. Once enabled, stock Android no longer boots.
- **Locked bootloader**: factory-flashed boot firmware customized by the manufacturer that relies on fixed offsets, proprietary Amlogic partition tables, or specific environment variables to locate the operating system.
- **Donor device**: the physical board from which an asset was originally extracted on the bench (all published assets are sanitized to strip donor-unique keys, serial numbers, and MAC addresses).
- **DTB (*Device Tree Blob*)**: **mainline Linux kernel** `.dtb` file located on the FAT32 `BOOT` partition (`/boot/dtb/amlogic/*.dtb`) and referenced in `/boot/armbianEnv.txt` (`fdtfile=...`) to describe the board's hardware to Linux. **Not to be confused** with the *proprietary factory DTB* stored in raw `reserved` eMMC space (present only in Method 2 assets so U-Boot `2015.01` can locate its internal table, incompatible with mainline Linux, and never passed to Armbian — see [Wiki Chapter 01 §3](docs/en/01-boot-and-layout.md#factory-dtb-in-reserved-asset--u-boot-vs-mainline-linux-dtb-bootdtb)).

### Script overview

| Script | Where you run it | Purpose |
| :--- | :--- | :--- |
| [`install-to-device.sh`](install-to-device.sh) | Linux PC | Injects the installer and profiles directly into a USB drive or SD card **already flashed** with Armbian (**most convenient option**). |
| [`install-to-image.sh`](install-to-image.sh) | Linux PC | Injects the installer and profiles inside an Armbian `.img` file **before** flashing it onto a USB drive or SD card. |
| [`install-to-system.sh`](install-to-system.sh) | Inside Armbian (on the device) | Injects into an Armbian system already booted from USB/SD (automatically installs `dialog` via `apt` if missing). |
| [`armbian-install-amlogic.sh`](armbian-install-amlogic.sh) | On the target device (`/usr/bin/armbian-install-amlogic`) | Transfers the running Armbian system onto eMMC (or another target disk), creating the dual-MBR layout and writing the profile asset. |

### Step 1 — Prepare the Armbian media (Injection)

On your Linux computer (or directly inside Armbian running on the device if using Option C), clone the repository and run **one** of the three injectors:

```bash
git clone https://github.com/pedrohrigolin/armbian-install-amlogic.git
cd armbian-install-amlogic
```

#### Option A — Directly onto an already-flashed USB drive or SD card (Recommended on PC)

Automatically mounts the `ROOTFS` partition of the drive plugged into your PC and injects the files without reflashing the image:

```bash
sudo ./install-to-device.sh
# or pass the block device directly:
sudo ./install-to-device.sh /dev/sdX
```

#### Option B — Into an `.img` image file before flashing to USB/SD

Ideal when preparing a master `.img` file on your PC to flash multiple USB drives or SD cards afterward:

```bash
sudo ./install-to-image.sh /path/to/Armbian.img
```

Once image injection finishes, flash the `.img` file onto your USB drive or SD card using your preferred flashing tool.

#### Option C — Inside Armbian already running on the device

If you have already booted the device from USB/SD and have network access (or copied the repository onto the media), inject straight into the live system:

```bash
sudo ./install-to-system.sh
```

**What you choose in any injector's interactive menu:**
1. **Profiles (`Select Device Profiles`)**: toggle one or more device models with `Space` (or select only the generic installation option if you will not use a model-specific profile);
2. **Asset format**: **`Compressed (.img.gz)`** (recommended — takes over 90% less space on the media and decompresses on the fly during installation) or **`Uncompressed (.img)`**;
3. **Optional extras (`Extras`)**: terminal login reminder (`MOTD`), protective warning wrapper ahead of stock `armbian-install`/`nand-sata-install`, and the **Install System** desktop launcher.

### Step 2 — Install Armbian onto the device (`armbian-install-amlogic`)

1. Boot the device from the USB drive or SD card prepared in Step 1 and run the installer via terminal/SSH (or via the **Install System** launcher in your desktop applications menu):

   ```bash
   sudo armbian-install-amlogic
   ```

2. Follow the **5 interactive screens**:
   1. **Target disk (`Select target disk`)**: pick the internal eMMC (typically `/dev/mmcblk1` or `/dev/mmcblk2`) or another attached disk (SATA, NVMe, USB, SD). For safety, the disk currently running the live OS is automatically hidden;
   2. **Device profile (`Select Device Model`)**: choose the exact profile for your model (or `Generic / Standard Installation (No U-Boot Mod)` — logged internally as `Generic / Standard` — strictly in the cases explained below);
   3. **Wipe mode (`Wipe mode`)**: choose **`Auto`** (recommended), **`Full`**, or **`Partial`**;
   4. **Final confirmation (`!!! CRITICAL WARNING !!!`)**: review target disk, selected profile, and wipe plan. Upon confirming, pre-flight validation mathematically checks sector boundaries and `ASSET_SHA256` before erasing a single byte;
   5. **Completion (`Installation Complete`)**: wait for file copy and automatic UUID setup. At the end, accept powering off the device, **unplug the USB drive/SD card**, and power back on to boot directly from eMMC.

3. **How to confirm the system booted from the installed disk:** after the first boot without the USB drive/SD card attached, verify in a terminal that `/` is mounted from partition `p2` of the target disk and that the installation marker is set:

   ```bash
   findmnt -n -o SOURCE /                        # e.g., /dev/mmcblk1p2 or /dev/mmcblk2p2
   grep '^INSTALLED=true$' /etc/armbian-image-release
   ```

> [!WARNING]
> **Caution when selecting `Generic / Standard Installation (No U-Boot Mod)`:** generic mode **writes neither a bootloader nor a U-Boot environment** to the target disk — it only wipes the drive and creates `BOOT` and `ROOTFS` partitions starting at `136 MiB`. If your device has a factory-locked bootloader (like most Android TV Boxes) and does not yet have a listed profile, wiping eMMC erases the stock environment and **the unit may fail to boot from eMMC** (black screen or boot loop). For unsupported models, build a dedicated profile by following the [Technical Wiki](docs/en/README.md).

---

## 📋 Supported Devices and Operating Modes

### Validated profiles

Every official profile below was extracted, sanitized, audited with `tools/scan_asset.py`, and validated on physical hardware across multiple cold and warm reboot cycles:

| Device | SoC / Reference Board | Profile (`.conf`) | Method | `ASSET_OFFSET` | `LINUX_START_SECTOR` | Technical notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **ATV A5** | Amlogic SM1 (`S905X3`) — `sm1_ac214_v1` | `atv_a5.conf` | Method 2 | `0` | `278528` (`136 MiB`) | Dump up to `data` keeping Amlogic table with donor keys cleaned |
| **BTV B9** | Amlogic GXL (`S905X`) — `gxl_p212_v1` | `btv_b9.conf` | Method 2 | `0` | `278528` (`136 MiB`) | Dump up to `data` with 2 `AMLSECURITY` slots cleaned; MAC via `machine-id` |
| **BTV E10** | Amlogic G12A (`S905X2`) — `g12a_u21x_v1` | `btv_e10.conf` | Method 2 | `0` | `278528` (`136 MiB`) | Dump up to `data` keeping Amlogic table with donor keys cleaned |
| **HTV H8** | Amlogic SC2 (`S905X4`) — `sc2_ah212` | `htv_h8.conf` | Method 3 | `0` | `278528` (`136 MiB`) | Dump with zeroed `reserved`; includes validated FIP in `user` area |
| **HTV H8 (`Envs Only`)** | Amlogic SC2 (`S905X4`) — `sc2_ah212` | `htv_h8_envs_only.conf` | Method 1 | `237568` (`116 MiB`) | `262144` (`128 MiB`) | Writes only `env` (`8 MiB`); relies on stock bootloader in `boot0`/`boot1` |
| **`Generic / Standard`** | `GXL` (`S905X`) and later | No profile | — | — | `278528` (`136 MiB`) | **No asset written**; strictly for already unlocked/independent bootloaders |

- **Commercial naming and PCB revisions:** commercial names (**ATV**, **BTV**, **HTV**) match the external label printed on the casing. TV Box vendors frequently ship different internal PCB, eMMC, or DRAM revisions under the same retail name — if you test an official profile on another batch or board revision of the same model, please share your results in **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**.
- **Which HTV H8 profile should I choose?** Both behave identically in daily use: `htv_h8_envs_only.conf` writes only `8 MiB` of environment variables and relies on the factory bootloader stored in hardware partitions `boot0`/`boot1` (`eMMC boot @ 1`), whereas `htv_h8.conf` also writes the validated FIP bootloader into the `user` area (`eMMC boot @ 0`), guarding against `boot0` variations across factory batches.
- **`GXBB` family (1st-generation `S905`, with no `X`/`W`/`L`/`D`/`X2`/`X3`/`X4` suffix):** untested on physical hardware so far and carrying **uncertain support**, as on `GXBB` the BootROM is predicted to read the eMMC boot header starting at sector `0` (conflicting with the MBR partition table written by `fdisk` — see [Chapter 01 §2.1](docs/en/01-boot-and-layout.md#21-where-the-bootrom-looks-for-the-bootloader)). Before opening any PR involving this family, start a thread in **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**.

### Profile Installation vs. Generic Mode (`Generic / Standard`)

- **Profile Installation (recommended for every supported model):** automatically loads the safe `LINUX_START_SECTOR` computed for the board, verifies `ASSET_SHA256` prior to wiping, and writes at the exact sector offset the U-Boot environment (plus bootloader in Methods 2 and 3) required so the factory firmware locates `emmc_autoscript` on the FAT32 partition after eMMC erasure.
- **`Generic / Standard` Mode:** runs the full pipeline of disk wipe, dual partitioning (`FAT32 BOOT` at sector `278528` / `136 MiB` + `ext4 ROOTFS`), `rsync` transfer, `fstab`/`armbianEnv.txt` generation, and identity deduplication (`machine-id`/MAC/SSH), but **injects no asset**. Use it only when the active bootloader resides outside the wiped disk (e.g., configured SPI NOR Flash) or when installing onto secondary storage (SATA/NVMe/USB) while keeping a working bootloader elsewhere.

> [!TIP]
> **Want to use this installer on an Amlogic SBC (Banana Pi M2 Pro, Radxa Zero, Odroid C4/N2, Libre Computer Le Potato) with a dual-partition image?**
> On most SBCs without dedicated SPI boot flash, wiping eMMC erases mainline U-Boot — meaning `Generic / Standard` mode alone would leave the board unbootable. By default, this repository does not accept SBC profile PRs (if you want to discuss a specific case first, use **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**), while **[Wiki Chapter 10 (Bonus)](docs/en/10-bonus-adding-sbcs.md)** documents how to extract `u-boot.bin` from your own Armbian image and assemble a local `.conf` profile *(theoretical procedure, not yet tested on physical SBC hardware)*.

---

## 💻 Software Compatibility and Tested Environments

Below, **the real technical floor required by the codebase and CLI tool flags** (which defines from which Debian/Ubuntu generation onward the installer is compatible) is kept separate from **the environments already validated on physical hardware**.

### Technical installer compatibility with Armbian (by codebase and tools)

#### 1. Minimum tool floors required by `armbian-install-amlogic.sh`

Direct inspection of every Bash construct and command-line flag invoked by the main installer:

| Tool / Package | Minimum required version | Codebase feature / flag defining the floor | Technical note |
| :--- | :--- | :--- | :--- |
| **`util-linux`** | **`>= 2.27`** | `findmnt --mountpoint` (unmount guard in `cleanup_mounts`); `fdisk -l` with `Start / End / Sectors` columns (`>= 2.26`); `wipefs --all --force` (`>= 2.22.2`); `lsblk -p` (`>= 2.21`); `blockdev --flushbufs` | Newer features are detected dynamically and do **not** raise the floor: `MOUNTPOINTS` column in `lsblk` (`>= 2.37`, falling back to `MOUNTPOINT`), `blkdiscard --force` (`>= 2.36`), and `blkdiscard -z` (`>= 2.29`, both probed via `--help` with fallback to `dd`). |
| **`bash`** | **`>= 4.0`** | `mapfile`, case conversion `${var^^}` / `${var,,}`, `compgen -G`, and process substitution `< <(...)` | Uses no Bash `4.3+` (`local -n`, `wait -n`) or `5.0+` (`EPOCHSECONDS`) features. |
| **`coreutils`** | **GNU `>= 8.20`** *(or **`uutils >= 0.8.0`**)* | `dd status=none` (added in GNU `8.20`), `iflag=count_bytes,skip_bytes,fullblock`, `oflag=direct,seek_bytes`, and `conv=notrunc,nocreat,fsync`, plus `stat -c%s`, `readlink -f`, `date +%s.%N`, `sort -k1,1nr`, and `od -An -tx1` | Compatible with both **GNU `coreutils`** and Rust **`uutils coreutils`** (Ubuntu 25.10 / 26.04+). `numfmt --to=iec-i` (`>= 8.21`) has a built-in plain-text fallback when unavailable. |
| **`rsync`** | **`>= 3.0.0`** | `-A` (`--acls`) and `-X` (`--xattrs`) flags during `ROOTFS` copy | Shipped across all modern distributions. |
| **`dialog`** | **`>= 1.2`** | `--no-tags`, `--extra-button`, `--colors`, and `--defaultno` | All compatible bases ship `dialog 1.3`. |
| **GNU `grep`** | With PCRE (`-P`) | `grep -oP 'BOARD_NAME="\K[^"]+'` when reading the profile menu | Standard in Debian and Ubuntu `grep` packages (not compatible with `busybox grep`). |
| **`openssh-client`** *(optional)* | **`>= 7.2`** | `ssh-keygen -A -f <prefix_path>` when regenerating target SSH host keys | Optional: if missing or failing, the installer automatically restores the original keys without aborting installation. |

*(All other utilities checked by the script — `awk` compatible with both `mawk` and `gawk`, `pv -n -s`, `partprobe`, `udevadm settle --timeout`, `mkfs.vfat -F 32 -n`, `mkfs.ext4 -F -q -L`, `pigz`/`gzip`, `cmp -s -n`, `dpkg-query`, and `apt-get` — rely only on classic options predating the floors above.)*

#### 2. Debian / Ubuntu base equivalence in Armbian

Cross-referencing the floors above against official package versions per distribution release:

| Family | Codebase-compatible releases | Package versions at the cutoff releases | Incompatible / Notes |
| :--- | :--- | :--- | :--- |
| **Debian** | **Debian 9 (*Stretch*) onwards** (`9`, `10`, `11`, `12`, `13`) | Debian 9 already ships `util-linux 2.29.2`, `bash 4.4`, `coreutils 8.26`, `rsync 3.1.2`, `dialog 1.3`, and `openssh 7.4p1` (all above the floor). | **Debian 8 (*Jessie*) is not compatible** (`util-linux 2.25.2`, lacking `findmnt --mountpoint`, and `openssh 6.7`). |
| **Ubuntu** | **Ubuntu 16.04 LTS (*Xenial*) and 18.04 LTS (*Bionic*) onwards** (`16.04`, `18.04`, `20.04`, `22.04`, `24.04`, `25.10`, `26.04`) | Ubuntu 16.04 ships `util-linux 2.27.1`, `bash 4.3`, `coreutils 8.25`, `rsync 3.1.1`, `dialog 1.3`, and `openssh 7.2p2` (right at the floor); **Ubuntu 18.04** already moves up to `util-linux 2.31.1`, `bash 4.4.18`, `coreutils 8.28`, and `openssh 7.6p1`. | **Ubuntu 25.10 and 26.04 LTS (`uutils coreutils`):** these releases replace part of GNU `coreutils` (`dd`, `stat`, `date`, `numfmt`, `od`, `sha256sum`, `sort`, `tr`, `readlink`) with `rust-coreutils` (`uutils >= 0.8.0`) — **compatibility validated on physical hardware under Ubuntu 26.04 LTS**. |

#### 3. Structural Armbian image requirements and cross-generation handling

- **Image layout and architecture**: `arm64` / `aarch64` Armbian images (Minimal/CLI/Server or Desktop `XFCE`/`GNOME`/`KDE`/`Cinnamon`) running in **dual-partition MBR layout** (`p1` FAT32 `BOOT` at `/boot` + `p2` `ext4` `ROOTFS` at `/`) with `/boot/armbianEnv.txt` + `boot.scr` + boot scripts from [`amlogic-bootscripts-Armbian`](https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian) (including automatic `soc_fixup=gxl-` enablement on `GXL`/`GXBB` SoCs). Standard single-partition `ext4` images must be converted first with [`armbian-amlogic-image-repacker`](https://github.com/pedrohrigolin/armbian-amlogic-image-repacker) (`btrfs`/`f2fs`, GPT/UEFI on locked eMMC, or images without `armbianEnv.txt` are not directly supported).
- **Transparent adaptation across older and newer Armbian generations**:
  - Detects `fdisk` by binary availability (bundled in `util-linux` on older Ubuntu vs. separate package on Debian 11+);
  - Undoes Ethernet MAC pins across **all three Armbian networking generations**: **NetworkManager** (`cloned-mac-address=`, 2018–2024+), **`systemd-networkd`** (`MACAddress=` under `[Link]`, 2021–2024), and **Netplan** (`/etc/netplan/20-eth-fixed-mac.yaml`, introduced June 2024), in addition to `armbianEnv.txt`;
  - Writes `INSTALLED=true` to `/etc/armbian-image-release`, honors `/etc/default/armbian-motd`, and stores persistent logs in `/var/lib/armbian-install-amlogic/logs/` (outside `armbian-ramlog`'s RAM-backed `/var/log`).

### Officially hardware-tested Armbian environments

Separately from the codebase-level technical compatibility above, the following environments have been **executed and validated on physical hardware** (full installation + multiple eMMC boot cycles):

| System Base (*Userland*) | Linux Kernel Series | Scope validated in hardware testing |
| :--- | :--- | :--- |
| **Debian 13 (*Trixie*)** | **`6.18.x`** | Modern Debian userland (`util-linux 2.41.x`, GNU `coreutils 9.7`, current `systemd`) + `6.18.x` mainline kernel. |
| **Ubuntu 26.04 LTS (*Resolute*)** | **`6.18.x`** | Ubuntu LTS userland with **`uutils coreutils`** (`rust-coreutils 0.8+`, `util-linux 2.41.x`) + `6.18.x` mainline kernel. |
| **Ubuntu 24.04 LTS (*Noble*)** | **`6.18.x`** | Ubuntu LTS userland (`util-linux 2.39.3`, GNU `coreutils`, modern network stack) + `6.18.x` mainline kernel. |
| **Ubuntu 20.04 LTS (*Focal*)** | **`6.18.x`** | Legacy userland (`util-linux 2.34`, `bash 5.0`, GNU `coreutils 8.30`) paired with `6.18.x` mainline kernel. |
| **Ubuntu 22.04 LTS (*Jammy*)** | **`5.15.x`** | Intermediate Ubuntu LTS userland (`util-linux 2.37.2`) running on `5.15.x` LTS kernel. |

*(Other codebase-compatible bases — such as Ubuntu 16.04/18.04/25.10 and Debian 9/10/11/12 — fully meet the tool floors verified in the previous subsection, though they have not undergone a dedicated physical-board test suite. If you test one of them, feel free to share your report in [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions).)*

### General component compatibility (Host PC, Injectors, and `tools/`)

| Component | Where it runs (OS / Distro) | Codebase-verified technical floors |
| :--- | :--- | :--- |
| **`install-to-device.sh`** | **Any Linux distribution on PC** (`x86_64`, `aarch64`, etc. — Debian, Ubuntu, Fedora, Arch, openSUSE, Mint) | **`Bash >= 4.0`** (`declare -A`, `${var,,}`), **`util-linux >= 2.27`** (`findmnt --mountpoint`, `lsblk -s`/`-p`, `blkid`, `blockdev`, `fdisk`), **`coreutils`** (GNU `>= 8.20` or `uutils >= 0.8.0`: `stat -f -c`, `readlink -f`, `sha256sum`), `dialog >= 1.2`, and `pigz`/`gzip`. Uses neither `apt` nor `grep -P`. **Linux-only** (does not run natively on Windows/macOS). |
| **`install-to-image.sh`** | **Any Linux distribution on PC** (`x86_64`, `aarch64`, etc.) | **`Bash >= 4.0`** (`declare -A`, `${var,,}`), **`util-linux >= 2.21`** (`losetup -fP --show`, `blkid`, `fdisk`, `mountpoint`), **`coreutils`** (GNU `>= 8.20` or `uutils >= 0.8.0`: `stat -f -c`, `od -An -tx1`, `sha256sum`), `dialog >= 1.2`, and `pigz`/`gzip`. Uses neither `apt` nor `grep -P`. **Linux-only** *(on Windows/macOS, flash the image and run `install-to-system.sh` on the device)*. |
| **`install-to-system.sh`** | Inside Armbian on the device (Debian 9+ / Ubuntu 16.04+) | **`Bash >= 4.0`** (`declare -A`, `${var,,}`), `dpkg-query` + `apt-get` (installs `dialog` automatically if missing), **`coreutils`** (GNU `>= 8.20` or `uutils >= 0.8.0`: `stat -f -c`, `sha256sum`), and `pigz`/`gzip`. |
| **`extras/`** (`motd-notice`, `installer-warning`, `.desktop`) | Inside Armbian (live media or installed system) | `Bash`, `readlink -f`, `/usr/local/bin` preceding `/usr/bin` and `/usr/sbin` in `$PATH`, `/etc/update-motd.d/`, and — for the desktop shortcut — a Freedesktop-compliant desktop environment (`XFCE`, `GNOME`, `KDE`, `Cinnamon`). |
| **`tools/`** (`find_nonzero.py`, `scan_asset.py`, `clean_asset.sh`) | Any Linux distribution (PC or device) | **`Python >= 3.6`** (uses *f-strings*; **100% standard library** — `argparse`, `gzip`, `os`, `re`, `struct`, `sys`, `zlib`, zero `pip` packages), **`Bash >= 4.0`**, and **`coreutils`** (GNU `>= 8.20` or `uutils >= 0.8.0`: `dd` with `skip_bytes`, `count_bytes`, `seek_bytes`, `fullblock`, `status=none`, and `stat -c%s`). |

### Other ARM Linux distributions (outside Armbian)

The installer **does not support other distributions natively** because its finalization stage is coupled to Armbian conventions (`/boot/armbianEnv.txt`, `/etc/armbian-image-release`, and cleanup of Armbian's first-boot MAC pinning files). Other Debian 9+ or Ubuntu 16.04+ based distributions using the same layout (`FAT32 BOOT` + `ext4 ROOTFS`) can be adapted from this codebase by experienced developers by replacing boot configuration generation (`extlinux.conf` / `uEnv.txt` instead of `armbianEnv.txt`) and validating the matching U-Boot boot scripts.

---

## 🔍 Context and Motivation

### Why Armbian's official installer fails on dual-partition images

Official images distributed by **Armbian** use a **single `ext4` partition** holding both `/boot` and the rest of the root filesystem. By contrast, Amlogic devices shipping with factory bootloaders — **especially TV Boxes originally shipped with Android** (SoCs `S905X`, `S905W`, `S905L`, `S905X2`, `S905Y2`, `S905X3`, `S905X4`, and related families) — rely on the `aml_autoscript` / `s905_autoscript` / `emmc_autoscript` script chain interpreted by the vendor's stock U-Boot, which requires loading boot files from a separate **FAT32** partition:

```text
Partition 1 (p1): BOOT   (FAT32, 512 MiB) → kernel (Image / uInitrd / uImage), dtb/, boot.scr, armbianEnv.txt, emmc_autoscript
Partition 2 (p2): ROOTFS (ext4, remainder) → Linux root filesystem (/)
```

Whenever an Armbian image is converted to this **two-partition** structure, a broad compatibility gap emerges: **Armbian's official installer (`armbian-install` / `nand-sata-install`) stops working**. Because it was engineered around a single-partition assumption, running it recreates the target drive without the separate FAT32 `BOOT` partition (or generates an `/etc/fstab` lacking the `vfat` `/boot` mount), breaking the boot process.

This limitation **is not limited to Android TV Boxes — it affects Amlogic SBCs as well** (such as Banana Pi M2 Pro, Radxa Zero, Odroid C4/N2, and Le Potato). Although those SBCs natively boot standard single-partition `ext4` Armbian images, any project or custom spin using a **dual-partition Armbian image** (`FAT32 + ext4`) hits the exact same failure in stock `armbian-install` and needs an installer capable of creating, copying, and configuring both filesystems independently.

### Why creating two partitions alone is not enough on locked bootloaders (The role of Assets)

On an Amlogic TV Box with a factory bootloader, wiping eMMC and creating `BOOT` (FAT32) plus `ROOTFS` (`ext4`) **is still not enough** for the system to boot:

1. **Stock firmware stores critical structures across the opening megabytes of the eMMC `user` area** (typically `0` to `132 MiB`): a bootloader copy (FIP), Amlogic's proprietary partition table (`EPT`/`MPT` and DTB copies inside the `reserved` region), and the `env` partition holding U-Boot environment variables (including the *multiboot* rules that tell U-Boot to look for `s905_autoscript` and `emmc_autoscript`).
2. **During eMMC wiping or MBR partitioning**, those regions are erased or invalidated.
3. **Each SoC generation and vendor U-Boot build reacts differently to that wipe**:
   - On some boards (such as the **HTV H8** with SC2 SoC / U-Boot `2019.01`), the BootROM loads the backup bootloader from `boot0`/`boot1` and U-Boot falls back to reading `env` at a fixed offset (`116 MiB`) — so re-injecting the `8 MiB` block of standardized variables is sufficient (**Method 1 — `Envs Only`**);
   - On boards running U-Boot `2015.01` (such as **ATV A5**, **BTV B9**, and **BTV E10**), U-Boot **requires** an intact Amlogic partition table to locate `env`, yet coexists cleanly with an MBR in sector `0` — requiring the first `132 MiB` compacted via `ampart` and stripped of donor keys (**Method 2**);
   - On other `2019.01` firmware builds, the mere presence of any Amlogic table in `reserved` causes U-Boot to **ignore the MBR and hide the FAT32 partition** (`Unrecognized filesystem type`) — requiring the FIP bootloader in `user` to be kept while completely zeroing `reserved` to force MBR fallback (**Method 3**).

The **assets** packaged under `armbian-install-amlogic/assets/` encapsulate the hardware-validated solution for each model — always carrying U-Boot variables standardized for pure mainline boot (free of Android leftovers) and stripped of donor-unique identifiers (`AMLSECURITY`, Ethernet MAC, serial numbers).

### Armbian media preparation ecosystem

This repository acts as the final internal-storage installation stage, working hand in hand with two companion projects:

- [**`pedrohrigolin/armbian-amlogic-image-repacker`**](https://github.com/pedrohrigolin/armbian-amlogic-image-repacker) — automated utility that converts standard single-partition (`ext4`) official Armbian images into the **dual-partition (`FAT32 BOOT` + `ext4 ROOTFS`)** layout ready for USB/SD media on Amlogic hardware;
- [**`pedrohrigolin/amlogic-bootscripts-Armbian`**](https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian) (`main` branch) — standardized boot script suite (`aml_autoscript`, `s905_autoscript`, `emmc_autoscript`, `boot.scr`, and `gxl-fixup.scr`) enabling clean *multiboot* across SD, USB, and eMMC.

---

## ✨ Features and Safety Guarantees (v2.0)

- **Mathematical and cryptographic pre-flight checks (`validate_layout`)**: before erasing any sector on the target drive, the installer verifies asset existence, checks `.img.gz` stream integrity (`gzip -t`), validates `ASSET_SHA256` directly over the uncompressed stream, and mathematically enforces `(ASSET_OFFSET × 512) + uncompressed_size ≤ LINUX_START_SECTOR × 512` — preventing any overlap between the asset and the `BOOT` partition.
- **Strict, transparent disk allowlist (`disk_skip_reason`)**: lists only eligible block drives matching `mmcblk<N>`, `sd<X>`, and `nvme<N>n<M>` (where `sd<X>` covers **SATA** drives, USB drives, and card readers). Automatically excludes — while displaying the exact reason under `Skipped:` — eMMC hardware boot partitions (`mmcblk*boot*`, `rpmb`), virtual devices (`loop`, `zram`, `nbd`, `dm-*`), the currently booted OS disk, empty card readers, read-only drives, non-`512`-byte logical-sector disks (`4Kn`), and drives larger than `2 TiB` (MBR limit). If the chosen disk has mounted partitions or active `swap`, it offers guided unmounting and `swapoff` before proceeding.
- **Three benchmarked wipe modes**:
  - **`Auto` (recommended)**: uses hardware-accelerated discard (`blkdiscard -z` guaranteeing zero reads, or `blkdiscard`) across the entire disk whenever supported by the controller; otherwise wipes the start and end with `dd`, measures sustained write throughput past initial cache, and zeroes the remainder only if disk capacity is up to `24 GiB` and estimated duration stays within `10 minutes` (disks up to `2 GiB` are always fully zeroed);
  - **`Full`**: erases the entire disk (via hardware discard when supported, or full byte-by-byte zeroing via `dd`);
  - **`Partial`**: erases only the leading region — the larger of `1 GiB` and the start of partition 1 (`LINUX_START_SECTOR × 512` bytes) — plus the trailing `500 MiB` of the disk (fast on large drives, leaving older data untouched outside those boundaries).
- **Safe batch cloning (unique identity for every installed unit)**: provisioning dozens of devices from the exact same USB stick never produces network clones:
  - **`machine-id` reset**: empties `/etc/machine-id` and replaces `/var/lib/dbus/machine-id` with a symlink to `/etc/machine-id` (without following host symlinks), causing `systemd` to generate a fresh ID on first eMMC boot (preventing duplicate DHCP Client IDs and duplicate derived MACs);
  - **Surgical removal of live-media MAC pins**: undoes literal MAC addresses pinned during the USB drive's first Armbian boot (`/etc/netplan/20-eth-fixed-mac.yaml`, `cloned-mac-address` in NetworkManager profiles, `MACAddress=` under `[Link]` in `/etc/systemd/network/*.network`, and `ethaddr=`/`eth1addr=` lines in `armbianEnv.txt`), checks `MACAddressPolicy=persistent` in `99-default.link`, and logs the board's true MAC origin (`sysfs` / `addr_assign_type`);
  - **SSH host key regeneration**: generates fresh `/etc/ssh/ssh_host_*` keys unique to the target unit via `ssh-keygen -A` (with temporary backup and atomic rollback on failure, leaving user keys like `authorized_keys` untouched);
  - **Installed system marker**: records `INSTALLED=true` in `/etc/armbian-image-release`.
- **Resilient dependency resolution**: automatically installs missing packages via `apt-get` using bounded timeouts (`30s` HTTP/HTTPS and `1` retry so offline or captive networks never hang indefinitely), prioritizes `pigz` (parallel decompression) with round-trip-verified fallback to `gzip`, and checks every required binary in `$PATH` before acquiring the lock.
- **Terminal resilience and verified unmounting**: `dialog` windows dynamically clamped to actual terminal dimensions (`dialog_size`, safe even over `80x24` UART serial consoles), atomic single-instance locking (`flock`), signal handling (`SIGINT`/`SIGTERM`/`SIGHUP`) preserving exit codes, and `findmnt`-verified `cleanup_mounts` before removing temporary directories.

---

## 🧩 Injectors and Optional Extras in Detail

### Technical comparison of the three injectors

| Feature | `install-to-device.sh` | `install-to-image.sh` | `install-to-system.sh` |
| :--- | :--- | :--- | :--- |
| **Injection target** | Already-flashed media (`/dev/sdX`, `/dev/mmcblkX`, `/dev/nvmeXnY`) | Raw `.img` file via `losetup -fP` | Live running Armbian system (`/`) |
| **Execution host** | Any Linux distribution on PC | Any Linux distribution on PC | Debian/Ubuntu/Armbian running on the board |
| **Verified dependencies** | `awk`, `blkid`, `blockdev`, `clear`, `dialog`, `fdisk`, `find`, `findmnt`, `lsblk`, `mount`, `mountpoint`, `readlink`, `sed`, `sha256sum`, `stat`, `sync`, `tput`, `tr`, `umount`, `pigz`/`gzip` | `awk`, `blkid`, `clear`, `dialog`, `fdisk`, `find`, `losetup`, `mount`, `mountpoint`, `sha256sum`, `stat`, `sync`, `tput`, `umount`, `pigz`/`gzip` | Auto-installs `dialog` via `apt-get` if missing; requires `pigz`/`gzip` and `sha256sum` |
| **Write validations** | Free space on media `ROOTFS` + `ASSET_SHA256` at source and after write (with automatic rollback) | Free space on image `ROOTFS` + `ASSET_SHA256` at source and after write (with rollback) | Free space on `/` + `ASSET_SHA256` at source and after write (with rollback) |

*(Across all three injectors, any profile defining `ASSET_SHA256` has its uncompressed stream verified both in the local repository and on the final file written to the destination — whether `.img.gz` or `.img`. On any mismatch or write error, that profile's `.conf` + asset pair is automatically rolled back so broken profiles are never left behind on the media.)*

### Injected asset format: `.img.gz` or `.img`?

Whenever you select profiles carrying an asset, the injector asks which storage format to place on the media:

- **`Compressed (.img.gz)` (recommended in almost all cases)**: shrinks a `132 MiB` dump down to a few megabytes (typical space savings above 90%), letting you carry every repository profile on the same USB/SD drive without wasting space. During eMMC installation, `armbian-install-amlogic` streams decompression on the fly via `pigz` (or `gzip`) straight into `dd` with negligible time overhead.
- **`Uncompressed (.img)`**: writes the expanded binary (`8 MiB` in Method 1 or `132 MiB` in Methods 2 and 3) under `/etc/armbian-install-amlogic/assets/`. Useful only for specialized bench tests or if you want zero decompression CPU work on the target board, provided the media's root partition has ample free space.

### Optional extras (`extras/`)

Files under `extras/` are the only components installed outside `/usr/bin/armbian-install-amlogic` and `/etc/armbian-install-amlogic/`. Because of that, all three injectors present a dedicated **`Extras`** prompt prior to final confirmation:

- **Login MOTD notice (`extras/motd-notice`)**: installed at `/etc/update-motd.d/36-armbian-install-amlogic`, prints a terminal reminder pointing to `sudo armbian-install-amlogic` while running from external media. It **automatically goes silent** on the installed system as soon as `INSTALLED=true` is written to `/etc/armbian-image-release` (and can be manually silenced on the boot media by adding `armbian-install-amlogic` to `MOTD_DISABLE` in `/etc/default/armbian-motd`).
- **Official installer warning wrapper (`extras/installer-warning`)**: installed at `/usr/local/bin/armbian-install` and `/usr/local/bin/nand-sata-install` (only for binaries present on the target system). Because `/usr/local/bin` precedes `/usr/bin` and `/usr/sbin` in `$PATH`, Armbian's packaged binaries remain untouched and `apt` upgrades never overwrite the safeguard. Running `armbian-install` without arguments in an interactive terminal shows a warning recommending `sudo armbian-install-amlogic` (defaulting to `Exit`, with a plain-text fallback when `dialog` is unavailable); non-interactive invocations or calls with arguments pass straight through to the original binary.
  - *Known limitation:* the newer built-in storage module inside `armbian-config` executes its own routine without invoking `/usr/local/bin/armbian-install`, so it is not intercepted by this wrapper — the login notice (`motd-notice`) serves as mitigation by guiding the user right at session login.
- **Applications menu shortcut (`extras/armbian-install-amlogic.desktop` + `.svg`)**: installed under `/usr/share/applications/` and `/usr/share/icons/hicolor/scalable/apps/`, adding the **Install System** / **Instalar Sistema** launcher in graphical desktops (XFCE, GNOME, KDE, Cinnamon) to run `sudo /usr/bin/armbian-install-amlogic` in a dedicated terminal.

**Prompt behavior and manual removal:**
- On the `Extras` screen, **`Install`** is the default action; choosing **`Skip`** simply omits installing extras during the current run (it does **not** delete extras installed by a previous injection); pressing **`ESC`** aborts the entire injection immediately without altering anything on the target. At shared system paths (`/usr/local/bin/{armbian-install,nand-sata-install}` and `/etc/update-motd.d/36-armbian-install-amlogic`), the injector checks an internal ownership marker before overwriting so pre-existing third-party scripts are never replaced (whereas `.desktop` and `.svg` use project-exclusive filenames).
- To manually remove all optional extras from a live system or mounted image, delete the five paths:
  ```bash
  sudo rm -f \
    /usr/local/bin/armbian-install \
    /usr/local/bin/nand-sata-install \
    /etc/update-motd.d/36-armbian-install-amlogic \
    /usr/share/applications/armbian-install-amlogic.desktop \
    /usr/share/icons/hicolor/scalable/apps/armbian-install-amlogic.svg
  ```

---

## 🔧 Internal Architecture, File Structure, and Pipeline

### Repository layout and installed paths

```text
<repository>/
├── armbian-install-amlogic.sh          → installed to /usr/bin/armbian-install-amlogic
├── install-to-device.sh                # Injector for already-flashed USB/SD drives (Linux PC)
├── install-to-image.sh                 # Injector for raw .img files (Linux PC)
├── install-to-system.sh                # Injector for live running Armbian systems
├── armbian-install-amlogic/
│   ├── profiles/*.conf                 → copied to /etc/armbian-install-amlogic/profiles/
│   └── assets/*.img.gz                 → copied to /etc/armbian-install-amlogic/assets/
├── extras/
│   ├── motd-notice                     → /etc/update-motd.d/36-armbian-install-amlogic
│   ├── installer-warning               → /usr/local/bin/{armbian-install,nand-sata-install}
│   ├── armbian-install-amlogic.desktop → /usr/share/applications/
│   └── armbian-install-amlogic.svg     → /usr/share/icons/hicolor/scalable/apps/
├── tools/                              # Bench utilities for asset engineering
│   ├── find_nonzero.py                 # Maps non-zero sectors after wipe (Method 1)
│   ├── clean_asset.sh                  # Guarded sanitizer (keys, reserved, env, sector0)
│   └── scan_asset.py                   # Read-only static auditor + --dump-env
├── docs/
│   ├── en/                             # Complete Technical Wiki in English (11 documents: index + Chs. 01–10)
│   ├── pt-br/                          # Complete Technical Wiki in Portuguese (11 documents: index + Chs. 01–10)
│   └── images/                         # Real PCB UART pinout photos
├── CONTRIBUTING.md / CONTRIBUTING.en.md
├── LICENSE                             # GNU GPL-2.0-or-later
├── VERSION                             # Canonical SemVer version (CI-synced across all 4 scripts)
└── README.md / README.en.md
```

### Profile file anatomy (`.conf`)

Each profile under `armbian-install-amlogic/profiles/<identifier>.conf` declares six `KEY=VALUE` variables:

| Variable | Example | Role in the installer |
| :--- | :--- | :--- |
| `BOARD_NAME` | `"ATV A5 (S905X3)"` | Display name in the selection menu and `CRITICAL WARNING` summary (Method 1 profiles carry the `(Envs Only)` suffix). |
| `AUTHOR` | `"Pedro Rigolin"` | Attribution for who extracted and hardware-validated the profile. |
| `ASSET_OFFSET` | `0` or `237568` | Starting write offset for the asset on the target disk, in **`512`-byte sectors** (`0` in Methods 2 and 3; `env` sector in Method 1). |
| `LINUX_START_SECTOR` | `278528` (`136 MiB`) | First sector of Partition 1 (`BOOT`), computed with at least `+4 MiB` safety margin past the asset end and a `262144`-sector (`128 MiB`) floor. |
| `ASSET_FILE` | `"/etc/armbian-install-amlogic/assets/uboot_atv_a5.img"` | Base `.img` asset path on the installed system — the installer transparently resolves either `.img` or `.img.gz`. |
| `ASSET_SHA256` | `"a3f5..."` (64 hex) | SHA-256 hash computed over the **uncompressed (`.img`)** asset; verified by injectors and pre-wipe checks (empty `""` only during local bench testing). |

### MBR disk layout created on target storage

The exact Phase 1 sequence (`wipe → wipefs → asset injection → fdisk`) produces the following sector map on `GXL` and newer disks:

```text
Sector 0 (bytes 0..511)
  └─ DOS/MBR partition table created by fdisk (o + w)
       │
Sector ASSET_OFFSET .. end of asset
  ├─ Methods 2 and 3: written starting at sector 0 (ASSET_OFFSET=0); sector 0 of the asset is zeroed
  │                   for hygiene and later overwritten by fdisk's MBR, so the bootloader effectively
  │                   begins at sector 1 (0x200)
  ├─ Method 1 (Envs Only): written directly at the env sector (e.g., sector 237568 = 116 MiB)
  └─ Generic / Standard: no asset written (region stays clean after wipe)
       │
       ▼  (minimum +4 MiB margin past asset end; 262144-sector = 128 MiB minimum floor)
Sector LINUX_START_SECTOR (e.g., 262144 = 128 MiB in Method 1; 278528 = 136 MiB in Methods 2/3/Generic)
  ├─ Partition 1 (p1): BOOT   — FAT32 (type 0x0c, bootable), 512 MiB (1048576 sectors), label BOOT
  └─ Partition 2 (p2): ROOTFS — ext4  (type 0x83), all remaining disk capacity, label ROOTFS
```

### Detailed internal pipeline of `armbian-install-amlogic.sh`

```mermaid
flowchart TD
    A["Start (root + cd /)"] --> B["apt dependencies + PATH binary check + flock"]
    B --> C["dialog menus: Target Disk → Profile (.conf or Generic / Standard) → Wipe mode"]
    C --> D["Pre-flight (validate_layout): sector boundaries, gzip -t, and ASSET_SHA256"]
    D --> E["CRITICAL WARNING confirmation + guided umount/swapoff"]
    E --> F["Phase 1: Wipe (Auto / Full / Partial) → wipefs -a → Asset Injection → fdisk MBR + verification"]
    F --> G["Phase 2: Formatting mkfs.vfat (BOOT) and mkfs.ext4 (ROOTFS)"]
    G --> H["Phase 3: Mounting and rsync + pv copy of BOOT and ROOTFS"]
    H --> I["Phase 4: New UUIDs in armbianEnv.txt (or DTB menu) and /etc/fstab"]
    I --> J["Phase 4 (cont.): machine-id reset, fixed-MAC cleanup, new SSH host keys, and INSTALLED=true"]
    J --> K["Phase 5: sync, cleanup_mounts (findmnt), persistent log, and poweroff prompt"]
```

Technical summary of each stage executed by the script (matching the exact phase numbering recorded in the logs):
1. **Initialization, dependencies, and selections**: switches working directory to `/` (avoiding busy mount points), installs missing packages via `apt-get` (`pv`, `ncurses-bin`, `dialog`, `dosfstools`, `e2fsprogs`, `util-linux`, `fdisk`, `parted`, `rsync`, `udev`, and `pigz`/`gzip`), verifies all executables in `$PATH`, acquires an exclusive lock on `/tmp/armbian-install-amlogic.lock`, filters eligible disks, loads the chosen profile, and runs `validate_layout` prior to final confirmation.
2. **Phase 1 (`DISK WIPE & PARTITIONING`)**: executes the chosen wipe mode followed by `wipefs -a`; writes the asset using `bs=512 seek="$ASSET_OFFSET" conv=notrunc,nocreat` (piped through `pigz -dc`/`gzip -dc` when compressed); creates the **DOS/MBR** table via `fdisk`, notifies the kernel (`partprobe` + `udevadm settle`), and verifies that re-read start sectors and sizes match the computed layout.
3. **Phase 2 (`FORMATTING`)**: formats partition 1 as FAT32 (`mkfs.vfat -F 32 -n BOOT`) and partition 2 as `ext4` (`mkfs.ext4 -L ROOTFS`).
4. **Phase 3 (`MOUNTING & COPYING`)**: mounts source and destination under an isolated temporary directory and copies `BOOT` (`rsync -rtHL` for FAT32 compatibility) and `ROOTFS` (`rsync -aAX` preserving permissions, ACLs, and extended attributes with a `pv` progress bar), excluding virtual filesystems (`/dev`, `/proc`, `/sys`, `/run`, `/tmp`, `/mnt`, `/media`) and temporary runtime artifacts.
5. **Phase 4 (`CONFIGURATION & UUIDs`)**: reads fresh partition UUIDs via `blkid`; updates `rootdev=UUID=...` and `rootfstype=ext4` in `/boot/armbianEnv.txt` (or opens an interactive `.dtb` selection menu and generates a full `armbianEnv.txt` with automatic `soc_fixup=gxl-` detection when absent on the source); generates `/etc/fstab` (`noatime,commit=120,errors=remount-ro` on `ext4` `/` and `umask=0077` on `/boot`); sets `INSTALLED=true`; empties `/etc/machine-id` + links `/var/lib/dbus/machine-id`; strips inherited Ethernet MAC pins; and regenerates SSH host keys.
6. **Phase 5 (`FINALIZATION`)**: flushes writes with `sync`, unmounts all partitions with `findmnt` verification in `cleanup_mounts`, archives the persistent log copy under `/var/lib/armbian-install-amlogic/logs/` (retaining the latest `10` runs), and offers immediate `poweroff` so the USB/SD media can be safely removed.

---

## 📚 Technical Documentation (Wiki) and New Devices

Want to dive deep into how the Amlogic BootROM boots from eMMC or add support for an unlisted board? The **[English Technical Wiki (`docs/en/`)](docs/en/README.md)** documents the complete reverse-engineering and bench workflow across **11 documents (index + 10 chapters)**, mirrored 1-to-1 in **[Portuguese at `docs/pt-br/`](docs/pt-br/README.md)**:

- **Foundations and Bench Prep (`01` to `04`)**: `user → boot0 → boot1` boot chain, sector `0` MBR vs. sector `1` bootloader coexistence (`@AML` header, empirical SC2 case, and `GXBB` prediction), `3.3V` UART wiring and troubleshooting (CP2102, real PCB photos, and `picocom-launcher`), the 4 mandatory backups + recovery procedures, and Step 0 (`main`-branch `aml_autoscript`).
- **Three Extraction Methods (`05` to `07`)**: **Method 1 (`Envs Only`)** mapped via `tools/find_nonzero.py`, **Method 2 (`ampart --mode dclone` + `AMLSECURITY` key removal)**, and **Method 3 (Zeroed `reserved`)** for firmware builds where the proprietary partition table hides FAT32.
- **Profiles, Auditing, Hardware Testing, and SBC Bonus (`08` to `10`)**: line-by-line `.conf` construction (fast bench loop with `ASSET_SHA256=""` and final `gzip -9` sealing), sanitization via `tools/clean_asset.sh` (`keys`, `reserved`, `env`, `sector0`), static auditing via `tools/scan_asset.py --dump-env`, 3-reboot hardware validation protocol, and the bonus theoretical guide for dual-partition **Amlogic SBCs**.

**Where to start in the Wiki:**
- To **port a TV Box / factory-bootloader board**, follow the practical trail **`02 → 03 → 04 → method (05, 06, or 07) → 08 → 09`**, keeping **[Chapter 01](docs/en/01-boot-and-layout.md)** handy as architectural reference.
- To **use locally on an Amlogic SBC running a dual-partition image**, jump straight to **[Chapter 10 (Bonus)](docs/en/10-bonus-adding-sbcs.md)** *(theoretical procedure, not yet tested on physical SBC hardware)*.
- Before submitting a Pull Request with a new profile, bug fix, or improvement, read the **[Contribution Guide (`CONTRIBUTING.en.md`)](CONTRIBUTING.en.md)**.

---

## 🩺 Logs, Diagnostics, and Troubleshooting

### Where logs are stored

To check the exact version installed on your media or in the repository at any time (without `sudo`), run `armbian-install-amlogic --version` (or `./install-to-*.sh --version`, as well as `--help`). The version is also displayed in the top `--backtitle` bar of every `dialog` screen and recorded at the start of every log file below:

| Component | Log file path | Notes |
| :--- | :--- | :--- |
| **Main installer (current session)** | `/tmp/armbian-install-amlogic.log` | Records state variables, skipped disks, `fdisk` and `rsync` output, UUIDs, and MAC/SSH diagnostics. |
| **Main installer (persistent history)** | `/var/lib/armbian-install-amlogic/logs/` | Created once the installer confirms the start of disk writes (retains the last `10` runs; stored outside `/var/log` to survive `armbian-ramlog`). |
| **`install-to-system.sh`** | `/tmp/armbian-install-amlogic-installer.log` | Detailed session log for live running Armbian injection. |
| **`install-to-device.sh`** | `/tmp/armbian-install-amlogic-device-installer.log` | Detailed session log for direct USB/SD block-device injection on PC. |
| **`install-to-image.sh`** | `/tmp/armbian-install-amlogic-image-installer.log` | Detailed session log for `.img` loop-device injection. |

### Quick troubleshooting for common issues

| Observed symptom | Most likely cause | How to fix |
| :--- | :--- | :--- |
| `CRITICAL ERROR: command(s) not found` right at startup | Root shell opened with plain `su` (missing `-`), leaving `/sbin` and `/usr/sbin` out of `$PATH` | Always run with `sudo armbian-install-amlogic` (or open the root login shell via `su -`). |
| My target disk does not appear in the menu (listed under `Skipped:`) | Disk is the live booted media, read-only, has no medium, uses `4Kn` sectors (≠ `512 B`), or exceeds `2 TiB` | Check the exact reason printed next to the drive under `Skipped:`; on SD cards check the physical `Lock` switch, and on eMMC pick the main `/dev/mmcblkX` disk (never `boot0`/`boot1`). |
| My device model does not appear in the profile list | No validated profile exists yet for that model (or it was unchecked during Step 1 injection) | Check [Supported Devices](#-supported-devices-and-operating-modes). If listed, re-run the injector and select it; for a new model, follow the [Technical Wiki](docs/en/README.md) or ask in [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions). |
| `Pre-flight validation failed` / `SHA-256 mismatch` | Corrupted `.img.gz` on media, edited asset without updating `.conf`, or hash computed over `.img.gz` instead of `.img` | Re-download the repository or re-inject the profile using one of the `install-to-*.sh` scripts; if building a custom profile, see [Chapter 08 §6](docs/en/08-profile-configuration.md#6-practical-cycle-bench-testing-asset_sha256-vs-final-sealing). |
| Injector aborts reporting insufficient free space | Image or USB `ROOTFS` partition has not been expanded yet / lacks space for uncompressed assets | Choose **`Compressed (.img.gz)`** and select only the profiles you need (or boot the USB drive once so Armbian expands `ROOTFS`). |
| Device fails to boot from eMMC after installing with `Generic / Standard` | Board has a factory-locked bootloader whose `env` or early partition table was erased by the wipe | Boot from USB/SD and reinstall selecting your model's profile (or extract a dedicated profile via the [Technical Wiki](docs/en/README.md)). |
| Ran official `armbian-install` by mistake and the device lost boot | Stock Armbian installer recreates a single `ext4` partition, deleting the separate FAT32 `BOOT` partition | Boot again from USB/SD and run `sudo armbian-install-amlogic` (install the optional extras in Step 1 to enable the `extras/installer-warning` safeguard). |
| Installation interrupted mid-way or device will not boot from eMMC | Incomplete eMMC write or corrupted `user`-area bootloader | Plug in the Armbian USB/SD media, boot from it, and run the installer again. If even USB/SD fails to boot, follow the rescue procedures in **[Wiki Chapter 03 §4](docs/en/03-preparation-and-backups.md#4-recovery-options-know-before-starting)**. |

Found a bug or working on support for a new board? Attach the relevant logs in **[GitHub Issues](https://github.com/pedrohrigolin/armbian-install-amlogic/issues)** (for bug reports) or start a thread in **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)** (for questions, new PCB batch/revision reports, and new profile engineering).

---

## ❓ Frequently Asked Questions (FAQ)

- **Can I revert to stock Android after installing Armbian onto eMMC?**
  Only if you created raw eMMC backups prior to enabling *multiboot* and installing ([Chapter 03 §4.1](docs/en/03-preparation-and-backups.md#4-recovery-options-know-before-starting)) or if you have a full factory image (*stock ROM* in Amlogic burning format) matching your exact PCB revision for flashing via *USB Burning Tool* ([Chapter 03 §4.2](docs/en/03-preparation-and-backups.md#4-recovery-options-know-before-starting)). Without one of those two resources, erased Android firmware cannot be restored.
- **Can I use the same USB drive to install Armbian across multiple units?**
  Yes — batch provisioning is a core use case of this project. During Step 1 you can inject multiple profiles for different models onto the same media, and on every Step 2 run the installer resets `/etc/machine-id`, strips inherited MAC pins, and regenerates SSH host keys so every installed unit gets a distinct network identity.
- **Do I need to open the casing and solder a UART serial adapter to use the installer?**
  **No** when installing Armbian on models that already have a supported profile (as long as you can boot external media after enabling *multiboot* via the *recovery* button). A `3.3V` UART connection ([Chapter 02](docs/en/02-uart-and-serial.md)) is only required for contributors extracting, auditing, and validating a profile for a new model (or diagnosing boards where the *recovery* button does not trigger).
- **Can I install Armbian onto a SATA SSD, NVMe drive, or another USB drive while leaving eMMC without the OS?**
  Yes: the disk menu accepts `sd<X>` (SATA/USB) and `nvme<N>n<M>`, typically paired with `Generic / Standard` mode so eMMC-specific assets are not written to external drives. Keep in mind, however, that the Amlogic BootROM always loads the bootloader according to the board's fixed hardware boot order (eMMC / SPI / SD), so the bootloader already present on the board must keep *multiboot* active and be capable of reading the `BOOT` partition on that interface.
- **Does the profile asset already include the Linux DTB, or can I extract the factory DTB from eMMC/Android to use in `armbianEnv.txt`?**
  **No** to both — they are two completely distinct, incompatible DTBs. The DTB inside the eMMC `reserved` region (`40 MiB`, kept only in Method 2 assets and zeroed in Methods 1 and 3) is a proprietary *vendor* tree built for stock U-Boot and legacy Android kernels; Armbian's mainline Linux kernel (`6.x`) never uses it and cannot boot with it. Armbian's DTB always comes from the image's own mainline `.dtb` files under `/boot/dtb/` (on the FAT32 `BOOT` partition), selected via `fdtfile=` in `/boot/armbianEnv.txt` ([Wiki Chapter 01 §3](docs/en/01-boot-and-layout.md#factory-dtb-in-reserved-asset--u-boot-vs-mainline-linux-dtb-bootdtb)).

---

## 🙏 Acknowledgements

Special thanks to **Receita Federal** (Brazilian Federal Revenue Service), **IFSP — Campus Salto**, and **[Projeto TVBox](https://github.com/projetotvbox)** for providing and loaning hardware equipment and offering the opportunity to develop this project.

Key technical references studied or used during development:
- **[Armbian](https://www.armbian.com/)** — base distribution, `armbianEnv.txt` boot infrastructure, and image conventions;
- **[7Ji/ampart](https://github.com/7Ji/ampart)** — partitioning utility and technical documentation on Amlogic proprietary partition tables (`EPT`/`MPT`/`DTB`);
- **[Das U-Boot — Amlogic Boot Flow](https://docs.u-boot.org/en/latest/board/amlogic/boot-flow.html)** — public specification of Amlogic boot search order and header layout;
- **[ophub/amlogic-s9xxx-armbian](https://github.com/ophub/amlogic-s9xxx-armbian)** and **[unifreq/openwrt_packit](https://github.com/unifreq/openwrt_packit)** — studied as early ecosystem references for Amlogic devices.

---

## 📄 License and Legal Disclaimer

The installer scripts, injectors, bench utilities (`tools/`), profile configurations (`.conf`), `extras/` components, and all documentation in this repository are distributed under the **GNU General Public License v2.0 or later (`GPL-2.0-or-later`)** — see the full license text in [LICENSE](LICENSE).

*(Scope note: bootloader binaries packaged inside `armbian-install-amlogic/assets/*.img.gz` remain governed by the licenses of their respective original rightsholders, including Das U-Boot code under GPL-2.0+ and proprietary Amlogic initialization blobs.)*

**Legal disclaimer:** This software performs low-level destructive operations directly on storage devices (sector wiping, boot-area rewriting, partitioning, and formatting). Improper use, power loss, or selecting the wrong disk or profile may result in permanent data loss or an unbootable device (*brick*). Always keep full backups before operating on any hardware and carefully review the confirmation summary before proceeding. This software is provided "as is", without warranty of any kind, and you use it strictly at your own risk.
