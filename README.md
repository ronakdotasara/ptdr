# Passive TDR — Complete Build, Flash & Monitor Guide

## Files in this project

```
ptdr/
├── top.v        ← FPGA Verilog source
├── ptdr.pcf     ← Pin constraints
├── Makefile     ← Build & flash commands
└── README.md    ← This file
```

---

## Wiring (No 74HC04 — only 74HC08 AND gate)

```
VSDSquadron FM GPIO_2 ──────────────────────────── AND gate Input A
                    │
                    └── 100Ω ── RJ45 pin 1 (pair 1 tip) ──── cable ──── OPEN
                                      │
VSDSquadron FM GPIO_4 ◄───────────────┘   (tap the combined signal here)
                    │
                    │  [FPGA inverts internally]
                    │
VSDSquadron FM GPIO_5 ──────────────────────────── AND gate Input B
                                                          │
VSDSquadron FM GPIO_3 ◄─────────────────────── AND gate Output

RJ45 pin 2 (pair 1 ring) ──── GND

74HC08 VCC ──── FPGA 3.3V pin
74HC08 GND ──── FPGA GND pin
```

---

## Step 1 — Install Tools (if not already installed)

### Ubuntu / Debian
```bash
sudo apt update
sudo apt install yosys nextpnr-ice40 fpga-icestorm
```

### Windows (WSL2 recommended)
Install WSL2 with Ubuntu, then run the Ubuntu commands above.

### macOS (Homebrew)
```bash
brew install icestorm yosys nextpnr
```

---

## Step 2 — Build the Bitstream

Open a terminal in the `ptdr/` folder and run:

```bash
make
```

You should see:
```
yosys ... synthesising top.v → ptdr.json
nextpnr-ice40 ... place and route → ptdr.asc
icepack ... packing → ptdr.bin
```

If there are no errors, `ptdr.bin` is your bitstream ready to flash.

---

## Step 3 — Flash to VSDSquadron FM

1. Plug the board into your PC via USB-C
2. Run:

```bash
make flash
```

This runs `iceprog ptdr.bin` which programs the ICE40 flash.

### Windows — if iceprog doesn't find the board
- Open Device Manager → look for "USB Serial Converter" or "FTDI"
- Install FTDI D2XX drivers from https://ftdichip.com/drivers/d2xx-drivers/
- Then retry `make flash`

### Expected output of iceprog
```
init..
cdone: high
reset..
cdone: low
programming..
cdone: high
Bye.
```
`cdone: high` at the end = success.

---

## Step 4 — View Readings in CoolTerm

### Settings to configure (one-time setup)

1. Open **CoolTerm**
2. Click **Options** (top toolbar)

#### Port Settings tab
| Setting | Value |
|---|---|
| Port | Select your board's COM port (Windows: COM3/COM4 etc, Mac: /dev/cu.usbserial-*, Linux: /dev/ttyUSB0) |
| Baudrate | **9600** |
| Data Bits | **8** |
| Parity | **None** |
| Stop Bits | **1** |

#### Terminal tab
| Setting | Value |
|---|---|
| Terminal Mode | **Line Mode** |
| Enter Key Emulation | CR+LF |

3. Click **OK**
4. Click **Connect** (top-left green button)

### What you will see

```
L0300
L0300
L0300
L0299
L0300
```

| Reading | Meaning |
|---|---|
| `L0300` | 300 cm = 3.00 m cable ✓ correct |
| `L0000` | No reflection — cable terminated or missing |
| `L9999` | Noise / wiring issue |

---

## Step 5 — LED Status Check

Before readings appear, confirm the LED state:

| LED Colour | Meaning | Action if stuck |
|---|---|---|
| 🔴 Red | PLL not locked | Wait 1–2 seconds, re-plug USB |
| 🔵 Blue | Locked, idle, no reflection | Check RJ45 wiring, cable open end |
| 🟢 Green (blinking fast) | Actively measuring | Normal operation |

---

## Calibration (Optional but recommended)

If readings are off by more than ±13 cm:

1. Connect a **1 m open-ended** cable of the same type
2. Note the `COUNT` value — you need to temporarily add this debug output or measure via serial
3. Calculate your cable's actual NVP:
   ```
   multiplier = (actual_length_cm × 2 × 768,000,000) / (COUNT × 30,000,000,000)
   ```
4. In `top.v`, line with `COUNT * 16'd977`, replace `977` with your value × 100
5. Rebuild and reflash: `make && make flash`

---

## Troubleshooting

| Problem | Likely cause | Fix |
|---|---|---|
| `iceprog` not found | IceStorm not installed | `sudo apt install fpga-icestorm` |
| No COM port appears | FTDI driver missing | Install FTDI drivers |
| CoolTerm shows garbage | Wrong baud rate | Set exactly 9600 |
| Always reads `L0000` | Cable end not open, or GPIO4 not wired | Check RJ45 pin 1 → GPIO_4 wire |
| Always reads `L9999` | Noise, GPIO5→AND gate floating | Check GPIO_5 → AND input B wire |
| Red LED stays on | PLL failure | Re-flash, try different USB cable |
