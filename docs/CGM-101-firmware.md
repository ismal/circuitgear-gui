# CGM-101 firmware and USB protocol

This document describes what the CGM-101 (CircuitGear Mini) firmware in `Firmware/Mini/Device1.hex` does, and the command protocol the GUI uses to talk to it.

It was worked out by disassembling the hex file offline and comparing it with the GUI source. No commands were sent to a device to produce it. Items marked *probably* are read from the code without a GUI call or a test that confirms them. The addresses given are byte addresses in the flash image.

## Summary

- The CGM-101 is built around **one microcontroller**, an Atmel **ATxmega in the 100-pin A1 family**, most likely the **ATxmega128A1**. The scope inputs need no FPGA: the chip's own ADCs, DMA and timers do the sampling.
- The **waveform generator is a separate chip** on an SPI bus. This firmware only forwards the generator commands to it. That chip's firmware is not in this repository.
- The USB link is an **FTDI FT245-style parallel FIFO**, not a serial UART. To the PC it looks like an ordinary serial port.
- Commands are short ASCII lines ending in a newline. Replies start with one letter, followed by binary data or text.

The CGR-201 is different: its `Firmware/MK2/Device2.hex` (1.8 MB) is an FPGA image. Nothing below applies to it.

## The firmware file

| | |
|---|---|
| File | `Firmware/Mini/Device1.hex`, Intel HEX, all checksums valid |
| Size | 9,610 bytes of code and data at `0x0000`–`0x2589` |
| Contents | Application only. The bootloader lives in the chip's separate boot section and is not in this file; a firmware upgrade never overwrites it. |
| Identification | The text `*Syscomp CircuitGear Mini V`, completed at run time to `V1.2.` plus one character (see `i` below) |

**Why ATxmega A1.**
- The code uses the XMEGA CPU registers (CCP, RAMPD/X/Y/Z, EIND).
- The software reset is done with `CCP = 0xD8; RST.CTRL = 1`, which only exists on XMEGA.
- It uses ports H, J, K and Q, which only the 100-pin A1 parts have.
- It uses SRAM up to `0x314F`, more than the 4 KB of the ATxmega64A1.

## Hardware use

| Block | Use |
|---|---|
| ADCA, ADCB | One per scope channel. Calibrated at start-up from the production signature row (`ADCACAL`/`ADCBCAL`). |
| DMA channels 0 and 1 | Copy ADC results into two 1024-sample ring buffers: channel A at SRAM `0x2941`, channel B at `0x2010`. |
| TCC0 | Sample timer for the fast rates. Its overflow interrupt (vector 14, handler `0x1094`) ends a capture and sends the `D` reply. |
| TCD0 | Sample timer for the slow rates. Its interrupt (handler `0x1202`) samples in software and also sends the `D` reply. |
| TCE0, TCE1 | Strip chart sample timing; digital input reporting |
| TCC1 | Auto-trigger timeout (`a` command). On timeout it calls the same forced-trigger routine as `M`. |
| ACA, ACB | Analog comparators, one pair per channel. They detect the trigger: their interrupts set the trigger state to 2. |
| DACA, DACB | Channel 0: input offset (`o`). Channel 1: comparator reference, i.e. the trigger level (`H`). |
| SPIC + PORTC chip select | Link to the waveform generator chip. Routine `0x0D66` sends a byte, `0x0D88` reads one. |
| PORTC (other pins) | Input switches: AC/DC coupling (`A`, `D`) and attenuator (`P`), probably relays or analog switches |
| PORTD, PORTE | USB FIFO: 8-bit data on PORTD, handshake (RD#, WR, TXE#, RXF#) on PORTE. Byte output is routine `0x1A30`. |
| PORTJ | 8 digital inputs |
| PORTK | 8 digital outputs |
| EEPROM | Calibration values (`e`, `E`) and the bootloader request flag (`*`) |

## Command format

- A command is ASCII text ending in a newline (`\n`), at most 32 characters.
- A longer line gives the reply text `Error: Command buffer overrun, command too long.`
- The first character selects the command through a jump table at flash `0x232`, one entry per character from `*` (0x2A) to `s` (0x73).
- Numbers are decimal and separated by a space, e.g. `H 1200 1300`.
- Commands with a channel use `A` or `B`, or a lower-case letter where noted.
- A badly formed argument gives `Error: Incorrect use of command.`
- An unknown first character gives `Error: Unknown command: ` followed by the character and a newline. The GUI gets this reply at connect, from the two empty lines it sends before `i`. It is harmless.

Valid first characters: `* + - A B C D E F H M N O P Q R S T W X a c d e i o q r s`

## Commands

### Scope capture

| Cmd | Arguments | What it does | Sent by the GUI |
|---|---|---|---|
| `c` | – | Starts one capture: sets the sample timer, starts DMA on both channels and arms the trigger. When the capture is complete the firmware sends the `D` reply. A new `c` replaces a capture in progress. | `scope.tcl`, for every capture |
| `B` | rate code, e.g. `BC` | Sample rate: ADC clock prescaler and sample timer. Codes `0`–`9` and `A`–`J`: 2 MHz down to 0.5 Hz (table in `CGRMINI.tcl`, `timebase::getSamplingRate`). | `timebase.tcl` |
| `P` | `a`, `A`, `b` or `B` | Input attenuator of channel A or B: lower case = off (sensitive ranges), upper case = on | `vertical.tcl` |
| `D` | `A` or `B` | DC coupling for that channel | `vertical.tcl` |
| `A` | `A` or `B` | AC coupling for that channel | `vertical.tcl` |
| `o` | `A` or `B`, number | Channel offset (ground marker shift). Channel A is written to DACB, channel B to DACA. | `vertical.tcl`, offset calibration |

### Trigger

| Cmd | Arguments | What it does | Sent by the GUI |
|---|---|---|---|
| `H` | low high | Trigger level: written to DAC channel 1, the comparators' reference | `trigger.tcl` |
| `+` / `-` | – | Trigger on the rising / falling edge | `trigger.tcl` |
| `S` / `s` | – | Trigger source channel A / B | `trigger.tcl` |
| `Q` / `q` | – | External / internal trigger | `trigger.tcl` |
| `R` / `r` | – | Auto trigger on / off | `trigger.tcl` |
| `a` | count | Auto-trigger timeout, in 32 µs steps (the GUI sends 1000–62500) | `trigger.tcl` |
| `T` | steps | Trigger position: how much of the capture comes before the trigger point | `trigger.tcl` |
| `M` | – | Trigger now (manual trigger) | `trigger.tcl` |

### Strip chart

| Cmd | What it does | Sent by the GUI |
|---|---|---|
| `C` | Starts the strip chart (continuous slow sampling) and empties its buffer | `scope.tcl` |
| `F` | Sends every sample collected since the last `F` (see the `S` reply below) | `scope.tcl`, about every 50 ms |
| `X` | Stops the strip chart | `main.tcl` at connect, `scope.tcl`, `timebase.tcl` |

### Digital I/O

| Cmd | Arguments | What it does | Sent by the GUI |
|---|---|---|---|
| `O` | byte | Sets the 8 digital outputs (PORTK) | `digio.tcl` |
| `N` | – | Reads the 8 digital inputs (PORTJ). Reply: `I` + 1 byte. | not used |
| `d` | count | Interval for automatic digital-input reports, which also come back as `I` + 1 byte | sent to the CGR-201 only |

### Waveform generator: `W` + a second letter

The firmware forwards these over SPI to the generator chip. The meanings come from the GUI.

| Cmd | What it does | Sent by the GUI |
|---|---|---|
| `WW n` | Waveform: 0 sine, 1 square, 2 triangle, 3 a fourth built-in shape, 4 stored custom, 5 noise | `waveform.tcl` |
| `WR` | Applies the selection and reads back the waveform table. Reply: `W` + 256 bytes. | `waveform.tcl` |
| `WF b2 b1 b0` or `WF b3 b2 b1 b0` | Frequency, as a DDS phase step of 3 or 4 bytes, most significant byte first | `waveform.tcl` |
| `WA n` | Amplitude | `waveform.tcl` |
| `WO n` | DC offset | `waveform.tcl` |
| `WC i v` | Sets sample `i` of a custom waveform to `v` | `waveform.tcl` |
| `Wc` | Applies the custom waveform | `waveform.tcl` |
| `WX` | Saves the custom waveform in the generator chip | `waveform.tcl` (Save Custom) |
| `WS n`, `WP n`, `WD n` | Pulse output: clock prescaler, period, duty cycle in clock counts | `digio.tcl` |

Any other second letter gives `Error: Unknown command: <letter>`.

### System

| Cmd | Arguments | What it does |
|---|---|---|
| `i` | – | Identification. Reply: `*Syscomp CircuitGear Mini V1.2.` followed by one character that the firmware asks from the generator chip over SPI, *probably* that chip's version. |
| `e` | address | Reads one EEPROM byte. Reply: `e` + 1 byte. The GUI reads the calibration values this way. |
| `E` | address value | **Writes** one EEPROM byte: changes the stored calibration. |
| `*` | – | Firmware upgrade: replies with a short handshake, writes a request flag into the EEPROM and resets the chip into its bootloader. **Writes to the chip.** |

**`E` and `*` change what is stored on the device.** Never send them while experimenting.

## Reply formats

All binary values are sent **high byte first**. Each reply starts with one ASCII letter.

| Reply | Length | Answer to | Contents |
|---|---|---|---|
| `D` | 4098 bytes | `c` | Scope capture, see below |
| `S` | 5 bytes each | `F` | One strip chart sample, see below |
| `s` | 1 byte | `F` | No new strip chart samples |
| `I` | 2 bytes | `N`, `d` | `I` + digital input byte |
| `e` | 2 bytes | `e` | `e` + EEPROM byte |
| `W` | 257 bytes | `WR` | `W` + 256 bytes of the generator's waveform table, used for the waveform preview |
| `E`… | text, ends with `\n` | any | `Error: …` messages |

### `D`: scope capture (answer to `c`)

```
offset  size   contents
0       1      'D' (0x44)
1       1      trigger state
2       4096   1024 sample pairs, in time order:
               A high, A low, B high, B low   (pair 0 = oldest sample)
```

**Trigger state:**

| Value | Meaning |
|---|---|
| 1 | No trigger: the capture ended without a trigger event (seen at slow sample rates) |
| 2 | Triggered: a comparator saw the trigger edge. The GUI shows "Triggered" only for 2. |
| 3 | Forced trigger: the auto-trigger timeout (`a`) expired, or `M` was sent |

**Samples:**
- The firmware sends both 1024-sample ring buffers starting at the oldest sample. At the fast rates the start position comes from the DMA transfer counter; at the slow rates from the software write pointer.
- Each value is a 2-byte ADC result: `value = 256*high + low`.
- The GUI converts it to volts as `(1023 − value) × step − groundMarker`. `step` is the volts per count of the current range, after calibration. 1023 is the zero line, so a **higher value is a lower voltage** (see `vertical::snapshotVoltage`).

**Where:** sent by interrupt handler `0x1094` for the fast rates and `0x1202` for the slow rates. The GUI parses it in `usbSerial::processResponse` (`CGRMINI.tcl`) and `scope::processData` (`scope.tcl`).

### `S` / `s`: strip chart samples (answer to `F`)

```
offset  size  contents
0       1     'S' (0x53)
1       2     channel A, high byte first
3       2     channel B, high byte first
```

- **One `F` can produce many `S` records in a row.** The firmware sends every sample between its read pointer and its write pointer, then stops. The samples come from the same 1024-entry ring buffers as a capture. The GUI handles each 5-byte record separately (`scope::stripChartSample`).
- If there is nothing new, the reply is a single `s` (0x73).
- The sample values are converted to volts in the same way as a capture.

**Where:** handler `0x0B84`.

## Commands the GUI sends that this firmware does not know

| Command | Used for | Effect on a CGM-101 |
|---|---|---|
| `V`, `J`, `G`, `Y`, `f`, `k`, `!`, `U`, `u` | Other models' features | Not sent to a CGM-101 |
| `p` (`trigger.tcl:469`) | Pulse count | No handler in this firmware. Not checked whether the GUI sends it to a CGM-101. |
| `WM`, `WV`, `WY`, `WZ`, `Wz` | Tone burst and waveform trigger (added in GUI 2.15) | Reply `Error: Unknown command:`. The feature does nothing. |
| `WS0` / `WS1` as waveform trigger source | Waveform trigger source | This firmware reads `WS` as the pulse-output prescaler, so it may change the pulse output instead |

The last two rows were not tested on a device.

## Method

1. Decoded the Intel HEX file into a binary image and listed its text strings.
2. Disassembled it with a small purpose-written AVR disassembler: the interrupt vector table, the command jump table at `0x232` and each command handler.
3. Named the registers with the ATxmega A1 I/O map.
4. Matched each command and reply with the GUI code that sends or parses it (`CGRMINI.tcl`, `scope.tcl`, `trigger.tcl`, `vertical.tcl`, `waveform.tcl`, `digio.tcl`, `timebase.tcl`, `main.tcl`).

The vector numbers were matched to peripherals by their handlers' register use, not from a datasheet table.
