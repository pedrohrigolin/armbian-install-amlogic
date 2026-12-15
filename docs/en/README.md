# Technical Documentation — Asset Extraction and Engineering

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/README.md)

Welcome to the technical documentation for **asset** extraction, sanitization, and validation in `armbian-install-amlogic`.

This knowledge base documents the boot chain of Amlogic SoCs on internal storage (eMMC), the sector and proprietary partition layout, and the three extraction procedures used to add support for new devices to the installer. For everyday installer usage instructions, see the [main README](../../README.en.md). For the profile format and pull request checklist, see [CONTRIBUTING](../../CONTRIBUTING.en.md).

> [!WARNING]
> **Low-level operation — real risk of rendering the board unusable (*hard brick*).** The preparation steps write directly to the eMMC and alter the proprietary partition table: the stock Android OS will stop booting, and any wrong target device (`of=`), offset, or physical intervention **can permanently brick the hardware**. That risk **drops drastically** if you read Chapters 02 through 04 and your chosen method chapter before starting (using Chapter 01 as a reference), verify your recovery resources beforehand, and run **all backups in [Chapter 03](03-preparation-and-backups.md)** before any write — keeping a viable recovery path in the vast majority of scenarios. Proceed at your own risk and review every command before running it.

---

> [!TIP]
> **Using an Amlogic SBC (e.g., Banana Pi M2 Pro, Radxa Zero, Odroid C4/N2, Le Potato) with a dual-partition image?**
> Chapters 01 through 09 target consumer devices originally shipped with Android and locked bootloaders. For SBCs using Armbian's own mainline U-Boot, skip straight to [**Chapter 10 (Bonus) — Adding Amlogic SBCs on Dual-Partition Images (Theoretical Guide)**](10-bonus-adding-sbcs.md).

## Wiki Chapters

| Ch. | Document | Contents |
| :--- | :--- | :--- |
| **01** | [Boot Architecture, eMMC Layout, and Asset Contract](01-boot-and-layout.md) | Boot chain (`user` → `boot0` → `boot1`), coexistence between MBR (sector 0) and bootloader (sector 1, `@AML` header vs. empirical HTV H8 case), `reserved` partition structure (`MPT`, `AMLSECURITY`, factory DTB vs. mainline Linux DTB in `/boot/dtb/`), 6-rule contract, and `ASSET_OFFSET` / `LINUX_START_SECTOR` formulas. |
| **02** | [UART / Serial Console Connection](02-uart-and-serial.md) | `3.3V` USB-TTL adapters (CP2102), identifying the 3 PCB pin layouts (with photos and multimeter testing), cross-wiring without `VCC`, baudrates (`115200`/`921600`), terminal commands with logging (`picocom`, `picocom-launcher`, `tio`, `minicom`, `screen`), and serial troubleshooting. |
| **03** | [Preparation, Backups, and Recovery Options](03-preparation-and-backups.md) | Required tools (`ampart`, `tools/`), mandatory backups (`user`, `boot0`, `boot1`, `reserved`), and **recovery options** (`dd`, `boot0`, *maskrom* mode, and the 3 requirements of *USB Burning Tool*). |
| **04** | [Step 0 — Standardizing U-Boot Variables (`aml_autoscript`)](04-step0-uboot-env.md) | **Mandatory stage shared by all methods**: preparing official `main`-branch boot scripts, applying via recovery button or UART (standardizing boot variables and removing Android legacy entries), and the no-reboot rule before extraction. |
| **05** | [Method 1 — U-Boot Variables Only (`Envs Only`)](05-method-1-envs-only.md) | Full `user` area wipe, environment regeneration via `boot0`/`boot1`, mapping non-zero ranges with `tools/find_nonzero.py`, aligned `bs=512` manual extraction, audit with `tools/scan_asset.py --dump-env`, and persistence testing. |
| **06** | [Method 2 — Dump up to `data` with Key Cleaning (`ampart`)](06-method-2-ampart-dump.md) | Detailed `ampart` table reading, running `dclone`, extracting byte `0` up to `data` (`132 MiB`), and removing donor `AMLSECURITY` key containers with `tools/clean_asset.sh keys`. |
| **07** | [Method 3 — Dump up to `data` with Zeroed `reserved`](07-method-3-zeroed-reserved.md) | Solution for boards where the Amlogic table hides the MBR FAT32 partition (`Unrecognized filesystem type`) and U-Boot has a fallback address for `env` (HTV H8 case): zeroing `reserved` and sector 0 + cleaning `env`. |
| **08** | [Profile Creation (`.conf`) and Asset Packaging](08-profile-configuration.md) | How to turn the 5 extraction notes into a `.conf` file line by line, fast bench testing flow (`ASSET_SHA256=""`), final sealing with `gzip -9` and `ASSET_SHA256` on `.img`, and media injection. |
| **09** | [Auditing with `tools/`, Hardware Validation, and Troubleshooting](09-verification-and-testing.md) | Mandatory static check (`scan_asset.py` including `--dump-env` and sector 0 check), post-install validation via UART and Linux (3-reboot test), and troubleshooting table. |
| **10 (Bonus)** | [Adding Amlogic SBCs on Dual-Partition Images (Theoretical Guide)](10-bonus-adding-sbcs.md) | Theoretical procedure for local use (PRs not accepted): why official `armbian-install` fails on dual-partition images, direct extraction from `$DIR/u-boot.bin` via `platform_install.sh` (`ASSET_OFFSET=1`, `LINUX_START_SECTOR=32768`), and predicted exception for `GXBB`. |

### Practical Track and Bench Cycle

[Chapter 01](01-boot-and-layout.md) serves as the architectural reference (consult it whenever you need to understand internal eMMC details). Hands-on bench execution starts at **[Chapter 02](02-uart-and-serial.md)** and follows this iterative cycle until the final profile is sealed:

```mermaid
flowchart LR
    C02["02: UART"] --> C03["03: 1st Boot & Backups"]
    C03 --> M["04 + Method (05, 06 or 07)"]
    M --> C08A["08: Bench .conf (empty SHA256) + Injection"]
    C08A --> C09["09: Audit & eMMC Hardware Test"]
    C09 -- "Failed (e.g., hidden FAT32 -> Ch. 07, reusing dump)" --> M
    C09 -- "Passed (3 reboots)" --> C08B["08: Seal .img.gz + ASSET_SHA256 & re-inject"]
```

---

## How to Choose the Extraction Method

On Amlogic devices with factory-locked bootloaders, each SoC generation and vendor U-Boot build reacts differently to the absence of a bootloader in the `user` area or to the presence of the proprietary partition table (EPT/MPT). Part of this behavior is documented in U-Boot source code and part was determined **empirically** on real hardware.

### Comparison of the three methods

| Characteristic | Method 1 (`Envs Only`) | Method 2 (Dump + `reserved`) | Method 3 (Dump without `reserved`) |
| :--- | :--- | :--- | :--- |
| **Asset contents** | Only the `env` partition (`8 MiB`) | Bytes `0` up to `data` (`132 MiB`), keeping `reserved` | Bytes `0` up to `data` (`132 MiB`), with `reserved` zeroed |
| **Bootloader (FIP) used at boot** | Factory copy in `boot0` / `boot1` (`eMMC boot @ 1`) | Asset in `user` area (`eMMC boot @ 0`) | Asset in `user` area (`eMMC boot @ 0`) |
| **Amlogic table after install** | Absent | Present (`data` at `132 MiB`) | Absent (`magic faild MPT`, `no LPT source`) |
| **Typical `ASSET_OFFSET`** | `env` start sector (`237568` = `116 MiB`) | `0` | `0` |
| **Typical `LINUX_START_SECTOR`** | `262144` (`128 MiB`) | `278528` (`136 MiB`) | `278528` (`136 MiB`) |
| **Required file cleaning** | None (only clean `env` from Step 0) | `tools/clean_asset.sh` (`keys` + `env` + `sector0`) | `tools/clean_asset.sh` (`reserved` + `env` + `sector0`) |
| **Mandatory suffix** | `(Envs Only)` / `_envs_only` | None (`<board>.conf`) | None (`<board>.conf`) |

### Recommended order to try on a new board

1. **Start with [Method 1](05-method-1-envs-only.md)**: it produces the smallest asset (`8 MiB`) and carries neither boot binaries nor the donor's `reserved` region. It relies on two capabilities of the factory firmware stored in `boot0`/`boot1`: booting normally with the `user` area zeroed and reading/saving `env` at a fixed fallback address when no Amlogic partition table exists.
2. **If `env` does not persist or the board fails to boot without the `user` area, move to [Method 2](06-method-2-ampart-dump.md)**: restore the eMMC backup and extract the first `132 MiB` after compacting the table with `ampart`, cleaning the `AMLSECURITY` containers. This is the method for boards running U-Boot `2015.01` (GXL, G12A, and SM1 families), where U-Boot requires the Amlogic table to locate `env` yet still recognizes the MBR FAT32 partition.
3. **If Method 2 hides the FAT32 partition in U-Boot (`Unrecognized filesystem type`), apply [Method 3](07-method-3-zeroed-reserved.md)**: on newer U-Boots (such as `2019.01` on the SC2 family), any valid Amlogic table source (EPT or DTB inside `reserved`) prevents U-Boot from reading the installer's MBR table. Zeroing the entire `reserved` partition inside the asset forces fallback to MBR while keeping the FIP in the `user` area — which also protects against `boot0` variations across batches of the same board model.

---

## Validated Devices in the Project

Results obtained on real hardware (SoCs confirmed by the BL2 banner over UART and by `soc soc0:` in the Linux kernel):

| Device | SoC / Reference board | Factory U-Boot | Validated method(s) | Ethernet MAC source in Linux |
| :--- | :--- | :--- | :--- | :--- |
| **ATV A5** | Amlogic SM1 (S905X3) — `sm1_ac214_v1` | `2015.01` (Jun 2021) | Method 2 (`atv_a5.conf`) | Derived from Chip ID by U-Boot (`addr_assign_type 0`) |
| **BTV B9** | Amlogic GXL (S905X) — `gxl_p212_v1` | `2015.01` (Oct 2016) | Method 2 (`btv_b9.conf`, 2 key slots) | No MAC in firmware; derived from `/etc/machine-id` by `systemd` (`addr_assign_type 3`) |
| **BTV E10** | Amlogic G12A (S905X2) — `g12a_u21x_v1` | `2015.01` (Aug 2020) | Method 2 (`btv_e10.conf`) | Derived from Chip ID by U-Boot (`addr_assign_type 0`) |
| **HTV H8** | Amlogic SC2 (S905X4) — `sc2_ah212` | `2019.01` (Jun 2023) | Method 3 (`htv_h8.conf`) and Method 1 (`htv_h8_envs_only.conf`) | Read from secure register (`from sec_reg`, `addr_assign_type 0`) |

---

## References and Further Reading

In addition to empirical hardware testing and direct inspection of dumps from the boards above, this documentation consulted:

- **Official `ampart` documentation**: <https://github.com/7Ji/ampart/tree/master/doc> — reference on operating modes (`dclone`, reading, and rebuilding EPT and the DTB partitions node).
- **7Ji's blog (`ampart` author)**: <https://7ji.github.io/> — collects various technical articles (mixing general and model-specific details, yet very helpful for understanding the proprietary table and Amlogic boot flow).
- **Das U-Boot — Amlogic Boot Flow & `tools/amlimage.c`**: <https://docs.u-boot.org/en/latest/board/amlogic/boot-flow.html> — public specification of boot search order and the `@AML` header.
- **Project official boot scripts (`main`)**: <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>.

---

**Next chapter:** [01 — Boot Architecture, eMMC Layout, and Asset Contract →](01-boot-and-layout.md)
