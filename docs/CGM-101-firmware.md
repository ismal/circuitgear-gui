# CGM-101 firmware and USB protocol

This document describes what the CGM-101 (CircuitGear Mini) firmware in `Firmware/Mini/Device1.hex` does, and the command protocol the GUI uses to talk to it.

It was worked out by disassembling the hex file offline and comparing it with the GUI source. The trigger byte and the `M` problem were then checked on a CGM-101 with firmware V1.2.1. Only scope, trigger and generator commands were sent, never `E` or `*`. Items marked *probably* are read from the code without a GUI call or a test that confirms them. The addresses given are byte addresses in the flash image.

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

**Serial port settings:** 230400 baud, 8 data bits, no parity, 1 stop bit, no handshaking, as in the GUI on Windows.

**Writing your own program in Tcl on Windows:** run the event loop (`update` or `vwait`) between non-blocking writes. In a plain `tclsh` loop without it, only the first command arrived; every later one was lost. The GUI is not affected, because Tk runs the event loop.

Valid first characters: `* + - A B C D E F H M N O P Q R S T W X a c d e i o q r s`

## Commands

### Scope capture

| Cmd | Arguments | What it does | Sent by the GUI |
|---|---|---|---|
| `c` | – | Starts one capture: sets the sample timer, starts DMA on both channels and arms the trigger. When the capture is complete the firmware sends the `D` reply. A new `c` replaces a capture in progress. | `scope.tcl`, for every capture |
| `B` | rate code, e.g. `BC` | Sample rate: ADC clock prescaler and sample timer. `0`–`5`: ADC prescaler ÷16 to ÷512, nominally 2 MHz to 62.5 kHz. `6`–`C`: 2 MHz sampling, reduced to 51.2 kHz – 512 Hz ("subsampling" in the manual). `D`–`J`: strip chart, 20 ms to 2 s per sample. Exact rates are in `CGRMINI.tcl`, `timebase::getSamplingRate`. **`B0` is not usable:** measured against a known signal, it samples unevenly, at about 1.94 MS/s before the trigger point and 1.86 MS/s after it, and the trigger never fires. The GUI never uses it; 1 MS/s (`B1`) is the fastest real rate. | `timebase.tcl` |
| `P` | `a`, `A`, `b` or `B` | Input attenuator of channel A or B: lower case = off (sensitive ranges), upper case = on | `vertical.tcl` |
| `D` | `A` or `B` | DC coupling for that channel | `vertical.tcl` |
| `A` | `A` or `B` | AC coupling for that channel | `vertical.tcl` |
| `o` | `A` or `B`, number 0–4095 | Channel offset (ground marker shift): `N = 2047 − Voffset/(Step/2)`. `Step` is the ADC step: 0.025 V on the high range, 0.002481 V on the low range (manual 13.2). Channel A is written to DACB, channel B to DACA. | `vertical.tcl`, offset calibration |

### Trigger

| Cmd | Arguments | What it does | Sent by the GUI |
|---|---|---|---|
| `T` | level, 0–4095 | Trigger level, in half ADC steps: `N = Noffset − Vtrigger/(Step/2)` (manual 13.2). The firmware combines it with the `H` band into the two comparator references, DACB channels 0 and 1 (see below). | `trigger.tcl` (`sendCommand "T $triggerSteps"`) |
| `H` | low high | Trigger hysteresis: the distance of the lower and upper threshold from the trigger level, in half ADC steps. Not in the manual. The GUI default for the Mini was 15 15; values this small make the trigger fire on the wrong slope (see Known problems). | `trigger.tcl` (`trigger::updateHysteresis`), `main.tcl` at connect |

**How the trigger works** (handler `0x1EB2` for `T` and the one after it for `H`; comparator interrupts `0x0F6C`–`0x1092`). Two comparators of ACA (AC0 and AC1, large hysteresis) watch the trigger channel, each against its own DAC reference: `T + high` and `T − low`, swapped by `+`/`-`. `c` enables AC0's interrupt: the *arm* comparator. When the signal passes the first threshold, the arm interrupt switches AC0 off, clears both comparator flags and enables AC1's interrupt. When the signal then passes the other threshold, the *fire* interrupt sets the trigger byte to 2 and starts TCC0, which counts 512 more samples.
| `+` / `-` | – | Trigger on the rising / falling edge | `trigger.tcl` |
| `S` / `s` | – | Trigger source channel A / B | `trigger.tcl` |
| `Q` / `q` | – | External / internal trigger | `trigger.tcl` |
| `R` / `r` | – | Auto trigger on / off | `trigger.tcl` |
| `a` | count | Auto-trigger timeout, in 32 µs steps (the GUI sends 1000–62500) | `trigger.tcl` |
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
| `WW n` | Waveform: 0 sine, 1 square, 2 triangle, 3 sawtooth, 4 stored custom, 5 noise | `waveform.tcl` |
| `WR` | Applies the selection and reads back the waveform table. Reply: `W` + 256 bytes. | `waveform.tcl` |
| `WF b2 b1 b0` or `WF b3 b2 b1 b0` | Frequency, as a DDS phase value of 3 or 4 bytes, most significant byte first. One count is 0.2119 Hz (manual); on the tested device it is about 3.7% more, which the frequency calibration stored in the EEPROM (0.966 at address 512) corrects to within 0.2%. | `waveform.tcl` |
| `WA n` | Amplitude: n/4095 × 100 % | `waveform.tcl` |
| `WO n` | DC offset, 0–4095: `n = 4095 × (3 − Voffset)/6`, i.e. −3 V to +3 V | `waveform.tcl` |
| `WC i v` | Sets sample `i` (0–255) of the 256-sample custom waveform to the 8-bit value `v` | `waveform.tcl` |
| `Wc` | Applies the custom waveform | `waveform.tcl` |
| `WX` | Saves the custom waveform in the generator chip | `waveform.tcl` (Save Custom) |
| `WS n`, `WP n`, `WD n` | Pulse output: clock prescaler, period, duty cycle in clock counts | `digio.tcl` |

Any other second letter gives `Error: Unknown command: <letter>`.

### System

| Cmd | Arguments | What it does |
|---|---|---|
| `i` | – | Identification. Reply on the tested device: `*Syscomp CircuitGear Mini V1.2.1` + `\n`. It is built from `*Syscomp CircuitGear Mini V1.2.` followed by one character that the firmware asks from the generator chip over SPI, *probably* that chip's version. |
| `e` | address | Reads one EEPROM byte. Reply: `e` + 1 byte. The GUI reads the calibration values this way. |
| `E` | address value | **Writes** one EEPROM byte: changes the stored calibration. |
| `*` | – | Firmware upgrade: replies with a short handshake, writes a request flag into the EEPROM and resets the chip into its bootloader. **Writes to the chip.** |
| `g` | – | Only in the patched files from `Device1-boffin1.hex` on (see "Patched firmware" below). Reply: one line, `gBOFFIN` + patch level + feature words + `\n`, e.g. `gBOFFIN 1 trigfix`. The original firmware and `Device1-trigfix.hex` answer `Error: Unknown command: g`. |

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

**Trigger state** (checked on a CGM-101 with firmware V1.2.1, 1 kHz sine on channel A, 250 kHz sample rate):

| Value | Meaning | Seen on the device |
|---|---|---|
| 1 | No trigger information: the capture was not started by a trigger event | Every capture from code `8` (10.24 kHz) down, seen at codes `8`, `9` and `C`. Codes `6` and `7` (51.2 and 25.6 kHz) give 2 like the fast rates. Also every capture in the stuck state (see Known problems). |
| 2 | Triggered: a comparator saw the trigger edge. The GUI shows "Triggered" only for 2. | Level inside the signal: the waveform lands at the same sample position in every capture |
| 3 | Forced trigger: the auto-trigger timeout (`a`) expired, or `M` was sent | Level outside the signal with auto trigger on; the capture after `M` |

With auto trigger off (`r`) and the level outside the signal, no reply comes until `M` is sent.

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

## Known problems (seen on the device)

**`M` leaves the trigger off until the device is unplugged.** This happened on a freshly powered CGM-101, firmware V1.2.1, in 3 of 3 attempts:
1. `M` sent while a capture waits for a trigger (auto trigger off)
2. `M` sent right after `c` (auto trigger on)

That capture still arrives normally, with trigger byte 3. Every later capture has trigger byte 1 and is no longer started by the trigger level: with auto trigger off, captures come back immediately.

**What does not cause it:** captures forced by the auto-trigger timeout, which run the same firmware routine, and the slow sample rates and strip chart.

**What does not undo it** (each followed by the full trigger set-up again):
- `B0`/`B6` then `B3`
- another `M`
- `r` then `R`
- `Q` then `q`
- `C` then `X`

In the GUI, this is the **Manual Trigger** button.

**How it stays stuck** (worked out from the code, confirmed on the device):
1. TCC0 counts the 512 samples after the trigger point. Its overflow interrupt (`0x1094`) sends the capture.
2. No code ever clears TCC0's interrupt flags (`0x080C`). So if TCC0 once overflows while its interrupt is switched off, the overflow flag stays set.
3. The next `c` sets the trigger byte to 1 and switches the interrupt on (`0x0904`). The interrupt fires at once. It sends the *old* buffer contents with trigger byte 1, then switches the interrupt off again.
4. `c` carries on and arms the trigger. When the real trigger comes, TCC0 overflows with its interrupt off, which sets the flag for the next `c`. The device stays in this loop.

**How to get out of it without unplugging:**
1. Switch auto trigger off (`r`) and move the level out of reach (`T 4095`).
2. Send `c`: the old capture comes back at once, and the flag is cleared.
3. Send `c` again: this capture now really waits for a trigger.
4. Move the level into the signal. A normal triggered capture (byte 2) comes back, and triggering works again.

**What starts it** (repeatable, 5 of 5 trials each, 250 kHz, `a 1000`):

| Sequence | Result |
|---|---|
| Auto on, auto-trigger timer already expired, `B3`, 100 ms idle | stuck |
| Auto off, `B3`, 100 ms idle | fine |
| Auto on, `R` then `B3` at once (timer not yet expired), 100 ms idle | fine |
| Auto on, timer expired, `B3`, then the next commands at once | fine |
| Auto on, timer expired, `r` then `B3`, 100 ms idle | fine |

The stuck state appears about one auto-trigger timeout after the `B` command: about 32 ms with `a 1000`, and about 80–100 ms with `a 3000`.

The route (a full decode of the image confirms it):
- `B`, `C` and `c` all call a reset routine (`0x074E`). It stops the DMA and TCC0 and sets the trigger byte to 0.
- The auto-trigger check (`0x209E`) calls the forced-trigger routine (`0x2024`) whenever the trigger byte is below 2, so the idle state 0 counts too.
- That routine starts TCC0 without its interrupt, so TCC0 overflows silently.

`B` does not restart the auto-trigger timer: only `R` and `c` do. The timer was still running in the trials above, most likely because the test script's second `R` reached the device late. A non-blocking Tcl serial write waits for the event loop. The GUI always sends `c` straight after `B`, but quitting the GUI right after a `B` leaves the device stuck.

**A sure way to cause it** (4 of 4): `a 62500` (2 s), `R`, `B3`, then no `c` for 2.6 s.

**GUI 2.16+ recovers by itself** (`scope::unstickTrigger` in `scope.tcl`). At the fast rates (codes `0`–`5`) a capture with trigger byte 1 can only come from this state, and its samples are the previous capture's. The GUI throws it away and sends `r`, `T 4095` and `c`. It throws away that capture's immediate stale reply, sends `c` again, then the user's level and `R`/`r`. The next reply is a good capture. If byte 1 keeps coming, it stops recovering after 3 times in 10 s. Tested in the GUI, 4 of 4 in Auto and Normal mode, with no stale capture drawn. Without a signal, `R` with the level out of reach also gives a good capture (byte 3).

**Firmware fix, flashed and tested:** `Firmware/Mini/Device1-trigfix.hex` clears TCC0's overflow flag in `c` before switching its interrupt on. Nothing in the firmware clears that flag (`0x080C`) otherwise, and only the fast rates start TCC0 without its interrupt.
- `0x0902`: `ldi r24,3` / `sts 0x0806,r24` (6 bytes) becomes `call 0x258A` / `nop`.
- `0x258A` (free flash after the program): `ldi r24,1` / `sts 0x080C,r24` / `ldi r24,3` / `sts 0x0806,r24` / `ret`.
- Exactly these 20 bytes differ from `Device1.hex`. CRC by the `firmware.tcl` method: `265C88`, against `02965F` for the original.

The tested device's EEPROM holds `02965F` at 1021–1023, so it runs `Device1.hex` exactly.

**Upgrade path, read from the code:**
- `*` answers `B` `0x44 0x29 0x23` `\r\n` and waits for a line (`0x2352`–`0x237A`); nothing else runs meanwhile.
- If the line starts with their sum `0x90`, it answers `b`. Any other line gets `E` `0x90` `G` + its first byte + `\r\n`, and the firmware carries on as before: nothing written, no reset. `tools/enter-bootloader.tcl -test` uses this. Confirmed on the device: challenge `B 44 29 23`; an empty line got `E 90 G 0A 0D 0A`; afterwards `i` answered normally and EEPROM 1021–1023 still held `265C88`.
- After `b` it writes `0xFF` to EEPROM 1021–1023 only, which invalidates the stored CRC, and resets the chip.
- The GUI erases and writes the application section, reads it back to verify, and compares the device's CRC with the file's. Only then does it store the new CRC.
- The bootloader is not in the file, and *probably* stays active while the CRC is invalid. The GUI then sees `*CGM101BOOT` and can program it without `*`.
- A full EEPROM backup of the tested device is in `CGM101-EEPROM-backup-2026-12-06.txt`.

**Flashed on the tested device** with `tools/flash-firmware.tcl`, which runs the GUI's upgrade on a chosen file. Pass `Firmware/Mini/Device1.hex` to go back.
- Afterwards the device still answers `V1.2.1`.
- EEPROM 1021–1023 holds `265C88`. The other 2045 bytes equal the backup, so the calibration is untouched.

Tests on the patched firmware, 1 kHz sine on channel A, `H 25 25`:
- **The sure route:** `a 62500`, `R`, `B3`, 2.6 s idle, then `c`. 0 of 10 stuck; every capture was triggered (byte 2) in 45–75 ms. The old firmware gave byte 1 in 4 of 4.
- **The `M` route:** level out of reach, `B3`, `c`, `M`, then the real level. The `M` capture comes back with byte 3, and the captures after it with byte 2. 0 of 5 stuck.
- **Each rate, `1`–`8`:** codes `1`–`7` gave byte 2 and `8` gave byte 1, as with the old firmware. Forced captures at codes `1` and `3` gave byte 3. The signal amplitude was the same in every capture.

**With a narrow hysteresis band the trigger fires on the wrong slope.** Measured on a CGM-101, 1 kHz sine of about 3 V peak to peak on channel A, 250 kHz sample rate, level at the middle of the signal, rising edge, 40 captures per setting:

| `H` | Fired on the rising edge | Fired on the falling edge |
|---|---|---|
| 5 5 | 10 of 30 | 20 of 30 |
| 10 10 | 10 | 30 |
| 15 15 (the GUI default up to 2.16) | 13 and 9 | 27 and 31 |
| 20 20, 25 25, 30 30, 60 60 | all | none |

All these captures have trigger byte 2. In the wrong-slope captures the trace crosses the level *falling* a few samples before the trigger point. The rising-edge captures cross it rising a few samples after it, at 1 MHz to 25.6 kHz sample rates as well. The step between 15 and 20 is sharp, so this is not noise. The positions fit a trigger that fires at the *arm* threshold, at the moment of arming. The cause is not proven (a firmware fix would start there; the GUI handles it, see below). Likely: with the two references closer together than the comparators' own hysteresis, or with the switching glitch of AC0 being turned off on the shared input pin, AC1 gives a falling edge right after the arm interrupt has cleared its flag. Sending `B` before each `c` makes no difference.

Small signals at 10 mV/div (54–143 mV peak to peak) give the same picture: with `H` 5–15, 50–90% of the captures fire on the falling edge, at 1 MHz, 250 kHz and 5.2 kHz sample rates. With `H 25 25` a 55 mV signal doesn't trigger at all, because the band (68 mV) is wider than the signal.

Without a correction the trace would jump sideways by half a period on most captures. GUI 2.16+ handles it in the display instead of the firmware:
- `H 25 25` is the Mini's default.
- Each triggered capture is aligned on the first crossing in the trigger direction (`display::triggerCrossing`), at every sample rate.
- The search uses its own hysteresis of 3 A/D steps, and ignores a crossing if the next sample is back on the other side. About 1 capture in 40 has a one-sample spike, usually 5 A/D steps (once 22), on either channel, with or without a narrow `H`. Before this check, a spike next to the level on the wrong slope made the GUI draw 1–3 traces in 40 half a period off.
- So the hysteresis cursors can go down to 5 (`trigger::minHysteresis`): the smallest signal that triggers is about 14 mV instead of 50 mV peak to peak on the sensitive range.
- Tested at 10 mV/div with 54–143 mV signals, `H` 5, 10 and 15, at 20 µs, 200 µs and 10 ms/div: all 1440 triggered captures were drawn on the right slope. The 10–90% spread of the trace position was at most 0.9% of the screen width. The generator can't go below about 55 mV peak to peak (amplitude 0 still gives 58 mV), so smaller signals weren't tested.
- Limit: a wrong-slope capture holds the right edge only about half a period after the trigger point. With less than about one period on the screen, it is past the end of the capture. 1 kHz at 20 or 50 µs/div with `H 5 5` left 25 of 40 traces on the wrong slope; with `H 25 25`, none.

**Where the edge lands.** On a triggered capture the level crossing comes *after* the trigger point, by about 1–10 samples for the signals the GUI test used and by 20–30 samples for a slow edge (1 kHz sine at 250 kHz). A larger `H` moves it closer.

**A time slip in the capture before the trigger point (1 and 2 ms/div).** Measured 2026-12-07 with the generator's 870 Hz sine on A, Auto trigger: at 52 kS/s (1 ms/div) and 26 kS/s (2 ms/div) the samples after a point 30–60 samples before the trigger point (sample 512) are 0.85–0.9 sample periods later than the samples before it predict, in every capture; the point moves from capture to capture. On the screen this is invisible (under one sample), but it spreads the fundamental in a spectrum: about −39 dBc five bins either side, and about −50 dBc at the second harmonic, so distortion measured from such captures is wrong. At 63.6 kS/s (0.5 ms/div) no slip shows.

The cause: at 1 ms/div and slower the samples are not taken by DMA but by the TCD0 interrupt (51118 S/s nominal = 32 MHz/626, and slower), which reads the free-running ADCs' latest results and stores one sample per tick, moving through states (`0x281F`). On the tick where the first 512 samples are complete (`0x12A0`, index 512), it only switches to state 2 and stores nothing, so one sample period is missing from the record from there on; a periodic signal triggers soon after, which puts the gap shortly before the trigger point. **Fixed in `Device1-boffin5.hex`** (one branch: that tick goes straight to the state-2 code, which stores the sample and arms): tested on the device, the samples stay within ±0.1 sample period of one sine across the whole record at 52 and 26 kS/s (the rest is the ADC's 4 µs conversion grid), H2 of the generator reads −66 to −70 dBc at 1 ms/div (−51 before), and the sidebands are gone. `wish tools/check-slow-timing.tcl` (generator to A) repeats this check on any firmware: it fits a sine to 6 captures at 1 and 2 ms/div and reports the largest time step near the trigger point; boffin5 gives 0.15–0.17 samples (PASS below 0.35), a missing sample 0.5–1.

## Patched firmware

Changes to the firmware are made as patches to the original `Device1.hex`, not by rebuilding it (there is no source). Each patched file has a patch list next to it in `Firmware/Mini/`:

| File | Patch list | Contents | CRC |
|---|---|---|---|
| `Device1.hex` | – | the original V1.2.1 | `02965F` |
| `Device1-trigfix.hex` | `Device1-trigfix.patch` | stuck trigger fixed (20 bytes) | `265C88` |
| `Device1-boffin1.hex` | `Device1-boffin1.patch` | trigfix + the `g` command (46 bytes) | `5CF81B` |
| `Device1-boffin2.hex` | `Device1-boffin2.patch` | trigfix + `g` + the wrong-slope trigger filter, experimental (396 bytes) | `8B3E1B` |
| `Device1-boffin3.hex` | `Device1-boffin3.patch` | trigfix + `g` + switchable trigger experiments and diagnostics, all off at power-up | `99B9F9` |
| `Device1-boffin4.hex` | `Device1-boffin4.patch` | boffin3 + comparator hysteresis switches and quiet arming, all off at power-up | `00827E` |
| `Device1-boffin5.hex` | `Device1-boffin5.patch` | boffin4 + slow-rate capture keeps every sample (`slipfix`); `g` text moved to `0x2B00` | `A1049B` |
| `Device1-boffin6.hex` | `Device1-boffin6.patch` | boffin5 + quiet arming fixed per capture (`quietlatch`), no quiet arming in External mode, arming comparator off after firing, blanking timed on TCD1 without a busy wait, diagnostics off until the first `j`, `j` snapshot taken atomically; `g` text at `0x2C00`. Flashed and tested 2026-12-07 (below) | `F9AAB7` |

All of them still answer `i` with `V1.2.1`. The GUI's version check compares that word (`firmware::checkFirmware`), so a different version would make the GUI offer the original file as an "upgrade". `g` tells them apart instead.

**`g`.** Its jump table entry (`0x2AC`, which pointed to the "Unknown command" reply at `0x24B8`) points to a three-instruction routine: `ldi r24,lo8(text)` / `ldi r25,hi8(text)` / `rjmp 0x1A5C`. That sends the text with the same routine `i` uses. Where they are differs per file (the patch lists give the addresses): boffin1 has the routine at `0x2598` and the text right after it at `0x259E`; boffin2–4 keep the text at `0x2598` and the routine with their other code; boffin5 moves the text to `0x2B00`, because its longer text no longer fits between `0x2598` and the code at `0x25D2`; boffin6's code reaches past `0x2B00`, so its text is at `0x2C00`. The reply is `gBOFFIN <level> <feature words>` + `\n`; level 1 has the feature word `trigfix`. Each later patch set raises the level and adds its words. The GUI asks at connect, right after `X` and before any capture (`usbSerial::queryFirmwarePatch` in `CGRMINI.tcl`), and shows the answer in Help → About. `usbSerial::firmwareHas trigfix` tells the rest of the GUI. On the original firmware the query costs one `Error: Unknown command: g` reply (25 ms at connect).

**`tools/patch-firmware.tcl PATCHLIST`** builds a file from its patch list, offline. A patch list names the base file and its CRC, and each patch gives an address, the bytes expected there (or `free` for flash the base file doesn't use), the new bytes and a comment. It can include another list. The tool writes nothing unless all of these hold:
- the base file's checksums and CRC are right;
- its own writer reproduces the base file byte for byte;
- every patch finds the bytes it expects;
- no patches overlap, and code is word-aligned;
- every branch, jump and skip in new code lands inside the image, on programmed flash and on an instruction start; branches in the original code into a patched region land on an instruction start of the new code; no skip in the original code jumps over the first word of a patch;
- the output differs from the base file;
- the written file, read back, differs from the base only in the patched bytes.

It prints every patch disassembled (old and new), and the CRC. It writes to a temporary file and renames it only when the read-back passes, with the base file's line ends (the `.hex` files are kept with CRLF, `.gitattributes`). It does not replace an existing output file that differs, unless given `-force`. The tool rebuilds `Device1-trigfix.hex` identically from its patch list. `-selftest` checks the assembler against the disassembler on every instruction of `Device1.hex`, plus 55 single instructions against known words and 17 that must be rejected.

**`tools/enter-bootloader.tcl`** puts the device into its bootloader by sending only `*` and the handshake answer: no capture, trigger or timebase commands. This is for a patched firmware that hangs on something the GUI sends at connect, which would keep Help → Firmware Upgrade out of reach. Afterwards `wish tools/flash-firmware.tcl file` connects to the bootloader and flashes the chosen file (without a file it lists `Firmware/Mini/*.hex` and stops; it warns before flashing a lower patch level than the device reports, or a file it doesn't know). If no challenge comes back, or with `-test`, it sends an empty line as a wrong answer, so the firmware carries on without writing anything. This only helps while the firmware still reads commands: a firmware that hangs before that (start-up code) needs a PDI programmer.

**On the tested device** (2026-12-07): `tools/enter-bootloader.tcl` put it into its bootloader (challenge `B 44 29 23`, then `b`, then `*CGM101BOOT`), and `tools/flash-firmware.tcl` flashed `Device1-boffin1.hex`. Afterwards `i` answers `V1.2.1`, `g` answers `gBOFFIN 1 trigfix`, and EEPROM 1021–1023 holds `5CF81B`. In the GUI, connect, the full command walk, a network analyzer sweep and the capture rates (58 per second at 20 µs/div) are unchanged.

**Trigger filter (`Device1-boffin2.hex`, experimental).** When AC1 reports its edge, the filter reads AC1's output once and ignores the edge if the output doesn't match it. The patch list explains how it works; `l` turns it off, `L` on, and `j` reads how many edges were ignored (`usbSerial::readTriggerFilter`). Measured on the tested device (A, rising, 20 µs/, 200 µs/ and 10 ms/div, sine of about 53 and 140 mV p-p at 10 mV/div, 40 captures each), triggered captures that fired on the falling slope:

| H | filter off | filter on |
|---|---|---|
| 5 | 191 of 240 | 128 of 240 |
| 10 | 167 of 240 | 71 of 240 |
| 15 | 163 of 240 | 18 of 240 |
| 25 | 0 of 121 | 0 of 120 |

It counts about one mismatching edge per capture even where every capture is right (H 25), and with the filter on hundreds to thousands per 40 captures: the comparator output flickers while the signal crosses, so one reading also throws away real edges. A filter that reads several times over a few µs is the next step.

**Trigger experiments (`Device1-boffin3.hex` to `Device1-boffin5.hex`, diagnostic).** They power up with every switch off, which behaves like trigfix. The GUI sends only `U` / `V`: the **Quiet arming** tick box in the trigger panel, shown when `g` reports `trigquiet` (boffin4 on), sends it when toggled and again at every connect. boffin4/5 read the switch once when a fast-rate capture is set up but again when the trigger arms and fires, so a toggle while a capture waits for its trigger would leave that capture half in each mode (ticked: it never fires; unticked: it fires unarmed). The GUI therefore requests a new capture after the toggle when one is waiting at a fast rate (`trigger::sendQuietArming`). boffin6 reads the switch once per capture, at its setup, so there a toggle applies from the next capture: tested on the device without the GUI's new request, the waiting capture came 20 ms after the level was back (boffin4/5: 4 s). Also tested on boffin6: External (`Q`) with quiet arming on and off keeps capturing in Auto; `j` bytes 10–11 read 0; with blanking at 1 ms/div on a 5 kHz sine the trigger ignores the edge 97 µs after arming (counted in bytes 8–9) and fires on the next one at 294 µs, at 200 µs/div likewise (bytes 6–7); `check-slow-timing` passes with blanking 0, 4, 50 and 250 µs. Note that arming is half a period before firing (the signal passes the arm level on the opposite slope), so blanking only acts on signals whose half period is shorter than the blanking time. Test scripts send the other switches and must restore `l k J V` at the end; with boffin6 they also send `j` once before measuring, because its diagnostics stay off (and its trigger interrupts take the original, faster path) until the first `j`. `j` answers `j` + GPIOR0–15 (counters, flags, arm time and arm-to-fire time on TCD1 at 0.25 µs per tick, comparator STATUS at arm and at fire); the patch lists give the layout.

| Command | Switch |
|---|---|
| `L` / `m` / `l` | AC1 output check on the edge / check after 2 µs / off |
| `K` / `k` | blanking after arming +1 µs / off (at the slow rates boffin3–5 wait for it in the sampling interrupt; boffin6 ignores an edge found within the blanking time instead, timed on TCD1) |
| `J` / `I` / `G` | comparator hysteresis large (original) / small / none (boffin4) |
| `U` / `V` | quiet arming on / off: both comparators stay set up, arming only clears a flag (boffin4) |

Measured on the tested device (A, rising, 20 kHz at 20 µs/div, 1 kHz at 200 µs/div, 50 Hz at 10 ms/div, about 54 and 141 mV p-p at 10 mV/div, 30 captures each), captures that fired on the falling slope:

| H | large (original) | small | none | quiet | quiet + 4 µs blanking |
|---|---|---|---|---|---|
| 5 | 135 of 180 | 120 | 99 | 144 | 125 |
| 10 | 136 of 180 | 111 | 113 | 82 | 105 |
| 15 | 109 of 180 | 104 | 101 | 64 | 61 |
| 25 | 0 of 92 | 119 of 180 | 109 of 180 | 0 of 90 | 0 of 95 |

At H 25 the 54 mV signal doesn't trigger at all. Quiet arming removes the wrong slope for the 20 kHz signal at H 10–15 (0–4 of 30, was about 25), but not at 1 kHz or 50 Hz. Blanking only moves the wrong edge a few µs later. In most wrong captures AC1 already reads above the level at the moment AC0 arms: on a slow slope the comparators see more noise than the band, which the A/D path (filtered, 0.75 steps rms) doesn't show. A likely source is the thresholds themselves: they are the CH1 outputs of DACA and DACB in dual-channel sample-and-hold mode (`TIMCTRL = 0x50`), refreshed alternately with the front-end offset on CH0 about every µs. That would explain why no switch helps on slow slopes, but it is a hypothesis: nothing has measured the threshold noise directly, and none of the switches changes the DAC timing. A firmware test that varies the DAC refresh (`TIMCTRL`) would confirm or rule it out. Until then the GUI moves a wrong-slope capture to the next right edge (`display::triggerCrossing`).

## Clock and bandwidth (measured)

- **Clock:** the firmware runs on the internal 32 MHz RC oscillator without its DFLL auto-trim, so every sample rate is off by the same factor. On the tested unit it is **1.0183 (1.83% fast)**: 3046 strip chart samples (code `D`) in 59.92 s of PC time, against the firmware's 49.920 S/s. An earlier estimate of 1.6% from the auto-trigger timeout took code `D` as exactly 20 ms. `tools/measure-clock.tcl` measures the factor and writes `clock.cfg`; the GUI multiplies all sample rates by it (`timebase::getSamplingRate` in `CGRMINI.tcl`).
- **Exact rates:** the slow rates count PER+1 timer clocks per sample. Codes `6`–`C` use TCD0 at 32 MHz with PER = 625, 1250, 3125, 6250, 12500, 31250 and 62500, so code `6` is 32 MHz/626 = 51118 S/s, not 51200. Codes `D`–`J` use TCE0 at 32 MHz/1024 with PER = 625, 1562, 3125, 6250, 15625, 31250 and 62500, so code `D` is 20.032 ms. Codes `1`–`5` are the A/D clock (32 MHz divided by 32 … 512).
- **Check against the generator:** with the correction, the scope reads the generator 0.26–0.46% above its set frequency at every rate code (without: 1.2–1.5% below). The fast codes (`1`–`5`) read about 0.15% lower than the divided ones; within one code the scatter is about 0.05%. So the generator, with its stored calibration of 0.966, runs about 0.4% high.
- **Bandwidth:** generator output into channels A and B, sine, 1 MS/s, amplitude from an FFT:

| Frequency | 10 k | 50 k | 100 k | 150 k | 200 k | 250 k | 300 k | 350 k | 400 k | 450 k | 480 k |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Level (dB) | 0 | −0.1 | −0.9 | −1.9 | −3.0 | −4.2 | −5.4 | −6.6 | −7.7 | −8.8 | −9.5 |

This is the generator and the scope input together. The 200 kHz in the specifications is this −3 dB point. The hardware still measures above it, and the network analyzer divides channel B by channel A, so the roll-off cancels there. GUI 2.16+ lets the analyzer sweep a CGM-101 up to 450 kHz (half of 1 MS/s, with a margin). Measured with A and B on the same signal: 0.00–0.07 dB at every point. The phase falls in a straight line, because channel B arrives later than channel A (below).

## Channel B delay (measured)

Channel B's signal reaches the A/D converter later than channel A's. The phase of B − A is therefore −360·f·delay: −10° at 445 kHz with both channels on the low range. The delay depends on each channel's range (`P A`/`P a`, `P B`/`P b`). The measurements were made with both inputs on the generator, sine, 1 MS/s, Hann-windowed DFT, 6 captures per point:

| A range | B range | Triggered (byte 2) | Forced (byte 3) |
|---|---|---|---|
| high | high | 95–102 ns | 90–97 ns |
| low | low | 64–66 ns | 59–61 ns |
| high | low | 190–197 ns | 186–194 ns |
| low | high | −25 to −33 ns | −31 to −38 ns |

- The ranges add up: the low range delays A by about 128 ns and B by about 96 ns, compared with the high range.
- It is a fixed time, not a fraction of a sample: the same at codes 1 and 2, and within the noise at slower rates.
- The same AC or DC coupled, and from 35 to 420 counts of signal amplitude.
- Triggered captures read about 5 ns more than forced ones, for every combination of ranges.
- The spread over 100–450 kHz is a few ns (up to ±0.6° at 450 kHz).
- From 10 Hz to 1 kHz, AC coupling adds less than 0.1° between the channels.

GUI 2.16+ adds 360·f·delay to every network analyzer phase on a CGM-101 (`net::miniChannelDelay`, `net::channelDelay`). It uses the triggered value for the two channels' ranges, 5 ns less for a forced capture. It can be turned off in the phase plot's right-click menu. A through sweep (both channels on the generator) then reads −0.05° to +0.16° from 20 to 420 kHz, against −0.4° to −9.6° before. The values are from one unit; another may differ by some ns.

## Comparison with the manual

`CGM101-manual.pdf`, section 13.2 "CircuitGear Mini ASCII Command Set" (pages 30–35), lists most of these commands. This firmware and the GUI agree with the manual on:
- `i`, `C`, `X`, `o`, `B`, `D`, `A`, `P`, `R`, `r`, `a`, `M`, `T`, `+`, `-`, `S`, `s`, `Q`, `q`, `O`, `N`, `d`
- `WF`, `WA`, `WO`, `WW` 0–4, `WC`, `Wc`, `WX`
- the `D` and `S` record layouts (2-byte samples, high byte first)

The differences:

| Item | Manual | Firmware and GUI |
|---|---|---|
| Trigger byte in the `D` reply | `0x01` = triggered, `0x00` = auto trigger | 2 = triggered, 3 = forced (auto or `M`), 1 = not triggered; the GUI shows "Triggered" only for 2. The manual probably describes older firmware. |
| `F` | Returns one sample, or `s` | Returns **every** waiting sample as consecutive `S` records, or `s` |
| `WR` reply | `R` `W` + 256 bytes = 258 bytes | `W` + 256 bytes = 257 bytes. The `R` goes to the generator chip, not the PC. The GUI waits for 257. |
| `WF` example | `WF0 8 111` for 1 kHz, and weights 4096/256/1 | Typos: 4719 = 0·65536 + 18·256 + 111, so the command is `WF0 18 111`, and the top byte's weight is 65536 |
| `B` code `H` | 5000 ms/sample | Typo: 500 ms (the GUI uses 2 Hz) |
| Spaces | `o[A\|B]nnnn`, `aYYYY`, `TXXXX` written without a space | The GUI sends a space (`o A 2047`, `T 2100`). The firmware skips spaces, so both forms work. |
| Line end | Newline `0x0A`. Section 13.1 also writes `<cr>`. | The firmware ends a command at `0x0A`. |

Not in the manual at all:
- `H` (trigger hysteresis)
- `WW5` (noise), and `WS`/`WP`/`WD` (pulse output)
- `e`/`E` (EEPROM read/write) and `*` (bootloader)
- the `Error: …` replies

## Commands in the GUI that this firmware does not know

The GUI contains commands for the other models that this firmware has no handler for. None of them is sent to a CGM-101:

| Command | Used for | Why a CGM-101 never gets it |
|---|---|---|
| `V`, `J`, `d`, `f`, `G`, `Y` | USB voltage, trigger-out pulse width, digital input polling, trigger state, PWM frequency and duty (CGR-201, Signature) | Sent only when `deviceType` is `mk2` or `sig` (`main.tcl`, `scope.tcl`, `digio.tcl`) |
| `k`, `!` | CGR-201 capture stop and calibration | Only in `CGRMK2.tcl` and the CGR-201 branch of `usbSerial.tcl` |
| `U`, `u` | Signature offset sampling rate | Only in `SIG101.tcl`, which is only loaded for a Signature |
| `WM`, `WV`, `WY`, `WZ`, `Wz`, and `WS0` / `WS1` as waveform trigger source | Tone burst and waveform trigger (added in GUI 2.15, `waveform.tcl:986`–`1172`) | Called from `main.tcl` inside `if {$::deviceType == "mk2"}`, and from the tone-burst controls at the end of `CGRMK2.tcl`, which is only loaded for a CGR-201 |
| `p` (`trigger.tcl:469`) | Trigger pulse count | `trigger::setPulseWidth` is never called |

The `WS`, `WP` and `WD` that a CGM-101 does get come from the pulse output (`digio.tcl:472`), which is what this firmware reads them as.

Runtime check (2026-12-07, GUI 2.16 on the CGM-101 with V1.2.1-trigfix): every command the GUI sent was logged while it went through connect, all waveform buttons (Noise included), the generator sliders, digital outputs, pulse output, all trigger modes, slopes, sources and Manual Trigger, the vertical ranges, coupling and probe, the whole timebase range including scan and strip chart, Save/Load Settings, a network analyzer sweep and a reconnect. That was 47 different commands. All have a handler in this firmware, and no `Error:` reply came back. A deliberately sent `WZ` did get `Error: Unknown command: Z`, so the check would have caught one. The only oddity is the two empty lines sent at connect (`usbSerial.tcl:586`, `591`).

## Method

1. Decoded the Intel HEX file into a binary image and listed its text strings.
2. Disassembled it with a small purpose-written AVR disassembler: the interrupt vector table, the command jump table at `0x232` and each command handler.
3. Named the registers with the ATxmega A1 I/O map.
4. Compared with the command list in `CGM101-manual.pdf`, section 13.2.
5. Matched each command and reply with the GUI code that sends or parses it (`CGRMINI.tcl`, `scope.tcl`, `trigger.tcl`, `vertical.tcl`, `waveform.tcl`, `digio.tcl`, `timebase.tcl`, `main.tcl`).

The vector numbers were matched to peripherals by their handlers' register use, not from a datasheet table.
