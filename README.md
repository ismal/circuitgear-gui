# CircuitGear GUI 2.16 (BOFFIN mod)

A modified version of the Syscomp CircuitGear 2.15 control program (Tcl/Tk), with bug fixes and a faster network analyzer. Every change was tested on a **CGM-101**.

The CGR-201, Signature Analyzer, firmware upgrade and update-check code was not reviewed. Those parts are as they were in 2.15.

## What changed

The full list is in [Changes.txt](Changes.txt), under "Version 2.16". The main changes:

- **Capture and connection**
  - A capture whose reply is lost is requested again, so the scope no longer stops.
  - A reconnect restores the generator, digital outputs and strip chart state.
- **Strip chart and scan mode**
  - Recordings and stream files are no longer erased or overwritten by accident.
  - The table, stream file and export hold the real input voltages.
- **Oscilloscope**
  - Changing a setting or resizing the window no longer erases the traces.
  - THD and RMS show when they can't be measured.
  - Digital Average works at fast timebases.
- **Network analyzer**
  - Sweeps are 2–3× faster.
  - Points at 0.5–1 Hz are measured with a sine fit instead of being marked red.
  - Opening it without a device shows a message instead of an error.
  - Returning to the oscilloscope no longer freezes the program.
- **Settings**
  - Load Settings checks the file before it changes anything.
  - The pulse output frequency and a custom waveform file are saved too.
- **Distortion Analyzer** (new; Tools menu or the third Hardware Mode button)
  - Measures harmonics and THD by averaging many captures, so the noise floor keeps dropping while the distortion stays.
  - Can subtract the other channel to show only what a circuit adds.

## Screenshots

All taken on a CGM-101. The generator plays a 901 Hz sine into both channels.

**Oscilloscope**

![Oscilloscope](docs/screenshots/oscilloscope.png)

**Network analyzer.** Both channels are on the generator, so the sweep is flat at 0 dB and 0°.

![Network analyzer](docs/screenshots/network-analyzer.png)

**Distortion Analyzer.** 256 captures at 0.2 V/div; the harmonics are the generator's own.

![Distortion Analyzer](docs/screenshots/distortion-analyzer.png)

## Running it

Run the Tcl sources directly, so that your changes are used.

You need **Tcl/Tk 8.6** with these packages: BWidget, Img, Tktable and Tcllib (it provides math::fourier, math::statistics and math::complexnumbers).

```
wish stub.tcl
```

`stub.tcl` switches to the program's folder first, so you can start it from any folder.

`CGR201.exe` and `Syscomp CircuitGear V2.15` are the original packaged 2.15 programs. They contain their own copy of the code, so **they do not include these fixes**.

To use the device:
1. Choose **Hardware > Connect**.
2. Close any other copy of the program first: only one program can use the serial port at a time.

## Files

| File | What it is |
|---|---|
| `stub.tcl`, `main.tcl` | Start-up and main window |
| `CGRMINI.tcl`, `CGRMK2.tcl`, `SIG101.tcl` | Device-specific code (the CGM-101 uses `CGRMINI.tcl`) |
| `scope.tcl`, `timebase.tcl`, `trigger.tcl`, `vertical.tcl`, `display.tcl`, `cursors.tcl` | Oscilloscope and strip chart |
| `netalyzer.tcl` | Network analyzer (Bode plots) |
| `waveform.tcl`, `wavemaker.tcl`, `digio.tcl` | Waveform generator, custom waveforms, digital I/O and pulse output |
| `FFT.tcl`, `average.tcl`, `thd.tcl`, `math.tcl`, `automeasure.tcl` | Analysis and measurements |
| `distortion.tcl`, `distortionGui.tcl` | Distortion Analyzer: the measurement and its window (`tools/test-distortion.tcl` tests the measurement offline) |
| `port.cfg`, `bode.cfg`, `color.cfg` | Settings the program saves (serial port, analyzer, colours) |
| `Changes.txt` | Version history |
| [`docs/CGM-101-firmware.md`](docs/CGM-101-firmware.md) | How the CGM-101 firmware works: chip, hardware use, every command and the reply formats |

## Licence

This program is free software under the **GNU General Public License, version 2 or (at your option) any later version** (SPDX: `GPL-2.0-or-later`). The full licence text is in [LICENSE](LICENSE). It comes with no warranty.

- The original Tcl sources are © 2008–2016 Syscomp Electronic Design, which released them under this licence (see the header of `main.tcl` and the other source files that carry one). Some of Syscomp's files came without a header (`digio.tcl`, `stub.tcl`, `tooltip.tcl`, `vertical.tcl`, `waveform.tcl`, `wavemaker.tcl`); `dialog.tcl` and `usbSerial.tcl` carry the GPL notice without a copyright line. `tooltip.tcl` is based on code from the Tcler's Wiki (wiki.tcl.tk/1954).
- The changes and new files in this repository (including the Distortion Analyzer, the tools in `tools/`, the firmware patches in `Firmware/Mini/*.patch` and the documentation in `docs/`) are © 2026 the contributors to this repository, under the same licence. Each Syscomp source file that was changed says so in its header; `Changes.txt` describes the changes.

The PDF manuals, the packaged programs (`CGR201.exe`, `Syscomp CircuitGear V2.15`) and Syscomp's original firmware files (`Firmware/MK2/Device1.hex`, `Firmware/MK2/Device2.hex`, `Firmware/Mini/Device1.hex`, `Firmware/Sig/Device1.hex`) are Syscomp's own files, included unchanged for convenience. The patched firmware files (`Device1-boffin*.hex`, `Device1-trigfix.hex`) are built from Syscomp's firmware with the patches above. These files are not covered by the licence of this repository's changes; Syscomp's own terms apply to them. They will be removed if Syscomp asks.
