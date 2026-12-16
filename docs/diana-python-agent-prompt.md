# Task: build a DiAna-style harmonic distortion analyzer in Python for an oscilloscope

You are going to write a harmonic distortion analyzer in Python. It measures THD, THD+N, the
individual harmonics and the residual waveform. It averages over many scope captures, so it
reaches levels far below a single capture's noise floor. The method comes from **DiAna**, a
sound-card distortion analyzer (diyAudio thread "DiAna, a software distortion analyzer":
https://www.diyaudio.com/community/threads/diana-a-software-distortion-analyzer.315785/).

The same analyzer was already built and debugged in Tcl for a Syscomp CGM-101 USB oscilloscope
with a built-in generator. Everything below is what that project learned: the method, the exact
algorithms and constants, the pitfalls that produced wrong numbers, and how it was tested. Use it,
but adapt it to the oscilloscope you are given. Where this brief and your scope's facts disagree,
the scope's facts win; say so in your notes.

---

## 0. First find out about the target hardware (ask the user what you can't find out)

Don't write analysis code until you know these. Several design choices depend on them.

1. **Scope model and how to talk to it.** Options include SCPI over VISA (`pyvisa`), a vendor SDK
   (PicoScope `picosdk`, Digilent `dwfpy`/WaveForms SDK, etc.), or a serial protocol.
2. **Record length** per capture, and the **A/D resolution** (8, 10, 11, 12, 14, 16 bits). Also
   find out whether you can get the **raw codes** or only scaled volts.
3. **Sample rates** available, and how they relate to the timebase setting.
4. **Input ranges.** Find out whether some ranges switch in an attenuator or a different front-end
   path. Those ranges are usually much worse for distortion (see 6.4).
5. **The signal source.** Is it a generator inside the scope (DDS/AWG with an N-point table?), an
   external AWG, or the device under test's own signal? **Does it share a clock with the scope's
   sampling?** This is the single most important question (see section 1).
6. **Triggering and re-arming.** How fast can you get captures back to back (captures/s)? Can a
   capture taken before a settings change still arrive after it?
7. **Two channels.** Whether there are two channels for the two-channel "reference" mode (section 4).

Write the answers into a `HARDWARE.md` in the project. The rest of the code reads constants (bits,
record length, clip codes, ranges) from one config module, never from magic numbers.

---

## 1. The principle, and the decision it forces

**Why averaging works.** Measure each harmonic as a complex number (amplitude and phase) relative to
the fundamental's phase, and average those complex numbers over N captures. Random noise then falls
by √N (10·log10 N dB in power), while distortion, which is locked in phase to the fundamental,
stays. 100 captures lower the noise per harmonic by 20 dB.

**DiAna's way (coherent sampling).** DiAna's sound card samples in step with its own generator, so
a whole number of periods fits the record exactly. It simply adds the samples of whole periods; no
window and no leakage.

**Path A: scope and generator share a clock** (one instrument with a common timebase, or both
locked to one 10 MHz reference). Use coherent sampling: choose f = M·fs/N with M and N coprime (M
odd, N a power of two). Then every harmonic falls exactly on an FFT bin, and a plain rectangular
FFT is exact. Averaging the aligned spectra is then pure DiAna. Verify that it really is coherent:
the fundamental must sit in exactly one bin, with its neighbours down at the noise floor of the
averaged spectrum (no leakage skirt rising above it), and every harmonic k·f must land on a bin
too. Don't use a fixed threshold such as 120 dB: one capture of an 11-bit A/D with N = 1024 has a
noise floor of about −95 dBc per bin, so a perfectly coherent capture would fail it.

**Path B: separate clocks (the CGM-101 case, and the usual one).** The periods do NOT fit the
record. On the CGM-101 the generator ran 3.8% above its nominal frequency, the scope clock 1.8% fast,
and they drifted about 0.02% against each other. Never assume the frequency from the generator
setting. Measure each capture on its own (frequency, then each harmonic's complex amplitude with a
low-sidelobe window), rotate the harmonics to the fundamental's phase, and average those. **Build
path B in any case.** It also works for coherent data, and it is what the rest of this brief
describes. Add path A as a fast special case only if the hardware allows it.

---

## 2. The per-capture measurement (path B), exactly as it works in the reference version

Input: one record `x[n]`, n = 0..N-1, in volts. Use the vertical scale that was in force **when the
capture was taken**, not the current one (see 6.2). Use float64 and numpy throughout.

### 2.1 Window
Use the 4-term Blackman-Harris window (sidelobes −92 dB):

```
g[n] = 0.35875 − 0.48829·cos(t) + 0.14128·cos(2t) − 0.01168·cos(3t),   t = 2πn/N
```

Cache it per N, and keep `S = Σ g[n]`. Its main lobe is ±4 bins wide. That fact drives several
rules below.

### 2.2 DC first
Compute the windowed mean, `dc = Σ g·x / S`, and subtract it before anything else. Left in, a
large DC level leaks into the fundamental and moves its peak.

### 2.3 Frequency
1. **Coarse:** take the first L samples, with L the largest power of two ≤ N. Subtract **their**
   mean, multiply them by an **L-point** Blackman-Harris window (t = 2πn/L; don't cut a piece out
   of the N-point window, it would no longer taper to zero at the cut), and take the L-point FFT.
   Find the largest bin p from bin 2 up to bin L/2 − 2. This gives ω₀ = 2π·p/L, with an
   uncertainty of ±0.6·2π/L, i.e. ±0.6 bin **of the L-point FFT**.
   - **Do NOT count level or zero crossings.** The reference version did that first. On a small,
     noisy signal the noise crossed the hysteresis band near every zero crossing, the count came
     out several times too high, and captures were measured at a wrong frequency or refused. The
     spectral peak works as long as the fundamental stands out over the whole record, which gives
     about 30 dB more processing gain than a single sample.
2. **Fine:** find the ω that maximises |Σ x_w[n]·e^(−iωn)| within ω₀ ± 0.6·2π/L, where x_w is the
   whole N-sample record, DC-free and windowed with the N-point window of 2.1. Mind the unit: the
   search half-width is 0.6 bin of the L-point FFT, not of N. If N is not a power of two (e.g.
   N = 1500, L = 1024), ±0.6 N-bins is too narrow, the search stops at its edge and every harmonic
   is measured off-frequency. Use a golden-section search, about 28 iterations. There is exactly
   one maximum there, because the main lobe is 4 bins wide.
   - `scipy.optimize.minimize_scalar(method="bounded")` is fine too.
   - Evaluate a single frequency with the Goertzel recurrence or a direct dot product with
     `exp(-1j*w*n)`. Both are cheap with numpy.

### 2.4 Refuse records that can't be measured right
- **Fewer than 4 periods in the record** (ω·N/2π < 4): raise an error. DC, the fundamental and its
  mirror image at −ω then lie inside each other's ±4-bin main lobes. THD+N and the harmonics come
  out up to 15 dB wrong depending on the start phase, and averaging does not remove it. Below about
  10 periods, tell the user that a slower timebase resolves the frequency better.
- **Highest harmonic:** `Kmax = floor((π − 2·2π/N)/ω)`, so stay at least 2 bins below Nyquist.
  Closer than that, the harmonic's mirror image at 2π − kω falls in the main lobe; 0.2 bin away it
  read 19 dB too low. Use `K = min(K_user, Kmax)`. If Kmax < 2, raise "no harmonic below half the
  sample rate". Tell the user when Kmax < K_user: a faster timebase measures more of them.
- **Signal smaller than 4 A/D steps** (fundamental peak < 4 LSB): refuse. Otherwise the converter's
  own steps are a large part of the signal.
- **Clipped:** any raw code at or beyond the converter's limits (the CGM-101 used ≤ 1 or ≥ 2046 of
  0..2047). Leave the capture out: don't analyse it and don't add it to the average. Tell the user
  which channel clipped. Check this on the **raw codes**, before converting to volts, with a
  separate function (`clipped_codes(raw, lo, hi)`), not inside `analyse()`, which only sees volts.
  The number of clipped captures is a counter of the app, not of the accumulator.

### 2.5 Harmonic amplitudes, k = 1..K
- **Pass 1:** compute `c_k = 2·Σ x_w[n]·e^(−ikωn) / S` for each k. Then
  `x[n] ≈ dc + Σ Re(c_k·e^(ikωn))`. The conjugate term at −kω contributes nothing, because the window
  has no response left there.
- **Pass 2 (important):** subtract the pass-1 fit of all K harmonics from the DC-free record. Window
  that remainder, and add its own `c_k` (and its windowed mean, to dc) to each pass-1 value. This
  removes what the large components leak into the small ones through the window. Without it, small
  harmonics next to a big fundamental are biased.

### 2.6 Align
`a_k = c_k · e^(−ik·φ₁)`, with φ₁ = arg(c_1). Now a_1 is real (= |c_1|), and a_k is the same in
every capture whatever moment the capture started. These a_k are what get averaged.

### 2.7 THD+N, noise and residual for this capture
- `e1[n] = x − dc − fit(k=1)`: the THD+N residual.
  `thdn = rms(e1) / (|c_1|/√2)`.
- `eK[n] = e1 − fit(k=2..K)`: everything but the harmonics.
  `noise = rms(eK) / (|c_1|/√2)`.
- **Optional THD+N bandwidth** (e.g. 20 kHz, to compare with a sound-card analyzer):
  - compute the power of e1 (and eK) from their windowed one-sided spectrum up to the band edge;
  - count bin 0 once and the others twice, and normalise by N·Σg²;
  - **include bins 1–3** (slow drift and hum). The reference version once left them out, and the
    band then made THD+N lower than without one, silently;
  - ignore the band (and say so) when it lies below the 2nd harmonic.
  - Note that a band removes only what lies above it **after sampling**: images aliased into the
    band stay (see 6.5).
- **Residual period:** fold e1 onto the fundamental's phase, into `foldBins = 256` bins with
  `b = floor((ωn + φ₁)·256/2π) mod 256`. Keep the sum and the count per bin. Averaged over captures,
  this is DiAna's residual waveform: the shape of the distortion over one period, with the noise
  averaged down.

---

## 3. Averaging over captures, and the statistics (don't skip these)

Accumulate per harmonic k:
- `Σ a_k` (complex);
- `Σ |a_k|²`;
- the sums of ω and ω²;
- THD+N, noise and dc;
- the fold sums and counts;
- the number of captures n (clipped captures never get here, see 2.4).

Keep only the harmonics that every capture had: K can drop when the frequency rises.

Results after n captures:
- mean `m_k = Σa_k / n`, and mean power `P_k = Σ|a_k|² / n`;
- **variance of the mean:** `var_k = max(0, (P_k − |m_k|²)·n/(n−1)) / n`. This is unknown with one
  capture: show "noise unknown" then, not a number;
- level of H_k in dB re the fundamental: `20·log10(|m_k| / |m_1|)`, and its noise:
  `20·log10(√var_k / |m_1|)`.
- **Is a harmonic really there?** It counts as "found" when `|m_k|² > margin(n)·var_k`, with

  ```
  margin(n) = (n−1)·(1000^(1/(n−1)) − 1)        # noise alone passes once in 1000
  ```

  This gives 8.8 (9.4 dB) at n = 16, 7.3 at 64, and tends to ln 1000 = 6.9. The noise is itself
  estimated from the same n captures, which is why few captures need the bigger margin.
  - The first version used a fixed 6 dB. That let about 3% of noise-only harmonics through at 16
    captures.
  - Summing every harmonic's power minus its noise made a **pure sine read THD = −80 dB with
    H2–H50**, all of it noise.
  - **Use this test. It is the core of getting honest numbers.**
- **THD** = √(Σ over found harmonics of max(0, |m_k|² − var_k)) / |m_1|. That is, only the found
  harmonics, each with its expected noise power taken off.
- **When no harmonic is found,** report an upper limit, not a value:
  THD < √(Σ margin·var_k) / |m_1|, shown as "< −95.3 dB".
- A harmonic that isn't found is shown pale, at its upper limit `noiseDb + 10·log10(margin(n))`,
  marked "<".
- **Never show −inf.** A ratio of 0 is shown as "< −200 dB", in the display and in the CSV file.
- **THD+N** is the mean of the per-capture THD+N. **Noise** is the mean of the per-capture noise.
- **Frequency** is the mean ω × fs/2π, with its standard deviation.
- **Residual** per bin is sum/count. Plot it with the fundamental's shape (a cosine) dashed behind,
  for orientation.

Expected floor: with an 11-bit A/D, the noise of the average reached about −96 dB after 64 captures
and −108 dB after 1000. A ~−120 dB plot floor was right there; scale yours to your A/D's bits.

---

## 4. Two-channel "reference" mode: cancel the source's own distortion

Without this mode, the measurement contains the source's distortion. A cheap generator is often the
weakest part: the CGM-101's had harmonics at −55 to −63 dBc.

Setup: put channel A on the device's **input** and channel B on its **output**.
1. Measure A as usual (frequency included). Measure B **at A's frequency**, and rotate B's harmonics
   by **A's** fundamental phase: `aB_k = cB_k · e^(−ik·φ₁(A))`.
2. **Gain at the fundamental:** `G_1 = B_1/A_1`. The device's own harmonic is
   `D_k = B_k − G_k·A_k`: the part of B that the input's harmonic doesn't explain.
3. G_k for k > 1 comes from a model. Use a flat gain with a pure delay:
   `G_k = |G_1|·e^(ik·arg G_1)`. For an inverting device: `G_k = −|G_1|·e^(ik·arg(−G_1))`. Or use a
   measured list of complex gains, for example from a Bode sweep.
4. Accumulate D_k exactly as in section 3. Report D_k relative to B's fundamental, and also A's
   harmonics re A_1 ("source" column), so the user sees what was cancelled.

**The polarity trap. Read this before implementing an "auto" polarity.**
- The two flat models give the same G_k for odd k and opposite ones for even k. The fundamental
  alone can't tell an inverting device from one whose phase lags by more than 90° (a delay, a
  filter).
- In general the data can't tell either: B_k = D_k + G_k·A_k with one model is identical to
  D'_k + (−G_k)·A_k with D'_k = D_k + 2·G_k·A_k.
- What finally worked, after several wrong versions, was to keep **both** models' accumulators
  (+1 and −1) all the time and decide at the end:
  - **The fundamental's phase decides when it is clear:** within 45° of 0° (not inverting) or of
    180° (inverting).
  - **Between 45° and 135°,** the even harmonics decide, assuming the device's own even harmonics
    are smaller than the input's. Then the input's even harmonics cancel with the right model and
    double with the wrong one. Make it a statistical test on the **averaged** residuals:
    - Compute `dP = Σ_even k Re(δ_k·conj σ_k)`, with δ = mean d(+1) − mean d(−1) and
      σ = mean d(+1) + mean d(−1).
    - Get its variance `varP` from the variances of δ and σ. For that, also accumulate
      `Σ Re(d(+1)·conj d(−1))` per k.
    - Get `rp(±1) = Σ_even max(0, |mean d(±1)|² − var)`.
    - The decision is clear when `n > 2`, `dP² > 2·margin(n)·varP`, **and** the larger rp is at
      least 2× the smaller. The 2× condition is essential: without it, a device whose own even
      harmonics dominate gets flagged at random.
    - With dP > 0 the even harmonics say "inverting".
  - **Not clear between 45° and 135°:** use the even harmonics' leaning if the 2× ratio holds and
    `dP² > varP` (1σ). Otherwise use the phase's sign. Mark the result "unclear".
    - Don't raise the leaning test to 2σ. Between 90° and 135° the phase's sign is always wrong,
      and a weak but right leaning is the better guess: 16 of 20 runs right at 1σ, only 6 of 20
      at 2σ.
  - **Phase clear but the even harmonics clearly say the other model:** use the phase, and flag it
    "conflict". This happens with a device lagging by more than 135°, and with a device near 0° or
    180° whose own even harmonics are above the input's and in antiphase to them (e.g. gain 2,
    circuit H2 −55 dBc against an input H2 of −60 dBc: the phase decides correctly, flagged).
  - Report `basis` ∈ {set, phase, even, conflict, unclear}, and `decided` = basis ∈ {set, phase,
    even}. Always let the user set the polarity by hand.
- **Known, inherent limit:** a device whose own even harmonics are about 3–17 dB above the input's
  and nearly in antiphase can be given the wrong polarity **without a flag** when the
  fundamental's phase is not clear: near 90° it is then taken as decided by the even harmonics,
  and past 135° it is taken by the phase. (Near 0° or 180° the phase decides correctly and the
  case is flagged, as above.) More than about 17 dB above, the models differ too little to tell:
  the phase decides, or near 90° it stays unclear. No rule on these data can avoid the wrong
  choice. Document it rather than chase it.

**The two-channel floor is the channel mismatch.** With A and B both on the bare generator, the
"device" (a wire) read gain 0.998 and THD of about −75 dB: that is the difference between the two
inputs' own distortion. Measure this loop-back case on your scope and report it as the mode's
floor.

---

## 5. Choosing the test frequency and sample rate

- **Sample rate:** choose the slowest rate whose band (Nyquist minus 2 bins) still covers the K
  harmonics, with at least 10 periods per record. Example on the CGM-101: 900 Hz with K = 23 gave
  52 kS/s.
- **If the source is a DDS/AWG playing an N-point table** (the CGM-101 has a 256-point table),
  choose frequencies where **each table value lasts the same whole number of DAC clock steps**.
  Work out which frequency that is from the DDS clock, accumulator width and table size, then
  divide it by powers of two. On the CGM-101 it was 13.889 kHz divided by a power of two: 6944,
  3472, 1736, 868, 434 and 217 Hz, with 868 Hz as the natural "1 kHz". Then all the
  generator's errors fall on exact harmonics, plus images near harmonic 256 that are easy to
  filter. At other frequencies (exactly 1 kHz, for instance), uneven steps add spurs *between* the
  harmonics; one test word gave a −52 dB spur where the even-step word gave −58 dB. If the user
  only cares about THD at a few frequencies, a "precise" table at exactly those frequencies beats
  a general one.
- **Never trust the generator's frequency setting** for analysis. Always measure it (section 2.3).

---

## 6. Hardware pitfalls that produced wrong numbers on the CGM-101. Check each on yours.

1. **Sample-timing glitches.** At 1 ms/div and slower, the CGM-101's original firmware dropped or
   slipped a sample (a jump of about 0.9 sample periods, 30–60 samples before the trigger point).
   It was invisible on screen, but it put −39 dB spurs next to the fundamental and made H2 read
   −51 dB instead of the true value. **Test:** capture a clean sine at every timebase you'll use,
   fit one sine to the whole record, and look at the residual for a step or a phase jump. Also
   look for a broadened fundamental in the spectrum. Warn the user about, or refuse, timebases that
   show it.
2. **Captures in flight after a settings change.** A capture is nearly always on its way when the
   user changes range or timebase. After a range change on the CGM-101, even the **second**
   capture afterwards still had the old scale (a tenth of the amplitude). Tag every capture with
   the settings it was taken with: sample rate, each channel's scale, inversion, and a snapshot of
   the volts-per-code conversion. When the hardware part of that tag changes, restart the average
   **and drop the next 2 captures**. Keep "settings changed by the user in the analyzer window"
   separate from "scope settings changed". In one bug, a window setting changed right after a
   range change cleared the drop counter, and an old-range capture got into the new average.
3. **The signal itself changes.** If the measured frequency moves by more than 1% or the
   fundamental's amplitude by more than 10% against the running mean, restart the average
   automatically and say why. The user turned the generator knob.
4. **Range-dependent front end.** On the CGM-101, 0.5 V/div and above switches in an attenuator.
   THD then read −52 dB instead of −65 dB, with 16 dB more noise. Find your scope's sensitive
   ranges, recommend them, and show a hint when the user measures in a worse one.
5. **Aliased generator images.** A DDS output contains step images near 256·f, 512·f ... (230 kHz at
   900 Hz). With no anti-alias filter in front of the A/D, they fold into the band at slow sample
   rates and inflate THD+N (−42 dB without a band, −46 dB with a 20 kHz band, against about −57 dB
   for the scope's own noise). THD and the individual harmonics are not affected. The fix is an RC
   low-pass of 30–50 kHz on the generator output, or a device that filters. Say this in the user
   documentation.
6. **Clipping and the input's A/D limits:** see 2.4. Check every channel used, including the
   reference channel.
7. **Inversion.** If the scope has an "invert channel" option, apply it consistently, or force it
   off for the analysis. In the reference GUI it once flipped the network analyzer's phase by 180°.

---

## 7. Program structure

- `engine.py`: **pure numpy, no GUI and no hardware.** It contains:
  - `analyse(x, w=None, extras=True)`, returning a dict or dataclass with w, dc, c, a, thdn, noise,
    fold and band;
  - `clipped_codes(raw, lo, hi)`, checked on the raw codes before `analyse()` (see 2.4);
  - `Accumulator.add()` and `.results()`;
  - `analyse_pair()`, `PairAccumulator.add()` and `.results()`;
  - `margin(n)`, `kmax(w, N)` and `limit_db()`.
  This is the part to get right and test hardest.
- `scope.py`: a driver for the target scope. It yields captures as
  `{raw_codes per channel, fs, per-channel conversion snapshot, settings key}`. Put a
  `FakeScope` next to it that synthesises captures (section 8), so the whole app runs without
  hardware.
- `app.py`: the GUI. PyQt/PySide with pyqtgraph is fast enough for live plots; matplotlib is fine
  for a simpler version.
  - **Controls:** channel; reference on/off and polarity (auto/normal/inverting); number of
    harmonics K (default 23); number of captures (0 = until Stop); THD+N band in Hz (empty =
    none); Start, Stop and Reset.
  - **Readouts:** frequency, fundamental (V rms), THD (or "< limit"), THD+N, noise, captures used
    / skipped / clipped, and polarity with its basis.
  - **Plots:** a bar chart of H2..HK in dB with the noise of the average marked; pale bars for
    harmonics not found, at their upper limit; in reference mode, the output's level as an outline
    behind the device's own. Also the residual period, with the fundamental's shape dashed.
  - **Status and hints:** too few periods, harmonics cut off by Nyquist, a band below H2, the wrong
    range, a firmware or timebase problem, a clipped channel, why the average restarted.
  - **Export CSV:**
    - a header block: date, channel, reference channel, captures, sample rate, frequency,
      fundamental, THD, THD+N and noise; in reference mode also gain and phase, polarity and basis;
    - a table per harmonic: level, noise, power average (or output and input in reference mode),
      phase, found;
    - then the residual per phase bin.
    - Write the CSV with **decimal points**. Build all lines first and then write the file, so an
      error leaves no half-written file.
- **Keep the analysis off the acquisition path.** Analyse a capture after requesting the next one.
  If a newer capture arrives while one is waiting, it replaces the waiting one. The GUI must stay
  responsive. The Tcl version needed 50–80 ms per capture (twice that with a reference); numpy
  should take a few ms.

---

## 8. Tests. Write them first, with the engine (pytest)

Synthesise records: fs and N as on your scope, a frequency that is **not** coherent (e.g. 901.3 Hz
at 52 054 S/s, N = 1024), chosen harmonics with given levels and phases, Gaussian noise, rounding
to integer A/D codes, a random start phase per capture, and a small frequency drift between
captures. Required checks (all of them passed in the reference version):

1. Goertzel or the dot product equals a direct DFT sum (relative error < 1e-9).
2. One noise-free capture (H2 −40, H3 −60, H5 −80, H7 −100 dBc): frequency within 1e-6 relative;
   each harmonic within 0.05 dB (0.5 dB for harmonics at −90 dBc and below) and 0.02 rad; THD
   within 0.05 dB; THD+N = THD within 0.1 dB; residual after all harmonics < −110 dB.
3. 200 noisy, rounded captures:
   - every harmonic within tolerance;
   - the noise per harmonic falls as √N, within 3 dB of the prediction;
   - an absent harmonic is **not** found;
   - THD with noise is right to 0.1 dB, THD+N to 0.3 dB;
   - the mean frequency is right to 0.05 Hz.
4. The residual period has the harmonics' shape (rms difference < 3%).
5. **A pure sine with H2–H50, 16 captures: no noise-only harmonic counted** (THD is an upper limit).
6. THD+N band: an aliased non-harmonic image is removed by the band; hum below 4 bins still counts;
   a band below H2 is ignored.
7. Clipping is flagged. 2 and 3.2 periods are errors; 4.5 periods is measured. A small, noisy signal
   still gets the right frequency in every capture. A harmonic within 2 bins of Nyquist is left out.
8. Two channels, fixed polarity:
   - the device's H_k comes out right;
   - the source's H_k is cancelled (below −95 dB or within 6 dB of the noise);
   - this holds for a non-inverting and an inverting device, with gain and delay.
9. Auto polarity:
   - 0° and 180° are decided by the phase;
   - 60° lag with no input even harmonics gives "not inverting" in 12 of 12 seeded runs;
   - 100° lag (not inverting, and inverting with 100° extra lag) with input H2 at −80 dBc and a
     circuit H2 of −100 dBc: the right polarity, basis "even" or "unclear", and H2 below −85 dB.
     Only 100° was tested. From 135° on the phase counts as clear and points to the wrong
     polarity; it is then only flagged when the even harmonics clearly disagree (next check);
   - 150° lag (not inverting, and inverting with 150° extra lag) with input H2 at −64 to −76 dBc:
     flagged "conflict", not decided;
   - with no input even harmonics, the result is "unclear" with H2 right;
   - gain 2 with the circuit's H2 against the input's: not inverting, by the phase, flagged, and H2
     at −55 dB;
   - a circuit H2 at −50 dBc with none in the input at 0°: decided by the phase, no conflict.

   Use fixed seeds and report how many of 20 runs are right where the case is statistical.

Then on the real scope:
- the frequency compared with a counter or with the generator setting;
- the noise of the average falling as √N on a clean sine;
- changing the amplitude to separate the source's distortion from the scope's (the scope's grows
  with level differently);
- a two-channel loop-back (both channels on the bare source) for the mode's floor;
- every timebase checked for timing glitches (6.1).

---

## 9. Working rules

- Measure before you claim. Every number in the docs or the UI must come from a test or a measured
  case, with the conditions stated.
- When a result looks too good (a THD far below the A/D's resolution would allow), suspect noise
  being counted or cancelled wrongly before believing it.
- Ask the user before anything that writes to the instrument's non-volatile memory (calibration,
  firmware). Analysis needs none of that.
- Keep the engine free of GUI and hardware code, so the tests run anywhere.
- Deliver: engine and tests first (show the test output), then the scope driver with `FakeScope`,
  then the GUI, then the device checks from section 8. Report what passed, what didn't, and what
  was measured, with numbers.
