#File: tools/test-distortion.tcl
#
#Offline test of the distortion analyser engine (distortion.tcl) on synthetic captures:
#
#  tclsh tools/test-distortion.tcl
#
#The captures imitate the CGM-101: 1024 samples at 52054 S/s (1 ms/div), a sine of about 901 Hz
#at 760 A/D codes amplitude around code 1023, Gaussian noise of 0.75 codes rms, rounded to whole
#codes, a random start phase per capture and a frequency that drifts by up to 0.02% between
#captures (the generator and the scope run on separate clocks).  Checks: the Goertzel sum against a
#direct sum, single-capture accuracy without noise, recovery of known harmonics from -40 to -95 dB
#by averaging 200 noisy captures, THD and THD+N, the residual's shape, the frequency of a small
#noisy signal, and the two-channel subtraction of a source's own harmonics (plain and inverting
#device, and Auto polarity past 90 degrees).  Exits 0 when all pass.

set appDir [file dirname [file dirname [file normalize [info script]]]]
source [file join $appDir distortion.tcl]

set ::pi [expr {acos(-1)}]
set ::fails 0
set ::checks 0
proc check {name ok {detail ""}} {
	incr ::checks
	if {!$ok} {incr ::fails}
	puts [format "%-64s %s  %s" $name [expr {$ok ? "ok" : "FAIL"}] $detail]
}
expr {srand(12345)}
proc gauss {} {expr {sqrt(-2*log(rand()+1e-300))*cos(2*$::pi*rand())}}

#A capture: fundamental amplitude A1 at f (Hz) and fs, harmonics {k dBc phase} (phase relative to
#the fundamental's, in the sense used by dist::results), start phase theta, delay tau (samples),
#gain, noise rms, rounding on/off
proc synth {args} {
	array set o {f 901.3 fs 52054.0 A1 760.0 dc 1023.0 harm {} theta 0.0 tau 0.0 gain 1.0 noise 0.0
		round 0 N 1024 extra {}}
	array set o $args
	set w [expr {2*$::pi*$o(f)/$o(fs)}]
	set x {}
	for {set n 0} {$n < $o(N)} {incr n} {
		set t [expr {$n - $o(tau)}]
		set v [expr {$o(A1)*cos($w*$t + $o(theta))}]
		foreach h $o(harm) {
			lassign $h k db ph
			set v [expr {$v + $o(A1)*pow(10,$db/20.0)*cos($k*($w*$t + $o(theta)) + $ph)}]
		}
		set v [expr {$o(gain)*$v}]
		#harmonics added after the gain (a device's own), relative to the output's fundamental
		foreach h $o(extra) {
			lassign $h k db ph
			set v [expr {$v + abs($o(gain))*$o(A1)*pow(10,$db/20.0)*cos($k*($w*$t + $o(theta)) + $ph)}]
		}
		set v [expr {$o(dc) + $v + $o(noise)*[gauss]}]
		if {$o(round)} {set v [expr {round($v)}]}
		lappend x $v
	}
	return $x
}
proc wrap {a} {expr {atan2(sin($a), cos($a))}}

# --- 1. Goertzel against a direct sum
set x [synth harm {{2 -20 0.3} {3 -30 1.1}} noise 3.0]
set w [expr {2*$::pi*0.0731234}]
lassign [dist::goertzel $x $w] gr gi
set dr 0.0; set di 0.0; set n 0
foreach v $x {set dr [expr {$dr + $v*cos($w*$n)}]; set di [expr {$di - $v*sin($w*$n)}]; incr n}
set err [expr {hypot($gr-$dr, $gi-$di)/hypot($dr,$di)}]
check "Goertzel equals the direct sum" [expr {$err < 1e-9}] [format "relative error %.1e" $err]

# --- 2. One capture without noise
set harm {{2 -40 0.5} {3 -60 -1.0} {5 -80 2.0} {7 -100 0.0}}
set x [synth harm $harm theta 0.7]
set t0 [clock microseconds]
set m [dist::analyse $x]
set ms [expr {([clock microseconds]-$t0)/1000.0}]
set fHz [expr {[dict get $m w]*52054.0/(2*$::pi)}]
check "frequency, one capture" [expr {abs($fHz-901.3)/901.3 < 1e-6}] [format "%.6f Hz (%.2f ms per capture)" $fHz $ms]
dist::reset; dist::add $m
set r [dist::results]
foreach h $harm {
	lassign $h k db ph
	set got [lindex [dict get $r h] [expr {$k-2}]]
	set gph [lindex [dict get $r phase] [expr {$k-2}]]
	set tol [expr {$db > -90 ? 0.05 : 0.5}]
	check "H$k at $db dB, no noise" [expr {abs([lindex $got 1]-$db) < $tol && abs([wrap [expr {$gph-$ph}]]) < 0.02}] \
		[format "%.2f dB, phase %.3f (set %.3f)" [lindex $got 1] $gph $ph]
}
set thdTrue [expr {sqrt(pow(10,-4.0)+pow(10,-6.0)+pow(10,-8.0)+pow(10,-10.0))}]
check "THD, no noise" [expr {abs([dist::db [dict get $r thd]] - [dist::db $thdTrue]) < 0.05}] \
	[format "%.3f dB (true %.3f)" [dist::db [dict get $r thd]] [dist::db $thdTrue]]
check "THD+N equals THD without noise" [expr {abs([dist::db [dict get $r thdn]] - [dist::db $thdTrue]) < 0.1}] \
	[format "%.3f dB" [dist::db [dict get $r thdn]]]
#(what is left is the frequency search's resolution, about 4e-8 of the frequency: far below the
#scope's noise at about -56 dB)
check "nothing left after all harmonics, no noise" [expr {[dist::db [dict get $r noise]] < -110}] \
	[format "%.1f dB" [dist::db [dict get $r noise]]]

# --- 3. 200 noisy, rounded captures with random start and drifting frequency
set harm {{2 -40 0.5} {3 -60 -1.0} {5 -80 2.0} {9 -95 -2.5}}
dist::reset
set N 200
set t0 [clock microseconds]
for {set i 0} {$i < $N} {incr i} {
	set f [expr {901.3*(1 + 0.0002*(rand()-0.5))}]
	dist::add [dist::analyse [synth f $f harm $harm theta [expr {2*$::pi*rand()}] noise 0.75 round 1]]
}
set ms [expr {([clock microseconds]-$t0)/1000.0/$N}]
set r [dist::results]
puts [format "    %d captures, %.1f ms per capture" $N $ms]
foreach h $harm tol {0.3 0.5 1.5 4.0} {
	lassign $h k db ph
	lassign [lindex [dict get $r h] [expr {$k-2}]] kk lev noise pow
	check [format "H%d at %d dB after %d captures (tolerance %.1f dB)" $k $db $N $tol] [expr {abs($lev-$db) < $tol}] \
		[format "%.2f dB, noise %.1f dB, power average %.1f dB" $lev $noise $pow]
}
#Noise in one harmonic: sigma (0.75 codes and the rounding, 0.29) through the window, whose noise
#bandwidth is 2.0 bins: the complex amplitude scatters by 2 sigma sqrt(2.0/1024), over 760, and the
#mean of N by sqrt(N) less
set expect [dist::db [expr {2*sqrt(2.0/1024)*sqrt(0.75**2+1/12.0)/760.0/sqrt($N)}]]
lassign [lindex [dict get $r h] 2] kk lev noise
check "noise per harmonic falls with sqrt(N)" [expr {abs($noise-$expect) < 3}] [format "H4 (absent): %.1f dB, noise %.1f dB (expected %.1f)" $lev $noise $expect]
check "an absent harmonic is not found" [expr {![lindex [dict get $r h] 2 4]}]
set thdTrue [expr {sqrt(pow(10,-4.0)+pow(10,-6.0)+pow(10,-8.0)+pow(10,-9.5))}]
check "THD with noise (noise power taken off)" [expr {abs([dist::db [dict get $r thd]] - [dist::db $thdTrue]) < 0.1}] \
	[format "%.3f dB (true %.3f)" [dist::db [dict get $r thd]] [dist::db $thdTrue]]
set thdnTrue [expr {sqrt($thdTrue**2 + (0.75**2+1/12.0)/(760.0**2/2))}]
check "THD+N with noise" [expr {abs([dist::db [dict get $r thdn]] - [dist::db $thdnTrue]) < 0.3}] \
	[format "%.2f dB (expected %.2f)" [dist::db [dict get $r thdn]] [dist::db $thdnTrue]]
set fHz [expr {[dict get $r w]*52054.0/(2*$::pi)}]
check "mean frequency" [expr {abs($fHz-901.3) < 0.05}] [format "%.3f Hz, sd %.3f Hz" $fHz [expr {[dict get $r wSd]*52054.0/(2*$::pi)}]]
# --- 4. The residual (record minus dc and fundamental), averaged over one period: the harmonics'
#waveform, with the noise averaged down
set res [dict get $r residual]
set B [llength $res]
set se 0.0; set st 0.0
for {set b 0} {$b < $B} {incr b} {
	set th [expr {2*$::pi*($b+0.5)/$B}]
	set v 0.0
	foreach h $harm {lassign $h k db ph; set v [expr {$v + 760.0*pow(10,$db/20.0)*cos($k*$th + $ph)}]}
	set se [expr {$se + ([lindex $res $b]-$v)**2}]
	set st [expr {$st + $v*$v}]
}
set rel [expr {sqrt($se/$st)}]
check "residual period has the harmonics' shape" [expr {$rel < 0.03}] [format "rms difference %.1f%% of the harmonics (%.2f codes rms)" [expr {100*$rel}] [expr {sqrt($st/$B)}]]
set noiseTrue [expr {sqrt(0.75**2+1/12.0)/(760.0/sqrt(2))}]
check "noise without the harmonics" [expr {abs([dist::db [dict get $r noise]] - [dist::db $noiseTrue]) < 0.3}] \
	[format "%.2f dB (expected %.2f)" [dist::db [dict get $r noise]] [dist::db $noiseTrue]]
#THD counts only harmonics that stand out of the noise of the average (dist::margin).  One harmonic
#at -85 dB, 12 dB above that noise after 40 captures: THD is that harmonic.  Summing every
#harmonic's averaged power instead adds the other 21 harmonics' noise (about -83 dB in all).
dist::reset
for {set i 0} {$i < 40} {incr i} {
	dist::add [dist::analyse [synth harm {{3 -85 0.2}} theta [expr {2*$::pi*rand()}] noise 0.75 round 1]]
}
set r [dist::results]
set all 0.0
foreach h [dict get $r h] {set all [expr {$all + pow(10, [lindex $h 1]/10.0)}]}
set thd [dist::db [dict get $r thd]]
set all [expr {10*log10($all)}]
check "THD near the noise: only harmonics above it count" \
	[expr {abs($thd+85) < 1 && [lindex [dict get $r h] 1 4] && [dict get $r found] == 1}] \
	[format "%.2f dB, %d found (true -85; every harmonic summed: %.2f dB)" $thd [dict get $r found] $all]
#A pure sine (no harmonics) with H2-H50 at 16 captures: noise alone passes 1 in 1000, so about
#none of the 147 harmonics in 3 runs is found (before: about 3% marked measured, and THD read
#-80 dB).  With none found, THD is 0 with an upper limit: each harmonic could lie just below its
#threshold (8.8 times its noise power), so the limit is wide (about 26 dB above the noise per
#harmonic for 49 harmonics), as in the FFT panel.
set dist::K 50
set foundAll 0; set limitsOk 1; set texts {}
for {set run 0} {$run < 3} {incr run} {
	dist::reset
	for {set i 0} {$i < 16} {incr i} {
		dist::add [dist::analyse [synth f 400.0 theta [expr {2*$::pi*rand()}] noise 0.75 round 1]]
	}
	set r [dist::results]
	incr foundAll [dict get $r found]
	if {[dict get $r found] == 0} {
		if {[dict get $r thd] != 0 || [dict get $r thdLimit] <= 0} {set limitsOk 0}
		lappend texts [format "THD < %.1f dB" [dist::db [dict get $r thdLimit]]]
	} else {
		lappend texts [format "%d found, THD %.1f dB" [dict get $r found] [dist::db [dict get $r thd]]]
	}
}
set dist::K 23
check "pure sine, H2-H50, 16 captures: noise-only harmonics left out" \
	[expr {$foundAll <= 2 && $limitsOk}] "$foundAll of 147 found; [join $texts {; }]"

# --- 4b. THD+N in a band: an aliased step image of the generator (22.5 kHz, -45 dBc, not a harmonic)
#counts without a band and is left out with a 20 kHz band; the noise counts by the band's share
proc withImage {x} {
	set wi [expr {2*$::pi*22500.0/52054.0}]
	set n 0
	lmap v $x {set r [expr {$v + 760.0*pow(10,-45/20.0)*cos($wi*$n + 0.3)}]; incr n; set r}
}
set harm {{2 -60 0.5} {3 -66 -1.0}}
set thdTrue [expr {sqrt(pow(10,-6.0)+pow(10,-6.6))}]
set sig2 [expr {0.75**2+1/12.0}]
set rms1sq [expr {760.0**2/2}]
foreach {band label expect} [list "" "no band" [expr {sqrt($thdTrue**2 + $sig2/$rms1sq + pow(10,-4.5))}] \
		[expr {2*$::pi*20000.0/52054.0}] "20 kHz band" \
		[expr {sqrt($thdTrue**2 + $sig2*20000.0/26027.0/$rms1sq)}]] {
	set dist::band $band
	dist::reset
	for {set i 0} {$i < 40} {incr i} {
		set x [synth harm $harm theta [expr {2*$::pi*rand()}] noise 0.75]
		dist::add [dist::analyse [lmap v [withImage $x] {expr {round($v)}}]]
	}
	set r [dist::results]
	check "THD+N, $label, with an aliased image" [expr {abs([dist::db [dict get $r thdn]] - [dist::db $expect]) < 0.3}] \
		[format "%.2f dB (expected %.2f; THD %.2f)" [dist::db [dict get $r thdn]] [dist::db $expect] [dist::db [dict get $r thd]]]
}
#Hum below 4 bins (100 Hz, -50 dBc) counts in the band as it does without one (bins 0-3 were left
#out of the band: -64 dB with it, -50 without).  Two periods of hum read about 1 dB apart through the
#window and without it, depending on their phase.
proc withHum {x} {
	set wh [expr {2*$::pi*100.0/52054.0}]
	set n 0
	lmap v $x {set r [expr {$v + 760.0*pow(10,-50/20.0)*cos($wh*$n + 0.7)}]; incr n; set r}
}
set x [withHum [synth]]
set dist::band ""
set t0 [dict get [dist::analyse $x] thdn]
set dist::band [expr {2*$::pi*20000.0/52054.0}]
set t1 [dict get [dist::analyse $x] thdn]
check "hum below 4 bins counts in the THD+N band" [expr {abs([dist::db $t1]-[dist::db $t0]) < 1.5}] \
	[format "%.2f dB in the band, %.2f dB without (hum -50 dBc)" [dist::db $t1] [dist::db $t0]]
#A band that would leave out the second harmonic is not used
set dist::band [expr {2*$::pi*1500.0/52054.0}]
set m [dist::analyse [synth harm {{2 -60 0.5}}]]
set dist::band ""
set m0 [dist::analyse [synth harm {{2 -60 0.5}}]]
check "a band below the second harmonic is ignored" [expr {[dict get $m band] eq "" && abs([dict get $m thdn]-[dict get $m0 thdn]) < 1e-9}] \
	[format "THD+N %.2f dB" [dist::db [dict get $m thdn]]]
set dist::band ""

# --- 5. Clipping, too few periods, harmonics near half the sample rate
set m [dist::analyse [synth A1 1100.0 round 1]]
check "clipped capture is flagged" [dict get $m clipped]
check "2 periods is an error" [catch {dist::analyse [synth f 100.0]} msg] $msg
check "3.2 periods is an error" [catch {dist::analyse [synth f [expr {3.2*52054/1024}]]} msg] $msg
check "4.5 periods is measured" [expr {![catch {dist::analyse [synth f [expr {4.5*52054/1024}] harm {{2 -60 0}}]} m]}]
#H10 0.2 bin below half the sample rate: its mirror image is in the window's main lobe, so it is
#left out instead of being measured 19 dB low and spoiling the noise
#A small signal in a lot of noise: 8 codes amplitude, noise 2.5 codes rms (the level crossings,
#used before, counted noise crossings and got a wrong frequency or none)
set bad 0; set errs {}; set worstF 0.0
for {set i 0} {$i < 20} {incr i} {
	set x [synth A1 8.0 theta [expr {2*$::pi*rand()}] noise 2.5 round 1]
	if {[catch {dist::analyse $x} m]} {incr bad; lappend errs $m; continue}
	set fHz [expr {[dict get $m w]*52054.0/(2*$::pi)}]
	set fErr [expr {abs($fHz-901.3)}]
	if {$fErr > $worstF} {set worstF $fErr}
	#a tenth of a bin (5 Hz); the noise itself scatters a single capture by about 0.5 Hz
	if {$fErr > 5} {incr bad; lappend errs [format %.1f $fHz]}
}
#(the old level-crossing count: all 20 wrong, by up to 1900 Hz)
check "small noisy signal: frequency found in every capture" [expr {$bad == 0}] \
	[format "%d of 20 wrong %s; largest error %.2f Hz" $bad [lrange $errs 0 2] $worstF]
set f [expr {52054.0*(0.5 - 0.2/1024)/10}]
set dist::K 10
set m [dist::analyse [synth f $f harm {{3 -60 0.3} {10 -70 0.0}}]]
set dist::K 23
dist::reset; dist::add $m
set r [dist::results]
check "a harmonic within 2 bins of half the sample rate is left out" \
	[expr {[llength [dict get $r h]] == 8 && abs([lindex [dict get $r h] 1 1]+60) < 0.1}] \
	[format "H2-H%d measured, H3 %.2f dB" [expr {[llength [dict get $r h]]+1}] [lindex [dict get $r h] 1 1]]

# --- 6. Two channels: the source's own harmonics cancelled
set src {{2 -50 0.4} {3 -55 1.2} {4 -70 0.0}}
set dut {{2 -70 -0.6} {5 -80 0.9}}
foreach {label gain gains} {"non-inverting, gain 0.8" 0.8 "" "inverting, gain -0.8" -0.8 invert} {
	dist::resetPair
	for {set i 0} {$i < 200} {incr i} {
		set th [expr {2*$::pi*rand()}]
		set f [expr {901.3*(1 + 0.0002*(rand()-0.5))}]
		set xA [synth f $f harm $src theta $th noise 0.75 round 1]
		set xB [synth f $f harm $src theta $th tau 0.37 gain $gain extra $dut noise 0.75 round 1 A1 700.0]
		dist::addPair [dist::analysePair $xA $xB] $gains
	}
	set r [dist::resultsPair]
	set h [dict get $r h]
	#H5 is 19 dB above the noise of the average, so it scatters by about 1 dB (seen: -78.7 to -81.9
	#over 7 seeds); 2.5 dB is about 3 sigma
	foreach want {{2 -70 0.7} {5 -80 2.5}} {
		lassign $want k db tol
		set got [lindex $h [expr {$k-2}] 1]
		check "$label: device H$k at $db dB" [expr {abs($got-$db) < $tol}] [format "%.2f dB" $got]
	}
	foreach k {3 4} {
		lassign [lindex $h [expr {$k-2}]] kk lev noise
		check "$label: source H$k cancelled" [expr {$lev < -95 || $lev < $noise + 6}] [format "%.1f dB (noise %.1f, source %.1f)" $lev $noise [lindex [dict get $r source] [expr {$k-2}] 1]]
	}
}

#Auto polarity, from the even harmonics: a non-inverting circuit with a 120 degree lag (a delay of 19.3
#samples) and an inverting one with a 120 degree lag (60 degrees from the input).  The fundamental
#alone takes the first for inverting and the second for not (the old rule: more than 90 degrees).
foreach {label gain tau inv} {"not inverting, 120 deg lag" 0.8 19.25 0 "inverting, 120 deg lag" -0.8 19.25 1} {
	dist::resetPair
	for {set i 0} {$i < 100} {incr i} {
		set th [expr {2*$::pi*rand()}]
		set xA [synth harm $src theta $th noise 0.75 round 1]
		set xB [synth harm $src theta $th tau $tau gain $gain extra $dut noise 0.75 round 1 A1 700.0]
		dist::addPair [dist::analysePair $xA $xB 0] auto
	}
	set r [dist::resultsPair]
	set h [dict get $r h]
	set ph [expr {atan2([lindex [dict get $r gain] 1], [lindex [dict get $r gain] 0])*180/$::pi}]
	check "auto, $label: polarity found" [expr {[dict get $r inverting] == $inv && [dict get $r decided]}] \
		[format "phase %.0f deg, %s" $ph [expr {[dict get $r inverting] ? "inverting" : "not inverting"}]]
	check "auto, $label: device H2, source H4 cancelled" \
		[expr {abs([lindex $h 0 1]+70) < 0.7 && ([lindex $h 2 1] < -95 || [lindex $h 2 1] < [lindex $h 2 2] + 6)}] \
		[format "H2 %.2f dB (true -70), H4 %.1f dB" [lindex $h 0 1] [lindex $h 2 1]]
}
#An input without even harmonics can't tell, and it makes no difference
dist::resetPair
for {set i 0} {$i < 50} {incr i} {
	set th [expr {2*$::pi*rand()}]
	set xA [synth harm {{3 -55 1.2}} theta $th noise 0.75 round 1]
	set xB [synth harm {{3 -55 1.2}} theta $th tau 19.25 gain 0.8 extra $dut noise 0.75 round 1 A1 700.0]
	dist::addPair [dist::analysePair $xA $xB 0] auto
}
set r [dist::resultsPair]
check "auto without even harmonics in the input: undecided, H2 right" \
	[expr {![dict get $r decided] && abs([lindex [dict get $r h] 0 1]+70) < 1}] \
	[format "H2 %.2f dB" [lindex [dict get $r h] 0 1]]
#Gain 2 at 0 degrees, input H2 -60 dBc, the circuit's own H2 -55 dBc in antiphase to the amplified
#input's: the even harmonics alone fit "inverting" better.  The phase decides; H2 must read -55 dB.
dist::resetPair
for {set i 0} {$i < 100} {incr i} {
	set th [expr {2*$::pi*rand()}]
	set xA [synth harm {{2 -60 0.4}} theta $th noise 0.75 round 1 A1 380.0]
	set xB [synth harm {{2 -60 0.4}} theta $th gain 2.0 extra [list [list 2 -55 [expr {0.4+$::pi}]]] \
		noise 0.75 round 1 A1 380.0]
	dist::addPair [dist::analysePair $xA $xB 0] auto
}
set r [dist::resultsPair]
#The even harmonics disagree with the phase, so it is flagged (basis conflict, not decided)
check "auto, gain 2, circuit H2 against the input's: not inverting, by the phase, flagged" \
	[expr {![dict get $r inverting] && ![dict get $r decided] && [dict get $r basis] eq "conflict"}] \
	[format "%s, basis %s" [expr {[dict get $r inverting] ? "inverting" : "not inverting"}] [dict get $r basis]]
check "auto, gain 2, circuit H2 against the input's: H2 at -55 dB" \
	[expr {abs([lindex [dict get $r h] 0 1]+55) < 0.7}] [format "H2 %.2f dB" [lindex [dict get $r h] 0 1]]

#Auto with small input even harmonics, 100 captures, circuit H2 -100 dBc.  A lag of more than 135
#degrees looks like the other polarity by the phase; the averaged even harmonics must flag it (the
#test on the per-capture power missed these and showed H2 20-27 dB too high as decided).  At 100
#degrees the phase tells nothing and the even harmonics' leaning must be used.
proc autoRun {gain tau srcDb A1} {
	dist::resetPair
	for {set i 0} {$i < 100} {incr i} {
		set th [expr {2*$::pi*rand()}]
		set xA [synth harm [list [list 2 $srcDb 0.4]] theta $th noise 0.75 round 1 A1 $A1]
		set xB [synth harm [list [list 2 $srcDb 0.4]] theta $th tau $tau gain $gain \
			extra {{2 -100 0.3}} noise 0.75 round 1 A1 $A1]
		dist::addPair [dist::analysePair $xA $xB 0] auto
	}
	dist::resultsPair
}
#delay for a lag: deg/360 periods of 901.3 Hz at 52054 Hz
proc lagTau {deg} {expr {$deg/360.0*52054.0/901.3}}
foreach {label gain lag srcDb A1 basisOk} {
	"not inverting, 150 deg lag, input H2 -64 dBc, 200 codes" 0.8 150 -64 200.0 conflict
	"inverting, 150 deg extra lag, input H2 -70 dBc, 200 codes" -0.8 150 -70 200.0 conflict
	"not inverting, 150 deg lag, input H2 -76 dBc, 760 codes" 0.8 150 -76 760.0 conflict
} {
	set r [autoRun $gain [lagTau $lag] $srcDb $A1]
	check "auto, $label: flagged" [expr {[dict get $r basis] eq $basisOk && ![dict get $r decided]}] \
		[format "%s, basis %s, H2 %.1f dB" [expr {[dict get $r inverting] ? "inverting" : "not inverting"}] \
			[dict get $r basis] [lindex [dict get $r h] 0 1]]
}
foreach {label gain inv} {"not inverting, 100 deg lag" 0.8 0 "inverting, 100 deg extra lag" -0.8 1} {
	set r [autoRun $gain [lagTau 100] -80 760.0]
	check "auto, $label, input H2 -80 dBc: right polarity, H2 low" \
		[expr {[dict get $r inverting] == $inv && [dict get $r basis] in {even unclear} && [lindex [dict get $r h] 0 1] < -85}] \
		[format "%s, basis %s, H2 %.1f dB" [expr {[dict get $r inverting] ? "inverting" : "not inverting"}] \
			[dict get $r basis] [lindex [dict get $r h] 0 1]]
}
#A large circuit H2 and none in the input, in phase: no false conflict from the noise
dist::resetPair
for {set i 0} {$i < 100} {incr i} {
	set th [expr {2*$::pi*rand()}]
	set xA [synth theta $th noise 0.75 round 1]
	set xB [synth theta $th gain 0.8 extra {{2 -50 1.0}} noise 0.75 round 1 A1 700.0]
	dist::addPair [dist::analysePair $xA $xB 0] auto
}
set r [dist::resultsPair]
check "auto, circuit H2 -50 dBc, none in the input, 0 deg: by the phase, no conflict" \
	[expr {[dict get $r basis] eq "phase" && ![dict get $r inverting]}] [dict get $r basis]

#The circuit's own H2 well above the input's, at phases against it: the models differ by a dB or
#two, which the even harmonics can't tell even when it is significant.  No conflict at 0/180 degrees
#and nothing decided near 90 (a significance test alone flagged or decided these).
proc autoRun2 {nCap gain tau src dut} {
	dist::resetPair
	for {set i 0} {$i < $nCap} {incr i} {
		set th [expr {2*$::pi*rand()}]
		set xA [synth harm $src theta $th noise 0.75 round 1]
		set xB [synth harm $src theta $th tau $tau gain $gain extra $dut noise 0.75 round 1 A1 700.0]
		dist::addPair [dist::analysePair $xA $xB 0] auto
	}
	dist::resultsPair
}
proc polText {r} {
	format "%s, basis %s, H2 %.1f dB" [expr {[dict get $r inverting] ? "inverting" : "not inverting"}] \
		[dict get $r basis] [lindex [dict get $r h] 0 1]
}
foreach {label gain lag srcDb cDb cPh inv want} {
	"0 deg, input H2 -80, circuit -60 at 3.14" 0.8 0 -80 -60 3.14 0 phase
	"0 deg, input H2 -80, circuit -60 at 3.93" 0.8 0 -80 -60 3.93 0 phase
	"0 deg, input H2 -75, circuit -55 at 2.9" 0.8 0 -75 -55 2.9 0 phase
	"180 deg, input H2 -70, circuit -50 at 0" -0.8 0 -70 -50 0.0 1 phase
	"180 deg, input H2 -70, circuit -50 at 1.57" -0.8 0 -70 -50 1.57 1 phase
	"80 deg lag, input H2 -70, circuit -55 at 2.36" 0.8 80 -70 -55 2.356 0 unclear
	"90 deg lag inverting, input H2 -70, circuit -50 at 0" -0.8 90 -70 -50 0.0 1 unclear
} {
	set r [autoRun2 64 $gain [lagTau $lag] [list [list 2 $srcDb 0.4]] [list [list 2 $cDb $cPh]]]
	if {$want eq "phase"} {
		set ok [expr {[dict get $r basis] eq "phase" && [dict get $r inverting] == $inv}]
	} else {
		set ok [expr {![dict get $r decided]}]
	}
	check "auto, $label: $want" $ok [polText $r]
}
#45-90 degrees lag, no even harmonics in the input: the phase's sign, not the noise's.  Without the
#2 times model ratio (a 1 standard deviation leaning alone) about 1 run in 6 was wrong, and 6 of 6
#passed only by the seed; its own seed so the earlier checks' use of rand() doesn't matter
expr {srand(2026)}
set right 0
for {set j 0} {$j < 12} {incr j} {
	set r [autoRun2 64 0.8 [lagTau 60] {} {{2 -70 1.0}}]
	if {![dict get $r inverting]} {incr right}
}
check "auto, 60 deg lag, no input even harmonics: not inverting in 12 of 12 runs" [expr {$right == 12}] "$right of 12"

puts [format "\n%d checks, %d failed" $::checks $::fails]
exit [expr {$::fails ? 1 : 0}]
