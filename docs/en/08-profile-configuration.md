# 08 — Profile Creation (`.conf`) and Asset Packaging

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/08-profile-configuration.md)

[← Previous: 07 — Method 3 (Zeroed `reserved`)](07-method-3-zeroed-reserved.md) | [Wiki Index](README.md) | [Next: 09 — Audit, Validation, and Troubleshooting →](09-verification-and-testing.md)

---

After completing [Method 1](05-method-1-envs-only.md), [Method 2](06-method-2-ampart-dump.md), [Method 3](07-method-3-zeroed-reserved.md) (or the local [SBC guide in Chapter 10](10-bonus-adding-sbcs.md)), you left extraction with **five notes** in hand:

1. The freshly extracted and cleaned **`.img` file** (`8 MiB` in Method 1, the dump up to `data` — typically `132 MiB` — in Methods 2 and 3, or the sliced `u-boot.bin` on an SBC);
2. Which **method** produced that file (`1`, `2`, or `3`);
3. The **commercial brand/model and real SoC** of the board (confirmed in earlier chapters);
4. The numeric value of **`ASSET_OFFSET`** (in `512`-byte sectors);
5. The numeric value of **`LINUX_START_SECTOR`** (in `512`-byte sectors).

This chapter takes those exact five pieces of information and walks through turning them into a working profile for `armbian-install-amlogic`, following the **real bench workflow**:

1. First, you pick the standardized identifier for the files and assemble `.conf` line by line from your notes.
2. Next, you see how to run **fast bench tests using `ASSET_SHA256=""`** while still verifying whether the board actually boots from eMMC (e.g., finding out in practice whether Method 2 works or whether Method 3 is required).
3. Finally, once behavior is proven and audited, you **seal the definitive profile**: compress the asset with `gzip -9` and lock the 64-character `ASSET_SHA256` hash for permanent use or pull request submission.

---

## 1. Choosing Names and Understanding Repository Folders

Take your **notes 1, 2, and 3** now (the `.img` file, the method used, and the device name).

In the repository, every profile consists of a pair of files: a configuration file under `armbian-install-amlogic/profiles/` and the corresponding binary under `armbian-install-amlogic/assets/`:

```text
<repository>/
├── install-to-system.sh
├── install-to-device.sh
├── install-to-image.sh
└── armbian-install-amlogic/
    ├── profiles/
    │   └── <identifier>.conf
    └── assets/
        └── uboot_<identifier>.img.gz     (or .img during local bench tests)
```

When you run one of the injectors (`install-to-system.sh`, `install-to-device.sh`, or `install-to-image.sh`), that pair is installed inside the Armbian system under `/etc/armbian-install-amlogic/profiles/` and `/etc/armbian-install-amlogic/assets/` — which is where `armbian-install-amlogic` reads them when flashing eMMC.

### How to build `<identifier>` from model and method

Start by forming a short board name using only **lowercase letters, digits, and underscores (`_`)**, with no spaces, accents, or hyphens — normally `<brand>_<model>` (e.g., `ATV A5` → `atv_a5`; `BTV E10` → `btv_e10`; `HTV H8` → `htv_h8`).

Now check your **note 2 (method used)**:

- **If you came from Method 2 ([Ch. 06](06-method-2-ampart-dump.md)), Method 3 ([Ch. 07](07-method-3-zeroed-reserved.md)), or the local SBC guide ([Ch. 10](10-bonus-adding-sbcs.md))**:
  Use the bare identifier, **with no suffix**:
  - Profile file: `<board>.conf` (e.g., `atv_a5.conf`, `htv_h8.conf`, `bananapi_m2_pro.conf`)
  - Asset base name: `uboot_<board>.img` (e.g., `uboot_atv_a5.img`, `uboot_htv_h8.img`, `uboot_bananapi_m2_pro.img`)

- **If you came from Method 1 — `Envs Only` ([Ch. 05](05-method-1-envs-only.md))**:
  You **must** append the `_envs_only` suffix to both filenames:
  - Profile file: `<board>_envs_only.conf` (e.g., `htv_h8_envs_only.conf`)
  - Asset base name: `uboot_<board>_envs_only.img` (e.g., `uboot_htv_h8_envs_only.img`)

  *Why does this rule exist?* A single board model can have two official profiles coexisting in the repository (as with HTV H8, which has `htv_h8.conf` via Method 3 and `htv_h8_envs_only.conf` via Method 1). The suffix prevents filename collisions and makes clear that the profile writes only the `8 MiB` environment, relying on the stock bootloader in `boot0`/`boot1`.

If during extraction you saved `.img` under a temporary name (such as `dump.img`), rename it now to the definitive base name (`uboot_<identifier>.img`).

---

## 2. `.conf` File Syntax Rules

Before writing the lines, understand **how the project scripts parse `.conf`**, as that explains every formatting rule:

1. **When opening the board menu (`Select Device Model`)**: even before you pick a device, `armbian-install-amlogic` scans all `*.conf` files with `grep` to extract the text inside double quotes of `BOARD_NAME="..."`. Meanwhile, the injectors (`install-to-system.sh`, `install-to-device.sh`, and `install-to-image.sh`) read `BOARD_NAME`, `ASSET_FILE`, and `ASSET_SHA256` line by line to build the checklist and validate files.
2. **When confirming the selected board**: `armbian-install-amlogic` clears any prior values in memory and runs `source "$SELECTED_CONF"` directly in Bash.

Because of these two mechanisms, always follow four simple rules when editing your `.conf`:

- Write `KEY=VALUE` **with no spaces around `=`** (in Bash, `ASSET_OFFSET = 0` tries to run a command named `ASSET_OFFSET` instead of assigning a variable).
- **`BOARD_NAME` must be enclosed in double quotes** (`BOARD_NAME="..."`), with no embedded double quotes in the string. If you omit quotes or use single quotes, the menu `grep` will fail to match the name and display the raw `.conf` filename instead.
- Include only assignments for the documented variables below (`#` comment lines are allowed, but never put executable commands in a profile).
- Save the file with Unix line endings (`LF`, not `CRLF`, as a trailing `\r` on a line breaks paths and numbers under `source`).

---

## 3. Building `.conf` Line by Line (From Your Notes)

Create a new file at `armbian-install-amlogic/profiles/<identifier>.conf`. Below is how to fill in each of the **six variables**, tying directly back to your extraction notes:

### 3.1 `BOARD_NAME` — using your notes 2 and 3 (Model/SoC + Method)

Sets the label shown to the user in the `Select Device Model` menu and on the `CRITICAL WARNING` confirmation screen before wiping eMMC.

- **In Methods 2 and 3**: write `"<Brand Model> (<Commercial SoC>)"`.
  ```ini
  BOARD_NAME="ATV A5 (S905X3)"
  ```
- **In Method 1 (`Envs Only`)**: always append **`(Envs Only)`** at the end:
  ```ini
  BOARD_NAME="HTV H8 (S905X4) (Envs Only)"
  ```

### 3.2 `AUTHOR` — author attribution

Your name or GitHub handle in double quotes, recording who performed extraction and real-hardware validation:

```ini
AUTHOR="Your Name"
```

### 3.3 `ASSET_OFFSET` — using your note 4

Copy the exact integer in **`512`-byte sectors** noted at the end of the extraction chapter:

- **If from Method 2 or Method 3**: you extracted starting from eMMC byte `0`, so:
  ```ini
  ASSET_OFFSET=0
  ```
- **If from Method 1 (`Envs Only`)**: use the starting sector of the `env` range reported by `tools/find_nonzero.py` in Step 3.1 of Chapter 05 (e.g., `237568` when `env` sits at `116 MiB`):
  ```ini
  ASSET_OFFSET=237568
  ```
- **If from Chapter 10 (local-use SBC)**: use the sector offset noted from `platform_install.sh` (typically `ASSET_OFFSET=1`).

During installer Phase 1 (right after `wipe` and `wipefs`, and before `fdisk`), the installer passes this value to `dd`'s `seek=` (`dd ... of="$TARGET_DISK" bs=512 seek="$ASSET_OFFSET" conv=notrunc,nocreat`). Never write bytes or MiB here — the unit is strictly `512`-byte sectors.

### 3.4 `ASSET_FILE` — using the base name defined in Section 1

Point to the path where the asset will live **inside the installed Armbian system**, combining the fixed `/etc/armbian-install-amlogic/assets/` directory with the `uboot_<identifier>.img` name chosen in Section 1:

```ini
ASSET_FILE="/etc/armbian-install-amlogic/assets/uboot_atv_a5.img"
```
*(Or `/etc/armbian-install-amlogic/assets/uboot_htv_h8_envs_only.img` in Method 1.)*

> [!IMPORTANT]
> **Always end `ASSET_FILE` with `.img` — never write `.img.gz` here!**
> Even though in the repository (and on the USB drive) the file will be stored compressed as `.img.gz`, `ASSET_FILE` acts as the **canonical base path** so both installation formats work:
> 1. The injectors (`install-to-system.sh`, `install-to-device.sh`, and `install-to-image.sh`) extract only the `basename` from this variable and look for both `uboot_<id>.img.gz` and `uboot_<id>.img` in the repository's `armbian-install-amlogic/assets/` directory, letting the user choose compressed (`.img.gz`) or uncompressed (`.img`) in the menu.
> 2. When flashing eMMC, `armbian-install-amlogic` first checks the `.img` path; if absent, it falls back to `${ASSET_FILE}.gz`, tests integrity with `pigz -t` / `gzip -t`, and decompresses on the fly straight into `dd`.
> 3. If you write `.img.gz` in `ASSET_FILE`, uncompressed mode stops working and the fallback looks for a nonexistent `.img.gz.gz`.

### 3.5 `ASSET_SHA256` — integrity lock over uncompressed content

Holds the SHA-256 digest (64 hex characters in double quotes) computed **on the uncompressed `.img` file**, or remains temporarily empty (`""`) while you run initial bench tests:

```ini
# During initial bench testing (see Section 6.1):
ASSET_SHA256=""

# Or, once validated and sealing the definitive asset (see Section 6.2):
ASSET_SHA256="1db4bd2b231eafa313b7f2093b0bec5414318bf60b08090fe0527beecc867a57"
```

*([Section 6](#6-practical-cycle-bench-testing-asset_sha256-vs-final-sealing) explains when to leave it blank, what the scripts do in both cases, and how to generate the final hash.)*

### 3.6 `LINUX_START_SECTOR` — using your note 5

Copy the starting sector of partition 1 (`BOOT`, FAT32) calculated at the end of the extraction chapter:

- **Standard `132 MiB` dumps (Methods 2 and 3)**: `(132 + 4) × 2048` =
  ```ini
  LINUX_START_SECTOR=278528
  ```
- **Method 1 (`Envs Only` with `8 MiB` `env` at `116 MiB`)**: `(124 + 4) × 2048` =
  ```ini
  LINUX_START_SECTOR=262144
  ```
- **Local SBC guide ([Chapter 10](10-bonus-adding-sbcs.md))**: typically `LINUX_START_SECTOR=32768` (`16 MiB`, or the value computed by that chapter's snippet).
- *(If `find_nonzero.py` or `ampart` reported offsets different from `116 MiB` or `132 MiB` on your board, always use the number output by the formula in the previous chapter — never copy `262144` or `278528` blindly.)*

**How the installer uses this value to protect the board**: when a profile defines `LINUX_START_SECTOR`, it overrides the generic `OFFSET_START` in `fdisk`. Before wiping the eMMC, `validate_layout` in `armbian-install-amlogic` measures the actual uncompressed size of your asset (`asset_bytes`) and verifies:

```text
ASSET_OFFSET × 512 + asset_bytes <= LINUX_START_SECTOR × 512
```

If your math is wrong and the end of the asset encroaches on where `BOOT` starts, the installer blocks execution immediately with `Pre-flight validation failed: ... overlaps the first partition`, without erasing a single byte on disk.

---

## 4. From Notes to a Ready `.conf`: Complete Examples

See in practice how the five notes brought from earlier chapters map directly into a finished `.conf` in both repository scenarios. *(During initial bench tests before sealing the final asset, `ASSET_SHA256` can start empty `""` and receive the 64 hex characters only in [Section 6.2](#62-final-sealing--compressing-to-imggz-and-locking-asset_sha256).)*

### 4.1 Example A — Coming from Method 2 ([Ch. 06](06-method-2-ampart-dump.md)) or Method 3 ([Ch. 07](07-method-3-zeroed-reserved.md))

Suppose you finished Chapter 07 on the **HTV H8** with these five notes (identical reasoning for `atv_a5.conf`, `btv_b9.conf`, and `btv_e10.conf` from Chapter 06):

- **Note 1 (Cleaned file)**: `uboot_htv_h8.img` (`132 MiB`, whose uncompressed `sha256sum` returned `433aa13cfc2dd7be76d8f0e05c45bd77fa09a7b08a2285ff646ccd8278a74d91`)
- **Note 2 (Method)**: Method 3 → bare identifier with no suffix (`htv_h8`)
- **Note 3 (Model and SoC)**: `HTV H8` / `S905X4`
- **Note 4 (`ASSET_OFFSET`)**: `0`
- **Note 5 (`LINUX_START_SECTOR`)**: `278528`

**Result — `armbian-install-amlogic/profiles/htv_h8.conf`** *(paired with `armbian-install-amlogic/assets/uboot_htv_h8.img.gz`)*:

```ini
BOARD_NAME="HTV H8 (S905X4)"
AUTHOR="Pedro Rigolin"
ASSET_OFFSET=0
ASSET_FILE="/etc/armbian-install-amlogic/assets/uboot_htv_h8.img"
ASSET_SHA256="433aa13cfc2dd7be76d8f0e05c45bd77fa09a7b08a2285ff646ccd8278a74d91"
LINUX_START_SECTOR=278528
```

### 4.2 Example B — Coming from Method 1 / `Envs Only` ([Ch. 05](05-method-1-envs-only.md))

Now look at the same board extracted via Chapter 05 (`Envs Only`), using the values reported by `tools/find_nonzero.py`:

- **Note 1 (Extracted file)**: `uboot_htv_h8_envs_only.img` (`8 MiB`, whose uncompressed `sha256sum` returned `693075f87ec94d9ae5a0ca81dd8ca01428f2d6c79288561c4d4e3e322d1f77c5`)
- **Note 2 (Method)**: Method 1 (`Envs Only`) → requires `_envs_only` filename suffix and `(Envs Only)` at the end of `BOARD_NAME`
- **Note 3 (Model and SoC)**: `HTV H8` / `S905X4`
- **Note 4 (`ASSET_OFFSET`)**: `237568`
- **Note 5 (`LINUX_START_SECTOR`)**: `262144`

**Result — `armbian-install-amlogic/profiles/htv_h8_envs_only.conf`** *(paired with `armbian-install-amlogic/assets/uboot_htv_h8_envs_only.img.gz`)*:

```ini
BOARD_NAME="HTV H8 (S905X4) (Envs Only)"
AUTHOR="Pedro Rigolin"
ASSET_OFFSET=237568
ASSET_FILE="/etc/armbian-install-amlogic/assets/uboot_htv_h8_envs_only.img"
ASSET_SHA256="693075f87ec94d9ae5a0ca81dd8ca01428f2d6c79288561c4d4e3e322d1f77c5"
LINUX_START_SECTOR=262144
```

---

## 5. Injecting the Profile into the Installation Media

With the `.conf` file saved under `armbian-install-amlogic/profiles/` and the matching asset under `armbian-install-amlogic/assets/`, install them onto your Armbian media using one of the three injectors in the repository root:

1. **Directly onto a USB drive or SD card already flashed with Armbian and plugged into your Linux PC** *(most convenient during bench testing)*:

   ```bash
   sudo ./install-to-device.sh
   # or pass the block device directly:
   sudo ./install-to-device.sh /dev/sdX
   ```

2. **Directly inside Armbian currently running from USB/SD on the target board**:

   ```bash
   sudo ./install-to-system.sh
   ```

3. **Into an Armbian `.img` file on your Linux PC before flashing the USB/SD**:

   ```bash
   sudo ./install-to-image.sh /path/to/Armbian_noble_current.img
   ```

In the injector's interactive menu:
1. Check your new profile under `Select Device Profiles` (it already displays the `BOARD_NAME` you configured);
2. Pick the storage format on the media (`Compressed (.img.gz)` is recommended; both are verified against the same `ASSET_SHA256`).

If `ASSET_SHA256` is populated, the injector checks the hash before touching the destination and again after writing the files to `/etc/armbian-install-amlogic/` (removing the installed pair automatically on any write failure).

---

## 6. Practical Cycle: Bench Testing (`ASSET_SHA256=""`) vs. Final Sealing

When developing support for a brand-new board, compressing in maximum mode and locking `ASSET_SHA256` before the very first eMMC boot test only creates rework. Splitting packaging into two phases removes that friction.

### 6.1 Bench phase — testing and iterating with `ASSET_SHA256=""`

Right after leaving Chapter 06 (Method 2), for example, your `uboot_<board>.img` is clean, yet you **still need to install Armbian onto eMMC with it** to see how that board's U-Boot behaves when booting without the USB drive:
- It may boot cleanly on the first try;
- Or UART may print `Unrecognized filesystem type` reading FAT32, requiring you to take that same `uboot_<board>.img`, apply the zeroing steps in Chapter 07 (Method 3), and test another eMMC install;
- Or, if the audit checkpoint at the end of the method chapter (`tools/scan_asset.py --dump-env`) already flagged variables from an intermediate reboot, re-extract the file in that chapter before coming here.

If `ASSET_SHA256` were already filled into `.conf`, changing even a single byte in `.img` would cause `install-to-system.sh`, `install-to-device.sh`, `install-to-image.sh`, and `armbian-install-amlogic` to **abort with a checksum error (`SHA-256 mismatch`)**, forcing you to recompute the hash and edit `.conf` on every attempt.

**What happens when you leave `ASSET_SHA256=""` in `.conf`:**

1. Both the injectors and the main installer detect that no checksum is set, skip only the SHA-256 comparison, and record a notice in the log:
   `[WARN] ASSET_SHA256 is not set in the profile: skipping SHA-256 check.`
2. **All other safety checks remain active**: the scripts still require the asset file to exist, verify `gzip` stream integrity when stored as `.img.gz`, and enforce the mathematical boundary validation (`validate_layout`) across `ASSET_OFFSET`, asset size, and `LINUX_START_SECTOR`.
3. **You do not even need to recompress `.img` between tests**: during bench iteration, you can copy the uncompressed `uboot_<identifier>.img` into `armbian-install-amlogic/assets/` (or quickly compress with `gzip -1`). The injectors accept `.img` under `assets/` natively and convert on the fly according to whether you pick `.img.gz` or `.img` in the interactive menu.

In short, to reach your **first real test on the board** quickly:
1. Copy your `uboot_<identifier>.img` to `armbian-install-amlogic/assets/`;
2. Save `armbian-install-amlogic/profiles/<identifier>.conf` with `ASSET_SHA256=""` and the values from your notes;
3. Inject onto media via [Section 5](#5-injecting-the-profile-into-the-installation-media) and run the audit and hardware test in [Chapter 09](09-verification-and-testing.md).

### 6.2 Final sealing — compressing to `.img.gz` and locking `ASSET_SHA256`

Once the device boots cleanly from eMMC across the tests in Chapter 09 and the file passes `tools/scan_asset.py` (including `--dump-env` inspection), the binary asset content is **final**. Now it is mandatory to seal packaging and populate `ASSET_SHA256`.

*Why not leave `ASSET_SHA256=""` forever?* In everyday use or in profiles distributed through the repository, the hash protects end users against truncated downloads, silent SD/USB flash corruption, or accidental modification in `/etc/armbian-install-amlogic/assets/`. Therefore, **no pull request is accepted with an empty `ASSET_SHA256`** (see [CONTRIBUTING](../../CONTRIBUTING.en.md)).

*Why is the hash computed over the uncompressed `.img` rather than `.img.gz`?* Because a `.gz` file's header and blocks vary by tool (`gzip` vs. `pigz`), version, and compression level (`-1` vs. `-9`), and because users may choose to install the uncompressed `.img` onto their media. Computing SHA-256 over the **uncompressed byte stream** lets a single hash validate both `.img` and `.img.gz` installations (`gzip -dc | sha256sum`).

Run the four steps below to seal the profile:

```bash
# 1. Compute SHA-256 on the uncompressed .img file and copy the 64 printed hex characters
sha256sum uboot_board.img

# 2. Compress at maximum level (-9) straight into the repository's official assets/ folder
gzip -9 -c uboot_board.img > armbian-install-amlogic/assets/uboot_board.img.gz

# 3. Verify that .img.gz is intact and decompresses to the exact hash from step 1
gzip -t armbian-install-amlogic/assets/uboot_board.img.gz \
  && gzip -dc armbian-install-amlogic/assets/uboot_board.img.gz | sha256sum

# 4. If you placed an uncompressed .img copy in assets/ during bench testing, delete it
rm -f armbian-install-amlogic/assets/uboot_board.img
```

*(Because long stretches between `0` and `data` or inside the `8 MiB` `env` are zeros, a `132 MiB` dump typically shrinks to `500 KiB–1 MiB` with `gzip -9`, and an `8 MiB` `Envs Only` asset shrinks to roughly `10 KiB`.)*

Finally, open `armbian-install-amlogic/profiles/<identifier>.conf`, paste the 64 hex characters inside `ASSET_SHA256="..."`, re-inject one last time via [Section 5](#5-injecting-the-profile-into-the-installation-media) (confirming hash validation in the injector), and wrap up verification in [Chapter 09 — Auditing with `tools/`, Hardware Validation, and Troubleshooting](09-verification-and-testing.md).

---

[← Previous: 07 — Method 3 (Zeroed `reserved`)](07-method-3-zeroed-reserved.md) | [Wiki Index](README.md) | [Next: 09 — Audit, Validation, and Troubleshooting →](09-verification-and-testing.md)
