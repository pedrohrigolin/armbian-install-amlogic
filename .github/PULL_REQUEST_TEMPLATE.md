<!--
  Before submitting, please read the Contribution Guide:
  - English: CONTRIBUTING.en.md
  - Português: CONTRIBUTING.md (você pode descrever o PR em inglês ou português)
-->

## Summary

<!-- Explain Why this change is needed and What was changed. -->

### Why
-

### What
-

## Type of Change

- [ ] New device profile & asset (`<identifier>.conf` + `uboot_<identifier>.img.gz`)
- [ ] Bug fix or improvement in installer / injectors / `tools/` / `extras/`
- [ ] Documentation or Technical Wiki (`README*`, `CONTRIBUTING*`, `docs/`)

---

## New Device Profile Checklist *(complete only if adding/updating a profile)*

- [ ] Target is a consumer Amlogic device originally shipped with Android (not an SBC; for `GXBB` / 1st-gen `S905`, a prior thread was opened in [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions))
- [ ] Follows the exact naming convention (`<identifier>.conf` + `uboot_<identifier>.img.gz` with `gzip -9`; mandatory `_envs_only` file suffix and `(Envs Only)` in `BOARD_NAME` for Method 1)
- [ ] No uncompressed `.img`, `.bin`, `.log`, or `backup_*.img.gz` files are included in the commit
- [ ] All 6 required `.conf` keys are set (`KEY=VALUE` without spaces around `=`, Unix `LF`), with non-empty `ASSET_SHA256` computed over the **uncompressed `.img`**
- [ ] Step 0 (`env`) was generated strictly by the official `main`-branch `aml_autoscript` with **no intermediate reboot** before extraction
- [ ] Sanitized with `tools/clean_asset.sh` (`keys`+`env`+`sector0` for Method 2; `reserved`+`env`+`sector0` for Method 3; none beyond Step 0 for Method 1) and audited with `tools/scan_asset.py --env <MiB> --dump-env`
- [ ] Validated on physical hardware booting from eMMC across **3 consecutive reboots** (cold + warm) with stable Ethernet MAC and `/etc/machine-id`

### Hardware Evidence *(required for New Device PRs)*
- **Device model & Board ID:**
- **BL2 Built date & U-Boot banner:**
- **Extraction method & offsets (`ASSET_OFFSET` / `LINUX_START_SECTOR`):**
- **SHA-256 hashes of original backups (`user` / `boot0` / `boot1` — hashes only, never attach backups):**
- **Ethernet MAC origin in Linux (`sysfs` / `addr_assign_type` / `dmesg`):**
- **Output of `tools/scan_asset.py --env <MiB> --dump-env`:**

```text

```

- **UART boot log from eMMC (from BL2 through kernel login prompt):**

```text

```

---

## Code & Documentation Checklist *(complete if modifying scripts, tools, or docs)*

- [ ] `bash -n` and `shellcheck -S warning` pass on all modified shell scripts
- [ ] `python3 -B -m py_compile` passes on modified Python tools
- [ ] Any `dialog` changes use `dialog_size` / `"${DIALOG_SIZE[@]}"` and fit cleanly inside an `80x24` terminal
- [ ] Documentation updates keep exact 1-to-1 parity between Portuguese (`pt-br`) and English (`en`) and preserve binary units (`KiB`/`MiB`/`GiB`)
