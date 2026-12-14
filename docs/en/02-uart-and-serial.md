# 02 — UART / Serial Console Connection

> **Language / Idioma:** **[🟢 English]** | [Português](../pt-br/02-uart-and-serial.md)

[← Previous: 01 — Boot and Layout](01-boot-and-layout.md) | [Wiki Index](README.md) | [Next: 03 — Preparation, Backups, and Recovery →](03-preparation-and-backups.md)

---

To port a new device or extract and validate assets safely, access to the board's **UART serial console** is indispensable. Unlike HDMI video output — which only initializes after the bootloader has already loaded scripts or the kernel — the UART port outputs messages in real time from the very first instant of power-on (BootROM BL1, RAM initialization in BL2, and the interactive U-Boot prompt).

## 1. Recommended USB-TTL Adapters (3.3V Logic)

The UART ports on Amlogic SoCs operate strictly at **`3.3V` TTL logic level**. To connect them to a computer's USB port, use a USB-to-Serial TTL converter:

- **Silicon Labs CP2102** *(used in this project's tests)*: great cost-benefit, native `cp210x` driver in the Linux kernel (exposed as `/dev/ttyUSB0`), and stable operation at both `115200` and high baudrates such as `921600`.
- **FTDI FT232RL**: very reliable with native support (`ftdi_sio`); most modules have a physical jumper selecting between `3.3V` and `5V` — **always keep it in the `3.3V` position**.
- **WCH CH340G / CH343**: inexpensive and common alternative, also natively recognized on Linux (`ch341`).

> [!CAUTION]
> **Watch the voltage level.** Never connect standard **RS-232** serial adapters (DB9 connector, operating at `±12V`) or USB-TTL modules configured for **`5V` logic** directly to the board's pins: doing so will burn the I/O pins of the Amlogic SoC.

---

## 2. Locating the UART Pins on the Board (3 Common Layouts)

After opening the device's enclosure, look on the PCB for a group of **3 or 4 aligned contacts** near the edge, the SoC, or the power jack. On consumer Amlogic boards, they usually appear in one of these three layouts:

### 2.1 Through-hole pads with silkscreen labels on the PCB

The most convenient scenario: plated through-holes at standard `2.54 mm` pitch with **`RX`**, **`TX`**, and **`GND`** silkscreened beside them (lets you solder a male pin header or seat test probes firmly).

![Board with through-hole pads labeled RX, TX, and GND](../images/uart-through-hole-labeled.jpg)

### 2.2 Surface test pads (*SMD test pads*) with labels

Some boards have no drilled holes, exposing only small flat circular copper pads on the PCB surface with **`TX`**, **`RX`**, and **`GND`** printed nearby:

![Board with surface test pads labeled TX, RX, and GND](../images/uart-test-pads-labeled.jpg)

- **Mechanical care when soldering onto test pads**: since no barrel goes through the board, the copper pad is bonded only to the surface resin. Pre-tin the pad lightly, use thin flexible wire (such as `AWG 28` or `AWG 30`), and **strain-relieve the wires against the enclosure or PCB edge with Kapton/electrical tape** — pulling directly on the wire will easily tear the copper pad off the board.

### 2.3 Unlabeled 4-hole header footprint

Very common on compact boards: a white rectangular outline with **4 aligned holes** (where pin 1 often has a square pad and the other three have round pads), with no silkscreen showing which pin is which:

![Amlogic S905X3 board with unlabeled 4-hole UART footprint](../images/uart-through-hole-unlabeled.jpg)

#### How to identify each pin with a multimeter (before connecting the adapter):

1. **Identify `GND` (with the board POWERED OFF)**:
   - Set the multimeter to **continuity test** (beep / low-resistance mode).
   - Touch one probe to the metal shield of the HDMI, USB, or RJ45 port and test each of the 4 holes with the other probe. The hole that beeps (`~0 Ω`) is **`GND`**.
2. **Separate `VCC`, `TX`, and `RX` (with the board POWERED ON, `20V DC` voltage scale)**:
   - Keep the black probe on the metal shield (`GND`) and measure the remaining 3 holes carefully so you do not slip and short two neighboring pins:
   - **`VCC` (`3.3V` or `5V` steady)**: stays locked at the supply rail voltage from the moment power is plugged in, with no fluctuation. **Note which pin it is so you leave it DISCONNECTED.**
   - **Board `TX`**: rises near `3.3V`, but shows **brief rapid drops/fluctuations** during the first seconds of boot (around `2.8V`–`3.2V` on a multimeter) as the bootloader transmits text.
   - **Board `RX`**: remaining pin (usually reads `0V` or steady `3.3V` via pull-up resistor, without fluctuating on its own at boot).

---

## 3. How to Wire the Leads (3-Wire Cross-Connection)

UART communication always connects transmit (`TX`) on one side to receive (`RX`) on the other, sharing only the ground reference (`GND`):

```text
  Amlogic Board                       USB-TTL Adapter (e.g., CP2102)
 ┌─────────────┐                     ┌───────────────────────────────┐
 │         GND ├─────────────────────┤ GND                           │
 │          TX ├─────────────────────┤ RX (or RXD)                   │
 │          RX ├─────────────────────┤ TX (or TXD)                   │
 │   VCC (3V3) ├── ✕ DO NOT CONNECT  │ 3V3 / 5V  ── ✕ DO NOT CONNECT │
 └─────────────┘                     └───────────────────────────────┘
```

| Pin on board | Connect to (on CP2102) | Role |
| :--- | :--- | :--- |
| **`GND`** | **`GND`** | Common signal ground reference (without it you get garbled characters). |
| **`TX`** | **`RX` / `RXD`** | Data transmitted by the board to your computer screen. |
| **`RX`** | **`TX` / `TXD`** | Keystrokes sent from your computer to the board (to interrupt U-Boot and type commands). |
| **`VCC` (`3V3` / `5V`)** | **None (leave unconnected)** | **Never connect** — see the warning below. |

> [!WARNING]
> **Never connect the `VCC` (`3.3V` or `5V`) lead between the USB-TTL adapter and the board.** The board must be powered exclusively by its own DC power supply. Connecting the adapter's `VCC` back-feeds current from your computer's USB port when the board supply is unplugged, preventing a clean SoC/eMMC reset and risking damage to the adapter or board voltage regulator.

**Practical tip:** Always plug the USB-TTL adapter into your computer and open the terminal program **before** plugging in the board's power supply — that way you capture the complete log from the very first line of the BootROM.

---

## 4. Serial Parameters and Port Permissions on Linux

### 4.1 Baudrates used on Amlogic

All boards use **`8N1`** framing (8 data bits, no parity, 1 stop bit) and **flow control disabled** (*Hardware Flow Control / RTS-CTS: Off* and *Software Flow Control / XON-XOFF: Off*):

| Baudrate | Where it is found |
| :--- | :--- |
| **`115200`** | Default across the vast majority of Amlogic SoCs (GXL, G12A, SM1 — including **ATV A5**, **BTV B9**, and **BTV E10**). Always test this value first. |
| **`921600`** | Used on newer platforms such as **HTV H8** (SC2 / S905X4). |
| **`1500000`** | Occasionally found on specific firmwares; test if both `115200` and `921600` print garbled characters. |

### 4.2 Identify the port and grant user access on Linux

After plugging the CP2102 into your computer's USB port, check which device node was created (usually `/dev/ttyUSB0`):

```bash
ls -l /dev/ttyUSB* /dev/ttyACM* 2>/dev/null
```

To open the serial port without `sudo`, add your user to the group that owns the device (`dialout` on Debian/Ubuntu, or `uucp` on Arch Linux) and log out/back in:

```bash
sudo usermod -aG dialout "$USER"
```

---

## 5. Terminal Programs and Log Recording

Always enable **logging to a file** during extractions and tests: many critical BootROM messages (`eMMC boot @ 0`, `CHK`, `MPT`) scroll past in fractions of a second.

### 5.1 `picocom` from the command line (recommended on Linux)

Lightweight, straightforward, and free of hidden settings that enable flow control by mistake:

```bash
# Install (Debian / Ubuntu)
sudo apt install picocom

# Standard 115200 connection recording the entire session to a file
picocom -b 115200 --logfile uart-session.log /dev/ttyUSB0

# For 921600 boards (e.g., HTV H8)
picocom -b 921600 --logfile uart-session.log /dev/ttyUSB0
```

- **To exit `picocom`**: press **`Ctrl+A`** followed by **`Ctrl+X`**.

### 5.2 Practical suggestion — `picocom-launcher`

If you open serial sessions frequently and prefer not to type the port, baudrate, and log flags manually for every test, one option is **[`picocom-launcher`](https://github.com/pedrohrigolin/picocom-launcher)** (an interactive wrapper around `picocom`). It lists connected `/dev/ttyUSB*` devices, includes a quick reference of common embedded baudrates, and supports recording a **logfile** straight from the interactive menu.

### 5.3 Other Linux alternatives

- **`tio`**:

  ```bash
  tio -b 115200 --log --log-file uart-session.log /dev/ttyUSB0
  ```
  *(To exit: `Ctrl+T` followed by `Q`.)*

- **`minicom`**:

  ```bash
  minicom -D /dev/ttyUSB0 -b 115200 -C uart-session.log
  ```
  *(Important: in `minicom`, go to `Ctrl+A` → `O` → `Serial port setup` and press `F` to set **Hardware Flow Control : No**, otherwise keystrokes will not reach U-Boot.)*

- **`screen`**:

  ```bash
  screen -L -Logfile uart-session.log /dev/ttyUSB0 115200
  ```
  *(To exit: `Ctrl+A` followed by `K` and confirm with `y`.)*

---

## 6. Interrupting Autoboot and Quick Serial Diagnostics

Many Amlogic firmwares (and `aml_autoscript` itself, which sets `bootdelay=1`) wait only **1 second** before booting automatically. To drop into the U-Boot prompt (`gxl_p212_v1#`, `sc2_ah212#`, etc.):

1. Leave the serial terminal window open and focused **before** powering the board.
2. Repeatedly press **`Enter`** (or `Space`) on your keyboard **the exact moment you plug in the board's power supply**, until the `#` prompt appears and stops the countdown.

### Common UART symptom table

| What appears in the terminal | Most likely cause | Solution |
| :--- | :--- | :--- |
| Terminal stays 100% blank on power-on | `TX` and `RX` wired uncrossed (`TX→TX`), wrong PCB pin, or wrong `/dev/ttyUSB*` port | Swap the `TX` and `RX` leads with each other and verify `GND` is solid. |
| Garbled symbols (`▒▒x~`) appear as soon as power is applied | Mismatched baudrate or disconnected/cold-soldered `GND` wire | Check `GND` continuity; switch baudrate from `115200` to `921600` (or `1500000`). |
| Start of boot is garbled for 1 line and then turns readable (or vice versa) | Some SoCs change baudrate between BootROM/BL2 and the kernel, or `console=` uses a different rate | Use the baudrate where **U-Boot** is readable (that is where you interact during extraction). |
| You can read the whole log cleanly, but `Enter` never interrupts U-Boot or types anything | Broken/cold-soldered `adapter TX → board RX` wire, *Hardware Flow Control* enabled, or factory firmware shipped with `bootdelay=0` | Disable `RTS/CTS` in the terminal (use `picocom`), inspect the `RX` solder joint on the board, and if wiring is good, see the `bootdelay=0` section below. |

### 6.1 When the firmware ships with `bootdelay=0`

Some factory firmwares ship with `bootdelay=0` in the U-Boot environment. When this happens, even with 100% correct wiring, adapter, and terminal settings, U-Boot skips waiting for a keystroke completely and boots Android within the same millisecond — making it look as if the `RX` pin is unresponsive.

Before moving on to Chapter 03, there are **two ways** to unlock the U-Boot prompt without ruining the board's original factory state:

#### Option 1 — Try `Reboot to bootloader` from Android Recovery (non-destructive)

If stock Android still works on the board, it is worth trying this path first because it writes no changes to the eMMC:

1. Power off the board, hold the **physical recovery button** (usually hidden inside the AV/3.5 mm jack or a pinhole labeled *Reset*), and plug in power until the **Android Recovery** menu appears on HDMI (or, if USB debugging is enabled, run `adb reboot recovery`).
2. Navigate the menu with a USB keyboard and look for **`Reboot to bootloader`**.
3. Keep the serial terminal open: on some Amlogic firmwares, this option makes U-Boot halt automatically at the `#` prompt on the UART port on the next reset.

> [!NOTE]
> This method does not always work: several firmwares strip the option from the recovery menu or redirect `Reboot to bootloader` to *fastboot* / *USB burning* mode instead of the interactive serial prompt. If it does not drop to the `#` prompt, proceed to Option 2.

#### Option 2 — Unlock only `bootdelay` with a minimal `aml_autoscript` (recommended)

At this stage you **have not taken the full eMMC backup yet** (which happens in [Chapter 03](03-preparation-and-backups.md)). Therefore, you should **not** trigger the project's full `aml_autoscript` yet — it would erase 84 original Android variables before you even save the factory backup.

The cleanest and safest approach is to compile a **minimal `aml_autoscript`** that modifies **only** `bootdelay` to `2` seconds, leaving the rest of the factory environment intact:

1. On your Linux computer, install the `u-boot-tools` package (which provides `mkimage`):

   ```bash
   sudo apt install u-boot-tools
   ```

2. Create a text file `bootdelay.cmd` containing only the commands to increase the wait time and save the environment:

   ```bash
   cat << 'EOF' > bootdelay.cmd
   setenv bootdelay 2
   saveenv
   EOF
   ```

3. Compile `bootdelay.cmd` into an executable U-Boot script image (`aml_autoscript`):

   ```bash
   mkimage -C none -A arm -T script -d bootdelay.cmd aml_autoscript
   ```

4. Copy the generated `aml_autoscript` file to the **root of a FAT32 partition** on a USB drive (preferably a separate USB drive, or note to replace it afterward).
5. With the serial terminal open recording a log and **only that USB drive plugged in**, hold the **physical recovery button** and connect board power. Factory U-Boot will enter the update path, read `aml_autoscript` from the USB drive, run `setenv bootdelay 2` + `saveenv` (visible in the UART log), and continue booting normally.
6. Unplug that USB drive (or delete the temporary `aml_autoscript`) and reboot the board: the UART log will now show the countdown (`Hit any key to stop autoboot: 2`), letting you interrupt U-Boot cleanly with `Enter`.

> [!WARNING]
> **Do not confuse this file with the official extraction scripts.** As soon as you confirm over UART that `bootdelay` is unlocked, **delete this temporary `aml_autoscript`** before preparing the Armbian USB drive in [Chapter 04 — Step 0](04-step0-uboot-env.md). For extraction Step 0, the USB drive must hold exclusively the official `main`-branch scripts from `pedrohrigolin/amlogic-bootscripts-Armbian`.

---

[← Previous: 01 — Boot and Layout](01-boot-and-layout.md) | [Wiki Index](README.md) | [Next: 03 — Preparation, Backups, and Recovery →](03-preparation-and-backups.md)
