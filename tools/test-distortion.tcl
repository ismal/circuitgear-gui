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
#by averaging 200 noisy captures, THD and THD+N, the residual's shape, and the two-channel
#subtraction of a source's own harmonics (plain and inverting device).  Exits 0 when all pass.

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
		[expr {sqrt($thdTrue**2 + $sig2*(20000.0-4*52054.0/1024)/26027.0/$rms1sq)}]] {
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

puts [format "\n%d checks, %d failed" $::checks $::fails]
exit [expr {$::fails ? 1 : 0}]
