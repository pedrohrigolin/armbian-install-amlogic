# Contribution Guide

> **Language / Idioma:** **[🟢 English]** | [Português](CONTRIBUTING.md)

Thank you for contributing to **`armbian-install-amlogic`**. This guide defines the technical criteria for submitting new device profiles and assets, changes to the installer/injectors/`tools/` scripts, bilingual documentation improvements, and bug reports or discussions via [Issues](https://github.com/pedrohrigolin/armbian-install-amlogic/issues) and [Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions).

---

## 1. Adding Support for New Devices (Profiles and Assets)

The entire hands-on bench procedure — UART serial connection, mandatory backups, Step 0 (`aml_autoscript`), choosing between Methods 1, 2, and 3, building `.conf`, auditing with `tools/`, and real-hardware testing — is documented step by step in **[Technical Documentation — Asset Extraction and Engineering](docs/en/README.md)**.

This section summarizes the **mandatory contract** that every pull request adding a new device must satisfy to be accepted.

> [!IMPORTANT]
> **Scope for new device submissions:**
> - **Accepted**: profiles for consumer Amlogic devices originally shipped with Android, extracted per the documentation and validated on real hardware.
> - **Not accepted**: pull requests adding SBC profiles ([Chapter 10 of the Wiki](docs/en/10-bonus-adding-sbcs.md) is strictly for local use).
> - **`GXBB` family (1st-generation `S905`)**: has uncertain and unvalidated support on real hardware ([Chapter 01 §2.1](docs/en/01-boot-and-layout.md#21-where-the-bootrom-looks-for-the-bootloader)). Before opening a PR for this family, start a thread in [Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions) with your bench logs.

### 1.1 Required files and naming convention

Each new profile must add exactly **one pair of files** to the repository:

- Profile configuration at `armbian-install-amlogic/profiles/<identifier>.conf`;
- Asset compressed with `gzip -9` at `armbian-install-amlogic/assets/uboot_<identifier>.img.gz`.

Mandatory naming and packaging rules:

- **`<identifier>`**: lowercase letters, digits, and underscores only (`[a-z0-9_]`), with no spaces, accents, or hyphens — normally `<brand>_<model>` (e.g., `atv_a5`, `htv_h8`).
- **Methods 2 and 3**: `<identifier>.conf`, `uboot_<identifier>.img.gz`, and `BOARD_NAME="<Brand Model> (<SoC>)"`.
- **Method 1 (`Envs Only`)**: `<identifier>_envs_only.conf`, `uboot_<identifier>_envs_only.img.gz` (mandatory **`_envs_only`** suffix on both filenames and **`(Envs Only)`** at the end of `BOARD_NAME` — [Chapter 08 §1](docs/en/08-profile-configuration.md#1-choosing-names-and-understanding-repository-folders)).
- **Never commit uncompressed `.img` files, raw dumps (`backup_*.img.gz`), `.bin`, or `.log` files** — `.gitignore` already blocks these artifacts to prevent leaking unique device data and large binaries.

### 1.2 Profile and asset technical contract (eliminatory requirements)

1. **Syntax and six mandatory keys in `.conf`**:
   - Write `KEY=VALUE` with no spaces around `=`, `BOARD_NAME="..."` in double quotes, and Unix line endings (`LF`, never `CRLF`).
   - Populate all six keys: `BOARD_NAME`, `AUTHOR`, `ASSET_OFFSET` (in `512`-byte sectors), `ASSET_FILE` (`/etc/armbian-install-amlogic/assets/uboot_<identifier>.img`, always ending in `.img`, never `.img.gz`), **`ASSET_SHA256`**, and `LINUX_START_SECTOR` (`+ 4 MiB` margin past asset end, honoring the `262144`-sector / `128 MiB` floor).
   - **`ASSET_SHA256` cannot be empty in PRs**: populate it with the `64` hex characters computed over the **uncompressed `.img` file** (`ASSET_SHA256=""` is allowed only during local bench testing).
2. **Step 0 generated exclusively by the official `aml_autoscript`**:
   - The U-Boot environment inside the asset must be generated strictly by the official `main`-branch `aml_autoscript` from <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>, with no manual UART typing and **no intermediate reboot** before extraction ([Chapter 04](docs/en/04-step0-uboot-env.md)).
3. **Hygiene and zero donor-unique data**:
   - Run sanitization with `tools/clean_asset.sh` (`keys` + `env` + `sector0` for Method 2; `reserved` + `env` + `sector0` for Method 3; Method 1 requires no extra cleaning beyond Step 0) before compressing to `.img.gz` and computing `ASSET_SHA256`.
   - Run the final audit on the sealed `.img.gz` inside `armbian-install-amlogic/assets/` using `tools/scan_asset.py --env <MiB> --dump-env` (`--env 116` for Methods 2 and 3, or the `env` start in MiB reported by `ampart`; `--env 0` for Method 1) and confirm every check below:
     - `sector 0 non-zero : 0 bytes` (for `ASSET_OFFSET=0` assets);
     - `key slots non-zero : 0 bytes` (in Methods 2 and 3; Method 1 prints `ends before 36 MiB : no reserved region`) and `AMLSECURITY : ... 0 outside the bootloader area []`;
     - `ethaddr`, `serial`, and `usid` = `none`;
     - `env block 0 : ... CRC ok` and `after block 0 : 0 non-zero bytes`;
     - `--dump-env` showing only the clean official `aml_autoscript` variables, with no leftover Android variables or video/HDMI state from an accidental reboot.
   - *(Final PR acceptance also includes manual binary inspection by the maintainer using `strings`, `hexdump`, `binwalk`, etc.)*

### 1.3 Hardware validation and required PR description evidence

Before opening a pull request, complete a full eMMC installation using the final profile with `ASSET_SHA256` filled in, unplug external media, verify booting over UART, and confirm **three consecutive `sudo reboot` cycles** without manual intervention while maintaining autonomous eMMC boot, stable `/etc/machine-id`, and stable `eth0` MAC address ([Chapter 09 §2](docs/en/09-verification-and-testing.md#2-real-hardware-validation)).

Be sure to include all of the following in the PR description:

1. **Hardware and OS identification**: commercial model, real SoC (confirmed by the BL2 banner and `soc soc0:` in the Linux kernel), RAM/eMMC sizes, and Armbian image/version tested;
2. **UART boot metadata**: `Board ID`, `BL2 Built` date, U-Boot version banner, and FIP source after installation (`eMMC boot @ 0` or `eMMC boot @ 1`);
3. **Extraction method and bench notes**: which method was used (`1 — Envs Only`, `2 — ampart Dump`, or `3 — Zeroed reserved Dump`) and any notable behavior (e.g., whether Method 2 hit `Unrecognized filesystem type` requiring Method 3);
4. **Full audit output**: complete output of `tools/scan_asset.py --env <MiB> --dump-env` run against the final `.img.gz`;
5. **`user × boot0 × boot1` comparison**: comparison result from sector `1` onward plus `sha256sum user_4M.bin boot0.bin boot1.bin` output ([Chapter 09 §2.3](docs/en/09-verification-and-testing.md#23-user--boot0--boot1-comparison-for-pr-submission));
6. **Linux identity persistence**: `addr_assign_type`, Ethernet MAC source from the UART log (`from chipid`, `from sec_reg`, or derived from `/etc/machine-id`), and confirmation of the 3 consecutive reboots;
7. **PCB photos / UART pinout markings** (optional, recommended whenever possible).

Also update the validated devices table in all four main indexes when adding a new board: `README.md`, `README.en.md`, [docs/pt-br/README.md](docs/pt-br/README.md), and [docs/en/README.md](docs/en/README.md).

---

## 2. Contributing Code (Installer, Injectors, and `tools/`)

### Script layout

- `armbian-install-amlogic.sh`: main installer (eMMC/NVMe/SD/USB, profile selection, `validate_layout()`, wipe, asset injection, MBR `fdisk`, OS copy, and persistent logs under `/var/lib/armbian-install-amlogic/logs/`).
- `install-to-system.sh`, `install-to-device.sh`, and `install-to-image.sh`: the three profile/asset injectors. When modifying shared helper functions (`get_terminal_size`, `dialog_size`, `profile_value`, `verify_asset_file`, `install_extras`, etc.), keep all three scripts in sync.
- `tools/`: bench helper utilities (`find_nonzero.py`, `clean_asset.sh`, `scan_asset.py`).

### Mandatory code standards and checks

- **Language and terminology**: write code, comments, UI/log messages, and commit messages in **English**, using generic hardware terminology (`device`, `board`) and avoiding board-specific wording outside profiles.
- **Static checks**: every modified shell script must pass `bash -n <script>` and `shellcheck -S warning <script>` with zero warnings; Python utilities must pass `python3 -B -m py_compile <script>`.
- **Version synchronization (`VERSION`)**: the embedded `VERSION="..."` constant across `armbian-install-amlogic.sh`, `install-to-device.sh`, `install-to-image.sh`, and `install-to-system.sh` must remain identical to the root `VERSION` file (automatically enforced by CI alongside `--version` and `--help`).
- **`dialog` UI and dimension clamping (`dialog_size`)**: never pass hardcoded height or width values directly to `dialog`. For every new or modified screen in the installer or the three injectors, call `dialog_size <height> <width> [list_height]` immediately beforehand and expand `"${DIALOG_SIZE[@]}"` in the `dialog` call (automatically clamping dimensions to the actual terminal size using `DIALOG_MARGIN_ROWS`/`DIALOG_MARGIN_COLS` and scaling list height proportionally). Keep the existing visual convention (`--backtitle "$BACKTITLE"` and a leading `\n` in the message body) and test rendering in an `80x24` terminal with no truncation or unexpected scrolling.
- **Preserving safety guards**: never weaken root-disk checks, regular-file checks in `clean_asset.sh`, `validate_layout`, `ASSET_SHA256` verification, `findmnt` unmount verification in `cleanup_mounts`, or exit-status preservation in `on_exit`.
- **Real-hardware testing**: changes affecting the eMMC installation flow must be verified on a physical device before submitting a PR.

---

## 3. Contributing Documentation

- **Mandatory bilingual parity**: any documentation update must update both languages in the same PR (`README.md` ↔ `README.en.md`, `CONTRIBUTING.md` ↔ `CONTRIBUTING.en.md`, `docs/pt-br/*.md` ↔ `docs/en/*.md`).
- **Units and formatting**: always use exact binary units (`KiB`, `MiB`, `GiB`) for storage/memory sizes and `512`-byte sectors, and keep GitHub alerts (`> [!...]`) separated by normal prose (never back-to-back).
- **Links and anchors**: verify all relative paths and `#...` anchors in both languages (remembering that Portuguese and English heading slugs differ).

---

## 4. Pull Request Workflow and Commit Conventions

### Step by step

1. Fork `https://github.com/pedrohrigolin/armbian-install-amlogic` and clone locally:
   ```bash
   git clone https://github.com/<your-user>/armbian-install-amlogic.git
   cd armbian-install-amlogic
   ```
2. Create a topic branch from `main` (`feat/support-board-xyz`, `fix/installer-check`, `docs/update-method-2`).
3. Make your changes, run the applicable checks (`shellcheck`, `scan_asset.py`, hardware validation), and keep commits atomic.
4. Push your branch to your fork (`git push origin <your-branch>`) and open a Pull Request targeting the `main` branch of `pedrohrigolin/armbian-install-amlogic`.

### Commit message conventions

Project commits are written in **English**, using a Conventional Commits subject (`feat`, `fix`, `docs`, `refactor`, `chore`) and a structured `Why` / `What` / `Verified` body when appropriate:

```text
feat(profiles): add Example Board (S905X3) via Method 2

Why
- Add verified eMMC boot support for Example Board running U-Boot 2015.01.

What
- Add armbian-install-amlogic/profiles/example_board.conf and
  armbian-install-amlogic/assets/uboot_example_board.img.gz.

Verified
- tools/scan_asset.py --env 116 --dump-env passes with 0 leaks and CRC ok.
- Booted from eMMC across 3 consecutive reboots with stable MAC and machine-id.
```

### Pre-submission checklist

- [ ] `<id>.conf` + `uboot_<id>.img.gz` pair following naming rules (and `_envs_only` suffix for Method 1)
- [ ] No uncompressed `.img`, backup `.bin`, or `.log` files included in the commit
- [ ] `ASSET_SHA256` populated in `.conf` (matching the uncompressed `.img`)
- [ ] `tools/scan_asset.py --env <MiB> --dump-env` passing on the final `.img.gz`
- [ ] Tested on real hardware (eMMC boot + 3 stable reboots), with all Section 1.3 evidence in the PR description
- [ ] If scripts or docs changed: `bash -n` / `shellcheck -S warning` clean and PT-BR ↔ EN parity preserved

---

## 5. Reporting Bugs and Using Discussions

- **Bug reports**: open an issue in [GitHub Issues](https://github.com/pedrohrigolin/armbian-install-amlogic/issues) including:
  - Installer/injector version (`armbian-install-amlogic --version` or `./install-to-*.sh --version`);
  - Device model, SoC, and Armbian image/version used;
  - Selected profile (or `Generic / Standard`) and wipe mode;
  - Full execution log (`/tmp/armbian-install-amlogic.log` or its persistent copy under `/var/lib/armbian-install-amlogic/logs/` for the installer; `/tmp/armbian-install-amlogic-installer.log`, `/tmp/armbian-install-amlogic-device-installer.log`, or `/tmp/armbian-install-amlogic-image-installer.log` for the injectors);
  - Complete UART serial log (mandatory for post-install boot failures) and exact steps to reproduce.
- **Questions, ongoing board ports, and suggestions**: use [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions) (e.g., to check dump details before opening a PR or share test results on unvalidated families such as `GXBB`).
